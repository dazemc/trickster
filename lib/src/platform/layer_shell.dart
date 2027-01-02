import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';

import 'package:trickster/src/layout/system_bar.dart';

/// The overlay bloc that owns one modal menu surface.
///
/// Native retains a hidden menu surface per (output, edge, kind), so a view id
/// is reused across sessions but never handed to a different bloc. The overlay
/// view precedence depends on that: a view that a tray menu once owned must
/// never later render another kind's session.
enum MenuSurfaceKind {
  trayMenu,
  barMenu,
  appsMenu,
  calendar,
  weatherForecast,
  volumeSlider,
}

class LayerShell {
  LayerShell({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('org.trickster.bar/layer_shell'),
      _native = channel == null {
    if (_native && !_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'blurChanged' && call.arguments is bool) {
          _blurChanges.add(call.arguments as bool);
        } else if (call.method == 'idleChanged' && call.arguments is bool) {
          _seatIdleChanges.add(call.arguments as bool);
        } else if (call.method == 'settingsCloseRequested') {
          _settingsCloseRequests.add(null);
        } else if (call.method == 'frameRequested') {
          _acknowledgeFrameRequest(call.arguments);
        } else if (call.method == 'outputsChanged') {
          _outputsChanges.add(null);
        }
      });
    }
  }

  /// Native asks for a frame after remapping a retained strip, because the
  /// engine's `first-frame` signal fires once per FlView lifetime. A forced
  /// frame runs even when the lifecycle reports no frames (screen off/on),
  /// and its post-frame callback acknowledges the map generation back to the
  /// per-map watchdog.
  void _acknowledgeFrameRequest(Object? arguments) {
    if (arguments is! Map) {
      return;
    }
    final viewId = arguments['viewId'];
    final generation = arguments['generation'];
    if (viewId is! int || generation is! int) {
      return;
    }
    SchedulerBinding.instance.scheduleForcedFrame();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      unawaited(
        _channel.invokeMethod<void>('framePresented', {
          'viewId': viewId,
          'generation': generation,
        }),
      );
    });
  }

  static final StreamController<bool> _blurChanges =
      StreamController<bool>.broadcast();
  static final StreamController<bool> _seatIdleChanges =
      StreamController<bool>.broadcast();
  static final StreamController<void> _settingsCloseRequests =
      StreamController<void>.broadcast();
  static final StreamController<void> _outputsChanges =
      StreamController<void>.broadcast();
  static bool _listening = false;

  /// Titlebar/Alt+F4 close requests. The window manager asks the Dart side to
  /// flush and then call [closeSettingsWindow]; the native fallback bounds
  /// the wait.
  static Stream<void> get settingsCloseRequests =>
      _settingsCloseRequests.stream;

  /// Native asks the bar to re-enumerate outputs after a monitor hotplug or
  /// a strip's view was remapped to a different output. A monitor can come
  /// back reusing an existing FlView (so no new view appears and metrics
  /// notifications alone may not fire), which would otherwise leave the old
  /// output-to-view map stale.
  static Stream<void> get outputsChanges => _outputsChanges.stream;

  final MethodChannel _channel;
  final bool _native;

  /// Native blur capability changes, including the compositor gaining or
  /// losing the effect after startup.
  static Stream<bool> get blurChanges => _blurChanges.stream;

  /// Native seat idle changes: true after `ext-idle-notify-v1` reports the
  /// seat idle, false when activity resumes.
  static Stream<bool> get seatIdleChanges => _seatIdleChanges.stream;

  Future<bool> isSupported() async {
    final supported = await _channel.invokeMethod<bool>('supported');
    return supported ?? false;
  }

  /// Whether the compositor advertises `ext-idle-notify-v1` and a seat to
  /// observe. The native probe caches the answer for the process.
  Future<bool> idleSupported() async {
    try {
      final supported = await _channel.invokeMethod<bool>('idleSupported');
      return supported ?? false;
    } on Object {
      return false;
    }
  }

  /// The native last-known idle state, used once at startup so a subscriber
  /// that missed the event still starts in the right state.
  Future<bool> seatIdle() async {
    try {
      final idle = await _channel.invokeMethod<bool>('seatIdle');
      return idle ?? false;
    } on Object {
      return false;
    }
  }

  /// Whether the compositor's `ext-background-effect-v1` manager advertises
  /// the blur capability. The native probe caches the latest capabilities
  /// event, not just the presence of the global.
  Future<bool> blurSupported() async {
    final supported = await _channel.invokeMethod<bool>('blur');
    return supported ?? false;
  }

  /// Closes the settings window and ends the settings process.
  Future<void> closeSettingsWindow() {
    return _channel.invokeMethod<void>('settingsClose');
  }

  /// Resizes one strip surface and its exclusive zone to [thickness]; the
  /// bar grows and shrinks with its wrapped content.
  Future<void> setSurfaceThickness({
    required int viewId,
    required double thickness,
  }) {
    return _channel.invokeMethod<void>('surfaceThickness', {
      'viewId': viewId,
      'thickness': thickness.round(),
    });
  }

  /// Opens the host's image chooser and resolves with the chosen absolute
  /// path, or null when the picker was dismissed.
  Future<String?> pickImageFile() {
    return _channel.invokeMethod<String>('pickImageFile');
  }

  /// Sets the background blur region of one strip surface to the pill
  /// rectangles; an empty list removes the effect. Only meaningful when
  /// [blurSupported] is true.
  Future<void> setBlurRegions({
    required int viewId,
    required List<Rect> regions,
  }) {
    return _channel.invokeMethod<void>('setBlur', {
      'viewId': viewId,
      'regions': [
        for (final rect in regions)
          {
            'x': rect.left,
            'y': rect.top,
            'width': rect.width,
            'height': rect.height,
          },
      ],
    });
  }

  /// Creates a strip surface for ([barId], [connector]) when none exists,
  /// returning its view id (-1 when the connector has no monitor or already
  /// has one for that bar).
  Future<int> createSurface({
    required String barId,
    required String connector,
  }) async {
    final viewId = await _channel.invokeMethod<int>('surfaceCreate', {
      'barId': barId,
      'connector': connector,
    });
    return viewId ?? -1;
  }

  /// Maps or unmaps a strip surface, releasing its exclusive zone when
  /// hidden. Used for the engine's implicit view, which cannot be destroyed.
  Future<void> setSurfaceVisible({required int viewId, required bool visible}) {
    return _channel.invokeMethod<void>('surfaceVisible', {
      'viewId': viewId,
      'visible': visible,
    });
  }

  /// Destroys a strip surface and its Flutter view. The engine's implicit
  /// view (0) is never destroyed.
  Future<void> destroySurface({required int viewId}) {
    return _channel.invokeMethod<void>('surfaceDestroy', {'viewId': viewId});
  }

  Future<List<LayerOutput>> outputs() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('outputs');
    if (raw == null) {
      return const [];
    }
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => LayerOutput(
            name: '${entry['name'] ?? ''}',
            viewId: (entry['viewId'] as num?)?.toInt() ?? -1,
            x: (entry['x'] as num?)?.toInt() ?? 0,
            y: (entry['y'] as num?)?.toInt() ?? 0,
            width: (entry['width'] as num?)?.toInt() ?? 0,
            height: (entry['height'] as num?)?.toInt() ?? 0,
            scale: (entry['scale'] as num?)?.toInt().clamp(1, 8) ?? 1,
          ),
        )
        .toList(growable: false);
  }

  /// Every strip surface native knows, attached or retained for a returning
  /// monitor, keyed by ([StripSurface.barId], [StripSurface.connector]).
  Future<List<StripSurface>> stripSurfaces() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('stripSurfaces');
    if (raw == null) {
      return const [];
    }
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => StripSurface(
            barId: '${entry['barId'] ?? 'default'}',
            connector: '${entry['connector'] ?? ''}',
            viewId: (entry['viewId'] as num?)?.toInt() ?? -1,
          ),
        )
        .toList(growable: false);
  }

  /// Stores [side]/[thickness]/[layer]/[namespace]/[keyboard] as the
  /// placement for [barId] and applies it to every strip of that bar.
  Future<void> configureBar({
    required String barId,
    required SystemBarSide side,
    required double thickness,
    required String layer,
    required String namespace,
    required String keyboard,
  }) {
    return _channel.invokeMethod<void>('configureBar', {
      'barId': barId,
      'side': side.name,
      'thickness': thickness.round(),
      'layer': layer,
      'namespace': namespace,
      'keyboard': keyboard,
    });
  }

  /// Creates (or reuses) a hidden fullscreen overlay surface for a tray menu on
  /// the same output as [barViewId]. [side] is the strip's edge, so the surface
  /// can anchor against the opposite (unreserved) edge. Returns the menu view
  /// id, or null when no layer-shell surface could be created.
  ///
  /// [kind] names the owning overlay bloc. Native keeps one surface per output
  /// edge and kind, so repeated opens return the same view id and no id ever
  /// migrates between blocs.
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) {
    return _channel.invokeMethod<int>('menuOpen', {
      'barViewId': barViewId,
      'side': side,
      'kind': kind.name,
    });
  }

  /// Maps a menu surface created with [openMenuSurface] once its session is
  /// ready to render.
  Future<void> showMenuSurface({required int viewId}) {
    return _channel.invokeMethod<void>('menuShow', {'viewId': viewId});
  }

  /// Hides a menu surface; it stays owned by [MenuSurfaceKind] for reuse.
  Future<void> closeMenuSurface({required int viewId}) {
    return _channel.invokeMethod<void>('menuClose', {'viewId': viewId});
  }

  /// Creates a hidden click-through overlay surface for a tray tooltip on the
  /// same output as [barViewId]. Returns the new tooltip view id, or null
  /// when no layer-shell surface could be created.
  Future<int?> openTooltipSurface({
    required int barViewId,
    required String side,
  }) {
    return _channel.invokeMethod<int>('tooltipOpen', {
      'barViewId': barViewId,
      'side': side,
    });
  }

  /// Maps a tooltip surface created with [openTooltipSurface] once its
  /// session is ready to render.
  Future<void> showTooltipSurface({required int viewId}) {
    return _channel.invokeMethod<void>('tooltipShow', {'viewId': viewId});
  }

  /// Hides a tooltip surface; the view id is retained for the next hover.
  Future<void> closeTooltipSurface({required int viewId}) {
    return _channel.invokeMethod<void>('tooltipClose', {'viewId': viewId});
  }

  /// Creates (or reuses) a hidden click-through overlay surface for the
  /// automatic volume OSD on the same output as [barViewId]. Returns the OSD
  /// view id, or null when no layer-shell surface could be created.
  Future<int?> openVolumeOsdSurface({
    required int barViewId,
    required String side,
  }) {
    return _channel.invokeMethod<int>('osdOpen', {
      'barViewId': barViewId,
      'side': side,
    });
  }

  /// Maps a volume OSD surface created with [openVolumeOsdSurface] once its
  /// session is ready to render.
  Future<void> showVolumeOsdSurface({required int viewId}) {
    return _channel.invokeMethod<void>('osdShow', {'viewId': viewId});
  }

  /// Hides a volume OSD surface; the view id is retained for the next change.
  Future<void> closeVolumeOsdSurface({required int viewId}) {
    return _channel.invokeMethod<void>('osdClose', {'viewId': viewId});
  }
}

/// One native strip surface, keyed by ([barId], [connector]). [viewId] is the
/// Flutter view rendering the strip, or -1 while the surface has none.
class StripSurface {
  const StripSurface({
    required this.barId,
    required this.connector,
    required this.viewId,
  });

  final String barId;
  final String connector;
  final int viewId;

  Map<String, Object?> toJson() => {
    'bar_id': barId,
    'connector': connector,
    'view_id': viewId,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is StripSurface &&
            other.barId == barId &&
            other.connector == connector &&
            other.viewId == viewId;
  }

  @override
  int get hashCode => Object.hash(barId, connector, viewId);
}

class LayerOutput {
  const LayerOutput({
    required this.name,
    this.viewId = -1,
    this.x = 0,
    this.y = 0,
    required this.width,
    required this.height,
    this.scale = 1,
  });

  /// Connector name when the host exposes one (`HDMI-A-1`), else the model.
  final String name;

  /// The Flutter view of the layer surface on this output.
  final int viewId;

  /// Logical position in the compositor's global output layout. Captures
  /// outside the bar need this offset because grim takes global coordinates.
  final int x;
  final int y;

  /// Logical size in layer-surface coordinates.
  final int width;
  final int height;

  /// The output's scale factor: the mode the compositor drives is the
  /// logical size times this factor.
  final int scale;

  /// The driven mode as `WIDTHxHEIGHT` in physical pixels.
  String get modeLabel => '${width * scale}×${height * scale}';

  // An output refresh that reports the same geometry is the same output.
  // Equality lets state consumers skip a rebuild when a poll or event
  // publishes an identical list.
  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LayerOutput &&
            other.name == name &&
            other.viewId == viewId &&
            other.x == x &&
            other.y == y &&
            other.width == width &&
            other.height == height &&
            other.scale == scale;
  }

  @override
  int get hashCode => Object.hash(name, viewId, x, y, width, height, scale);
}

/// The outputs that host a strip: every one when the config names no
/// connectors, otherwise the named ones.
List<LayerOutput> hostedOutputs(
  List<LayerOutput> outputs,
  OutputsConfig config,
) {
  return outputs
      .where((output) => config.hosts(output.name))
      .toList(growable: false);
}
