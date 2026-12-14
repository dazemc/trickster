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
      reason: 'a close never forgets the surface; only monitor removal frees it',
    );
    expect(
      _count(source, 'g_ptr_array_remove(self->menus'),
      0,
      reason: 'a closing menu keeps its view id for its owning bloc',
    );
    expect(
      _count(source, 'g_ptr_array_remove_index(overlays[list], i);'),
      1,
      reason: 'monitor removal is the single release path while running',
    );
    expect(
      source,
      contains('g_clear_pointer(&self->tooltips, g_ptr_array_unref)'),
    );
    expect(source, contains('g_clear_pointer(&self->menus, g_ptr_array_unref)'));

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
      3,
      reason:
          'the tooltip build, the tooltip re-show (its wl_surface is recreated '
          'on every map) and the bootstrap window all need the helper',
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
  for (final marker in const [
    '} else if (g_strcmp0(method, "',
    '} else {',
  ]) {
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
