#include "my_application.h"

#include <cairo.h>
#include <gdk/gdkwayland.h>

#include "ext-background-effect-v1-client-protocol.h"
#include "ext-idle-notify-v1-client-protocol.h"

#include <gtk-layer-shell.h>
#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "pipewire_capture.h"
#include "pipewire_volume.h"

typedef struct {
  GtkWindow* window;
  FlView* view;
  GdkMonitor* monitor;
  gchar* connector;
  // Strips are keyed by (barId, connector): several independent bars can live
  // on one monitor and edge. A missing barId on the channel means "default".
  gchar* bar_id;
  // Per-surface layer-shell placement. configureBar copies a bar's placement
  // into every strip of that bar; reattach and exclusive zone use these, never
  // process-wide globals.
  gchar* side;
  gchar* layer;
  gchar* layer_namespace;
  gchar* keyboard;
  // The strip edge and overlay identity a tooltip or menu surface was built
  // for. Overlays are reused per (monitor, side, kind) rather than rebuilt;
  // see trickster_overlay_reusable. Tooltips leave kind null.
  gchar* overlay_side;
  gchar* overlay_kind;
  struct ext_background_effect_surface_v1* blur;
  gboolean blur_enabled;
  FlValue* blur_regions;
  gint thickness;
  gboolean horizontal;
  // Per-map diagnosis: a strip whose view never presents a frame after a map
  // is mapped with no buffer and looks invisible. See
  // trickster_surface_after_map_show.
  guint first_frame_source;
  gboolean first_frame_seen;
  guint frame_request_source;
  guint64 frame_generation;
  // Whether the window was mapped when its monitor disappeared; a returning
  // monitor restores the same FlView's map state on the new output.
  gboolean detached_shown;
} TricksterSurface;

typedef struct {
  MyApplication* app;
  uint32_t global;
  struct wl_seat* seat;
  struct ext_idle_notification_v1* notification;
  gboolean idle;
} TricksterIdleSeat;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlEngine* engine;
  FlMethodChannel* method_channel;
  GPtrArray* surfaces;
  GPtrArray* menus;
  GPtrArray* tooltips;
  GHashTable* connector_cache;
  // Per-bar placement, keyed by barId. A strip created after configureBar for
  // its bar copies this placement instead of the historical globals.
  GHashTable* bar_placements;
  guint monitor_reconcile_source;
  guint outputs_changed_source;
  gboolean settings_mode;
  GtkWindow* settings_window;
  FlView* settings_view;
  struct ext_background_effect_surface_v1* settings_blur;
  gboolean settings_close_requested;
  guint settings_close_fallback_source;
  GtkWindow* bootstrap_window;
  FlView* bootstrap_view;
  gboolean blur_checked;
  gboolean blur_supported;
  gboolean blur_capabilities_received;
  gboolean blur_rebinding;
  struct wl_registry* blur_registry;
  uint32_t blur_manager_global;
  struct wl_compositor* compositor;
  struct ext_background_effect_manager_v1* blur_manager;
  gboolean idle;
  GPtrArray* idle_seats;
  struct wl_registry* idle_registry;
  uint32_t idle_notifier_global;
  struct ext_idle_notifier_v1* idle_notifier;
  gchar* side;
  gint thickness;
  gchar* layer;
  gchar* layer_namespace;
  gchar* keyboard;
  TricksterCapture* capture;
  TricksterVolume* volume;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

typedef struct {
  gchar* side;
  gint thickness;
  gchar* layer;
  gchar* layer_namespace;
  gchar* keyboard;
} TricksterBarPlacement;

static void trickster_bar_placement_free(gpointer data) {
  TricksterBarPlacement* placement = (TricksterBarPlacement*)data;
  g_free(placement->side);
  g_free(placement->layer);
  g_free(placement->layer_namespace);
  g_free(placement->keyboard);
  g_free(placement);
}

static void trickster_surface_free(gpointer data) {
  TricksterSurface* surface = (TricksterSurface*)data;
  if (surface->first_frame_source != 0) {
    g_source_remove(surface->first_frame_source);
    surface->first_frame_source = 0;
  }
  if (surface->frame_request_source != 0) {
    g_source_remove(surface->frame_request_source);
    surface->frame_request_source = 0;
  }
  g_free(surface->connector);
  g_free(surface->bar_id);
  g_free(surface->side);
  g_free(surface->layer);
  g_free(surface->layer_namespace);
  g_free(surface->keyboard);
  g_free(surface->overlay_side);
  g_free(surface->overlay_kind);
  if (surface->blur_regions != nullptr) {
    fl_value_unref(surface->blur_regions);
  }
  g_free(surface);
}

static int trickster_layer(const gchar* value) {
  if (g_strcmp0(value, "background") == 0) {
    return GTK_LAYER_SHELL_LAYER_BACKGROUND;
  }
  if (g_strcmp0(value, "bottom") == 0) {
    return GTK_LAYER_SHELL_LAYER_BOTTOM;
  }
  if (g_strcmp0(value, "overlay") == 0) {
    return GTK_LAYER_SHELL_LAYER_OVERLAY;
  }
  return GTK_LAYER_SHELL_LAYER_TOP;
}

static int trickster_keyboard(const gchar* value) {
  if (g_strcmp0(value, "none") == 0) {
    return GTK_LAYER_SHELL_KEYBOARD_MODE_NONE;
  }
  if (g_strcmp0(value, "exclusive") == 0) {
    return GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE;
  }
  return GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND;
}

static void apply_layer_shell(TricksterSurface* surface) {
  if (!gtk_layer_is_supported()) {
    return;
  }
  const gchar* side = surface->side;
  const gint thickness = surface->thickness;
  const gchar* layer = surface->layer;
  const gchar* name = surface->layer_namespace;
  const gchar* keyboard = surface->keyboard;
  GtkWindow* window = surface->window;
  gtk_layer_set_layer(window, (GtkLayerShellLayer)trickster_layer(layer));
  gtk_layer_set_namespace(window, name != nullptr ? name : "trickster");
  gtk_layer_set_keyboard_mode(
      window, (GtkLayerShellKeyboardMode)trickster_keyboard(keyboard));
  const gboolean horizontal =
      g_strcmp0(side, "left") != 0 && g_strcmp0(side, "right") != 0;
  // Horizontal strips stretch between the left and right edges; vertical
  // strips stretch between the top and bottom edges.
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP,
                       g_strcmp0(side, "top") == 0 || !horizontal);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM,
                       g_strcmp0(side, "bottom") == 0 || !horizontal);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT,
                       g_strcmp0(side, "left") == 0 || horizontal);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT,
                       g_strcmp0(side, "right") == 0 || horizontal);
  surface->horizontal = horizontal;
  // The exclusive zone always equals the strip. Menus never resize this
  // surface: they live on their own overlay surfaces, so the strip cannot be
  // stretched by a resize while an old frame is still current.
  gtk_layer_set_exclusive_zone(window, thickness);
  // A hidden config (thickness 0) releases the zone; the surface is unmapped
  // right after.
  if (thickness <= 0) {
    gtk_layer_set_exclusive_zone(window, 0);
    return;
  }
  if (!horizontal) {
    gtk_widget_set_size_request(GTK_WIDGET(window), thickness, -1);
    if (surface->view != nullptr) {
      gtk_widget_set_size_request(GTK_WIDGET(surface->view), thickness, -1);
    }
  } else {
    gtk_widget_set_size_request(GTK_WIDGET(window), -1, thickness);
    if (surface->view != nullptr) {
      gtk_widget_set_size_request(GTK_WIDGET(surface->view), -1, thickness);
    }
  }
}

// Copies one bar placement into a strip's own placement fields.
static void trickster_surface_copy_placement(TricksterSurface* surface,
                                             const gchar* side, gint thickness,
                                             const gchar* layer,
                                             const gchar* name,
                                             const gchar* keyboard) {
  g_free(surface->side);
  surface->side = g_strdup(side != nullptr ? side : "top");
  g_free(surface->layer);
  surface->layer = g_strdup(layer != nullptr ? layer : "top");
  g_free(surface->layer_namespace);
  surface->layer_namespace =
      g_strdup(name != nullptr ? name : "trickster");
  g_free(surface->keyboard);
  surface->keyboard = g_strdup(keyboard != nullptr ? keyboard : "on_demand");
  surface->thickness = thickness;
}

// Stores a bar's placement and applies it to every strip of that bar. A
// retained (detached) strip is updated too so its next reattach uses the new
// placement instead of the old one; only strips of other bar ids are untouched.
static void trickster_configure_bar(MyApplication* self, const gchar* bar_id,
                                    const gchar* side, gint thickness,
                                    const gchar* layer, const gchar* name,
                                    const gchar* keyboard) {
  const gchar* id = bar_id != nullptr && bar_id[0] != '\0' ? bar_id
                                                           : "default";
  TricksterBarPlacement* placement =
      (TricksterBarPlacement*)g_hash_table_lookup(self->bar_placements, id);
  if (placement == nullptr) {
    placement = g_new0(TricksterBarPlacement, 1);
    g_hash_table_insert(self->bar_placements, g_strdup(id), placement);
  }
  g_free(placement->side);
  placement->side = g_strdup(side != nullptr ? side : "top");
  placement->thickness = thickness;
  g_free(placement->layer);
  placement->layer = g_strdup(layer != nullptr ? layer : "top");
  g_free(placement->layer_namespace);
  placement->layer_namespace =
      g_strdup(name != nullptr ? name : "trickster");
  g_free(placement->keyboard);
  placement->keyboard = g_strdup(keyboard != nullptr ? keyboard : "on_demand");

  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (surface->window == nullptr ||
        g_strcmp0(surface->bar_id, id) != 0) {
      continue;
    }
    trickster_surface_copy_placement(surface, placement->side,
                                     placement->thickness, placement->layer,
                                     placement->layer_namespace,
                                     placement->keyboard);
    apply_layer_shell(surface);
  }
}

struct _MyApplication;
typedef struct {
  struct wl_output* proxy;
  gchar* name;
  gint x;
  gint y;
} TricksterOutputInfo;

static void output_info_free(gpointer data) {
  TricksterOutputInfo* info = (TricksterOutputInfo*)data;
  if (info->proxy != nullptr) {
    wl_output_destroy(info->proxy);
  }
  g_free(info->name);
  g_free(info);
}

static void output_name_cb(void* data, struct wl_output* output,
                           const char* name) {
  TricksterOutputInfo* info = (TricksterOutputInfo*)data;
  g_free(info->name);
  info->name = g_strdup(name);
}

static void output_geometry_cb(void* data, struct wl_output* output, gint32 x,
                               gint32 y, gint32 physical_width,
                               gint32 physical_height, gint32 subpixel,
                               const char* make, const char* model,
                               gint32 transform) {
  TricksterOutputInfo* info = (TricksterOutputInfo*)data;
  info->x = x;
  info->y = y;
}

static void output_mode_cb(void* data, struct wl_output* output, guint32 flags,
                           gint32 width, gint32 height, gint32 refresh) {}

static void output_scale_cb(void* data, struct wl_output* output, gint32 factor) {
}

static void output_done_cb(void* data, struct wl_output* output) {}

static void output_description_cb(void* data, struct wl_output* output,
                                  const char* description) {}

static const struct wl_output_listener output_listener = {
    output_geometry_cb, output_mode_cb,     output_done_cb,
    output_scale_cb,    output_name_cb,     output_description_cb};

static void output_registry_global(void* data, struct wl_registry* registry,
                                   uint32_t name, const char* interface,
                                   uint32_t version) {
  if (g_strcmp0(interface, wl_output_interface.name) != 0) {
    return;
  }
  GPtrArray* outputs = (GPtrArray*)data;
  TricksterOutputInfo* info = g_new0(TricksterOutputInfo, 1);
  info->proxy = (struct wl_output*)wl_registry_bind(
      registry, name, &wl_output_interface, MIN(version, 4));
  wl_output_add_listener(info->proxy, &output_listener, info);
  g_ptr_array_add(outputs, info);
}

static void output_registry_global_remove(void* data,
                                          struct wl_registry* registry,
                                          uint32_t name) {}

// The connector name (HDMI-A-1) of [monitor], or null. GDK only exposes the
// EDID model, so the name comes from a wl_output enumeration matched by
// compositor-space position. The lookup is cached per monitor: a registry
// attach plus two roundtrips is far too expensive to repeat for every
// outputs()/surfaceCreate call. An empty cached string is the sentinel for
// "looked up, no connector"; monitor add/remove invalidates the entry.
static gchar* trickster_connector_for_monitor(MyApplication* self,
                                              GdkMonitor* monitor) {
  if (monitor == nullptr || self->connector_cache == nullptr) {
    return nullptr;
  }
  const gchar* cached =
      (const gchar*)g_hash_table_lookup(self->connector_cache, monitor);
  if (cached != nullptr) {
    return cached[0] == '\0' ? nullptr : g_strdup(cached);
  }

  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || !GDK_IS_WAYLAND_DISPLAY(display)) {
    return nullptr;
  }
  struct wl_display* wl = gdk_wayland_display_get_wl_display(display);
  if (wl == nullptr) {
    return nullptr;
  }
  struct wl_registry* registry = wl_display_get_registry(wl);
  if (registry == nullptr) {
    return nullptr;
  }
  g_autoptr(GPtrArray) outputs =
      g_ptr_array_new_with_free_func(output_info_free);
  static const struct wl_registry_listener listener = {
      output_registry_global, output_registry_global_remove};
  wl_registry_add_listener(registry, &listener, outputs);
  wl_display_roundtrip(wl);
  wl_display_roundtrip(wl);
  wl_registry_destroy(registry);

  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  gchar* found = nullptr;
  for (guint i = 0; i < outputs->len; i++) {
    TricksterOutputInfo* info =
        (TricksterOutputInfo*)g_ptr_array_index(outputs, i);
    if (info->name != nullptr && info->x == geometry.x && info->y == geometry.y) {
      found = g_strdup(info->name);
      break;
    }
  }
  g_hash_table_insert(self->connector_cache, monitor,
                      found != nullptr ? g_strdup(found) : g_strdup(""));
  return found;
}

// The stable key used to match an output across a disconnect: the connector
// name when the compositor exposes one, else the EDID model, else "output".
// It matches the name outputs()/surfaceCreate hand to Dart.
static gchar* trickster_output_key(MyApplication* self, GdkMonitor* monitor) {
  gchar* connector = trickster_connector_for_monitor(self, monitor);
  if (connector != nullptr) {
    return connector;
  }
  const gchar* model =
      monitor != nullptr ? gdk_monitor_get_model(monitor) : nullptr;
  return g_strdup(model != nullptr && model[0] != '\0' ? model : "output");
}

static void blur_registry_global(void* data, struct wl_registry* registry,
                                 uint32_t name, const char* interface,
                                 uint32_t version);
static void blur_capabilities(void* data,
                              struct ext_background_effect_manager_v1* manager,
                              uint32_t flags);
static void blur_registry_global_remove(void* data, struct wl_registry* registry,
                                        uint32_t name);
static gboolean trickster_probe_blur(MyApplication* self);
static void trickster_apply_blur(MyApplication* self, TricksterSurface* surface,
                                 FlValue* regions);
static TricksterSurface* trickster_surface_new(MyApplication* self,
                                               const gchar* bar_id,
                                               GdkMonitor* monitor);
static void trickster_surface_configure(MyApplication* self,
                                        TricksterSurface* surface);
static gboolean trickster_first_frame_watchdog(gpointer data);
static void trickster_surface_cancel_watchdog(TricksterSurface* surface);
static void trickster_surface_arm_watchdog(TricksterSurface* surface);
static void trickster_surface_mark_frame_presented(TricksterSurface* surface);
static gboolean trickster_surface_band_ready(TricksterSurface* surface);
static void trickster_surface_refresh_after_map(TricksterSurface* surface);
static void trickster_surface_schedule_frame_request(TricksterSurface* surface);
static void trickster_surface_after_map_show(TricksterSurface* surface);
static void trickster_schedule_monitor_reconcile(MyApplication* self);
static void trickster_schedule_outputs_changed(MyApplication* self);

static void trickster_emit_blur_changed(MyApplication* self,
                                        gboolean supported) {
  if (self->method_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) args = fl_value_new_bool(supported ? TRUE : FALSE);
  fl_method_channel_invoke_method(self->method_channel, "blurChanged", args,
                                  nullptr, nullptr, nullptr);
}

// Clears every effect, not just the strip surfaces. The settings toplevel and
// the transient menu/tooltip overlays own their effects too, and leaving one
// bound can black-screen that overlay.
static void trickster_clear_blur_effects(MyApplication* self,
                                         gboolean destroy) {
  GPtrArray* arrays[] = {self->surfaces, self->menus, self->tooltips};
  for (guint list = 0; list < G_N_ELEMENTS(arrays); list++) {
    for (guint i = 0; i < arrays[list]->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(arrays[list], i);
      if (surface->blur == nullptr) {
        continue;
      }
      ext_background_effect_surface_v1_set_blur_region(surface->blur, nullptr);
      if (destroy) {
        ext_background_effect_surface_v1_destroy(surface->blur);
        surface->blur = nullptr;
      }
    }
  }
  if (self->settings_blur != nullptr) {
    ext_background_effect_surface_v1_set_blur_region(self->settings_blur,
                                                     nullptr);
    if (destroy) {
      ext_background_effect_surface_v1_destroy(self->settings_blur);
      self->settings_blur = nullptr;
    }
  }
}

// Drops the manager proxy and every effect bound through it. The registry is
// intentionally kept alive: a re-advertised manager rebinds through it.
static void trickster_drop_blur_manager(MyApplication* self) {
  trickster_clear_blur_effects(self, TRUE);
  if (self->blur_manager != nullptr) {
    ext_background_effect_manager_v1_destroy(self->blur_manager);
    self->blur_manager = nullptr;
  }
  self->blur_manager_global = 0;
  self->blur_supported = FALSE;
  self->blur_capabilities_received = FALSE;
}

static void blur_registry_global(void* data, struct wl_registry* registry,
                                 uint32_t name, const char* interface,
                                 uint32_t version) {
  MyApplication* self = MY_APPLICATION(data);
  if (g_strcmp0(interface, wl_compositor_interface.name) == 0) {
    if (self->compositor == nullptr) {
      self->compositor = (struct wl_compositor*)wl_registry_bind(
          registry, name, &wl_compositor_interface, MIN(version, 4));
    }
  } else if (g_strcmp0(interface,
                       ext_background_effect_manager_v1_interface.name) == 0) {
    if (self->blur_manager == nullptr) {
      self->blur_manager =
          (struct ext_background_effect_manager_v1*)wl_registry_bind(
              registry, name, &ext_background_effect_manager_v1_interface, 1);
      self->blur_manager_global = name;
      self->blur_capabilities_received = FALSE;
      static const struct ext_background_effect_manager_v1_listener listener = {
          blur_capabilities};
      ext_background_effect_manager_v1_add_listener(self->blur_manager,
                                                    &listener, self);
      if (self->blur_rebinding) {
        // The capability event arrives on the next dispatch. Announce the
        // rebind now so Dart re-sends its cached regions immediately; the
        // capability event then confirms or retracts it.
        self->blur_rebinding = FALSE;
        self->blur_supported = TRUE;
        trickster_emit_blur_changed(self, TRUE);
      }
    }
  }
}

// The manager can advertise effects without blur (and can change that later).
// Keep the probe honest, clear applied regions when blur goes away, and tell
// Dart so pill and settings fills fall back to the translucent path.
static void blur_capabilities(void* data,
                              struct ext_background_effect_manager_v1* manager,
                              uint32_t flags) {
  MyApplication* self = MY_APPLICATION(data);
  const gboolean supported =
      (flags & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR) != 0;
  self->blur_capabilities_received = TRUE;
  self->blur_supported = supported;
  if (!supported) {
    trickster_clear_blur_effects(self, FALSE);
  }
  trickster_emit_blur_changed(self, supported);
}

static void blur_registry_global_remove(void* data, struct wl_registry* registry,
                                        uint32_t name) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->blur_manager_global == 0 ||
      name != self->blur_manager_global) {
    return;
  }
  trickster_drop_blur_manager(self);
  self->blur_rebinding = TRUE;
  trickster_emit_blur_changed(self, FALSE);
}

// The registry stays alive so a removed or newly advertised background-effect
// manager can be rebound without a process restart. The bounded roundtrips
// below populate the initial globals and dispatch the manager's capabilities
// event, which the compositor sends in a later batch than the bind: a single
// roundtrip returns before it and misreports blur as unsupported (`--check`).
// Later globals arrive through the same listener.
static gboolean trickster_probe_blur(MyApplication* self) {
  if (self->blur_checked) {
    return self->blur_supported;
  }
  self->blur_checked = TRUE;
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || !GDK_IS_WAYLAND_DISPLAY(display)) {
    return FALSE;
  }
  struct wl_display* wl = gdk_wayland_display_get_wl_display(display);
  if (wl == nullptr) {
    return FALSE;
  }
  struct wl_registry* registry = wl_display_get_registry(wl);
  if (registry == nullptr) {
    return FALSE;
  }
  self->blur_registry = registry;
  static const struct wl_registry_listener listener = {
      blur_registry_global, blur_registry_global_remove};
  wl_registry_add_listener(registry, &listener, self);
  // Bound the wait. The first roundtrip dispatches the globals and the bind;
  // the capabilities event lands in a later one. Eight is far beyond what a
  // live compositor needs, and a compositor that never answers leaves the
  // connection stalled on the first roundtrip regardless.
  static const guint kMaxProbeRoundtrips = 8;
  for (guint i = 0; i < kMaxProbeRoundtrips; i++) {
    if (wl_display_roundtrip(wl) < 0) {
      break;
    }
    if (self->blur_manager == nullptr || self->blur_capabilities_received) {
      break;
    }
  }
  return self->blur_supported;
}

// Every advertised seat is observed only: the bar binds version-1 wl_seat
// proxies and one inhibitor-aware idle notification per seat. It never
// requests input devices or creates an inhibitor. get_idle_notification obeys
// the compositor's idle-inhibitor policy, so a seat is idle only when the
// whole seat is idle. The aggregate is idle only when at least one seat is
// bound and every bound seat has a live notification reporting idle.
static const uint32_t kIdleTimeoutMs = 60000;

static void idle_seat_capabilities(void* data, struct wl_seat* seat,
                                   uint32_t capabilities) {}
static void idle_seat_name(void* data, struct wl_seat* seat, const char* name) {}

static void trickster_emit_idle(MyApplication* self, gboolean idle) {
  if (self->idle == idle) {
    return;
  }
  self->idle = idle;
  if (self->method_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) args = fl_value_new_bool(idle ? TRUE : FALSE);
  fl_method_channel_invoke_method(self->method_channel, "idleChanged", args,
                                  nullptr, nullptr, nullptr);
}

static TricksterIdleSeat* trickster_idle_seat_for(MyApplication* self,
                                                  uint32_t global) {
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    if (seat->global == global) {
      return seat;
    }
  }
  return nullptr;
}

static gboolean trickster_idle_aggregate(MyApplication* self) {
  if (self->idle_notifier == nullptr || self->idle_seats->len == 0) {
    return FALSE;
  }
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    if (seat->seat == nullptr || seat->notification == nullptr ||
        !seat->idle) {
      return FALSE;
    }
  }
  return TRUE;
}

static void trickster_recompute_idle(MyApplication* self) {
  trickster_emit_idle(self, trickster_idle_aggregate(self));
}

static void trickster_idle_seat_free(gpointer data) {
  TricksterIdleSeat* seat = (TricksterIdleSeat*)data;
  if (seat->notification != nullptr) {
    ext_idle_notification_v1_destroy(seat->notification);
    seat->notification = nullptr;
  }
  if (seat->seat != nullptr) {
    wl_seat_destroy(seat->seat);
    seat->seat = nullptr;
  }
  g_free(seat);
}

static void trickster_reset_idle_seats(MyApplication* self) {
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    seat->idle = FALSE;
  }
}

static void trickster_destroy_idle_notifications(MyApplication* self) {
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    if (seat->notification != nullptr) {
      ext_idle_notification_v1_destroy(seat->notification);
      seat->notification = nullptr;
    }
  }
  trickster_reset_idle_seats(self);
  trickster_recompute_idle(self);
}

static void trickster_drop_idle_notifier(MyApplication* self) {
  trickster_destroy_idle_notifications(self);
  if (self->idle_notifier != nullptr) {
    ext_idle_notifier_v1_destroy(self->idle_notifier);
    self->idle_notifier = nullptr;
  }
  self->idle_notifier_global = 0;
  trickster_recompute_idle(self);
}

static void idle_notification_idled(
    void* data, struct ext_idle_notification_v1* notification) {
  TricksterIdleSeat* seat = (TricksterIdleSeat*)data;
  seat->idle = TRUE;
  trickster_recompute_idle(seat->app);
}

static void idle_notification_resumed(
    void* data, struct ext_idle_notification_v1* notification) {
  TricksterIdleSeat* seat = (TricksterIdleSeat*)data;
  seat->idle = FALSE;
  trickster_recompute_idle(seat->app);
}

static void trickster_bind_idle_registry(MyApplication* self);
static gboolean trickster_install_idle(MyApplication* self);

static gboolean trickster_install_seat_idle(MyApplication* self,
                                            TricksterIdleSeat* seat) {
  if (seat->seat == nullptr) {
    return FALSE;
  }
  if (seat->notification != nullptr) {
    return TRUE;
  }
  if (self->idle_notifier == nullptr) {
    return FALSE;
  }
  seat->notification = ext_idle_notifier_v1_get_idle_notification(
      self->idle_notifier, kIdleTimeoutMs, seat->seat);
  if (seat->notification == nullptr) {
    return FALSE;
  }
  static const struct ext_idle_notification_v1_listener listener = {
      idle_notification_idled, idle_notification_resumed};
  ext_idle_notification_v1_add_listener(seat->notification, &listener, seat);
  return TRUE;
}

static void idle_registry_global(void* data, struct wl_registry* registry,
                                 uint32_t name, const char* interface,
                                 uint32_t version) {
  MyApplication* self = MY_APPLICATION(data);
  if (g_strcmp0(interface, ext_idle_notifier_v1_interface.name) == 0) {
    if (self->idle_notifier == nullptr) {
      self->idle_notifier = (struct ext_idle_notifier_v1*)wl_registry_bind(
          registry, name, &ext_idle_notifier_v1_interface, MIN(version, 1));
      self->idle_notifier_global = name;
    }
  } else if (g_strcmp0(interface, wl_seat_interface.name) == 0) {
    if (trickster_idle_seat_for(self, name) == nullptr) {
      TricksterIdleSeat* seat = g_new0(TricksterIdleSeat, 1);
      seat->app = self;
      seat->global = name;
      seat->seat = (struct wl_seat*)wl_registry_bind(
          registry, name, &wl_seat_interface, MIN(version, 1));
      if (seat->seat == nullptr) {
        g_free(seat);
      } else {
        static const struct wl_seat_listener listener = {
            idle_seat_capabilities, idle_seat_name};
        wl_seat_add_listener(seat->seat, &listener, self);
        g_ptr_array_add(self->idle_seats, seat);
      }
    }
  }
  if (self->idle_notifier != nullptr) {
    trickster_install_idle(self);
  }
  // A new seat starts not idle, so an aggregate true must fall back to false.
  trickster_recompute_idle(self);
}

static void idle_registry_global_remove(void* data, struct wl_registry* registry,
                                        uint32_t name) {
  MyApplication* self = MY_APPLICATION(data);
  if (name == self->idle_notifier_global) {
    trickster_drop_idle_notifier(self);
    return;
  }
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    if (seat->global != name) {
      continue;
    }
    // The array free func destroys the notification before the seat proxy.
    // A lost seat resets the observation: remaining seats must prove idle
    // again before the aggregate can return true.
    g_ptr_array_remove_index(self->idle_seats, i);
    trickster_reset_idle_seats(self);
    trickster_recompute_idle(self);
    return;
  }
}

// The registry stays alive so a removed or newly advertised seat/notifier can
// be rebound without a process restart. The one-shot roundtrip populates the
// initial globals; later globals arrive through the same listener.
static void trickster_bind_idle_registry(MyApplication* self) {
  if (self->idle_registry != nullptr) {
    return;
  }
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || !GDK_IS_WAYLAND_DISPLAY(display)) {
    return;
  }
  struct wl_display* wl = gdk_wayland_display_get_wl_display(display);
  if (wl == nullptr) {
    return;
  }
  struct wl_registry* registry = wl_display_get_registry(wl);
  if (registry == nullptr) {
    return;
  }
  self->idle_registry = registry;
  static const struct wl_registry_listener listener = {
      idle_registry_global, idle_registry_global_remove};
  wl_registry_add_listener(registry, &listener, self);
  wl_display_roundtrip(wl);
}

// One notification per bound seat while the notifier exists. Returns true
// only when at least one notification object was actually created, so
// --check does not report support that cannot deliver events.
static gboolean trickster_install_idle(MyApplication* self) {
  trickster_bind_idle_registry(self);
  if (self->idle_notifier == nullptr) {
    return FALSE;
  }
  gboolean any = FALSE;
  for (guint i = 0; i < self->idle_seats->len; i++) {
    TricksterIdleSeat* seat =
        (TricksterIdleSeat*)g_ptr_array_index(self->idle_seats, i);
    if (trickster_install_seat_idle(self, seat)) {
      any = TRUE;
    }
  }
  return any;
}

static gboolean trickster_probe_idle(MyApplication* self) {
  return trickster_install_idle(self);
}

static gboolean region_rect(FlValue* item, int32_t* x, int32_t* y,
                            int32_t* width, int32_t* height) {
  if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_MAP) {
    return FALSE;
  }
  FlValue* fx = fl_value_lookup_string(item, "x");
  FlValue* fy = fl_value_lookup_string(item, "y");
  FlValue* fw = fl_value_lookup_string(item, "width");
  FlValue* fh = fl_value_lookup_string(item, "height");
  if (fx == nullptr || fy == nullptr || fw == nullptr || fh == nullptr) {
    return FALSE;
  }
  const FlValueType xt = fl_value_get_type(fx);
  const FlValueType yt = fl_value_get_type(fy);
  const FlValueType wt = fl_value_get_type(fw);
  const FlValueType ht = fl_value_get_type(fh);
  if ((xt != FL_VALUE_TYPE_INT && xt != FL_VALUE_TYPE_FLOAT) ||
      (yt != FL_VALUE_TYPE_INT && yt != FL_VALUE_TYPE_FLOAT) ||
      (wt != FL_VALUE_TYPE_INT && wt != FL_VALUE_TYPE_FLOAT) ||
      (ht != FL_VALUE_TYPE_INT && ht != FL_VALUE_TYPE_FLOAT)) {
    return FALSE;
  }
  *x = (int32_t)(xt == FL_VALUE_TYPE_INT ? fl_value_get_int(fx)
                                         : fl_value_get_float(fx));
  *y = (int32_t)(yt == FL_VALUE_TYPE_INT ? fl_value_get_int(fy)
                                         : fl_value_get_float(fy));
  *width = (int32_t)(wt == FL_VALUE_TYPE_INT ? fl_value_get_int(fw)
                                             : fl_value_get_float(fw));
  *height = (int32_t)(ht == FL_VALUE_TYPE_INT ? fl_value_get_int(fh)
                                              : fl_value_get_float(fh));
  return *width > 0 && *height > 0;
}

// Blurs exactly the pill rectangles: the protocol takes axis-aligned rects,
// so each card's bounds becomes a region entry and the gaps stay sharp. The
// list is cached so a remap (which destroys the wl_surface) can re-apply it.
static void trickster_apply_blur(MyApplication* self, TricksterSurface* surface,
                                 FlValue* regions) {
  FlValue* previous = surface->blur_regions;
  surface->blur_regions = regions != nullptr ? fl_value_ref(regions) : nullptr;
  if (previous != nullptr) {
    fl_value_unref(previous);
  }
  const gboolean enabled =
      regions != nullptr && fl_value_get_type(regions) == FL_VALUE_TYPE_LIST &&
      fl_value_get_length(regions) > 0;
  surface->blur_enabled = enabled;
  if (self->blur_manager == nullptr || surface->window == nullptr) {
    return;
  }
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(surface->window));
  if (gdk_window == nullptr) {
    return;
  }
  struct wl_surface* wl_surface = gdk_wayland_window_get_wl_surface(gdk_window);
  if (wl_surface == nullptr) {
    return;
  }
  if (surface->blur == nullptr) {
    surface->blur = ext_background_effect_manager_v1_get_background_effect(
        self->blur_manager, wl_surface);
  }
  if (surface->blur == nullptr) {
    return;
  }
  if (!enabled) {
    ext_background_effect_surface_v1_set_blur_region(surface->blur, nullptr);
    wl_surface_commit(wl_surface);
    return;
  }
  if (self->compositor == nullptr) {
    return;
  }
  struct wl_region* region = wl_compositor_create_region(self->compositor);
  if (region == nullptr) {
    return;
  }
  for (size_t i = 0; i < fl_value_get_length(regions); i++) {
    int32_t x = 0, y = 0, width = 0, height = 0;
    if (region_rect(fl_value_get_list_value(regions, i), &x, &y, &width,
                    &height)) {
      wl_region_add(region, x, y, width, height);
    }
  }
  ext_background_effect_surface_v1_set_blur_region(surface->blur, region);
  wl_region_destroy(region);
  // The region is double-buffered surface state; commit so it applies even
  // when no new frame is scheduled.
  wl_surface_commit(wl_surface);
}

static gint64 method_arg_int(FlMethodCall* method_call, const gchar* name) {
  FlValue* args = fl_method_call_get_args(method_call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return -1;
  }
  FlValue* value = fl_value_lookup_string(args, name);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_INT) {
    return -1;
  }
  return fl_value_get_int(value);
}

// An empty input region makes the widget click-through entirely. GTK copies
// the region into the widget's input-shape state, so the caller owns its
// reference and releases it as soon as the call returns.
static void trickster_make_click_through(GtkWidget* widget) {
  cairo_region_t* region = cairo_region_create();
  gtk_widget_input_shape_combine_region(widget, region);
  cairo_region_destroy(region);
}

// Unmaps a surface whose monitor disappeared without finalizing its FlView.
// Destroying the window would dispose the FlView on the GTK thread, where the
// pinned engine has no current GL context; on the NVIDIA path that segfaults
// during monitor_removed_cb (core 3786431). The window keeps its view and
// connector key so monitor_added_cb can remap the same FlView when the output
// returns; the unmap releases the layer-shell surface and the blur proxy bound
// to its old wl_surface.
static void trickster_surface_detach(TricksterSurface* surface) {
  surface->detached_shown =
      surface->window != nullptr &&
      gtk_widget_get_mapped(GTK_WIDGET(surface->window));
  if (surface->blur != nullptr) {
    ext_background_effect_surface_v1_destroy(surface->blur);
    surface->blur = nullptr;
  }
  trickster_surface_cancel_watchdog(surface);
  surface->first_frame_seen = FALSE;
  if (surface->window != nullptr) {
    gtk_widget_hide(GTK_WIDGET(surface->window));
  }
  surface->monitor = nullptr;
}

// True while [surface] is still owned by this application. Flutter's
// subsurface renderer blocks the GTK thread in wait_for_frame() (up to
// 100 ms) from size-allocate while resizing, and fl_task_runner_wait drains
// pending Flutter platform tasks during that wait. Dart method calls therefore
// run reentrantly on the GTK thread, including surfaceDestroy, so a caller
// that just returned from a GTK show or configure must re-check ownership
// before touching the surface again.
static gboolean trickster_surface_tracked(MyApplication* self,
                                          TricksterSurface* surface) {
  if (self == nullptr || surface == nullptr) {
    return FALSE;
  }
  for (guint i = 0; i < self->surfaces->len; i++) {
    if ((TricksterSurface*)g_ptr_array_index(self->surfaces, i) == surface) {
      return TRUE;
    }
  }
  return FALSE;
}

// Remaps a retained strip on the monitor that now owns its connector:
// re-apply the layer-shell placement and size for the new output, then restore
// the map state it had before the disconnect. The FlView itself is reused so
// its GL resources are never finalized during a screen off/on cycle.
static void trickster_surface_reattach(MyApplication* self,
                                       TricksterSurface* surface,
                                       GdkMonitor* monitor) {
  surface->monitor = monitor;
  if (surface->window == nullptr) {
    surface->detached_shown = FALSE;
    return;
  }
  if (gtk_layer_is_supported()) {
    gtk_layer_set_monitor(surface->window, monitor);
    apply_layer_shell(surface);
  }
  if (surface->detached_shown) {
    // gtk-layer-shell only adopts the new size request once GTK is told to
    // resize (the overlays already do this on reattach). Without it the reused
    // strip can stay allocated 1x<cross> and the engine waits for a frame at
    // the unconfigured size with no subsurface.
    if (gtk_layer_is_supported()) {
      gtk_window_resize(GTK_WINDOW(surface->window), 1, 1);
    }
    gtk_widget_show(GTK_WIDGET(surface->window));
    if (!trickster_surface_tracked(self, surface)) {
      return;
    }
    if (surface->blur_enabled && surface->blur_regions != nullptr) {
      trickster_apply_blur(self, surface, surface->blur_regions);
    }
    trickster_surface_after_map_show(surface);
  }
  surface->detached_shown = FALSE;
}

// Finds a retained strip for (barId, connector) that can be remapped, if one
// exists. Both keys must match: a bar's disconnected strip is never borrowed
// by another bar on the same connector.
static TricksterSurface* trickster_retained_strip_for_connector(
    MyApplication* self, const gchar* bar_id, const gchar* connector) {
  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (surface->monitor == nullptr && surface->view != nullptr &&
        g_strcmp0(surface->bar_id, bar_id) == 0 &&
        g_strcmp0(surface->connector, connector) == 0) {
      return surface;
    }
  }
  return nullptr;
}

// Reattaches every retained strip matching [connector], across all bar ids.
// A returning output must restore every bar that lived there, not just the
// default one.
static guint trickster_reattach_retained_strips_for_connector(
    MyApplication* self, GdkMonitor* monitor, const gchar* connector) {
  guint count = 0;
  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (surface->monitor != nullptr || surface->window == nullptr ||
        surface->view == nullptr ||
        g_strcmp0(surface->connector, connector) != 0) {
      continue;
    }
    trickster_surface_reattach(self, surface, monitor);
    count++;
  }
  return count;
}

// Creates the fullscreen overlay surface hosting one shelf panel: a tray menu,
// a tray tooltip, or the automatic volume OSD. It starts hidden: Dart maps it
// after the session is ready, so the overlay never shows a default frame. The
// window's RGBA visual and transparent background match the strip surfaces.
//
// A menu surface lives while its overlay bloc does and is reused instead of
// destroyed; a menu keeps its kind identity so two blocs never share a view
// id. Tooltips and the click-through volume OSD share the tooltip array but
// carry distinct kinds ("tooltip" is null, OSD is "osd") and are reused per
// (monitor, side, kind). See trickster_overlay_reusable for why destruction is
// not allowed while the bar runs.
//
// The surface is anchored to the edge opposite the strip and sized to the
// whole monitor: layer-shell places a surface inside the area left over by
// other surfaces' exclusive zones, so anchoring the strip's own edge would
// leave the bar band uncovered and clicks there would never dismiss a menu.
//
// Menus are modal (exclusive keyboard, full input). Tooltips are decorative:
// no keyboard and an empty input region, so hovering one can never steal the
// pointer from the tray item that spawned it. The semantics tree is the
// accessible path.
static TricksterSurface* trickster_overlay_surface_new(MyApplication* self,
                                                      GdkMonitor* monitor,
                                                      const gchar* side,
                                                      const gchar* kind,
                                                      gboolean tooltip) {
  // A full-monitor overlay without a tracked monitor cannot be reattached
  // after an output removal. Refuse it instead of creating an untrackable
  // surface; the caller falls back or reports an unavailable overlay.
  if (monitor == nullptr) {
    return nullptr;
  }
  TricksterSurface* surface = g_new0(TricksterSurface, 1);
  surface->monitor = monitor;
  surface->connector = trickster_output_key(self, monitor);
  surface->overlay_side = g_strdup(side);
  surface->overlay_kind = g_strdup(kind);
  const gchar* role =
      tooltip ? (g_strcmp0(kind, "osd") == 0 ? "trickster-osd"
                                            : "trickster-tooltip")
              : "trickster-menu";
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  surface->window = window;

  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_title(window, role);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
  }

  if (gtk_layer_is_supported()) {
    gtk_layer_init_for_window(window);
    if (monitor != nullptr) {
      gtk_layer_set_monitor(window, monitor);
    }
    gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_namespace(window, role);
    // A menu is modal: it holds the keyboard while mapped and covers the
    // output so Material's tap-region dismissal catches presses anywhere.
    gtk_layer_set_keyboard_mode(
        window, tooltip ? GTK_LAYER_SHELL_KEYBOARD_MODE_NONE
                        : GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    gtk_layer_set_exclusive_zone(window, 0);
    if (g_strcmp0(side, "top") == 0) {
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    } else if (g_strcmp0(side, "bottom") == 0) {
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    } else if (g_strcmp0(side, "left") == 0) {
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    } else {
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
      gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    }
    if (monitor != nullptr) {
      GdkRectangle geometry;
      gdk_monitor_get_geometry(monitor, &geometry);
      gtk_widget_set_size_request(GTK_WIDGET(window), geometry.width,
                                  geometry.height);
      gtk_window_resize(window, 1, 1);
    }
  }

  FlView* view = fl_view_new_for_engine(self->engine);
  surface->view = view;
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_realize(GTK_WIDGET(view));

  if (tooltip) {
    trickster_make_click_through(GTK_WIDGET(window));
  }

  return surface;
}

// Returns the overlay surface already built for [monitor], [side] and [kind],
// or null. Menus pass their bloc's kind; tooltips pass null, which makes the
// lookup per output edge.
//
// An overlay surface is never destroyed while the bar runs: destroying one
// finalizes its FlView, and this engine's renderer releases its GL objects from
// the GTK thread, where none of its contexts is current. libepoxy asserts in
// that case and the process aborts (cores 3642484 and 3657022 both died inside
// tooltipClose for exactly this reason; menuClose has the same teardown path).
// Hiding the window instead unmaps its surface; the subsurface renderer builds
// a new one and schedules a frame when the window is shown again, and
// gtk-layer-shell re-applies the layer, anchors, keyboard mode and size on
// every map, so a reused overlay keeps its modality and repaints.
//
// The arrays therefore hold at most one surface per output edge and kind rather
// than one per open. Monitor removal hides and detaches the surfaces of that
// output; monitor_added_cb reattaches them by connector.
static TricksterSurface* trickster_overlay_reusable(GPtrArray* overlays,
                                                    GdkMonitor* monitor,
                                                    const gchar* side,
                                                    const gchar* kind) {
  if (monitor == nullptr) {
    return nullptr;
  }
  for (guint i = 0; i < overlays->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(overlays, i);
    if (surface->view == nullptr || surface->monitor != monitor) {
      continue;
    }
    if (g_strcmp0(surface->overlay_side, side) != 0) {
      continue;
    }
    if (g_strcmp0(surface->overlay_kind, kind) == 0) {
      return surface;
    }
  }
  return nullptr;
}

// Detaches every menu and tooltip surface bound to a removed monitor without
// destroying its FlView: the windows unmap and keep their view id and connector
// so monitor_added_cb can reattach the same surfaces if the output returns.
static void trickster_detach_overlays_for_monitor(MyApplication* self,
                                                  GdkMonitor* monitor) {
  GPtrArray* overlays[] = {self->menus, self->tooltips};
  for (guint list = 0; list < G_N_ELEMENTS(overlays); list++) {
    for (guint i = 0; i < overlays[list]->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(overlays[list], i);
      if (surface->monitor != monitor) {
        continue;
      }
      trickster_surface_detach(surface);
    }
  }
}

// Reattaches the retained menu and tooltip surfaces for [connector] to the
// monitor that now owns it, restoring their map state. One surface per
// (connector, edge, kind) is retained, so repeated screen off/on cycles reuse
// the same FlViews instead of accumulating them.
static void trickster_reattach_overlays_for_connector(MyApplication* self,
                                                      GdkMonitor* monitor,
                                                      const gchar* connector) {
  GPtrArray* overlays[] = {self->menus, self->tooltips};
  for (guint list = 0; list < G_N_ELEMENTS(overlays); list++) {
    for (guint i = 0; i < overlays[list]->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(overlays[list], i);
      if (surface->monitor != nullptr ||
          g_strcmp0(surface->connector, connector) != 0 ||
          surface->window == nullptr) {
        continue;
      }
      surface->monitor = monitor;
      if (gtk_layer_is_supported()) {
        gtk_layer_set_monitor(surface->window, monitor);
        GdkRectangle geometry;
        gdk_monitor_get_geometry(monitor, &geometry);
        gtk_widget_set_size_request(GTK_WIDGET(surface->window),
                                    geometry.width, geometry.height);
        gtk_window_resize(GTK_WINDOW(surface->window), 1, 1);
      }
      if (surface->detached_shown) {
        // A tooltip and the volume OSD are click-through; a new wl_surface
        // loses the cached empty input region, so re-arm it before remapping.
        // Menus keep the default full input region.
        if (surface->overlay_kind == nullptr ||
            g_strcmp0(surface->overlay_kind, "osd") == 0) {
          trickster_make_click_through(GTK_WIDGET(surface->window));
        }
        gtk_widget_show(GTK_WIDGET(surface->window));
      }
      surface->detached_shown = FALSE;
    }
  }
}

/// The monitor hosting the bar surface [bar_view_id], for overlay placement.
static GdkMonitor* trickster_monitor_for_bar(MyApplication* self,
                                             gint64 bar_view_id) {
  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* bar =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (bar->view == nullptr || bar->window == nullptr ||
        fl_view_get_id(bar->view) != bar_view_id) {
      continue;
    }
    GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(bar->window));
    if (gdk_window != nullptr) {
      return gdk_display_get_monitor_at_window(
          gtk_widget_get_display(GTK_WIDGET(bar->window)), gdk_window);
    }
    return nullptr;
  }
  return nullptr;
}

// The settings window's image chooser: a modal GTK dialog parented to the
// settings toplevel. Returns a newly allocated path, or null on dismissal.
static gchar* trickster_pick_image(MyApplication* self) {
  GtkWidget* dialog = gtk_file_chooser_dialog_new(
      "Choose pip image", self->settings_window, GTK_FILE_CHOOSER_ACTION_OPEN,
      "_Cancel", GTK_RESPONSE_CANCEL, "_Open", GTK_RESPONSE_ACCEPT, nullptr);
  GtkFileFilter* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "Images");
  gtk_file_filter_add_pixbuf_formats(filter);
  gtk_file_filter_add_pattern(filter, "*.svg");
  gtk_file_filter_add_pattern(filter, "*.gif");
  gtk_file_filter_add_pattern(filter, "*.GIF");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), filter);
  gchar* path = nullptr;
  if (gtk_dialog_run(GTK_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
  }
  gtk_widget_destroy(dialog);
  return path;
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "supported") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(gtk_layer_is_supported() ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "blur") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(trickster_probe_blur(self) ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "idleSupported") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(trickster_probe_idle(self) ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "seatIdle") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(trickster_idle_aggregate(self) ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "surfaceThickness") == 0) {
    // The strip grows and shrinks with its wrapped content: the exclusive
    // zone always equals the laid-out band.
    const gint64 view_id = method_arg_int(method_call, "viewId");
    const gint64 thickness = method_arg_int(method_call, "thickness");
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->view == nullptr ||
          fl_view_get_id(surface->view) != view_id ||
          surface->window == nullptr) {
        continue;
      }
      if (thickness <= 0 || thickness == surface->thickness) {
        break;
      }
      // Flutter lays the strip out once before the layer surface receives its
      // configured extent: on a horizontal strip the window is still the
      // 1x<cross> size request, so every module reports the height of its
      // 1-px-wide wrapped text and the layout asks for a bogus, much taller
      // band (observed: 100 or 116 px). Applying it maps the strip at that
      // size, forces an immediate shrink, and makes the engine wait for a
      // frame at a transient surface size (see the 3840x200 subsurface
      // timeout in `.llm/suggestions.md`). Drop the request until the
      // compositor has configured the axis the layout measures; the next
      // layout runs against the configured extent and asks for the real band.
      if (gtk_layer_is_supported() &&
          ((surface->horizontal &&
            gtk_widget_get_allocated_width(GTK_WIDGET(surface->window)) <= 1) ||
           (!surface->horizontal &&
            gtk_widget_get_allocated_height(GTK_WIDGET(surface->window)) <=
                1))) {
        break;
      }
      surface->thickness = (gint)thickness;
      gtk_layer_set_exclusive_zone(surface->window, (gint)thickness);
      if (surface->horizontal) {
        gtk_widget_set_size_request(GTK_WIDGET(surface->window), -1,
                                    (gint)thickness);
        if (surface->view != nullptr) {
          gtk_widget_set_size_request(GTK_WIDGET(surface->view), -1,
                                      (gint)thickness);
        }
      } else {
        gtk_widget_set_size_request(GTK_WIDGET(surface->window),
                                    (gint)thickness, -1);
        if (surface->view != nullptr) {
          gtk_widget_set_size_request(GTK_WIDGET(surface->view),
                                      (gint)thickness, -1);
        }
      }
      // The GTK parent can grow its layer surface without Flutter observing a
      // new allocation on the already-realized FlView. Queue both so the
      // engine's view metrics follow the exclusive zone instead of waiting
      // forever for a frame at the old cross size.
      gtk_widget_queue_resize(GTK_WIDGET(surface->window));
      if (surface->view != nullptr) {
        gtk_widget_queue_resize(GTK_WIDGET(surface->view));
      }
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "pickImageFile") == 0) {
    g_autoptr(FlValue) result = nullptr;
    gchar* path = trickster_pick_image(self);
    if (path != nullptr) {
      result = fl_value_new_string(path);
      g_free(path);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "setBlur") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    FlValue* regions = nullptr;
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "regions");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_LIST) {
        regions = value;
      }
    }
    trickster_probe_blur(self);
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->view == nullptr || fl_view_get_id(surface->view) != view_id) {
        continue;
      }
      trickster_apply_blur(self, surface, regions);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "outputs") == 0) {
    g_autoptr(FlValue) list = fl_value_new_list();
    GdkDisplay* display = gdk_display_get_default();
    if (display != nullptr) {
      const int count = gdk_display_get_n_monitors(display);
      for (int i = 0; i < count; i++) {
        GdkMonitor* monitor = gdk_display_get_monitor(display, i);
        GdkRectangle geometry;
        gdk_monitor_get_geometry(monitor, &geometry);
        // GDK emits monitor-added before the wl_output geometry arrives;
        // skip until the monitor is populated so it cannot be matched to a
        // spurious connector or reported as an empty output.
        if (geometry.width <= 0 || geometry.height <= 0) {
          continue;
        }
        gint64 view_id = -1;
        const gchar* connector = nullptr;
        for (guint j = 0; j < self->surfaces->len; j++) {
          TricksterSurface* surface =
              (TricksterSurface*)g_ptr_array_index(self->surfaces, j);
          if (surface->monitor != monitor) {
            continue;
          }
          connector = surface->connector;
          if (surface->view != nullptr) {
            view_id = fl_view_get_id(surface->view);
          }
          break;
        }
        g_autofree gchar* resolved =
            connector != nullptr
                ? nullptr
                : trickster_connector_for_monitor(self, monitor);
        const gchar* model = gdk_monitor_get_model(monitor);
        g_autoptr(FlValue) entry = fl_value_new_map();
        fl_value_set_string_take(
            entry, "name",
            fl_value_new_string(
                connector != nullptr
                    ? connector
                    : resolved != nullptr
                          ? resolved
                          : model != nullptr ? model : "output"));
        fl_value_set_string_take(entry, "x", fl_value_new_int(geometry.x));
        fl_value_set_string_take(entry, "y", fl_value_new_int(geometry.y));
        fl_value_set_string_take(entry, "width",
                                 fl_value_new_int(geometry.width));
        fl_value_set_string_take(entry, "height",
                                 fl_value_new_int(geometry.height));
        fl_value_set_string_take(entry, "viewId", fl_value_new_int(view_id));
        fl_value_set_string_take(
            entry, "scale",
            fl_value_new_int(gdk_monitor_get_scale_factor(monitor)));
        fl_value_append_take(list, fl_value_ref(entry));
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(list));
  } else if (g_strcmp0(method, "surfaceVisible") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    gboolean visible = TRUE;
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "visible");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
        visible = fl_value_get_bool(value) ? TRUE : FALSE;
      }
    }
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->view == nullptr ||
          fl_view_get_id(surface->view) != view_id) {
        continue;
      }
      if (visible) {
        if (gtk_layer_is_supported()) {
          gtk_window_resize(GTK_WINDOW(surface->window), 1, 1);
        }
        gtk_widget_show(GTK_WIDGET(surface->window));
        if (surface->blur_enabled) {
          // Unmapping destroys the window's wl_surface, so the effect bound
          // to it is stale; build a fresh one and re-apply the cached pill
          // rectangles.
          trickster_apply_blur(self, surface, surface->blur_regions);
        }
        trickster_surface_after_map_show(surface);
      } else {
        if (surface->blur != nullptr) {
          ext_background_effect_surface_v1_destroy(surface->blur);
          surface->blur = nullptr;
        }
        trickster_surface_cancel_watchdog(surface);
        surface->first_frame_seen = FALSE;
        gtk_widget_hide(GTK_WIDGET(surface->window));
        surface->detached_shown = FALSE;
      }
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "surfaceDestroy") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->view == nullptr ||
          fl_view_get_id(surface->view) != view_id ||
          fl_view_get_id(surface->view) == 0) {
        continue;
      }
      if (surface->blur != nullptr) {
        ext_background_effect_surface_v1_destroy(surface->blur);
      }
      gtk_widget_destroy(GTK_WIDGET(surface->window));
      g_ptr_array_remove_index(self->surfaces, i);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "surfaceCreate") == 0) {
    gchar* connector = nullptr;
    gchar* bar_id = g_strdup("default");
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "connector");
      if (value != nullptr &&
          fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        connector = g_strdup(fl_value_get_string(value));
      }
      value = fl_value_lookup_string(args, "barId");
      if (value != nullptr &&
          fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        const gchar* requested = fl_value_get_string(value);
        if (requested[0] != '\0') {
          g_free(bar_id);
          bar_id = g_strdup(requested);
        }
      }
    }
    gint64 new_view_id = -1;
    GdkDisplay* display = gdk_display_get_default();
    if (connector != nullptr && display != nullptr) {
      const int count = gdk_display_get_n_monitors(display);
      for (int i = 0; i < count; i++) {
        GdkMonitor* monitor = gdk_display_get_monitor(display, i);
        g_autofree gchar* name =
            trickster_connector_for_monitor(self, monitor);
        const gchar* model = gdk_monitor_get_model(monitor);
        const gchar* resolved =
            name != nullptr ? name : model != nullptr ? model : "output";
        if (g_strcmp0(resolved, connector) != 0) {
          continue;
        }
        // Several strips may share one monitor; only a strip of this bar id
        // counts as already present.
        gboolean exists = FALSE;
        for (guint j = 0; j < self->surfaces->len; j++) {
          TricksterSurface* surface =
              (TricksterSurface*)g_ptr_array_index(self->surfaces, j);
          if (surface->monitor == monitor &&
              g_strcmp0(surface->bar_id, bar_id) == 0) {
            exists = TRUE;
            if (surface->view != nullptr) {
              new_view_id = fl_view_get_id(surface->view);
            }
            break;
          }
        }
        if (!exists) {
          g_autofree gchar* key = trickster_output_key(self, monitor);
          TricksterSurface* retained =
              trickster_retained_strip_for_connector(self, bar_id, key);
          if (retained == nullptr) {
            retained =
                trickster_retained_strip_for_connector(self, bar_id, connector);
          }
          TricksterSurface* surface = retained;
          if (surface != nullptr) {
            trickster_surface_reattach(self, surface, monitor);
            if (trickster_surface_tracked(self, surface)) {
              trickster_reattach_overlays_for_connector(self, monitor,
                                                        surface->connector);
            }
          } else {
            surface = trickster_surface_new(self, bar_id, monitor);
            g_ptr_array_add(self->surfaces, surface);
            trickster_surface_configure(self, surface);
            if (trickster_surface_tracked(self, surface)) {
              trickster_reattach_overlays_for_connector(
                  self, monitor, surface->connector);
            }
          }
          if (trickster_surface_tracked(self, surface) &&
              surface->view != nullptr) {
            new_view_id = fl_view_get_id(surface->view);
          }
        }
        break;
      }
    }
    g_free(connector);
    g_free(bar_id);
    g_autoptr(FlValue) result = fl_value_new_int(new_view_id);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "stripSurfaces") == 0) {
    // Every strip, attached or retained: viewId is -1 while a surface has no
    // FlView yet. Dart uses this to map (barId, connector) to view ids.
    g_autoptr(FlValue) list = fl_value_new_list();
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      g_autoptr(FlValue) entry = fl_value_new_map();
      fl_value_set_string_take(
          entry, "barId",
          fl_value_new_string(surface->bar_id != nullptr ? surface->bar_id
                                                         : "default"));
      fl_value_set_string_take(
          entry, "connector",
          fl_value_new_string(surface->connector != nullptr
                                  ? surface->connector
                                  : ""));
      const gint64 view_id =
          surface->view != nullptr ? fl_view_get_id(surface->view) : -1;
      fl_value_set_string_take(entry, "viewId", fl_value_new_int(view_id));
      fl_value_append_take(list, fl_value_ref(entry));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(list));
  } else if (g_strcmp0(method, "configure") == 0 ||
             g_strcmp0(method, "configureBar") == 0) {
    // `configure` is the legacy name for `configureBar` on bar "default", kept
    // so older Dart builds keep running unchanged.
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* side = "top";
    const gchar* layer = "top";
    const gchar* name = "trickster";
    const gchar* keyboard = "on_demand";
    gchar* bar_id = nullptr;
    gint thickness = 32;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "side");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        side = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "layer");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        layer = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "namespace");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        name = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "keyboard");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        keyboard = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "thickness");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
        thickness = (gint)fl_value_get_int(value);
      }
      if (g_strcmp0(method, "configureBar") == 0) {
        value = fl_value_lookup_string(args, "barId");
        if (value != nullptr &&
            fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
          const gchar* requested = fl_value_get_string(value);
          if (requested[0] != '\0') {
            bar_id = g_strdup(requested);
          }
        }
      }
    }
    trickster_configure_bar(self, bar_id, side, thickness, layer, name,
                            keyboard);
    g_free(bar_id);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "menuOpen") == 0) {
    const gint64 bar_view_id = method_arg_int(method_call, "barViewId");
    const gchar* side = "top";
    const gchar* kind = "menu";
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "side");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        side = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "kind");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        kind = fl_value_get_string(value);
      }
    }
    GdkMonitor* monitor = trickster_monitor_for_bar(self, bar_view_id);
    TricksterSurface* menu =
        trickster_overlay_reusable(self->menus, monitor, side, kind);
    if (menu == nullptr) {
      menu = trickster_overlay_surface_new(self, monitor, side, kind, FALSE);
      if (menu != nullptr) {
        g_ptr_array_add(self->menus, menu);
      }
    }
    g_autoptr(FlValue) result = nullptr;
    if (menu != nullptr) {
      result = fl_value_new_int(fl_view_get_id(menu->view));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "menuShow") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->menus->len; i++) {
      TricksterSurface* menu =
          (TricksterSurface*)g_ptr_array_index(self->menus, i);
      if (menu->view == nullptr || fl_view_get_id(menu->view) != view_id) {
        continue;
      }
      // Unlike the click-through tooltip, a menu is modal and wants the whole
      // output: its input region is the GDK default, which a new wl_surface
      // gets for free, and gtk-layer-shell re-requests exclusive keyboard on
      // map. Re-arming an empty region here would break dismissal.
      gtk_widget_show(GTK_WIDGET(menu->window));
      GdkRGBA background_color;
      gdk_rgba_parse(&background_color, "#00000000");
      fl_view_set_background_color(menu->view, &background_color);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "menuClose") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->menus->len; i++) {
      TricksterSurface* menu =
          (TricksterSurface*)g_ptr_array_index(self->menus, i);
      if (menu->view == nullptr || fl_view_get_id(menu->view) != view_id) {
        continue;
      }
      // Hide, never destroy. Tearing down the menu's FlView frees the
      // renderer's GL objects from the GTK thread, where this engine has no
      // current context, and libepoxy aborts. The surface stays tracked so the
      // owning bloc reuses its view id.
      gtk_widget_hide(GTK_WIDGET(menu->window));
      menu->detached_shown = FALSE;
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "tooltipOpen") == 0) {
    const gint64 bar_view_id = method_arg_int(method_call, "barViewId");
    const gchar* side = "top";
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "side");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        side = fl_value_get_string(value);
      }
    }
    GdkMonitor* monitor = trickster_monitor_for_bar(self, bar_view_id);
    TricksterSurface* tooltip =
        trickster_overlay_reusable(self->tooltips, monitor, side, nullptr);
    if (tooltip == nullptr) {
      tooltip =
          trickster_overlay_surface_new(self, monitor, side, nullptr, TRUE);
      if (tooltip != nullptr) {
        g_ptr_array_add(self->tooltips, tooltip);
      }
    }
    g_autoptr(FlValue) result = nullptr;
    if (tooltip != nullptr) {
      result = fl_value_new_int(fl_view_get_id(tooltip->view));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "tooltipShow") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->tooltips->len; i++) {
      TricksterSurface* tooltip =
          (TricksterSurface*)g_ptr_array_index(self->tooltips, i);
      if (tooltip->view == nullptr || fl_view_get_id(tooltip->view) != view_id) {
        continue;
      }
      // GTK destroys a window's wl_surface when it unmaps it and makes a new
      // one when it maps again; GDK only re-applies a cached input region that
      // is still marked dirty, so a reused tooltip would otherwise swallow
      // every pointer event on the output. Re-arm the empty region before the
      // map commit.
      trickster_make_click_through(GTK_WIDGET(tooltip->window));
      gtk_widget_show(GTK_WIDGET(tooltip->window));
      GdkRGBA background_color;
      gdk_rgba_parse(&background_color, "#00000000");
      fl_view_set_background_color(tooltip->view, &background_color);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "settingsClose") == 0) {
    if (self->settings_window != nullptr) {
      gtk_widget_destroy(GTK_WIDGET(self->settings_window));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "tooltipClose") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->tooltips->len; i++) {
      TricksterSurface* tooltip =
          (TricksterSurface*)g_ptr_array_index(self->tooltips, i);
      if (tooltip->view == nullptr || fl_view_get_id(tooltip->view) != view_id) {
        continue;
      }
      // Hide, never destroy. Tearing down the tooltip's FlView frees the
      // renderer's GL objects from the GTK thread, where this engine has no
      // current context, and libepoxy aborts (cores 3642484 and 3657022). The
      // surface stays tracked so tooltipOpen reuses it.
      gtk_widget_hide(GTK_WIDGET(tooltip->window));
      tooltip->detached_shown = FALSE;
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "osdOpen") == 0) {
    const gint64 bar_view_id = method_arg_int(method_call, "barViewId");
    const gchar* side = "top";
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "side");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        side = fl_value_get_string(value);
      }
    }
    GdkMonitor* monitor = trickster_monitor_for_bar(self, bar_view_id);
    TricksterSurface* osd =
        trickster_overlay_reusable(self->tooltips, monitor, side, "osd");
    if (osd == nullptr) {
      osd = trickster_overlay_surface_new(self, monitor, side, "osd", TRUE);
      if (osd != nullptr) {
        g_ptr_array_add(self->tooltips, osd);
      }
    }
    g_autoptr(FlValue) result = nullptr;
    if (osd != nullptr) {
      result = fl_value_new_int(fl_view_get_id(osd->view));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "osdShow") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->tooltips->len; i++) {
      TricksterSurface* osd =
          (TricksterSurface*)g_ptr_array_index(self->tooltips, i);
      if (osd->view == nullptr || fl_view_get_id(osd->view) != view_id) {
        continue;
      }
      // The volume OSD is click-through: re-arm the empty input region before
      // every map because GTK creates a fresh wl_surface on re-map.
      trickster_make_click_through(GTK_WIDGET(osd->window));
      gtk_widget_show(GTK_WIDGET(osd->window));
      GdkRGBA background_color;
      gdk_rgba_parse(&background_color, "#00000000");
      fl_view_set_background_color(osd->view, &background_color);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "osdClose") == 0) {
    const gint64 view_id = method_arg_int(method_call, "viewId");
    for (guint i = 0; i < self->tooltips->len; i++) {
      TricksterSurface* osd =
          (TricksterSurface*)g_ptr_array_index(self->tooltips, i);
      if (osd->view == nullptr || fl_view_get_id(osd->view) != view_id) {
        continue;
      }
      // Hide, never destroy. Tearing down the OSD's FlView frees renderer GL
      // objects from the GTK thread with no current context; the surface
      // stays tracked for osdOpen to reuse.
      gtk_widget_hide(GTK_WIDGET(osd->window));
      osd->detached_shown = FALSE;
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "framePresented") == 0) {
    // A per-map frame acknowledgement from Dart. The engine's FlView
    // "first-frame" signal is emitted once per renderer lifetime, so a reused
    // strip must confirm each new map through the frame request round-trip.
    const gint64 view_id = method_arg_int(method_call, "viewId");
    const gint64 generation = method_arg_int(method_call, "generation");
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->view == nullptr || surface->window == nullptr ||
          fl_view_get_id(surface->view) != view_id) {
        continue;
      }
      if (generation != (gint64)surface->frame_generation) {
        break;
      }
      if (!gtk_widget_get_mapped(GTK_WIDGET(surface->window)) ||
          !trickster_surface_band_ready(surface)) {
        break;
      }
      trickster_surface_mark_frame_presented(surface);
      break;
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

static TricksterSurface* trickster_surface_new(MyApplication* self,
                                               const gchar* bar_id,
                                               GdkMonitor* monitor) {
  TricksterSurface* surface = g_new0(TricksterSurface, 1);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  surface->window = window;
  surface->monitor = monitor;
  surface->connector = trickster_output_key(self, monitor);
  surface->bar_id = g_strdup(bar_id != nullptr && bar_id[0] != '\0' ? bar_id
                                                                   : "default");
  TricksterBarPlacement* placement =
      (TricksterBarPlacement*)g_hash_table_lookup(self->bar_placements,
                                                  surface->bar_id);
  if (placement != nullptr) {
    trickster_surface_copy_placement(
        surface, placement->side, placement->thickness, placement->layer,
        placement->layer_namespace, placement->keyboard);
  } else {
    trickster_surface_copy_placement(surface, self->side, self->thickness,
                                     self->layer, self->layer_namespace,
                                     self->keyboard);
  }

  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_title(window, "trickster");
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
  }

  if (gtk_layer_is_supported()) {
    gtk_layer_init_for_window(window);
    if (monitor != nullptr) {
      gtk_layer_set_monitor(window, monitor);
    }
    apply_layer_shell(surface);
    // Mapping is deferred to trickster_surface_configure, which runs right
    // after the strip's Flutter view is realized: a mapped window with no
    // view makes GTK wait for a GL frame that never comes. The strips are
    // still mapped synchronously before Dart can issue compositor IPC, so
    // the initial-configure handshake race stays closed. Contract:
    // `.llm/performance.md` -> Hyprland IPC.
  } else {
    gtk_window_set_default_size(window, 1280, 32);
    gtk_widget_show(GTK_WIDGET(window));
  }
  return surface;
}

// A strip whose view never presents a frame stays mapped without a buffer, so
// the compositor draws an empty layer surface (or only the cached blur
// regions) and the bar is silently invisible. Flutter's subsurface renderer
// can drop a frame while the window is being resized (upstream #196529) and a
// reused FlView gets a new toplevel wl_surface on every monitor reattach
// (upstream #197519); the only visible symptom is the missing bar. Report it
// after a bounded wait on every map, so the next occurrence leaves a log line
// instead of a silent no-op.
static const guint kFirstFrameTimeoutMs = 3000;

static void trickster_surface_cancel_watchdog(TricksterSurface* surface) {
  if (surface->first_frame_source != 0) {
    g_source_remove(surface->first_frame_source);
    surface->first_frame_source = 0;
  }
  if (surface->frame_request_source != 0) {
    g_source_remove(surface->frame_request_source);
    surface->frame_request_source = 0;
  }
}

static void trickster_surface_arm_watchdog(TricksterSurface* surface) {
  trickster_surface_cancel_watchdog(surface);
  surface->first_frame_seen = FALSE;
  surface->frame_generation += 1;
  surface->first_frame_source = g_timeout_add(
      kFirstFrameTimeoutMs, trickster_first_frame_watchdog, surface);
}

static gboolean trickster_surface_band_ready(TricksterSurface* surface) {
  if (surface->window == nullptr) {
    return FALSE;
  }
  GtkWidget* widgets[] = {
      GTK_WIDGET(surface->window),
      surface->view != nullptr ? GTK_WIDGET(surface->view) : nullptr,
  };
  for (guint i = 0; i < G_N_ELEMENTS(widgets); i++) {
    if (widgets[i] == nullptr) {
      continue;
    }
    if (gtk_widget_get_allocated_width(widgets[i]) <= 1 ||
        gtk_widget_get_allocated_height(widgets[i]) <= 1) {
      // A pre-configure horizontal strip is 1x<cross>; accepting its frame
      // would let the watchdog clear while the bar is still blank.
      return FALSE;
    }
  }
  return TRUE;
}

static void trickster_surface_mark_frame_presented(TricksterSurface* surface) {
  surface->first_frame_seen = TRUE;
  trickster_surface_cancel_watchdog(surface);
}

static gboolean trickster_first_frame_watchdog(gpointer data) {
  TricksterSurface* surface = (TricksterSurface*)data;
  surface->first_frame_source = 0;
  if (surface->first_frame_seen || surface->window == nullptr ||
      surface->view == nullptr ||
      !gtk_widget_get_mapped(GTK_WIDGET(surface->window))) {
    return G_SOURCE_REMOVE;
  }
  g_warning(
      "strip view %" G_GINT64_FORMAT
      " has not presented a first frame %.1fs after map (%dx%d): the strip is "
      "mapped with no buffer",
      fl_view_get_id(surface->view), kFirstFrameTimeoutMs / 1000.0,
      gtk_widget_get_allocated_width(GTK_WIDGET(surface->window)),
      gtk_widget_get_allocated_height(GTK_WIDGET(surface->window)));
  return G_SOURCE_REMOVE;
}

static void trickster_surface_first_frame(FlView* view, gpointer data) {
  TricksterSurface* surface = (TricksterSurface*)data;
  trickster_surface_mark_frame_presented(surface);
}

// Queues a resize down to the FlView's leaves. A reused view whose toplevel
// keeps the same allocation would otherwise skip size-allocate, so the
// subsurface renderer never runs update_parent_surface on the new wl_surface
// GTK creates for a remap.
static void trickster_queue_resize_leaves(GtkWidget* widget, gpointer data) {
  (void)data;
  if (widget == nullptr) {
    return;
  }
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget),
                         trickster_queue_resize_leaves, nullptr);
  }
  gtk_widget_queue_resize(widget);
}

// Also invalidates each leaf (including the engine's GtkDrawingArea) rather
// than only the FlView container. A transparent FlView container does not
// paint the renderer's own GdkWindow, so GTK can skip the paint whose
// after-paint signal the subsurface renderer uses to release a synchronized
// resize frame; the strip then stays blank.
static void trickster_queue_draw_leaves(GtkWidget* widget, gpointer data) {
  (void)data;
  if (widget == nullptr) {
    return;
  }
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), trickster_queue_draw_leaves,
                         nullptr);
  }
  gtk_widget_queue_draw(widget);
}

static void trickster_surface_refresh_after_map(TricksterSurface* surface) {
  if (surface->window == nullptr) {
    return;
  }
  gtk_widget_queue_resize(GTK_WIDGET(surface->window));
  if (surface->view != nullptr) {
    trickster_queue_resize_leaves(GTK_WIDGET(surface->view), nullptr);
    gtk_widget_queue_draw(GTK_WIDGET(surface->view));
    trickster_queue_draw_leaves(GTK_WIDGET(surface->view), nullptr);
  }
}

static gboolean trickster_surface_request_frame_idle(gpointer data) {
  TricksterSurface* surface = (TricksterSurface*)data;
  surface->frame_request_source = 0;
  if (surface->window == nullptr || surface->view == nullptr ||
      !gtk_widget_get_mapped(GTK_WIDGET(surface->window))) {
    return G_SOURCE_REMOVE;
  }
  GtkApplication* app = gtk_window_get_application(GTK_WINDOW(surface->window));
  if (app == nullptr) {
    return G_SOURCE_REMOVE;
  }
  MyApplication* self = MY_APPLICATION(app);
  if (self->method_channel == nullptr) {
    return G_SOURCE_REMOVE;
  }
  // The engine's FlView "first-frame" signal fires once per renderer, so a
  // reused view must be asked for a frame per map and acknowledged by Dart.
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "viewId",
                           fl_value_new_int(fl_view_get_id(surface->view)));
  fl_value_set_string_take(
      args, "generation", fl_value_new_int((gint64)surface->frame_generation));
  fl_method_channel_invoke_method(self->method_channel, "frameRequested", args,
                                  nullptr, nullptr, nullptr);
  return G_SOURCE_REMOVE;
}

static void trickster_surface_schedule_frame_request(TricksterSurface* surface) {
  if (surface->frame_request_source != 0) {
    g_source_remove(surface->frame_request_source);
    surface->frame_request_source = 0;
  }
  if (surface->window == nullptr || surface->view == nullptr) {
    return;
  }
  // Runs after GTK's higher-priority resize/redraw idle so the forced
  // allocation has already created the subsurface on the new wl_surface.
  surface->frame_request_source =
      g_idle_add(trickster_surface_request_frame_idle, surface);
}

static void trickster_surface_after_map_show(TricksterSurface* surface) {
  trickster_surface_refresh_after_map(surface);
  trickster_surface_arm_watchdog(surface);
  trickster_surface_schedule_frame_request(surface);
}

// Creates and attaches this surface's single FlView. The view is allocated
// here, after the guards, so no caller can create a view for a surface that
// already has one. That matters because Dart runs reentrantly on the GTK
// thread while GTK's size-allocate blocks in Flutter's subsurface
// wait_for_frame: a Dart surfaceCreate can configure its new surface while
// my_application_activate is still mapping the bootstrap window. Without the
// guard, the activate loop later configured that same surface again, which
// made GtkApplicationWindow warn that it already contains an FlView, left the
// new FlView unparented and unrealized (gtk_widget_realize assertion), and
// left surface->view pointing at a view that could never render while the
// actually parented view had no Dart widget.
static void trickster_surface_configure(MyApplication* self,
                                        TricksterSurface* surface) {
  if (self == nullptr || self->engine == nullptr || surface == nullptr ||
      surface->window == nullptr) {
    return;
  }
  if (surface->view != nullptr ||
      gtk_bin_get_child(GTK_BIN(surface->window)) != nullptr) {
    return;
  }
  FlView* view = fl_view_new_for_engine(self->engine);
  surface->view = view;
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(surface->window), GTK_WIDGET(view));
  gtk_widget_realize(GTK_WIDGET(view));
  g_signal_connect(view, "first-frame",
                   G_CALLBACK(trickster_surface_first_frame), surface);
  // The view can produce frames now; map the strip. This show can block in
  // the engine's frame wait and run Dart calls reentrantly, so re-check that
  // the surface still exists before touching it again.
  gtk_widget_show(GTK_WIDGET(surface->window));
  if (trickster_surface_tracked(self, surface)) {
    trickster_surface_after_map_show(surface);
  }
}

static gboolean trickster_outputs_changed_idle(gpointer data) {
  MyApplication* self = (MyApplication*)data;
  self->outputs_changed_source = 0;
  if (self->method_channel != nullptr) {
    fl_method_channel_invoke_method(self->method_channel, "outputsChanged",
                                    nullptr, nullptr, nullptr, nullptr);
  }
  return G_SOURCE_REMOVE;
}

// Tells Dart to re-enumerate outputs after GDK's monitor list or view mapping
// changes. Without this, a strip whose FlView was reused across a hotplug
// keeps the old output view map until some unrelated view change.
static void trickster_schedule_outputs_changed(MyApplication* self) {
  if (self->outputs_changed_source != 0 ||
      self->method_channel == nullptr) {
    return;
  }
  self->outputs_changed_source =
      g_idle_add(trickster_outputs_changed_idle, self);
}

static gboolean trickster_monitor_ready(GdkMonitor* monitor) {
  if (monitor == nullptr) {
    return FALSE;
  }
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  return geometry.width > 0 && geometry.height > 0;
}

// Current monitors that own a strip surface, matched against the display
// list; used by the reconciler to detach monitors that disappeared without
// emitting a usable callback.
static gboolean trickster_monitor_in_list(GPtrArray* monitors,
                                          GdkMonitor* monitor) {
  for (guint i = 0; i < monitors->len; i++) {
    if (g_ptr_array_index(monitors, i) == monitor) {
      return TRUE;
    }
  }
  return FALSE;
}

// Re-applies strip placement once GDK has populated a monitor. monitor-added
// fires before wl_output geometry/scale/model are known (GDK adds the
// listener after emitting the signal), so acting there used to remap strips
// onto a 0x0/scale-1 placeholder or create a spurious strip for an unmatchable
// connector. This runs from monitors-changed and from a short deferred pass.
static void trickster_reconcile_monitors(MyApplication* self) {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) {
    return;
  }
  const int count = gdk_display_get_n_monitors(display);
  GPtrArray* monitors = g_ptr_array_new();
  for (int i = 0; i < count; i++) {
    g_ptr_array_add(monitors, gdk_display_get_monitor(display, i));
  }

  // A monitor that disappeared without a matching detach must not keep a
  // strip mapped.
  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (surface->monitor != nullptr &&
        !trickster_monitor_in_list(monitors, surface->monitor)) {
      trickster_surface_detach(surface);
    }
  }

  for (guint m = 0; m < monitors->len; m++) {
    GdkMonitor* monitor = (GdkMonitor*)g_ptr_array_index(monitors, m);
    if (!trickster_monitor_ready(monitor)) {
      // Property updates will trigger monitors-changed again.
      continue;
    }
    gboolean attached_any = FALSE;
    for (guint i = 0; i < self->surfaces->len; i++) {
      TricksterSurface* surface =
          (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
      if (surface->monitor != monitor) {
        continue;
      }
      attached_any = TRUE;
      // GTK3 Wayland only refreshes a window's scale from surface-enter/
      // leave or monitors-changed; a strip mapped while the monitor reported
      // its placeholder scale can stay at 1x. Re-map it once the monitor's
      // real scale is known. Every strip on the monitor is checked because
      // several bars may share one output.
      if (surface->window != nullptr && surface->view != nullptr &&
          gdk_monitor_get_scale_factor(monitor) > 0 &&
          gtk_widget_get_scale_factor(GTK_WIDGET(surface->window)) !=
              gdk_monitor_get_scale_factor(monitor)) {
        trickster_surface_detach(surface);
        trickster_surface_reattach(self, surface, monitor);
      }
    }
    g_autofree gchar* connector = trickster_output_key(self, monitor);
    // Reattach every retained strip of this connector (all bar ids): a fresh
    // FlView per monitor event would grow the view set per screen off/on
    // cycle, and a returning output must restore each bar that lived there.
    const guint reattached =
        trickster_reattach_retained_strips_for_connector(self, monitor,
                                                         connector);
    if (reattached > 0) {
      trickster_reattach_overlays_for_connector(self, monitor, connector);
    }
    if (attached_any || reattached > 0) {
      continue;
    }
    TricksterSurface* surface =
        trickster_surface_new(self, "default", monitor);
    g_ptr_array_add(self->surfaces, surface);
    trickster_surface_configure(self, surface);
    trickster_reattach_overlays_for_connector(self, monitor, connector);
  }

  g_ptr_array_free(monitors, TRUE);
  trickster_schedule_outputs_changed(self);
}

static gboolean trickster_monitor_reconcile_idle(gpointer data) {
  MyApplication* self = (MyApplication*)data;
  self->monitor_reconcile_source = 0;
  trickster_reconcile_monitors(self);
  return G_SOURCE_REMOVE;
}

static void trickster_schedule_monitor_reconcile(MyApplication* self) {
  if (self->monitor_reconcile_source != 0) {
    return;
  }
  self->monitor_reconcile_source =
      g_timeout_add(50, trickster_monitor_reconcile_idle, self);
}

static void trickster_monitors_changed_cb(GdkScreen* screen, gpointer data) {
  (void)screen;
  MyApplication* self = MY_APPLICATION(data);
  // Monitor geometry, connector and scale can change in place; drop cached
  // connector keys so the next lookup sees the updated monitor.
  g_hash_table_remove_all(self->connector_cache);
  trickster_schedule_monitor_reconcile(self);
}

static void monitor_added_cb(GdkDisplay* display, GdkMonitor* monitor,
                             gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  g_hash_table_remove(self->connector_cache, monitor);
  // GDK emits monitor-added before the wl_output geometry/scale/model events
  // are applied. Defer attachment so the strip maps onto a populated monitor
  // (correct connector, correct scale) instead of a placeholder.
  trickster_schedule_monitor_reconcile(self);
}

static void monitor_removed_cb(GdkDisplay* display, GdkMonitor* monitor,
                               gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  g_hash_table_remove(self->connector_cache, monitor);
  for (guint i = 0; i < self->surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(self->surfaces, i);
    if (surface->monitor != monitor) {
      continue;
    }
    // Hide and retain, never destroy: disposing this strip's FlView on the
    // GTK thread segfaults the raster thread (core 3786431) when the output
    // disappears for screen off. monitor_added_cb reuses it by connector.
    trickster_surface_detach(surface);
  }
  trickster_detach_overlays_for_monitor(self, monitor);
  trickster_schedule_monitor_reconcile(self);
  trickster_schedule_outputs_changed(self);
}

// The settings window is a plain toplevel, not a layer surface: the
// settings application is a normal Wayland client of the host compositor.
static void trickster_settings_destroy_cb(GtkWidget* widget, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->settings_close_fallback_source != 0) {
    g_source_remove(self->settings_close_fallback_source);
    self->settings_close_fallback_source = 0;
  }
  self->settings_close_requested = FALSE;
  if (self->settings_blur != nullptr) {
    ext_background_effect_surface_v1_destroy(self->settings_blur);
    self->settings_blur = nullptr;
  }
  self->settings_window = nullptr;
  self->settings_view = nullptr;
  g_application_quit(G_APPLICATION(self));
}

// The compositor's titlebar close and Alt+F4 arrive here. Ask Dart to flush
// and call settingsClose; keep a bounded fallback so a dead Dart isolate
// cannot make the window unclosable.
static gboolean trickster_settings_close_fallback(gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->settings_close_fallback_source = 0;
  self->settings_close_requested = FALSE;
  if (self->settings_window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(self->settings_window));
  }
  return G_SOURCE_REMOVE;
}

static gboolean trickster_settings_delete_cb(GtkWidget* widget, GdkEvent* event,
                                             gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->settings_close_requested) {
    return TRUE;
  }
  self->settings_close_requested = TRUE;
  if (self->method_channel == nullptr) {
    gtk_widget_destroy(widget);
    return TRUE;
  }
  fl_method_channel_invoke_method(self->method_channel,
                                  "settingsCloseRequested", nullptr, nullptr,
                                  nullptr, nullptr);
  self->settings_close_fallback_source =
      g_timeout_add(5000, trickster_settings_close_fallback, self);
  return TRUE;
}

// The settings toplevel asks the compositor to blur behind it; the Flutter
// side paints translucent surfaces on top and falls back to opaque fills
// when the manager is absent.
static void trickster_settings_apply_blur(MyApplication* self) {
  if (self->settings_window == nullptr) {
    return;
  }
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->settings_window));
  if (gdk_window == nullptr) {
    return;
  }
  struct wl_surface* wl_surface = gdk_wayland_window_get_wl_surface(gdk_window);
  if (wl_surface == nullptr) {
    return;
  }
  if (self->settings_blur == nullptr) {
    if (self->blur_manager == nullptr || self->compositor == nullptr) {
      return;
    }
    self->settings_blur = ext_background_effect_manager_v1_get_background_effect(
        self->blur_manager, wl_surface);
    if (self->settings_blur == nullptr) {
      return;
    }
  }
  const int width =
      gtk_widget_get_allocated_width(GTK_WIDGET(self->settings_window));
  const int height =
      gtk_widget_get_allocated_height(GTK_WIDGET(self->settings_window));
  if (width <= 0 || height <= 0) {
    return;
  }
  struct wl_region* region = wl_compositor_create_region(self->compositor);
  if (region == nullptr) {
    return;
  }
  wl_region_add(region, 0, 0, width, height);
  ext_background_effect_surface_v1_set_blur_region(self->settings_blur, region);
  wl_region_destroy(region);
  wl_surface_commit(wl_surface);
}

static void trickster_settings_realize_cb(GtkWidget* widget, gpointer data) {
  trickster_settings_apply_blur(MY_APPLICATION(data));
}

static void trickster_settings_size_allocate_cb(GtkWidget* widget,
                                                GtkAllocation* allocation,
                                                gpointer data) {
  trickster_settings_apply_blur(MY_APPLICATION(data));
}

// The RGBA visual only pays off with a cleared, transparent window backing.
static gboolean trickster_window_draw_cb(GtkWidget* widget, cairo_t* cr,
                                         gpointer data) {
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_paint(cr);
  return FALSE;
}

// Preferred settings toplevel size when the host reports no monitor geometry,
// and the smallest content area the settings page still lays out at.
static const int kSettingsDefaultWidth = 980;
static const int kSettingsDefaultHeight = 720;
static const int kSettingsMinWidth = 640;
static const int kSettingsMinHeight = 480;
// Space kept free around the toplevel: the compositor's decorations live in
// it, so a full work area never turns into an oversized request.
static const int kSettingsWorkAreaMargin = 48;

// Clamps one toplevel extent: the preferred size grows to the minimum when it
// is smaller, and never exceeds what the work area leaves after the margin.
// A non-positive available extent means "no geometry"; the preferred value is
// then the honest default.
static int trickster_settings_extent(int preferred, int minimum,
                                     int available) {
  if (available <= 0) {
    return preferred;
  }
  const int wanted = preferred < minimum ? minimum : preferred;
  return wanted > available ? available : wanted;
}

// Sizes the settings window from the host's work area (panels/docks already
// excluded) so a 900x600 desktop does not get a toplevel larger than the
// screen. The floor is bounded by the same work area, so a tiny monitor still
// gets a window that fits instead of one forced past the screen edge.
static void trickster_settings_size_from_workarea(GtkWindow* window) {
  int width = kSettingsDefaultWidth;
  int height = kSettingsDefaultHeight;
  int floor_width = kSettingsMinWidth;
  int floor_height = kSettingsMinHeight;
  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* monitor = nullptr;
  if (display != nullptr) {
    monitor = gdk_display_get_primary_monitor(display);
    if (monitor == nullptr) {
      monitor = gdk_display_get_monitor(display, 0);
    }
  }
  GdkRectangle workarea = {0, 0, 0, 0};
  if (monitor != nullptr) {
    gdk_monitor_get_workarea(monitor, &workarea);
  }
  if (workarea.width > 0 && workarea.height > 0) {
    const int available_width = workarea.width - kSettingsWorkAreaMargin;
    const int available_height = workarea.height - kSettingsWorkAreaMargin;
    width =
        trickster_settings_extent(kSettingsDefaultWidth, kSettingsMinWidth,
                                  available_width);
    height =
        trickster_settings_extent(kSettingsDefaultHeight, kSettingsMinHeight,
                                  available_height);
    if (available_width > 0) {
      floor_width = available_width < kSettingsMinWidth ? available_width
                                                        : kSettingsMinWidth;
    }
    if (available_height > 0) {
      floor_height = available_height < kSettingsMinHeight
                         ? available_height
                         : kSettingsMinHeight;
    }
  }
  gtk_window_set_default_size(window, width, height);
  gtk_widget_set_size_request(GTK_WIDGET(window), floor_width, floor_height);
}

static void trickster_settings_show(MyApplication* self,
                                    FlDartProject* project) {
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  gtk_window_set_title(window, "Trickster Settings");
  trickster_settings_size_from_workarea(window);
  g_signal_connect(window, "destroy", G_CALLBACK(trickster_settings_destroy_cb),
                   self);
  g_signal_connect(window, "delete-event",
                   G_CALLBACK(trickster_settings_delete_cb), self);

  // Bind the background-effect manager (when the host has one) before the
  // window is realized. The capability event can arrive after this probe
  // returns, so the RGBA/draw/apply setup below must not be gated on its
  // result: doing that left the settings toplevel permanently opaque and
  // effect-less when the event landed late (Hyprland answers the bind with
  // capabilities only after it is flushed).
  trickster_probe_blur(self);
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr && GDK_IS_WAYLAND_DISPLAY(display)) {
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
    GdkScreen* screen = gtk_window_get_screen(window);
    GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(GTK_WIDGET(window), visual);
    }
    g_signal_connect(window, "draw", G_CALLBACK(trickster_window_draw_cb),
                     self);
    g_signal_connect(window, "realize",
                     G_CALLBACK(trickster_settings_realize_cb), self);
    g_signal_connect(window, "size-allocate",
                     G_CALLBACK(trickster_settings_size_allocate_cb), self);
  }

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  self->settings_window = window;
  self->settings_view = view;
  self->engine = fl_view_get_engine(view);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  gtk_widget_show(GTK_WIDGET(window));
}

static void trickster_install_method_channel(MyApplication* self) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(self->engine),
      "org.trickster.bar/layer_shell", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, self,
                                            nullptr);
  g_clear_object(&self->method_channel);
  self->method_channel = g_object_ref(channel);
  self->capture = trickster_capture_new(
      fl_engine_get_binary_messenger(self->engine));
  self->volume = trickster_volume_new(
      fl_engine_get_binary_messenger(self->engine));
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  if (self->settings_mode) {
    // A second `trickster --settings` registers as remote and its activate
    // arrives here. Present the live toplevel; never start a second engine or
    // window. The remote process exits after the hand-off.
    if (self->settings_window != nullptr) {
      gtk_window_present(self->settings_window);
      return;
    }
    trickster_settings_show(self, project);
    trickster_install_method_channel(self);
    return;
  }

  GdkDisplay* display = gdk_display_get_default();
  int monitor_count = display != nullptr ? gdk_display_get_n_monitors(display)
                                         : 0;
  if (monitor_count <= 0) {
    monitor_count = 1;
  }

  if (display != nullptr) {
    g_signal_connect(display, "monitor-added", G_CALLBACK(monitor_added_cb),
                     self);
    g_signal_connect(display, "monitor-removed",
                     G_CALLBACK(monitor_removed_cb), self);
    GdkScreen* screen = gdk_display_get_default_screen(display);
    if (screen != nullptr) {
      g_signal_connect(screen, "monitors-changed",
                       G_CALLBACK(trickster_monitors_changed_cb), self);
    }
  }
  // Create every initial strip before the engine starts; see
  // trickster_surface_new for why the initial-configure handshake must finish
  // first. Keep our own snapshot: reentrant Dart calls (pumped inside GTK
  // size-allocate by Flutter's subsurface frame wait) can append to
  // self->surfaces while the bootstrap window is shown, and the configure
  // loop below must configure only the surfaces this activation created.
  GPtrArray* initial_surfaces = g_ptr_array_new();
  for (int i = 0; i < monitor_count; i++) {
    GdkMonitor* monitor =
        display != nullptr ? gdk_display_get_monitor(display, i) : nullptr;
    TricksterSurface* surface =
        trickster_surface_new(self, "default", monitor);
    g_ptr_array_add(self->surfaces, surface);
    g_ptr_array_add(initial_surfaces, surface);
  }

  // The engine's implicit view lives on a mapped 1x1 background surface,
  // never on a strip: the engine refuses to remove its implicit view, and a
  // strip must be destroyable for disruptive config changes (edge,
  // thickness) to rebuild surfaces. One engine, one isolate, one FlView per
  // surface; plugins register once on the bootstrap view. The strips are
  // configured (mapped) synchronously below, before Dart can issue
  // compositor IPC.
  GtkWindow* bootstrap_window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  gtk_window_set_title(bootstrap_window, "trickster-engine");
  gtk_window_set_decorated(bootstrap_window, FALSE);
  gtk_widget_set_app_paintable(GTK_WIDGET(bootstrap_window), TRUE);
  GdkVisual* bootstrap_visual = gdk_screen_get_rgba_visual(
      gtk_window_get_screen(bootstrap_window));
  if (bootstrap_visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(bootstrap_window), bootstrap_visual);
  }
  if (gtk_layer_is_supported()) {
    gtk_layer_init_for_window(bootstrap_window);
    gtk_layer_set_layer(bootstrap_window, GTK_LAYER_SHELL_LAYER_BACKGROUND);
    gtk_layer_set_namespace(bootstrap_window, "trickster-engine");
    gtk_layer_set_keyboard_mode(bootstrap_window,
                                GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
    gtk_layer_set_exclusive_zone(bootstrap_window, 0);
    gtk_layer_set_anchor(bootstrap_window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    gtk_layer_set_anchor(bootstrap_window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    gtk_widget_set_size_request(GTK_WIDGET(bootstrap_window), 1, 1);
  } else {
    gtk_window_set_default_size(bootstrap_window, 1, 1);
  }
  self->bootstrap_window = bootstrap_window;
  FlView* bootstrap_view = fl_view_new(project);
  self->bootstrap_view = bootstrap_view;
  self->engine = fl_view_get_engine(bootstrap_view);
  // The engine can start running Dart as soon as the view is shown, so the
  // native channels must exist before any surface is configured or revealed.
  trickster_install_method_channel(self);
  trickster_install_idle(self);
  GdkRGBA bootstrap_background;
  gdk_rgba_parse(&bootstrap_background, "#00000000");
  fl_view_set_background_color(bootstrap_view, &bootstrap_background);
  gtk_widget_show(GTK_WIDGET(bootstrap_view));
  gtk_container_add(GTK_CONTAINER(bootstrap_window), GTK_WIDGET(bootstrap_view));
  gtk_widget_realize(GTK_WIDGET(bootstrap_view));
  // Fully transparent and click-through: the bootstrap exists only to host
  // the engine's implicit view, never to be seen or hit.
  gtk_widget_set_opacity(GTK_WIDGET(bootstrap_window), 0.0);
  trickster_make_click_through(GTK_WIDGET(bootstrap_window));
  gtk_widget_show(GTK_WIDGET(bootstrap_window));
  fl_register_plugins(FL_PLUGIN_REGISTRY(bootstrap_view));

  for (guint i = 0; i < initial_surfaces->len; i++) {
    TricksterSurface* surface =
        (TricksterSurface*)g_ptr_array_index(initial_surfaces, i);
    if (trickster_surface_tracked(self, surface)) {
      trickster_surface_configure(self, surface);
    }
  }

  if (initial_surfaces->len > 0) {
    TricksterSurface* first =
        (TricksterSurface*)g_ptr_array_index(initial_surfaces, 0);
    if (trickster_surface_tracked(self, first) && first->view != nullptr) {
      gtk_widget_grab_focus(GTK_WIDGET(first->view));
    }
  }
  g_ptr_array_free(initial_surfaces, TRUE);
}

static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  gchar** argv = *arguments;
  gboolean want_version = FALSE;
  for (int i = 1; argv[i] != nullptr; i++) {
    if (g_strcmp0(argv[i], "--version") == 0) {
      want_version = TRUE;
    }
  }
  if (want_version) {
    g_print("trickster 0.2.2\n");
    *exit_status = 0;
    return TRUE;
  }

  // The trickster-settings symlink is the same binary in settings mode; the
  // constructor already picked the matching application id from these args.
  self->settings_mode =
      my_application_argv_is_settings(g_strv_length(argv), argv);
  if (self->settings_mode) {
    // Dart branches on --settings; inject it when the symlink supplied it.
    const guint argc = g_strv_length(argv);
    gchar** dart_args = g_new0(gchar*, argc + 1);
    dart_args[0] = g_strdup("--settings");
    for (guint i = 1; i < argc; i++) {
      dart_args[i] = g_strdup(argv[i]);
    }
    dart_args[argc] = nullptr;
    self->dart_entrypoint_arguments = dart_args;
  } else {
    self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;
  return TRUE;
}

static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->monitor_reconcile_source != 0) {
    g_source_remove(self->monitor_reconcile_source);
    self->monitor_reconcile_source = 0;
  }
  if (self->outputs_changed_source != 0) {
    g_source_remove(self->outputs_changed_source);
    self->outputs_changed_source = 0;
  }
  trickster_drop_blur_manager(self);
  if (self->blur_registry != nullptr) {
    wl_registry_destroy(self->blur_registry);
    self->blur_registry = nullptr;
  }
  // The array free func destroys each seat's notification, then its proxy.
  g_clear_pointer(&self->idle_seats, g_ptr_array_unref);
  if (self->idle_notifier != nullptr) {
    ext_idle_notifier_v1_destroy(self->idle_notifier);
    self->idle_notifier = nullptr;
  }
  if (self->idle_registry != nullptr) {
    wl_registry_destroy(self->idle_registry);
    self->idle_registry = nullptr;
  }
  if (self->compositor != nullptr) {
    wl_compositor_destroy(self->compositor);
    self->compositor = nullptr;
  }
  g_clear_pointer(&self->capture, trickster_capture_free);
  g_clear_pointer(&self->volume, trickster_volume_free);
  g_clear_object(&self->method_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->connector_cache, g_hash_table_unref);
  g_clear_pointer(&self->bar_placements, g_hash_table_unref);
  g_clear_pointer(&self->surfaces, g_ptr_array_unref);
  g_clear_pointer(&self->menus, g_ptr_array_unref);
  g_clear_pointer(&self->tooltips, g_ptr_array_unref);
  g_clear_pointer(&self->side, g_free);
  g_clear_pointer(&self->layer, g_free);
  g_clear_pointer(&self->layer_namespace, g_free);
  g_clear_pointer(&self->keyboard, g_free);
  self->engine = nullptr;
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->surfaces = g_ptr_array_new_with_free_func(trickster_surface_free);
  self->menus = g_ptr_array_new_with_free_func(trickster_surface_free);
  self->tooltips = g_ptr_array_new_with_free_func(trickster_surface_free);
  self->idle_seats = g_ptr_array_new_with_free_func(trickster_idle_seat_free);
  self->connector_cache = g_hash_table_new_full(
      g_direct_hash, g_direct_equal, nullptr, g_free);
  self->bar_placements = g_hash_table_new_full(
      g_str_hash, g_str_equal, g_free, trickster_bar_placement_free);
  self->settings_mode = FALSE;
  self->side = g_strdup("top");
  self->thickness = 32;
  self->layer = g_strdup("top");
  self->layer_namespace = g_strdup("trickster");
  self->keyboard = g_strdup("on_demand");
}

// The settings window is a second application, not a second bar instance: its
// own id keeps unique registration separate from the non-unique bar, so the
// two processes coexist while a second settings launch hands off to the live
// window instead of starting another engine.
static const char kSettingsApplicationId[] = "org.trickster.settings";

gboolean my_application_argv_is_settings(int argc, char** argv) {
  for (int i = 1; i < argc && argv[i] != nullptr; i++) {
    if (g_strcmp0(argv[i], "--settings") == 0) {
      return TRUE;
    }
  }
  if (argc > 0 && argv[0] != nullptr) {
    g_autofree gchar* program = g_path_get_basename(argv[0]);
    if (g_strcmp0(program, "trickster-settings") == 0) {
      return TRUE;
    }
  }
  return FALSE;
}

MyApplication* my_application_new(int argc, char** argv) {
  const gboolean settings_mode = my_application_argv_is_settings(argc, argv);
  const gchar* application_id =
      settings_mode ? kSettingsApplicationId : APPLICATION_ID;
  const GApplicationFlags flags =
      settings_mode ? G_APPLICATION_DEFAULT_FLAGS : G_APPLICATION_NON_UNIQUE;
  // Keep the historical program name: the compositor sees the same app id on
  // the settings toplevel as before. Only D-Bus registration is new.
  g_set_prgname(APPLICATION_ID);
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", application_id, "flags",
                                     flags, nullptr));
}
