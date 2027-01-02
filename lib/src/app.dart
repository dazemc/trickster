import 'dart:async';
import 'dart:io';
import 'dart:ui' show FlutterView, Rect;

import 'package:flutter/foundation.dart'
    show listEquals, setEquals, visibleForTesting;
import 'package:flutter/scheduler.dart' show FrameCallback;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/blur_region.dart';
import 'package:trickster/src/bar/overlay_view.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart'
    show BarDefinition, BarSettings;
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/config/watcher.dart';
import 'package:trickster/src/control/control_handler.dart';
import 'package:trickster/src/control/control_server.dart';
import 'package:trickster/src/layout/shell_keys.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/logging.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/platform/power_settings.dart';
import 'package:trickster/src/services/overlay_coordinator.dart';
import 'package:trickster/src/services/status_notifier.dart'
    show SystemTrayAction;
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/bar_menu_bloc.dart';
import 'package:trickster/src/state/calendar_bloc.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/module_scope.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/tray_menu.dart';
import 'package:trickster/src/state/volume_osd_bloc.dart';
import 'package:trickster/src/state/volume_slider_bloc.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/theme/backdrop_blur.dart';

/// Whether a reload needs the native output enumeration. The first apply
/// establishes surfaces; later applies only need it when the output document
/// changed. Disruptive changes take the recreate path instead.
@visibleForTesting
bool shouldReconcileOutputs({
  required bool firstApply,
  required OutputsConfig previous,
  required OutputsConfig next,
}) => firstApply || previous != next;

/// Merges a reload's documents with the last-good bloc state. A document with
/// a parse error keeps its own last-good state; the other document still
/// applies from the same reload. A corrupt outputs file whose valid `.prev`
/// snapshot was recovered has no outputs error, so the snapshot applies.
/// Effective bars are recomputed from the merged documents and the original
/// `--edge` override, so a reload never loses configured bars or the edge.
@visibleForTesting
RuntimeConfig mergeReloadedConfig({
  required RuntimeConfig loaded,
  required OutputsConfig lastGoodOutputs,
  required BarSettings lastGoodSettings,
}) {
  final outputs = loaded.outputsError == null
      ? loaded.outputs
      : lastGoodOutputs;
  final settings = loaded.settingsError == null
      ? loaded.settings
      : lastGoodSettings;
  return RuntimeConfig(
    paths: loaded.paths,
    session: loaded.session,
    outputs: outputs,
    settings: settings,
    bars: resolveRuntimeBars(settings, outputs, edge: loaded.edgeOverride),
    edgeOverride: loaded.edgeOverride,
    outputsError: loaded.outputsError,
    outputsWarning: loaded.outputsWarning,
    settingsError: loaded.settingsError,
  );
}

/// The diff between the desired strips (active bars × hosted monitors) and
/// the surfaces native currently reports, keyed by (barId, connector).
@visibleForTesting
class StripReconcilePlan {
  const StripReconcilePlan({
    required this.keep,
    required this.destroy,
    required this.create,
  });

  final List<StripSurface> keep;
  final List<StripSurface> destroy;
  final List<({String barId, String connector})> create;
}

@visibleForTesting
StripReconcilePlan planStripReconcile({
  required List<BarDefinition> bars,
  required List<LayerOutput> outputs,
  required List<StripSurface> surfaces,
}) {
  final barsById = <String, BarDefinition>{for (final bar in bars) bar.id: bar};
  final desired = <(String, String), BarDefinition>{};
  for (final bar in bars) {
    if (!bar.active) {
      continue;
    }
    for (final output in outputs) {
      if (bar.hosts(output.name)) {
        desired[(bar.id, output.name)] = bar;
      }
    }
  }
  final liveConnectors = <String>{for (final output in outputs) output.name};
  final seen = <(String, String)>{};
  final keep = <StripSurface>[];
  final destroy = <StripSurface>[];
  for (final surface in surfaces) {
    final key = (surface.barId, surface.connector);
    final bar = barsById[surface.barId];
    final valid = bar != null && bar.active && bar.hosts(surface.connector);
    if (!valid) {
      destroy.add(surface);
      continue;
    }
    if (liveConnectors.contains(surface.connector)) {
      if (!desired.containsKey(key) || !seen.add(key)) {
        destroy.add(surface);
        continue;
      }
      keep.add(surface);
    } else {
      // A detached strip retained for a returning monitor stays until its
      // bar is removed, hidden, or no longer hosts the connector.
      if (!seen.add(key)) {
        destroy.add(surface);
        continue;
      }
      keep.add(surface);
    }
  }
  final create = <({String barId, String connector})>[
    for (final entry in desired.entries)
      if (!seen.contains(entry.key))
        (barId: entry.key.$1, connector: entry.key.$2),
  ];
  return StripReconcilePlan(keep: keep, destroy: destroy, create: create);
}

bool _sessionPlacementChanged(SessionConfig previous, SessionConfig next) =>
    previous.layer != next.layer ||
    previous.namespace != next.namespace ||
    previous.keyboard != next.keyboard;

/// Bars whose own placement changed since the last native sync take the
/// disruptive destroy-before-configure path. Unrelated bars keep their
/// surfaces. A session layer/namespace/keyboard change affects every bar.
@visibleForTesting
Set<String> disruptiveBarIds({
  required List<BarDefinition> previous,
  required SessionConfig previousSession,
  required List<BarDefinition> next,
  required SessionConfig nextSession,
}) {
  if (_sessionPlacementChanged(previousSession, nextSession)) {
    return <String>{
      for (final bar in previous)
        if (bar.active) bar.id,
      for (final bar in next)
        if (bar.active) bar.id,
    };
  }
  final previousById = <String, BarDefinition>{
    for (final bar in previous) bar.id: bar,
  };
  final disruptive = <String>{};
  for (final bar in next) {
    final before = previousById[bar.id];
    if (before == null || !before.active || !bar.active) {
      continue;
    }
    if (before.side != bar.side || before.thickness != bar.thickness) {
      disruptive.add(bar.id);
    }
  }
  return disruptive;
}

class TricksterApp extends StatefulWidget {
  const TricksterApp({
    required this.initial,
    this.layerShell,
    this.settingsTransport,
    @visibleForTesting this.postFrameScheduler,
    @visibleForTesting this.watcherBuilder,
    @visibleForTesting this.controlServerBuilder,
    @visibleForTesting this.contentBuilder,
    super.key,
  });

  final RuntimeConfig initial;
  final LayerShell? layerShell;

  /// The settings transport the control socket serves; main shares the same
  /// instance with the settings store so writes keep one revision line.
  final FileSettingsTransport? settingsTransport;

  @visibleForTesting
  final void Function(FrameCallback callback)? postFrameScheduler;
  @visibleForTesting
  final ConfigWatcher Function({
    required Directory directory,
    required void Function() onChanged,
    bool Function(FileSystemEvent)? include,
  })?
  watcherBuilder;
  @visibleForTesting
  final ControlServer Function({required ControlHandler handler})?
  controlServerBuilder;

  /// Test-only body override, so lifecycle tests do not build the strip's
  /// multi-view tree.
  @visibleForTesting
  final WidgetBuilder? contentBuilder;

  @override
  State<TricksterApp> createState() => _TricksterAppState();
}

/// Runs the post-frame startup seams only while the state is mounted.
///
/// The callback can reach this after `dispose()` cleared the element; the
/// second check catches a dispose that happens during [prepare].
@visibleForTesting
class AppStartupGate {
  const AppStartupGate({
    required this.isMounted,
    required this.prepare,
    required this.startWatcher,
    required this.startControl,
  });

  final bool Function() isMounted;
  final VoidCallback prepare;
  final VoidCallback startWatcher;
  final VoidCallback startControl;

  bool run() {
    if (!isMounted()) {
      return false;
    }
    prepare();
    if (!isMounted()) {
      return false;
    }
    startWatcher();
    startControl();
    return true;
  }
}

/// The settings transition that must reach the wallpaper accent bloc.
///
/// A source or explicit accent-image change starts, stops, or resamples the
/// sampler. Other appearance fields and the accent color never touch it.
@visibleForTesting
bool wallpaperAccentSettingsChanged(BarSettings previous, BarSettings next) =>
    previous.accentSource != next.accentSource ||
    previous.displayAppearance != next.displayAppearance ||
    previous.appearance.accentImage != next.appearance.accentImage;

/// The wallpaper accent event for [settings].
@visibleForTesting
WallpaperAccentEnabled wallpaperAccentSettingsEvent(BarSettings settings) =>
    WallpaperAccentEnabled(
      enabled: settings.usesWallpaperAccent,
      accentImage: settings.appearance.accentImage,
    );

ConfigWatcher _buildConfigWatcher({
  required Directory directory,
  required void Function() onChanged,
  bool Function(FileSystemEvent)? include,
}) {
  return ConfigWatcher(
    directory: directory,
    onChanged: onChanged,
    include: include,
  );
}

ControlServer _buildControlServer({required ControlHandler handler}) {
  return ControlServer(handler: handler);
}

class _TricksterAppState extends State<TricksterApp>
    with WidgetsBindingObserver {
  late final LayerShell _layerShell;
  late final OverlayCoordinator _overlayCoordinator;
  late final TrayMenuBloc _menuBloc;
  late final BarMenuBloc _barMenuBloc;
  late final AppsMenuBloc _appsMenuBloc;
  late final CalendarBloc _calendarBloc;
  late final WeatherForecastBloc _weatherForecastBloc;
  late final VolumeSliderBloc _volumeSliderBloc;
  late final VolumeOsdBloc _volumeOsdBloc;
  late final OverlayTooltipBloc _tooltipBloc;
  late final WallpaperAccentBloc _wallpaperAccent;
  late final FileSettingsTransport _settingsTransport;
  late final OutputsDocumentTransport _outputsTransport;
  ControlServer? _control;
  BuildContext? _moduleContext;
  List<ConfigWatcher> _watchers = const <ConfigWatcher>[];
  List<LayerOutput>? _outputs;
  List<StripSurface>? _stripSurfaces;
  StreamSubscription<void>? _outputsSubscription;
  var _nativeBusy = false;
  RuntimeConfig? _pendingConfig;
  var _reconcileRequested = false;
  late RuntimeConfig _currentConfig;
  List<BarDefinition> _bars = const <BarDefinition>[];
  List<BarDefinition> _syncedBars = const <BarDefinition>[];
  SessionConfig _syncedSession = const SessionConfig();
  var _nativeConfigured = false;
  OutputsConfig _lastOutputs = const OutputsConfig();
  SessionConfig _lastSession = const SessionConfig();
  var _applied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentConfig = widget.initial;
    _bars = widget.initial.bars;
    // Native creates one "default" strip per monitor with the built-in top/32
    // placement before Dart starts; comparing against that makes the first
    // apply reuse it unless its placement differs.
    _syncedBars = <BarDefinition>[
      BarDefinition(
        id: 'default',
        side: SystemBarSide.top,
        thickness: OutputsConfig.defaultThickness,
      ),
    ];
    _layerShell = widget.layerShell ?? LayerShell();
    _outputsSubscription = LayerShell.outputsChanges.listen((_) {
      if (!mounted) {
        return;
      }
      _requestReconcile();
    });
    _overlayCoordinator = OverlayCoordinator();
    _menuBloc = TrayMenuBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
      onUnavailable: (item, position) {
        final context = _moduleContext;
        if (context == null) {
          return;
        }
        unawaited(
          context.read<TrayBloc>().invoke(
            item,
            SystemTrayAction.contextMenu,
            position,
          ),
        );
      },
    );
    _tooltipBloc = OverlayTooltipBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _barMenuBloc = BarMenuBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
      // Forward the bar's effective outputs override so the settings
      // application edits the same document this process read.
      configPath: widget.initial.paths.outputOverride,
    );
    _appsMenuBloc = AppsMenuBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _calendarBloc = CalendarBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _weatherForecastBloc = WeatherForecastBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _volumeSliderBloc = VolumeSliderBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _volumeOsdBloc = VolumeOsdBloc(layerShell: _layerShell);
    _wallpaperAccent = WallpaperAccentBloc(
      outputs: () => _outputs ?? const <LayerOutput>[],
      strip: () {
        for (final bar in _bars) {
          if (bar.active) {
            return (side: bar.side, thickness: bar.thickness);
          }
        }
        return (
          side: SystemBarSide.top,
          thickness: OutputsConfig.defaultThickness,
        );
      },
    );
    _settingsTransport =
        widget.settingsTransport ??
        FileSettingsTransport(File(widget.initial.paths.settings));
    _outputsTransport = FileOutputsTransport(
      File(widget.initial.paths.outputs),
    );
    final schedule =
        widget.postFrameScheduler ??
        (FrameCallback callback) {
          WidgetsBinding.instance.addPostFrameCallback(callback);
        };
    schedule((_) {
      if (!mounted) {
        return;
      }
      _startBackgroundServices();
    });
  }

  /// Runs once after the first frame. The callback can fire after `dispose()`
  /// when the widget is removed before a frame; every seam is guarded so no
  /// watcher or control server is created for a dead state.
  void _startBackgroundServices() {
    AppStartupGate(
      isMounted: () => mounted,
      prepare: () {
        _apply(widget.initial);
        _wallpaperAccent.add(
          wallpaperAccentSettingsEvent(widget.initial.settings),
        );
      },
      startWatcher: () {
        // Watch the settings root and, when an outputs override lives
        // elsewhere, that file's parent too. Settings-save writes outside the
        // root (and hand edits beside an override) still reload the bar.
        final include = configDocumentFilter(
          settings: widget.initial.paths.settings,
          outputs: widget.initial.paths.outputs,
        );
        _watchers = <ConfigWatcher>[
          for (final directory in widget.initial.paths.watchDirectories)
            (widget.watcherBuilder ?? _buildConfigWatcher)(
              directory: directory,
              onChanged: _reload,
              include: include,
            )..start(),
        ];
      },
      startControl: () {
        _control = (widget.controlServerBuilder ?? _buildControlServer)(
          handler: (request) => handleControlRequest(
            context: _moduleContext ?? context,
            settings: _settingsTransport,
            outputs: _outputsTransport,
            reload: _reload,
            request: request,
            bars: () => _bars,
            stripSurfaces: _layerShell.stripSurfaces,
          ),
        );
        unawaited(_control!.start());
      },
    ).run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_outputsSubscription?.cancel());
    for (final watcher in _watchers) {
      unawaited(watcher.dispose());
    }
    unawaited(_control?.dispose());
    unawaited(_menuBloc.close());
    unawaited(_barMenuBloc.close());
    unawaited(_appsMenuBloc.close());
    unawaited(_calendarBloc.close());
    unawaited(_weatherForecastBloc.close());
    unawaited(_volumeSliderBloc.close());
    unawaited(_volumeOsdBloc.close());
    unawaited(_tooltipBloc.close());
    _overlayCoordinator.dispose();
    unawaited(_wallpaperAccent.close());
    super.dispose();
  }

  // The engine adds a FlutterView per layer surface; a view change must
  // rebuild the root so the new surface gets its own strip. A monitor return
  // can reuse an existing view, and a transient monitor can briefly add a
  // view that is later detached, so always re-enumerate the outputs rather
  // than only when the set of bar views changes: the output-to-view map can
  // change without any view id changing.
  @override
  void didChangeMetrics() {
    if (!mounted) {
      return;
    }
    setState(() {});
    // Menu and tooltip surfaces add and remove views too; their remembered
    // views are trimmed to the live set so a reused id never keeps rendering
    // an overlay.
    final liveViewIds = WidgetsBinding.instance.platformDispatcher.views
        .map((view) => view.viewId)
        .toSet();
    _menuBloc.add(TrayMenuViewsRetained(liveViewIds));
    _barMenuBloc.add(BarMenuViewsRetained(liveViewIds));
    _appsMenuBloc.add(AppsMenuViewsRetained(liveViewIds));
    _calendarBloc.add(CalendarViewsRetained(liveViewIds));
    _weatherForecastBloc.add(WeatherForecastViewsRetained(liveViewIds));
    _volumeSliderBloc.add(VolumeSliderViewsRetained(liveViewIds));
    _volumeOsdBloc.add(VolumeOsdViewsRetained(liveViewIds));
    _tooltipBloc.add(OverlayTooltipViewsRetained(liveViewIds));
    _requestReconcile();
  }

  /// Re-reads every config through the watcher's path. Returns null on a
  /// clean apply, or the parse error after keeping last-good state.
  String? _reload() {
    try {
      final loaded = Bootstrap.load(
        paths: widget.initial.paths,
        strict: true,
        edge: widget.initial.edgeOverride,
      );
      // A corrupt document keeps only its own last-good bloc state; the other
      // document still applies from the same reload.
      final merged = mergeReloadedConfig(
        loaded: loaded,
        lastGoodOutputs: context.read<OutputsBloc>().state,
        lastGoodSettings: context.read<SettingsBloc>().state,
      );
      _apply(merged);
      if (merged.outputsWarning case final warning?) {
        logWarn(
          'trickster: outputs.conf invalid ($warning); '
          'using outputs.conf.prev',
        );
      }
      if (!merged.hasErrors) {
        return null;
      }
      final error = merged.errorSummary!;
      logError('trickster: keeping last-good config: $error');
      return error;
    } on Object catch (error) {
      logError('trickster: keeping last-good config: $error');
      return '$error';
    }
  }

  void _apply(RuntimeConfig loaded) {
    context.read<SessionBloc>().add(SessionLoaded(loaded.session));
    context.read<SettingsBloc>().add(SettingsLoaded(loaded.settings));
    final firstApply = !_applied;
    final outputsChanged = shouldReconcileOutputs(
      firstApply: firstApply,
      previous: _lastOutputs,
      next: loaded.outputs,
    );
    final sessionChanged = _sessionPlacementChanged(
      _lastSession,
      loaded.session,
    );
    final barsChanged = !listEquals(loaded.bars, _bars);
    context.read<OutputsBloc>().add(OutputsLoaded(loaded.outputs));
    _lastOutputs = loaded.outputs;
    _lastSession = loaded.session;
    _currentConfig = loaded;
    if (mounted) {
      setState(() => _bars = loaded.bars);
    } else {
      _bars = loaded.bars;
    }
    _applied = true;
    if (firstApply || barsChanged || sessionChanged || outputsChanged) {
      _scheduleApply(loaded);
    }
  }

  /// Queues one serialized native sync. While a sync is in flight only the
  /// latest requested config is kept, so two quick edge/thickness/layer
  /// reloads cannot interleave destroy and configure on the same strip.
  void _scheduleApply(RuntimeConfig loaded) {
    _currentConfig = loaded;
    _pendingConfig = loaded;
    if (_nativeBusy) {
      return;
    }
    unawaited(_drainNative());
  }

  /// Requests a reconcile against fresh outputs and strip surfaces without
  /// re-applying configuration (monitor hotplug, `didChangeMetrics`, or
  /// `outputsChanged`). It shares the serialized native queue with applies.
  void _requestReconcile() {
    _reconcileRequested = true;
    if (_nativeBusy) {
      return;
    }
    unawaited(_drainNative());
  }

  Future<void> _drainNative() async {
    if (_nativeBusy) {
      return;
    }
    _nativeBusy = true;
    try {
      while (mounted && (_pendingConfig != null || _reconcileRequested)) {
        final config = _pendingConfig;
        if (config != null) {
          _pendingConfig = null;
          _reconcileRequested = false;
          await _synchronize(config, configure: true);
        } else {
          _reconcileRequested = false;
          await _synchronize(_currentConfig, configure: false);
        }
      }
    } finally {
      _nativeBusy = false;
    }
  }

  /// Creates, configures, and destroys strip surfaces so exactly every active
  /// bar × hosted monitor carries one, keyed by (barId, connector). A bar
  /// whose own placement changed is destroyed before configureBar recreates
  /// it; unrelated bars keep their surfaces.
  Future<void> _synchronize(
    RuntimeConfig config, {
    required bool configure,
  }) async {
    final outputs = await _layerShell.outputs();
    if (!mounted) {
      return;
    }
    var surfaces = await _layerShell.stripSurfaces();
    if (!mounted) {
      return;
    }
    final previousOutputs = _outputs ?? const <LayerOutput>[];
    final changed = !setEquals(
      outputs.map((output) => output.name).toSet(),
      previousOutputs.map((output) => output.name).toSet(),
    );
    final mappingChanged = !setEquals(
      outputs.map((output) => '${output.name}#${output.viewId}').toSet(),
      previousOutputs
          .map((output) => '${output.name}#${output.viewId}')
          .toSet(),
    );
    if (changed || mappingChanged) {
      logInfo(
        'trickster: outputs '
        '${outputs.map((o) => '${o.name}#${o.viewId}').join(', ')}',
      );
    }
    final applyPlacement = configure || !_nativeConfigured;
    final disruptive = applyPlacement
        ? disruptiveBarIds(
            previous: _syncedBars,
            previousSession: _syncedSession,
            next: config.bars,
            nextSession: config.session,
          )
        : const <String>{};
    final plan = planStripReconcile(
      bars: config.bars,
      outputs: outputs,
      surfaces: surfaces,
    );
    final destroyed = <(String, String, int)>{};
    Future<void> destroy(StripSurface surface) async {
      final key = (surface.barId, surface.connector, surface.viewId);
      if (!destroyed.add(key)) {
        return;
      }
      if (surface.viewId > 0) {
        await _layerShell.destroySurface(viewId: surface.viewId);
      } else if (surface.viewId == 0) {
        await _layerShell.setSurfaceVisible(viewId: 0, visible: false);
      }
    }

    for (final surface in plan.destroy) {
      await destroy(surface);
    }
    final liveConnectors = <String>{for (final output in outputs) output.name};
    for (final surface in surfaces) {
      // A detached strip retained for a returning monitor is unmapped, so
      // applying configureBar to it is safe; only live strips need the
      // destroy-before-recreate path for a new size/edge.
      if (disruptive.contains(surface.barId) &&
          liveConnectors.contains(surface.connector)) {
        await destroy(surface);
      }
    }
    surfaces = <StripSurface>[
      for (final surface in surfaces)
        if (!destroyed.contains((
          surface.barId,
          surface.connector,
          surface.viewId,
        )))
          surface,
    ];
    if (applyPlacement) {
      for (final bar in config.bars) {
        await _layerShell.configureBar(
          barId: bar.id,
          side: bar.side,
          thickness: bar.active ? bar.thickness : 0,
          layer: config.session.layer.name,
          namespace: config.session.namespace,
          keyboard: config.session.keyboard.wire,
        );
      }
      _syncedBars = config.bars;
      _syncedSession = config.session;
      _nativeConfigured = true;
    }
    final afterDestroy = planStripReconcile(
      bars: config.bars,
      outputs: outputs,
      surfaces: surfaces,
    );
    final nextSurfaces = <StripSurface>[...surfaces];
    for (final request in afterDestroy.create) {
      final viewId = await _layerShell.createSurface(
        barId: request.barId,
        connector: request.connector,
      );
      if (viewId >= 0) {
        nextSurfaces.add(
          StripSurface(
            barId: request.barId,
            connector: request.connector,
            viewId: viewId,
          ),
        );
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _outputs = outputs;
      _stripSurfaces = List<StripSurface>.unmodifiable(nextSurfaces);
    });
    if (changed) {
      // A new display set resamples screencopy accents.
      _wallpaperAccent.add(const WallpaperAccentSampleRequested());
    }
  }

  bool _isOverlayView(int viewId) =>
      _menuBloc.state.isMenuView(viewId) ||
      _barMenuBloc.state.isBarMenuView(viewId) ||
      _appsMenuBloc.state.isAppsMenuView(viewId) ||
      _calendarBloc.state.isCalendarView(viewId) ||
      _weatherForecastBloc.state.isForecastView(viewId) ||
      _volumeSliderBloc.state.isSliderView(viewId) ||
      _volumeOsdBloc.state.isOsdView(viewId) ||
      _tooltipBloc.state.isTooltipView(viewId);

  /// What one Flutter view hosts after the surface enumeration lands, or the
  /// first active bar as a startup fallback before native strips are listed.
  ({String? output, BarDefinition? bar})? _viewSpec(
    int viewId, {
    required Map<int, StripSurface> surfaceByView,
    required Map<String, BarDefinition> barsById,
    required Set<String>? liveConnectors,
    required BarDefinition? fallbackBar,
  }) {
    if (_isOverlayView(viewId)) {
      return (output: null, bar: null);
    }
    if (_stripSurfaces == null) {
      return fallbackBar == null ? null : (output: null, bar: fallbackBar);
    }
    final surface = surfaceByView[viewId];
    if (surface == null) {
      return null;
    }
    final bar = barsById[surface.barId];
    if (bar == null || !bar.active) {
      return null;
    }
    if (liveConnectors != null && !liveConnectors.contains(surface.connector)) {
      return null;
    }
    return (output: surface.connector, bar: bar);
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.contentBuilder;
    if (content != null) {
      return content(context);
    }
    final locale = context.select((SettingsBloc bloc) => bloc.state.locale);
    return BlocListener<SettingsBloc, BarSettings>(
      listenWhen: wallpaperAccentSettingsChanged,
      listener: (context, settings) =>
          _wallpaperAccent.add(wallpaperAccentSettingsEvent(settings)),
      child: BlocProvider.value(
        value: _wallpaperAccent,
        child: TricksterLocalizationScope(
          locale: localeFromTag(locale),
          child: BlocBuilder<OutputsBloc, OutputsConfig>(
            builder: (context, _) {
              final views = WidgetsBinding.instance.platformDispatcher.views;
              // One View per layer surface, all sharing this single engine and
              // the module blocs above the collection. A menu lives on its own
              // fullscreen overlay surface, so the strip surface never resizes.
              final blur =
                  context.select((CapabilitiesBloc bloc) => bloc.state.blur) &&
                  context.select(
                    (SettingsBloc bloc) => bloc.state.appearance.blur,
                  );
              final surfaces = _stripSurfaces;
              final surfaceByView = <int, StripSurface>{
                for (final surface in surfaces ?? const <StripSurface>[])
                  if (surface.viewId >= 0) surface.viewId: surface,
              };
              final barsById = <String, BarDefinition>{
                for (final bar in _bars) bar.id: bar,
              };
              final liveConnectors = _outputs == null
                  ? null
                  : <String>{for (final output in _outputs!) output.name};
              BarDefinition? fallbackBar;
              for (final bar in _bars) {
                if (bar.active) {
                  fallbackBar = bar;
                  break;
                }
              }
              // `bars: []` (or one hidden legacy bar) renders no strip views.
              final hasActiveBar = fallbackBar != null;
              return BlocProvider<TrayMenuBloc>.value(
                value: _menuBloc,
                child: BlocProvider<BarMenuBloc>.value(
                  value: _barMenuBloc,
                  child: BlocProvider<CalendarBloc>.value(
                    value: _calendarBloc,
                    child: BlocProvider<WeatherForecastBloc>.value(
                      value: _weatherForecastBloc,
                      child: BlocProvider<VolumeSliderBloc>.value(
                        value: _volumeSliderBloc,
                        child: BlocProvider<OverlayTooltipBloc>.value(
                          value: _tooltipBloc,
                          child: BlocProvider<VolumeOsdBloc>.value(
                            value: _volumeOsdBloc,
                            child: BlocProvider<AppsMenuBloc>.value(
                              value: _appsMenuBloc,
                              child: ModuleScope(
                                // The control status handler needs a context below the
                                // module providers to read their states.
                                child: Builder(
                                  builder: (context) {
                                    _moduleContext = context;
                                    return ViewCollection(
                                      views: hasActiveBar
                                          ? <Widget>[
                                              for (final view in views)
                                                if (_viewSpec(
                                                      view.viewId,
                                                      surfaceByView:
                                                          surfaceByView,
                                                      barsById: barsById,
                                                      liveConnectors:
                                                          liveConnectors,
                                                      fallbackBar: fallbackBar,
                                                    )
                                                    case final spec?)
                                                  _ViewSurface(
                                                    key: ValueKey<int>(
                                                      view.viewId,
                                                    ),
                                                    view: view,
                                                    layerShell: _layerShell,
                                                    blur: blur,
                                                    output: spec.output,
                                                    bar: spec.bar,
                                                  ),
                                            ]
                                          : const <Widget>[],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One output's surface: an [Overlay] so shelf overlays can render above the
/// strip, with either the strip or a tray menu as its single entry.
class _ViewSurface extends StatefulWidget {
  const _ViewSurface({
    required this.view,
    required this.layerShell,
    required this.blur,
    required this.output,
    required this.bar,
    super.key,
  });

  final FlutterView view;
  final LayerShell layerShell;
  final bool blur;
  final String? output;
  final BarDefinition? bar;

  @override
  State<_ViewSurface> createState() => _ViewSurfaceState();
}

class _ViewSurfaceState extends State<_ViewSurface> {
  BlurRegionController? _blurRegions;

  @override
  void initState() {
    super.initState();
    _syncBlur();
  }

  @override
  void didUpdateWidget(covariant _ViewSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blur != widget.blur) {
      _syncBlur();
    }
    if (oldWidget.bar != widget.bar || oldWidget.output != widget.output) {
      _entry.markNeedsBuild();
    }
  }

  /// Whether this surface hosts an overlay instead of the strip.
  bool get _isOverlayView {
    return context.read<TrayMenuBloc>().state.isMenuView(widget.view.viewId) ||
        context.read<BarMenuBloc>().state.isBarMenuView(widget.view.viewId) ||
        context.read<AppsMenuBloc>().state.isAppsMenuView(widget.view.viewId) ||
        context.read<CalendarBloc>().state.isCalendarView(widget.view.viewId) ||
        context.read<WeatherForecastBloc>().state.isForecastView(
          widget.view.viewId,
        ) ||
        context.read<VolumeSliderBloc>().state.isSliderView(
          widget.view.viewId,
        ) ||
        context.read<VolumeOsdBloc>().state.isOsdView(widget.view.viewId) ||
        context.read<OverlayTooltipBloc>().state.isTooltipView(
          widget.view.viewId,
        );
  }

  void _syncBlur() {
    // Backdrop blur belongs to the strip only: overlay surfaces composite
    // their own glass and an effect on a hidden overlay black-screens it.
    if (_isOverlayView) {
      return;
    }
    if (widget.blur) {
      _blurRegions ??= BlurRegionController(
        onRegions: (regions) => unawaited(
          widget.layerShell.setBlurRegions(
            viewId: widget.view.viewId,
            regions: regions,
          ),
        ),
      );
      _blurRegions!.resend();
      _entry.markNeedsBuild();
      return;
    }
    if (_blurRegions == null) {
      return;
    }
    _blurRegions!.dispose();
    _blurRegions = null;
    _entry.markNeedsBuild();
    unawaited(
      widget.layerShell.setBlurRegions(
        viewId: widget.view.viewId,
        regions: const <Rect>[],
      ),
    );
  }

  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => OverlayViewSlot(
      viewId: widget.view.viewId,
      strip: (context) => BlurRegionScope(
        controller: _blurRegions,
        child: _BarSurface(output: widget.output, bar: widget.bar),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // The View starts the render zone; MediaQuery is required by Material
    // menus (and gives each surface its own metrics); TapRegionSurface lets
    // menu panels observe outside taps.
    // No WidgetsApp above the bar, so install the standard shell keymap by
    // hand: Tab and arrow traversal, Enter/Space activation, Escape dismissal.
    return View(
      view: widget.view,
      child: MediaQuery.fromView(
        view: widget.view,
        child: Shortcuts(
          shortcuts: shellShortcuts,
          child: Actions(
            actions: WidgetsApp.defaultActions,
            // Autofocus gives the view a key target, so Tab reaches the
            // shortcut map instead of dying on the root scope.
            child: FocusScope(
              autofocus: true,
              child: TapRegionSurface(child: Overlay(initialEntries: [_entry])),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _blurRegions?.dispose();
    _entry.dispose();
    super.dispose();
  }
}

class _BarSurface extends StatelessWidget {
  const _BarSurface({required this.output, required this.bar});

  final String? output;
  final BarDefinition? bar;

  @override
  Widget build(BuildContext context) {
    final stripBar = bar;
    if (stripBar == null) {
      return const SizedBox.shrink();
    }
    final blur =
        context.select((CapabilitiesBloc bloc) => bloc.state.blur) &&
        context.select((SettingsBloc bloc) => bloc.state.appearance.blur);
    return BackdropBlur(
      enabled: blur,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          // A scrolled pill translates a cached layer instead of repainting;
          // re-query the live rects so its blur follows.
          if (notification is ScrollUpdateNotification) {
            BlurRegionScope.maybeOf(context)?.resend();
          }
          return false;
        },
        child: TricksterBarStrip(
          side: stripBar.side,
          thickness: stripBar.thickness,
          output: output,
          definition: stripBar,
          onOpenPowerSettings: openPowerSettings,
        ),
      ),
    );
  }
}
