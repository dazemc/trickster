import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// GTK copies the region into a widget's input-shape state, so the caller
/// owns its reference and must release it. A tooltip is rebuilt per open and
/// the bootstrap once per process, so an unpaired region leaks per surface.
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

  test('monitor removal destroys tracked menu and tooltip overlays', () {
    final helper = _functionBody(
      source,
      'static void trickster_destroy_overlays_for_monitor',
    );
    expect(helper, contains('self->menus'));
    expect(helper, contains('self->tooltips'));
    expect(helper, contains('gtk_widget_destroy'));
    expect(helper, contains('g_ptr_array_remove_index'));
    expect(
      helper,
      contains('ext_background_effect_surface_v1_destroy(surface->blur)'),
    );

    final removed = _functionBody(source, 'static void monitor_removed_cb');
    expect(
      removed,
      contains('trickster_destroy_overlays_for_monitor(self, monitor);'),
    );
  });

  test('overlay open callers handle a refused untracked surface', () {
    expect(source, contains('if (menu != nullptr)'));
    expect(source, contains('g_ptr_array_add(self->menus, menu);'));
    expect(source, contains('if (tooltip != nullptr)'));
    expect(source, contains('g_ptr_array_add(self->tooltips, tooltip);'));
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
    expect(configure, contains('g_timeout_add('));
    expect(configure, contains('kFirstFrameTimeoutMs'));
    final free = _functionBody(source, 'static void trickster_surface_free');
    expect(free, contains('g_source_remove(surface->first_frame_source)'));
  });

  test('both click-through windows route through the helper', () {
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
      2,
      reason: 'the tooltip and bootstrap windows both need the helper',
    );
    expect(
      _count(outsideHelper, 'gtk_widget_input_shape_combine_region('),
      0,
      reason: 'input regions belong in the helper only',
    );
  });

  group('runtime log sink', () {
    final mainSource = File('linux/runner/main.cc').readAsStringSync();
    final logSource = File('linux/runner/trickster_log.cc').readAsStringSync();
    final headerSource = File('linux/runner/trickster_log.h')
        .readAsStringSync();
    final cmake = File('linux/runner/CMakeLists.txt').readAsStringSync();

    test('installs before the application is created', () {
      final install = mainSource.indexOf('trickster_install_native_logging();');
      final create = mainSource.indexOf('my_application_new();');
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
