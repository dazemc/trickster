import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// GTK copies the region into a widget's input-shape state, so the caller
/// owns its reference and must release it. The bootstrap window creates one
/// per process and every tooltip surface keeps its own for the life of the
/// bar, so an unpaired region leaks per surface.
void main() {
  final source = _withoutComments(
    File('linux/runner/my_application.cc').readAsStringSync(),
  );

  test('every cairo input region is destroyed', () {
    final creates = _count(source, 'cairo_region_create(');
    final destroys = _count(source, 'cairo_region_destroy(');
    expect(creates, greaterThan(0), reason: 'no input region is created');
    expect(
      destroys,
      creates,
      reason: 'every input region must be released by its creator',
    );
  });

  test('the outputs method reports each monitor global position', () {
    expect(source, contains('fl_value_new_int(geometry.x)'));
    expect(source, contains('fl_value_new_int(geometry.y)'));
    expect(source, contains('fl_value_new_int(geometry.width)'));
    expect(source, contains('fl_value_new_int(geometry.height)'));
  });

  test('connector lookups are cached per monitor and freed', () {
    expect(source, contains('self->connector_cache = g_hash_table_new_full('));
    expect(source, contains('g_direct_hash, g_direct_equal, nullptr, g_free'));
    final lookup = _functionBody(
      source,
      'static gchar* trickster_connector_for_monitor',
    );
    expect(
      lookup,
      contains('g_hash_table_lookup(self->connector_cache, monitor)'),
    );
    expect(lookup, contains('g_hash_table_insert(self->connector_cache'));
    expect(lookup, contains('g_strdup("")'));
    expect(lookup, contains('g_strdup(found)'));

    final added = _functionBody(source, 'static void monitor_added_cb');
    expect(
      added,
      contains('g_hash_table_remove(self->connector_cache, monitor)'),
    );
    final removed = _functionBody(source, 'static void monitor_removed_cb');
    expect(
      removed,
      contains('g_hash_table_remove(self->connector_cache, monitor)'),
    );
    expect(
      source,
      contains('g_clear_pointer(&self->connector_cache, g_hash_table_unref)'),
    );
    expect(
      _count(source, 'trickster_connector_for_monitor(self, monitor)'),
      greaterThanOrEqualTo(3),
    );
  });

  test('overlay surfaces track their monitor or refuse a null monitor', () {
    final body = _functionBody(
      source,
      'static TricksterSurface* trickster_overlay_surface_new',
    );
    final guard = body.indexOf('monitor == nullptr');
    final allocation = body.indexOf('g_new0(TricksterSurface');
    expect(guard, isNonNegative);
    expect(allocation, isNonNegative);
    expect(guard, lessThan(allocation));
    expect(body, contains('surface->monitor = monitor;'));
    expect(body, contains('return nullptr;'));
  });

  test('monitor removal hides strips and never destroys their FlViews', () {
    final removed = _functionBody(source, 'static void monitor_removed_cb');
    expect(removed, contains('trickster_surface_detach(surface);'));
    expect(
      removed,
      isNot(contains('gtk_widget_destroy')),
      reason:
          'destroying a strip FlView from monitor_removed_cb crashed the '
          'raster thread on screen off (core 3786431)',
    );
    expect(
      removed,
      isNot(contains('g_ptr_array_remove')),
      reason: 'the strip stays retained for reuse when the output returns',
    );

    final detach = _functionBody(
      source,
      'static void trickster_surface_detach',
    );
    expect(
      detach,
      contains('gtk_widget_get_mapped(GTK_WIDGET(surface->window))'),
    );
    expect(detach, contains('gtk_widget_hide(GTK_WIDGET(surface->window));'));
    expect(detach, contains('surface->monitor = nullptr;'));
    expect(
      detach,
      contains('ext_background_effect_surface_v1_destroy(surface->blur)'),
    );
    expect(
      detach,
      contains('trickster_surface_cancel_watchdog(surface);'),
      reason: 'a detached surface must not fire the previous map watchdog',
    );
    expect(
      detach,
      contains('surface->first_frame_seen = FALSE;'),
      reason: 'the returning map gets its own frame watchdog',
    );
  });

  test('monitor add waits for populated monitor then reuses retained strip', () {
    final added = _functionBody(source, 'static void monitor_added_cb');
    expect(
      added,
      contains('g_hash_table_remove(self->connector_cache, monitor);'),
    );
    expect(added, contains('trickster_schedule_monitor_reconcile(self);'));
    expect(
      added,
      isNot(contains('trickster_output_key(self, monitor)')),
      reason:
          'monitor-added fires before GDK fills geometry/scale/model; '
          'attaching there used the 0x0/scale-1 placeholder and created '
          'spurious strips',
    );
    expect(
      added,
      isNot(contains('trickster_surface_reattach')),
    );
    expect(added, isNot(contains('trickster_surface_new')));

    final ready = _functionBody(source, 'static gboolean trickster_monitor_ready');
    expect(ready, contains('gdk_monitor_get_geometry(monitor, &geometry);'));
    expect(ready, contains('geometry.width > 0 && geometry.height > 0'));

    final reconcile = _functionBody(
      source,
      'static void trickster_reconcile_monitors',
    );
    expect(reconcile, contains('trickster_monitor_ready(monitor)'));
    expect(
      reconcile,
      contains(
        'trickster_reattach_retained_strips_for_connector(self, monitor,',
      ),
      reason: 'every retained strip of the returning connector is reattached',
    );
    final reuse = reconcile.indexOf(
      'trickster_reattach_retained_strips_for_connector(self, monitor,',
    );
    final create = reconcile.indexOf(
      'trickster_surface_new(self, "default", monitor)',
    );
    expect(
      reuse,
      isNonNegative,
      reason: 'reconcile must reuse retained strips before creating a view',
    );
    expect(create, isNonNegative);
    expect(reuse, lessThan(create));
    expect(
      reconcile,
      contains(
        'trickster_reattach_overlays_for_connector(self, monitor, connector);',
      ),
    );
    expect(reconcile, contains('trickster_schedule_outputs_changed(self);'));
    expect(
      reconcile,
      contains('gtk_widget_get_scale_factor(GTK_WIDGET(surface->window))'),
      reason:
          'a strip mapped while GDK reported its placeholder scale must be '
          're-mapped once the monitor scale is known',
    );
    expect(reconcile, contains('gdk_monitor_get_scale_factor(monitor)'));

    final changed = _functionBody(
      source,
      'static void trickster_monitors_changed_cb',
    );
    expect(changed, contains('g_hash_table_remove_all(self->connector_cache);'));
    expect(changed, contains('trickster_schedule_monitor_reconcile(self);'));

    final key = _functionBody(source, 'static gchar* trickster_output_key');
    expect(key, contains('trickster_connector_for_monitor(self, monitor)'));
    expect(key, contains('gdk_monitor_get_model(monitor)'));
    expect(key, contains('"output"'));
  });

  test('reconcile detaches stale-monitor strips and keeps one per monitor', () {
    final helper = _functionBody(
      source,
      'static gboolean trickster_monitor_in_list',
    );
    expect(helper, contains('g_ptr_array_index(monitors, i) == monitor'));

    final reconcile = _functionBody(
      source,
      'static void trickster_reconcile_monitors',
    );
    expect(
      reconcile,
      contains(
        'surface->monitor != nullptr &&\n'
        '        !trickster_monitor_in_list(monitors, surface->monitor)',
      ),
      reason:
          'a replaced monitor that never emitted monitor-removed must not '
          'leave its old strip mapped beside the new strip',
    );
    expect(reconcile, contains('trickster_surface_detach(surface);'));
    expect(reconcile, contains('if (attached_any || reattached > 0) {'));
    final attached = reconcile.indexOf('if (attached_any || reattached > 0) {');
    final create = reconcile.indexOf(
      'trickster_surface_new(self, "default", monitor)',
    );
    expect(attached, isNonNegative);
    expect(create, isNonNegative);
    expect(
      attached,
      lessThan(create),
      reason: 'an already attached monitor must not get a second strip',
    );
  });

  test('monitor hotplug notifies Dart outputsChanged', () {
    expect(
      source,
      contains('g_signal_connect(screen, "monitors-changed",'),
    );
    expect(
      source,
      contains('G_CALLBACK(trickster_monitors_changed_cb)'),
    );
    final notify = _functionBody(
      source,
      'static gboolean trickster_outputs_changed_idle',
    );
    expect(notify, contains('"outputsChanged"'));
    expect(source, contains('trickster_schedule_outputs_changed(self);'));

    final outputs = _functionBody(source, 'static void method_call_cb');
    expect(outputs, contains('"outputs"'));
    expect(
      outputs,
      contains('geometry.width <= 0 || geometry.height <= 0'),
      reason: 'an unpopulated GDK monitor must not be reported to Dart',
    );
    expect(outputs, contains('trickster_retained_strip_for_connector(self'));
  });

  test('reattached strips restore layer placement and map state', () {
    final reattach = _functionBody(
      source,
      'static void trickster_surface_reattach',
    );
    expect(reattach, contains('surface->monitor = monitor;'));
    expect(
      reattach,
      contains('gtk_layer_set_monitor(surface->window, monitor)'),
    );
    expect(
      reattach,
      contains('apply_layer_shell(surface);'),
      reason: 'reattach uses the surface own placement, never globals',
    );
    expect(reattach, isNot(contains('self->side')));
    expect(reattach, contains('if (surface->detached_shown)'));
    expect(reattach, contains('gtk_widget_show(GTK_WIDGET(surface->window));'));
    expect(
      reattach,
      contains('trickster_apply_blur(self, surface, surface->blur_regions)'),
    );
    expect(reattach, contains('surface->detached_shown = FALSE;'));
    final resize = reattach.indexOf(
      'gtk_window_resize(GTK_WINDOW(surface->window), 1, 1);',
    );
    final show = reattach.indexOf(
      'gtk_widget_show(GTK_WIDGET(surface->window));',
    );
    expect(
      resize,
      isNonNegative,
      reason:
          'gtk-layer-shell adopts a changed size request only after a resize; '
          'without it the reused strip stays at 1x<cross>',
    );
    expect(show, isNonNegative);
    expect(resize, lessThan(show));
    expect(reattach, contains('trickster_surface_after_map_show(surface);'));
  });

  test('reattach and visible show force allocation, frame and watchdog', () {
    final after = _functionBody(
      source,
      'static void trickster_surface_after_map_show',
    );
    expect(after, contains('trickster_surface_refresh_after_map(surface);'));
    expect(after, contains('trickster_surface_arm_watchdog(surface);'));
    expect(
      after,
      contains('trickster_surface_schedule_frame_request(surface);'),
    );

    final refresh = _functionBody(
      source,
      'static void trickster_surface_refresh_after_map',
    );
    expect(
      refresh,
      contains('gtk_widget_queue_resize(GTK_WIDGET(surface->window));'),
    );
    expect(refresh, contains('trickster_queue_resize_leaves('));
    expect(
      refresh,
      contains('trickster_queue_draw_leaves('),
      reason:
          'invalidate the renderer leaf so GTK commits the parent surface '
          'and releases a synchronized subsurface frame',
    );
    expect(refresh, contains('gtk_widget_queue_draw('));

    final leaves = _functionBody(
      source,
      'static void trickster_queue_resize_leaves',
    );
    expect(leaves, contains('gtk_container_forall('));
    expect(leaves, contains('gtk_widget_queue_resize(widget);'));

    final visibleStart = source.indexOf(
      'g_strcmp0(method, "surfaceVisible") == 0',
    );
    final visibleEnd = source.indexOf(
      'g_strcmp0(method, "surfaceDestroy") == 0',
      visibleStart,
    );
    expect(visibleStart, isNonNegative);
    expect(visibleEnd, greaterThan(visibleStart));
    final visible = source.substring(visibleStart, visibleEnd);
    expect(visible, contains('trickster_surface_after_map_show(surface);'));
    expect(
      visible,
      contains('trickster_surface_cancel_watchdog(surface);'),
      reason: 'hiding a strip cancels its armed watchdog',
    );
  });

  test('monitor removal retains menu and tooltip overlays instead of '
      'destroying them', () {
    final helper = _functionBody(
      source,
      'static void trickster_detach_overlays_for_monitor',
    );
    expect(helper, contains('self->menus'));
    expect(helper, contains('self->tooltips'));
    expect(helper, contains('trickster_surface_detach(surface);'));
    expect(helper, isNot(contains('gtk_widget_destroy')));
    expect(helper, isNot(contains('g_ptr_array_remove')));

    final removed = _functionBody(source, 'static void monitor_removed_cb');
    expect(
      removed,
      contains('trickster_detach_overlays_for_monitor(self, monitor);'),
    );
  });

  test('reattached overlays restore monitor, geometry and map state', () {
    final reattach = _functionBody(
      source,
      'static void trickster_reattach_overlays_for_connector',
    );
    expect(reattach, contains('self->menus'));
    expect(reattach, contains('self->tooltips'));
    expect(reattach, contains('surface->monitor != nullptr'));
    expect(reattach, contains('g_strcmp0(surface->connector, connector) != 0'));
    expect(reattach, contains('surface->monitor = monitor;'));
    expect(
      reattach,
      contains('gtk_layer_set_monitor(surface->window, monitor)'),
    );
    expect(reattach, contains('gdk_monitor_get_geometry(monitor, &geometry)'));
    expect(reattach, contains('if (surface->detached_shown)'));
    expect(reattach, contains('if (surface->overlay_kind == nullptr ||'));
    expect(
      reattach,
      contains('g_strcmp0(surface->overlay_kind, "osd") == 0'),
      reason: 'the click-through OSD must re-arm its empty input region too',
    );
    expect(reattach, contains('trickster_make_click_through(GTK_WIDGET('));
    expect(reattach, contains('gtk_widget_show(GTK_WIDGET(surface->window));'));

    final overlay = _functionBody(
      source,
      'static TricksterSurface* trickster_overlay_surface_new',
    );
    expect(
      overlay,
      contains(
        'surface->connector = trickster_output_key(self, '
        'monitor);',
      ),
    );
    final strip = _functionBody(
      source,
      'static TricksterSurface* trickster_surface_new',
    );
    expect(
      strip,
      contains(
        'surface->connector = trickster_output_key(self, '
        'monitor);',
      ),
    );
  });

  test('tooltip close hides the retained surface instead of destroying it', () {
    final close = _methodBranch(source, 'tooltipClose');
    expect(
      close,
      contains('gtk_widget_hide(GTK_WIDGET(tooltip->window));'),
      reason:
          'destroying the tooltip window finalizes its FlView, whose renderer '
          'frees GL objects on the GTK thread and aborts in libepoxy',
    );
    expect(
      close,
      isNot(contains('gtk_widget_destroy')),
      reason: 'the closing tooltip surface is retained for reuse',
    );
    expect(
      close,
      isNot(contains('g_ptr_array_remove')),
      reason: 'the retained surface must stay tracked for tooltipOpen',
    );
  });

  test('tooltip open reuses the surface built for the output edge', () {
    final open = _methodBranch(source, 'tooltipOpen');
    final reuse = open.indexOf(
      'trickster_overlay_reusable(self->tooltips, monitor, side, nullptr)',
    );
    final create = open.indexOf('trickster_overlay_surface_new');
    expect(reuse, isNonNegative, reason: 'tooltipOpen must look for a reuse');
    expect(create, isNonNegative);
    expect(
      reuse,
      lessThan(create),
      reason: 'existing hidden or shown surface is preferred over a new one',
    );
    expect(_count(open, 'trickster_overlay_surface_new'), 1);
    expect(
      _count(open, 'g_ptr_array_add(self->tooltips, tooltip);'),
      1,
      reason: 'a surface is added only when no reusable one exists',
    );
  });

  test('volume OSD open reuses a click-through surface with its own kind', () {
    final open = _methodBranch(source, 'osdOpen');
    final reuse = open.indexOf(
      'trickster_overlay_reusable(self->tooltips, monitor, side, "osd")',
    );
    final create = open.indexOf(
      'trickster_overlay_surface_new(self, monitor, side, "osd", TRUE)',
    );
    expect(reuse, isNonNegative);
    expect(create, isNonNegative);
    expect(
      reuse,
      lessThan(create),
      reason: 'a retained OSD surface is reused before creating a new FlView',
    );
    expect(_count(open, 'trickster_overlay_surface_new'), 1);
    expect(_count(open, 'g_ptr_array_add(self->tooltips, osd);'), 1);
    expect(open, contains('if (osd != nullptr)'));

    final tooltip = _methodBranch(source, 'tooltipOpen');
    expect(
      tooltip,
      contains(
        'trickster_overlay_reusable(self->tooltips, monitor, side, nullptr)',
      ),
      reason: 'tooltips keep their own kind identity, separate from the OSD',
    );
    expect(
      tooltip,
      contains(
        'trickster_overlay_surface_new(self, monitor, side, nullptr, TRUE)',
      ),
    );
  });

  test('volume OSD show is click-through and close hides instead of '
      'destroying', () {
    final show = _methodBranch(source, 'osdShow');
    final arm = show.indexOf('trickster_make_click_through(GTK_WIDGET(');
    final map = show.indexOf('gtk_widget_show(GTK_WIDGET(osd->window));');
    expect(arm, isNonNegative);
    expect(map, isNonNegative);
    expect(
      arm,
      lessThan(map),
      reason: 'the empty input region must be armed before every OSD map',
    );
    expect(show, isNot(contains('gtk_widget_destroy')));

    final close = _methodBranch(source, 'osdClose');
    expect(close, contains('gtk_widget_hide(GTK_WIDGET(osd->window));'));
    expect(close, isNot(contains('gtk_widget_destroy')));
    expect(
      close,
      isNot(contains('g_ptr_array_remove')),
      reason: 'the retained OSD surface stays tracked for osdOpen',
    );
  });

  test('volume OSD uses the click-through non-focus surface role', () {
    final overlay = _functionBody(
      source,
      'static TricksterSurface* trickster_overlay_surface_new',
    );
    expect(overlay, contains('g_strcmp0(kind, "osd") == 0 ? "trickster-osd"'));
    expect(overlay, contains('GTK_LAYER_SHELL_KEYBOARD_MODE_NONE'));
    expect(
      overlay,
      contains('trickster_make_click_through(GTK_WIDGET(window));'),
    );
  });

  test('menu open reuses the surface built for its output and kind', () {
    final open = _methodBranch(source, 'menuOpen');
    expect(
      open,
      contains('fl_value_lookup_string(args, "kind")'),
      reason: 'each overlay bloc must name its own surface identity',
    );
    final reuse = open.indexOf(
      'trickster_overlay_reusable(self->menus, monitor, side, kind)',
    );
    final create = open.indexOf('trickster_overlay_surface_new');
    expect(reuse, isNonNegative);
    expect(create, isNonNegative);
    expect(
      reuse,
      lessThan(create),
      reason: 'a hidden surface for the same kind is reused before creating',
    );
    expect(_count(open, 'trickster_overlay_surface_new'), 1);
    expect(_count(open, 'g_ptr_array_add(self->menus, menu);'), 1);
  });

  test('menu close hides the retained surface instead of destroying it', () {
    final close = _methodBranch(source, 'menuClose');
    expect(
      close,
      contains('gtk_widget_hide(GTK_WIDGET(menu->window));'),
      reason:
          'destroying the menu window finalizes its FlView, whose renderer '
          'frees GL objects on the GTK thread and aborts in libepoxy',
    );
    expect(close, isNot(contains('gtk_widget_destroy')));
    expect(
      close,
      isNot(contains('g_ptr_array_remove')),
      reason: 'the retained surface must stay tracked for menuOpen',
    );
  });

  test('the reuse lookup separates overlay kinds and outputs', () {
    final helper = _functionBody(
      source,
      'static TricksterSurface* trickster_overlay_reusable',
    );
    expect(helper, contains('if (monitor == nullptr)'));
    expect(helper, contains('overlays->len'));
    expect(helper, contains('surface->monitor != monitor'));
    expect(helper, contains('g_strcmp0(surface->overlay_side, side) != 0'));
    expect(helper, contains('g_strcmp0(surface->overlay_kind, kind) == 0'));
    expect(helper, contains('return surface;'));
    expect(helper, contains('return nullptr;'));
  });

  test('a shown menu stays modal instead of becoming click-through', () {
    final show = _methodBranch(source, 'menuShow');
    expect(show, contains('gtk_widget_show(GTK_WIDGET(menu->window));'));
    expect(
      show,
      isNot(contains('trickster_make_click_through')),
      reason:
          'a menu must keep the default full input region so presses outside '
          'it dismiss the menu; only tooltips are click-through',
    );
  });

  test('overlay surfaces are bounded to one per output edge and kind', () {
    expect(
      _count(source, 'g_ptr_array_add(self->tooltips, tooltip);'),
      1,
      reason: 'one creation site, reached only when the reuse lookup misses',
    );
    expect(
      _count(source, 'g_ptr_array_add(self->menus, menu);'),
      1,
      reason: 'one creation site for menu kinds too',
    );
    expect(
      _count(source, 'g_ptr_array_remove(self->tooltips'),
      0,
      reason: 'a close never forgets the surface; it is reused on open',
    );
    expect(
      _count(source, 'g_ptr_array_remove(self->menus'),
      0,
      reason: 'a closing menu keeps its view id for its owning bloc',
    );
    expect(
      _count(source, 'g_ptr_array_remove_index(overlays[list], i);'),
      0,
      reason: 'monitor removal detaches overlays instead of freeing FlViews',
    );
    expect(
      _count(source, 'gtk_widget_destroy(GTK_WIDGET(surface->window));'),
      1,
      reason:
          'only the explicit surfaceDestroy branch still destroys a strip '
          'window; monitor removal and overlay detach must never destroy',
    );
    expect(
      source,
      contains('g_clear_pointer(&self->tooltips, g_ptr_array_unref)'),
    );
    expect(
      source,
      contains('g_clear_pointer(&self->menus, g_ptr_array_unref)'),
    );

    expect(source, contains('gchar* overlay_side;'));
    expect(source, contains('gchar* overlay_kind;'));
    expect(source, contains('surface->overlay_side = g_strdup(side);'));
    expect(source, contains('surface->overlay_kind = g_strdup(kind);'));
    final free = _functionBody(source, 'static void trickster_surface_free');
    expect(free, contains('g_free(surface->overlay_side);'));
    expect(free, contains('g_free(surface->overlay_kind);'));
  });

  test('a reused tooltip re-arms its click-through region on every show', () {
    final show = _methodBranch(source, 'tooltipShow');
    final arm = show.indexOf('trickster_make_click_through(GTK_WIDGET(');
    final map = show.indexOf('gtk_widget_show(GTK_WIDGET(tooltip->window));');
    expect(
      arm,
      isNonNegative,
      reason:
          'unmapping destroys the wl_surface and GDK does not re-apply a '
          'clean input region, so a reused overlay would capture the whole '
          'output',
    );
    expect(map, isNonNegative);
    expect(
      arm,
      lessThan(map),
      reason: 'the empty region must be armed before the map commit',
    );
  });

  test('overlay open callers handle a refused untracked surface', () {
    expect(source, contains('if (menu != nullptr)'));
    expect(source, contains('g_ptr_array_add(self->menus, menu);'));
    expect(source, contains('if (tooltip != nullptr)'));
    expect(source, contains('g_ptr_array_add(self->tooltips, tooltip);'));
    expect(source, contains('if (osd != nullptr)'));
    expect(source, contains('g_ptr_array_add(self->tooltips, osd);'));
  });

  test('the blur registry persists and records the manager global', () {
    expect(source, contains('struct wl_registry* blur_registry;'));
    expect(source, contains('uint32_t blur_manager_global;'));

    final probe = _functionBody(source, 'static gboolean trickster_probe_blur');
    expect(probe, contains('self->blur_registry = registry;'));
    expect(
      probe,
      isNot(contains('wl_registry_destroy(registry)')),
      reason: 'the registry must stay alive to observe a later manager global',
    );

    final global = _functionBody(source, 'static void blur_registry_global');
    expect(global, contains('self->blur_manager_global = name;'));
    expect(global, contains('ext_background_effect_manager_v1_add_listener'));

    final remove = _functionBody(
      source,
      'static void blur_registry_global_remove',
    );
    expect(remove, contains('name != self->blur_manager_global'));
  });

  test('blur manager removal clears every surface array', () {
    final remove = _functionBody(
      source,
      'static void blur_registry_global_remove',
    );
    expect(remove, contains('trickster_drop_blur_manager(self);'));
    expect(remove, contains('self->blur_rebinding = TRUE;'));
    expect(remove, contains('trickster_emit_blur_changed(self, FALSE);'));

    final drop = _functionBody(
      source,
      'static void trickster_drop_blur_manager',
    );
    expect(drop, contains('trickster_clear_blur_effects(self, TRUE);'));
    expect(
      drop,
      contains('ext_background_effect_manager_v1_destroy(self->blur_manager)'),
    );
    expect(drop, contains('self->blur_manager_global = 0;'));
    expect(drop, contains('self->blur_supported = FALSE;'));

    final clear = _functionBody(
      source,
      'static void trickster_clear_blur_effects',
    );
    expect(clear, contains('self->surfaces'));
    expect(clear, contains('self->menus'));
    expect(clear, contains('self->tooltips'));
    expect(clear, contains('self->settings_blur'));
    expect(
      clear,
      contains('ext_background_effect_surface_v1_destroy(surface->blur)'),
    );
    expect(
      clear,
      contains('ext_background_effect_surface_v1_destroy(self->settings_blur)'),
    );
  });

  test('a lost blur capability clears every surface array', () {
    final capabilities = _functionBody(source, 'static void blur_capabilities');
    expect(capabilities, contains('if (!supported)'));
    expect(
      capabilities,
      contains('trickster_clear_blur_effects(self, FALSE);'),
    );
    expect(
      capabilities,
      contains('trickster_emit_blur_changed(self, supported);'),
    );
  });

  test('a re-advertised blur manager rebinds and re-announces blur', () {
    final global = _functionBody(source, 'static void blur_registry_global');
    expect(global, contains('if (self->blur_rebinding)'));
    expect(global, contains('self->blur_rebinding = FALSE;'));
    expect(global, contains('self->blur_supported = TRUE;'));
    expect(global, contains('trickster_emit_blur_changed(self, TRUE);'));
  });

  test('settings glass setup is not gated on the one-shot blur probe', () {
    final show = _functionBody(source, 'static void trickster_settings_show');
    expect(
      show,
      contains('trickster_probe_blur(self);'),
      reason: 'the manager must still be bound before the window is realized',
    );
    expect(
      show,
      isNot(contains('if (blur)')),
      reason:
          'the capability event may arrive after the probe returns; the '
          'RGBA/draw setup must run regardless',
    );
    expect(show, contains('GDK_IS_WAYLAND_DISPLAY(display)'));
    expect(show, contains('gtk_widget_set_app_paintable'));
    expect(show, contains('trickster_window_draw_cb'));
    expect(show, contains('trickster_settings_realize_cb'));
    expect(show, contains('trickster_settings_size_allocate_cb'));

    final apply = _functionBody(
      source,
      'static void trickster_settings_apply_blur',
    );
    expect(
      apply,
      contains('self->blur_manager == nullptr || self->compositor == nullptr'),
      reason: 'apply still no-ops when the host has no manager',
    );
  });

  test('dispose destroys the blur registry and every effect', () {
    final dispose = _functionBody(source, 'static void my_application_dispose');
    expect(dispose, contains('trickster_drop_blur_manager(self);'));
    expect(dispose, contains('wl_registry_destroy(self->blur_registry);'));
    expect(dispose, contains('self->blur_registry = nullptr;'));
  });

  test('settings mode registers its own unique application and presents the '
      'live window', () {
    final create = _functionBody(source, 'MyApplication* my_application_new');
    expect(create, contains('kSettingsApplicationId'));
    expect(create, contains('my_application_argv_is_settings(argc, argv)'));
    expect(
      create,
      contains('settings_mode ? kSettingsApplicationId : APPLICATION_ID'),
      reason: 'the settings app needs its own id to register uniquely',
    );
    expect(
      create,
      contains(
        'settings_mode ? G_APPLICATION_DEFAULT_FLAGS : '
        'G_APPLICATION_NON_UNIQUE',
      ),
      reason: 'the bar stays non-unique while settings get one instance',
    );

    final helper = _functionBody(
      source,
      'gboolean my_application_argv_is_settings',
    );
    expect(helper, contains('"--settings"'));
    expect(helper, contains('"trickster-settings"'));
    expect(helper, contains('g_path_get_basename(argv[0])'));

    final local = _functionBody(
      source,
      'static gboolean my_application_local_command_line',
    );
    expect(
      local,
      contains('my_application_argv_is_settings('),
      reason: 'activation must agree with the id chosen at construction',
    );

    final activate = _functionBody(
      source,
      'static void my_application_activate',
    );
    final present = activate.indexOf(
      'gtk_window_present(self->settings_window)',
    );
    final show = activate.indexOf('trickster_settings_show(self, project)');
    expect(activate, contains('if (self->settings_window != nullptr)'));
    expect(present, isNonNegative);
    expect(show, isNonNegative);
    expect(
      present,
      lessThan(show),
      reason:
          'a remote activate must reuse the live window, not build a second',
    );
  });

  test('the settings window is sized from the monitor work area', () {
    final show = _functionBody(source, 'static void trickster_settings_show');
    expect(
      show,
      contains('trickster_settings_size_from_workarea(window);'),
      reason: 'the toplevel size must come from the host geometry',
    );
    expect(
      show,
      isNot(contains('gtk_window_set_default_size(window, 980, 720)')),
      reason: 'a fixed 980x720 request overflows a 900x600 work area',
    );

    final size = _functionBody(
      source,
      'static void trickster_settings_size_from_workarea',
    );
    expect(size, contains('gdk_monitor_get_workarea(monitor, &workarea)'));
    expect(
      size,
      contains('monitor = gdk_display_get_primary_monitor(display);'),
    );
    expect(size, contains('monitor = gdk_display_get_monitor(display, 0);'));
    expect(size, contains('trickster_settings_extent(kSettingsDefaultWidth'));
    expect(size, contains('trickster_settings_extent(kSettingsDefaultHeight'));
    expect(size, contains('kSettingsMinWidth'));
    expect(size, contains('kSettingsMinHeight'));
    expect(
      _count(size, 'gtk_window_set_default_size(window, width, height)'),
      1,
    );
    expect(
      size,
      contains('gtk_widget_set_size_request(GTK_WIDGET(window), floor_width'),
      reason: 'the minimum the user can shrink to is bounded too',
    );

    final clamp = _functionBody(source, 'static int trickster_settings_extent');
    expect(
      clamp,
      contains('if (available <= 0)'),
      reason: 'a host without geometry keeps the historical default',
    );
    expect(clamp, contains('return preferred;'));
    expect(clamp, contains('wanted > available ? available : wanted'));
  });

  test('the blur probe dispatches until the capabilities event arrives', () {
    final probe = _functionBody(source, 'static gboolean trickster_probe_blur');
    expect(
      probe,
      contains('self->blur_capabilities_received'),
      reason: 'the probe must wait for the event, not just the bind',
    );
    expect(probe, contains('for (guint i = 0; i < kMaxProbeRoundtrips'));
    expect(_count(probe, 'wl_display_roundtrip(wl)'), 1);
    expect(
      probe,
      contains(
        'if (self->blur_manager == nullptr || '
        'self->blur_capabilities_received)',
      ),
      reason: 'the first roundtrip must always run, then stop when settled',
    );
    expect(probe, contains('if (wl_display_roundtrip(wl) < 0)'));

    final capabilities = _functionBody(source, 'static void blur_capabilities');
    expect(capabilities, contains('self->blur_capabilities_received = TRUE;'));

    final drop = _functionBody(
      source,
      'static void trickster_drop_blur_manager',
    );
    expect(drop, contains('self->blur_capabilities_received = FALSE;'));
    final global = _functionBody(source, 'static void blur_registry_global');
    expect(global, contains('self->blur_capabilities_received = FALSE;'));
  });

  test('an image chooser filter accepts GIF and common image formats', () {
    final picker = _functionBody(source, 'static gchar* trickster_pick_image');
    expect(picker, contains('gtk_file_filter_add_pixbuf_formats(filter)'));
    expect(picker, contains('gtk_file_filter_add_pattern(filter, "*.svg")'));
    expect(picker, contains('gtk_file_filter_add_pattern(filter, "*.gif")'));
    expect(picker, contains('gtk_file_filter_add_pattern(filter, "*.GIF")'));
  });

  test('a pre-configure thickness request is dropped', () {
    final handler = source.substring(
      source.indexOf('g_strcmp0(method, "surfaceThickness") == 0'),
      source.indexOf('g_strcmp0(method, "pickImageFile") == 0'),
    );
    expect(
      handler,
      contains(
        'gtk_widget_get_allocated_width(GTK_WIDGET(surface->window)) <= 1',
      ),
      reason: 'a horizontal strip is 1 px wide before the layer configure',
    );
    expect(
      handler,
      contains(
        'gtk_widget_get_allocated_height(GTK_WIDGET(surface->window)) <=',
      ),
      reason: 'a vertical strip is 1 px tall before the layer configure',
    );
    expect(handler, contains('if (gtk_layer_is_supported() &&'));
    final guard = handler.indexOf(
      'allocated_width(GTK_WIDGET(surface->window))',
    );
    final apply = handler.indexOf('surface->thickness = (gint)thickness;');
    expect(guard, isNonNegative);
    expect(apply, isNonNegative);
    expect(guard, lessThan(apply));
  });

  test('an unpresented first frame is reported after a bounded wait', () {
    expect(source, contains('guint first_frame_source;'));
    expect(source, contains('gboolean first_frame_seen;'));
    expect(source, contains('guint frame_request_source;'));
    expect(source, contains('guint64 frame_generation;'));
    expect(_count(source, 'g_signal_connect(view, "first-frame"'), 1);
    final watchdog = _functionBody(
      source,
      'static gboolean trickster_first_frame_watchdog',
    );
    expect(watchdog, contains('surface->first_frame_seen'));
    expect(watchdog, contains('gtk_widget_get_mapped'));
    expect(watchdog, contains('has not presented a first frame'));
    final configure = _functionBody(
      source,
      'static void trickster_surface_configure',
    );
    expect(configure, contains('trickster_surface_after_map_show(surface);'));
    final arm = _functionBody(
      source,
      'static void trickster_surface_arm_watchdog',
    );
    expect(arm, contains('g_timeout_add('));
    expect(arm, contains('kFirstFrameTimeoutMs'));
    expect(arm, contains('surface->first_frame_seen = FALSE;'));
    expect(arm, contains('surface->frame_generation += 1;'));
    final cancel = _functionBody(
      source,
      'static void trickster_surface_cancel_watchdog',
    );
    expect(cancel, contains('g_source_remove(surface->first_frame_source)'));
    expect(cancel, contains('g_source_remove(surface->frame_request_source)'));
    final free = _functionBody(source, 'static void trickster_surface_free');
    expect(free, contains('g_source_remove(surface->first_frame_source)'));
    expect(free, contains('g_source_remove(surface->frame_request_source)'));
  });

  test('a strip has at most one FlView even when Dart re-enters activate', () {
    final configure = _functionBody(
      source,
      'static void trickster_surface_configure',
    );
    expect(
      source,
      contains(
        'static void trickster_surface_configure(MyApplication* self,\n'
        '                                        TricksterSurface* surface)',
      ),
    );
    expect(configure, contains('surface->view != nullptr'));
    expect(configure, contains('gtk_bin_get_child(GTK_BIN(surface->window))'));
    final viewGuard = configure.indexOf('surface->view != nullptr');
    final childGuard = configure.indexOf(
      'gtk_bin_get_child(GTK_BIN(surface->window))',
    );
    final create = configure.indexOf('fl_view_new_for_engine(self->engine)');
    final add = configure.indexOf(
      'gtk_container_add(GTK_CONTAINER(surface->window), GTK_WIDGET(view))',
    );
    expect(viewGuard, isNonNegative);
    expect(childGuard, isNonNegative);
    expect(create, isNonNegative);
    expect(add, isNonNegative);
    expect(
      viewGuard,
      lessThan(create),
      reason: 'an already configured surface must never get a second view',
    );
    expect(childGuard, lessThan(create));
    expect(create, lessThan(add));
    expect(
      _count(configure, 'fl_view_new_for_engine('),
      1,
      reason: 'the FlView is allocated only inside the guarded configure',
    );
    expect(
      _count(source, 'fl_view_new_for_engine('),
      2,
      reason:
          'only the guarded strip configure and the overlay surface create '
          'views; a call site that builds a view before configure can add a '
          'second FlView to a window that already contains one',
    );
    expect(
      configure,
      contains('if (trickster_surface_tracked(self, surface))'),
      reason:
          'showing the window blocks in the subsurface frame wait and drains '
          'Dart platform calls, so a reentrant surfaceDestroy must be noticed',
    );

    final activate = _functionBody(
      source,
      'static void my_application_activate',
    );
    expect(
      activate,
      contains('GPtrArray* initial_surfaces = g_ptr_array_new();'),
    );
    expect(activate, contains('g_ptr_array_add(initial_surfaces, surface);'));
    final loop = activate.indexOf(
      'for (guint i = 0; i < initial_surfaces->len; i++)',
    );
    expect(
      loop,
      isNonNegative,
      reason:
          'activate must iterate the surfaces it created before Dart could '
          'run, not the live self->surfaces Dart appends to',
    );
    final loopEnd = activate.indexOf('if (initial_surfaces->len > 0)');
    expect(loopEnd, greaterThan(loop));
    final configureLoop = activate.substring(loop, loopEnd);
    expect(
      configureLoop,
      contains('trickster_surface_configure(self, surface);'),
    );
    expect(
      configureLoop,
      isNot(contains('self->surfaces')),
      reason:
          'a reentrant surfaceCreate appends and configures bar-2 itself; '
          'iterating the live array configured it a second time and blanked '
          'its strip (Gtk already-contains-FlView WARN + realize assertion)',
    );
    expect(activate, contains('g_ptr_array_free(initial_surfaces, TRUE);'));
    expect(
      source,
      isNot(contains('trickster_surface_configure(surface,')),
      reason: 'callers no longer pass a pre-built view past the guard',
    );

    final tracked = _functionBody(
      source,
      'static gboolean trickster_surface_tracked',
    );
    expect(
      tracked,
      contains('(TricksterSurface*)g_ptr_array_index(self->surfaces, i)'),
    );
    expect(tracked, contains('return TRUE;'));
    expect(tracked, contains('return FALSE;'));
  });

  test('Flutter views get a zero-initialized transparent background', () {
    // GTK3's gdk_rgba_parse rejects 8-digit hex: "#00000000" returns FALSE
    // and leaves the struct untouched. Passing that uninitialized GdkRGBA
    // painted the top strip's GTK buffer opaque black and hid wallpaper/blur.
    expect(
      source,
      isNot(contains('gdk_rgba_parse')),
      reason: 'transparent view backgrounds must never be parsed from text',
    );
    expect(source, isNot(contains('"#00000000"')));
    final helper = _functionBody(
      source,
      'static void trickster_set_transparent_background',
    );
    expect(
      helper,
      contains('static const GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};'),
    );
    expect(
      helper,
      contains('fl_view_set_background_color(view, &transparent)'),
    );
    expect(
      _count(source, 'fl_view_set_background_color('),
      1,
      reason: 'only the transparent helper may set a FlView background',
    );
    expect(
      _count(source, 'trickster_set_transparent_background('),
      8,
      reason:
          'overlay surface, menu, tooltip, OSD, strip configure, settings and '
          'bootstrap views all use the helper',
    );
    expect(
      _functionBody(source, 'static void trickster_surface_configure'),
      contains('trickster_set_transparent_background(view);'),
    );
    expect(
      _functionBody(source, 'static void trickster_settings_show'),
      contains('trickster_set_transparent_background(view);'),
    );
    expect(
      _functionBody(source, 'static void my_application_activate'),
      contains('trickster_set_transparent_background(bootstrap_view);'),
    );
  });

  test('a remapped strip requests a frame and requires a matching ack', () {
    final request = _functionBody(
      source,
      'static gboolean trickster_surface_request_frame_idle',
    );
    expect(request, contains('"frameRequested"'));
    expect(
      request,
      contains('fl_value_new_int(fl_view_get_id(surface->view))'),
    );
    expect(request, contains('(gint64)surface->frame_generation'));
    expect(request, contains('gtk_widget_get_mapped'));
    expect(
      _functionBody(
        source,
        'static void trickster_surface_schedule_frame_request',
      ),
      contains('g_idle_add(trickster_surface_request_frame_idle, surface)'),
    );

    final ack = _methodBranch(source, 'framePresented');
    expect(
      ack,
      contains('const gint64 view_id = method_arg_int(method_call, "viewId");'),
    );
    expect(
      ack,
      contains(
        'const gint64 generation = method_arg_int(method_call, "generation");',
      ),
    );
    expect(ack, contains('generation != (gint64)surface->frame_generation'));
    expect(ack, contains('gtk_widget_get_mapped(GTK_WIDGET(surface->window))'));
    expect(ack, contains('trickster_surface_band_ready(surface)'));
    expect(ack, contains('trickster_surface_mark_frame_presented(surface);'));

    final band = _functionBody(
      source,
      'static gboolean trickster_surface_band_ready',
    );
    expect(band, contains('gtk_widget_get_allocated_width('));
    expect(band, contains('gtk_widget_get_allocated_height('));
    expect(band, contains('<= 1'));
    expect(
      band,
      contains(
        'surface->view != nullptr ? GTK_WIDGET(surface->view) : nullptr',
      ),
      reason: 'both the window and its FlView must leave the 1x<cross> state',
    );

    final apply = _functionBody(source, 'static void apply_layer_shell');
    expect(
      apply,
      contains('gtk_widget_set_size_request(GTK_WIDGET(surface->view)'),
      reason: 'the FlView cross-axis request must follow the strip band',
    );
  });

  test('every click-through window routes through the helper', () {
    final helper = RegExp(
      r'static void trickster_make_click_through\(GtkWidget\* widget\)'
      r'\s*\{([^}]*)\}',
    ).firstMatch(source);
    expect(helper, isNotNull, reason: 'click-through helper not found');

    final body = helper!.group(1)!;
    expect(_count(body, 'cairo_region_create('), 1);
    expect(_count(body, 'gtk_widget_input_shape_combine_region('), 1);
    expect(_count(body, 'cairo_region_destroy('), 1);

    final outsideHelper = source.replaceFirst(helper.group(0)!, '');
    expect(
      _count(outsideHelper, 'trickster_make_click_through('),
      5,
      reason:
          'the tooltip build, the tooltip re-show (its wl_surface is recreated '
          'on every map), the OSD re-show, the overlay reattach (new wl_surface '
          'on the returning monitor) and the bootstrap window all need the '
          'helper',
    );
    expect(
      _count(outsideHelper, 'gtk_widget_input_shape_combine_region('),
      0,
      reason: 'input regions belong in the helper only',
    );
  });

  test('surfaceCreate is keyed by barId and connector', () {
    final start = source.indexOf('g_strcmp0(method, "surfaceCreate") == 0');
    final end = source.indexOf('g_strcmp0(method, "stripSurfaces") == 0', start);
    expect(start, isNonNegative);
    expect(end, greaterThan(start));
    final create = source.substring(start, end);
    expect(
      create,
      contains('g_strdup("default")'),
      reason: 'a missing barId means the legacy default bar',
    );
    expect(create, contains('fl_value_lookup_string(args, "barId")'));
    expect(create, contains('fl_value_lookup_string(args, "connector")'));
    expect(
      create,
      contains('g_strcmp0(surface->bar_id, bar_id) == 0'),
      reason: 'several strips may share one monitor; key reuse by barId too',
    );
    expect(
      create,
      contains('trickster_retained_strip_for_connector(self, bar_id, key)'),
    );
    expect(
      create,
      contains('trickster_retained_strip_for_connector(self, bar_id, connector)'),
    );
    expect(create, contains('trickster_surface_new(self, bar_id, monitor)'));
    expect(create, isNot(contains('trickster_surface_new(self, monitor)')));

    expect(
      source,
      contains(
        'static TricksterSurface* trickster_surface_new(MyApplication* self,\n'
        '                                               const gchar* bar_id,\n'
        '                                               GdkMonitor* monitor)',
      ),
    );
    final strip = _functionBody(
      source,
      'static TricksterSurface* trickster_surface_new',
    );
    expect(strip, contains('surface->bar_id = g_strdup('));
    expect(
      strip,
      contains('g_hash_table_lookup(self->bar_placements,'),
      reason: 'a new strip copies its own bar placement, not the globals',
    );
    expect(strip, contains('surface->bar_id);'));
  });

  test('configureBar stores and applies per-bar placement', () {
    final branchStart = source.indexOf(
      'g_strcmp0(method, "configure") == 0 ||',
    );
    final branchEnd = source.indexOf(
      'g_strcmp0(method, "menuOpen") == 0',
      branchStart,
    );
    expect(branchStart, isNonNegative);
    expect(branchEnd, greaterThan(branchStart));
    final branch = source.substring(branchStart, branchEnd);
    expect(branch, contains('g_strcmp0(method, "configureBar") == 0'));
    expect(
      branch,
      contains('fl_value_lookup_string(args, "barId")'),
      reason: 'configureBar selects the bar by barId',
    );
    expect(
      branch,
      contains('trickster_configure_bar(self, bar_id, side, thickness, layer, name,'),
    );

    final configure = _functionBody(
      source,
      'static void trickster_configure_bar',
    );
    expect(configure, contains('g_hash_table_lookup(self->bar_placements, id)'));
    expect(configure, contains('g_hash_table_insert(self->bar_placements'));
    expect(configure, contains('g_strcmp0(surface->bar_id, id) != 0'));
    expect(configure, contains('trickster_surface_copy_placement(surface,'));
    expect(configure, contains('apply_layer_shell(surface);'));
    expect(
      configure,
      isNot(contains('self->side')),
      reason: 'per-bar configure must not write process-wide globals',
    );
    expect(source, contains('g_hash_table_new_full(\n      g_str_hash, g_str_equal, g_free, trickster_bar_placement_free)'));
    expect(
      source,
      contains('g_clear_pointer(&self->bar_placements, g_hash_table_unref)'),
    );

    final apply = _functionBody(source, 'static void apply_layer_shell');
    expect(apply, contains('surface->side'));
    expect(apply, contains('surface->thickness'));
    expect(apply, contains('surface->layer'));
    expect(apply, contains('surface->layer_namespace'));
    expect(apply, contains('surface->keyboard'));
    expect(apply, contains('gtk_layer_set_exclusive_zone(window, thickness)'));
  });

  test('stripSurfaces lists every strip with barId, connector and viewId', () {
    final surfaces = _methodBranch(source, 'stripSurfaces');
    expect(surfaces, contains('"barId"'));
    expect(surfaces, contains('"connector"'));
    expect(surfaces, contains('"viewId"'));
    expect(surfaces, contains('surface->bar_id != nullptr'));
    expect(surfaces, contains('surface->connector != nullptr'));
    expect(
      surfaces,
      contains('surface->view != nullptr ? fl_view_get_id(surface->view) : -1'),
      reason: 'a retained strip without a view reports -1',
    );
    expect(surfaces, contains('fl_value_append_take(list, fl_value_ref(entry))'));
    expect(source, contains('gchar* bar_id;'));
  });

  test('retained strip lookup matches both barId and connector', () {
    expect(
      source,
      contains(
        'static TricksterSurface* trickster_retained_strip_for_connector(\n'
        '    MyApplication* self, const gchar* bar_id, const gchar* connector)',
      ),
    );
    final lookup = _functionBody(
      source,
      'static TricksterSurface* trickster_retained_strip_for_connector',
    );
    expect(lookup, contains('g_strcmp0(surface->bar_id, bar_id) == 0'));
    expect(lookup, contains('g_strcmp0(surface->connector, connector) == 0'));
    expect(lookup, contains('surface->monitor == nullptr'));

    final all = _functionBody(
      source,
      'static guint trickster_reattach_retained_strips_for_connector',
    );
    expect(all, contains('surface->monitor != nullptr'));
    expect(all, contains('g_strcmp0(surface->connector, connector) != 0'));
    expect(all, contains('trickster_surface_reattach(self, surface, monitor);'));
    expect(
      all,
      isNot(contains('surface->bar_id')),
      reason: 'every retained strip of the returning connector reattaches',
    );

    final free = _functionBody(source, 'static void trickster_surface_free');
    for (final field in const [
      'bar_id',
      'side',
      'layer',
      'layer_namespace',
      'keyboard',
    ]) {
      expect(free, contains('g_free(surface->$field);'));
    }
  });

  group('runtime log sink', () {
    final mainSource = File('linux/runner/main.cc').readAsStringSync();
    final logSource = File('linux/runner/trickster_log.cc').readAsStringSync();
    final headerSource = File('linux/runner/trickster_log.h')
        .readAsStringSync();
    final cmake = File('linux/runner/CMakeLists.txt').readAsStringSync();

    test('installs before the application is created', () {
      final install = mainSource.indexOf('trickster_install_native_logging();');
      final create = mainSource.indexOf('my_application_new(argc, argv);');
      expect(install, isNonNegative);
      expect(create, isNonNegative);
      expect(install, lessThan(create));
    });

    test('compiles the sink into the runner', () {
      expect(cmake, contains('"trickster_log.cc"'));
      expect(headerSource, contains('trickster_install_native_logging'));
    });

    test('routes GLib and Wayland warnings to the shared bounded file', () {
      expect(logSource, contains('g_log_set_writer_func(writer'));
      expect(logSource, contains('wl_log_set_handler_client(wayland_writer)'));
      expect(logSource, contains('G_LOG_LEVEL_WARNING'));
      expect(logSource, contains('G_LOG_LEVEL_CRITICAL'));
      expect(logSource, contains('G_LOG_LEVEL_ERROR'));
      expect(logSource, contains('constexpr gsize kMaxBytes = 1024 * 1024'));
      expect(logSource, contains('g_rename(path, backup)'));
      expect(logSource, contains('O_APPEND'));
      expect(logSource, contains('[native]'));
    });

    test('uses the same path resolution and fallbacks as Dart', () {
      expect(logSource, contains('"TRICKSTER_LOG_FILE"'));
      expect(logSource, contains('"XDG_STATE_HOME"'));
      expect(logSource, contains('"HOME"'));
      expect(logSource, contains('"XDG_RUNTIME_DIR"'));
      expect(logSource, contains('"TMPDIR"'));
      expect(logSource, contains('trickster.log'));
    });

    test('guards the writer against recursion', () {
      expect(logSource, contains('thread_local bool g_in_writer'));
      expect(logSource, contains('if (g_in_writer)'));
      expect(logSource, contains('g_in_writer = true;'));
    });
  });
}

String _withoutComments(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

/// The body of one `g_strcmp0(method, "<method>") == 0` branch, up to the next
/// method branch. Comment stripping keeps nested blocks from ending it early.
String _methodBranch(String source, String method) {
  final start = source.indexOf('g_strcmp0(method, "$method") == 0');
  expect(start, isNonNegative, reason: 'missing method branch: $method');
  var end = source.length;
  for (final marker in const ['} else if (g_strcmp0(method, "', '} else {']) {
    final next = source.indexOf(marker, start + 10);
    if (next >= 0 && next < end) {
      end = next;
    }
  }
  return source.substring(start, end);
}

int _count(String source, String token) {
  var count = 0;
  var index = source.indexOf(token);
  while (index != -1) {
    count++;
    index = source.indexOf(token, index + token.length);
  }
  return count;
}

String _functionBody(String source, String signature) {
  int? open;
  var search = 0;
  while (search < source.length) {
    final candidate = source.indexOf(signature, search);
    if (candidate < 0) {
      break;
    }
    final body = source.indexOf('{', candidate);
    final declarationEnd = source.indexOf(';', candidate);
    if (body >= 0 && (declarationEnd < 0 || body < declarationEnd)) {
      open = body;
      break;
    }
    search = candidate + signature.length;
  }
  expect(open, isNotNull, reason: 'missing definition: $signature');
  final bodyStart = open!;
  var depth = 0;
  for (var index = bodyStart; index < source.length; index++) {
    if (source[index] == '{') {
      depth += 1;
    } else if (source[index] == '}') {
      depth -= 1;
      if (depth == 0) {
        return source.substring(bodyStart, index + 1);
      }
    }
  }
  fail('unterminated body for: $signature');
}
