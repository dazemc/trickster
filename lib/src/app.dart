import 'dart:async';
import 'dart:io';
import 'dart:ui' show FlutterView, Rect;

import 'package:flutter/foundation.dart' show setEquals, visibleForTesting;
import 'package:flutter/scheduler.dart' show FrameCallback;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/blur_region.dart';
import 'package:trickster/src/bar/overlay_view.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart' show BarSettings;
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
@visibleForTesting
RuntimeConfig mergeReloadedConfig({
  required RuntimeConfig loaded,
  required OutputsConfig lastGoodOutputs,
  required BarSettings lastGoodSettings,
}) {
  return RuntimeConfig(
    paths: loaded.paths,
    session: loaded.session,
    outputs: loaded.outputsError == null ? loaded.outputs : lastGoodOutputs,
    settings: loaded.settingsError == null ? loaded.settings : lastGoodSettings,
    outputsError: loaded.outputsError,
    outputsWarning: loaded.outputsWarning,
    settingsError: loaded.settingsError,
  );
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
  final Set<int> _hiddenSurfaces = <int>{};
  Set<int> _lastBarViews = const <int>{};
  var _reconciling = false;
  var _reconcileAgain = false;
  var _recreating = false;
  RuntimeConfig? _recreatePending;
  OutputsConfig _lastOutputs = const OutputsConfig();
  SessionConfig _lastSession = const SessionConfig();
  var _applied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _layerShell = widget.layerShell ?? LayerShell();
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
    _volumeSliderBloc = VolumeSliderBloc(
      layerShell: _layerShell,
      coordinator: _overlayCoordinator,
    );
    _volumeOsdBloc = VolumeOsdBloc(layerShell: _layerShell);
    _wallpaperAccent = WallpaperAccentBloc(
      outputs: () => _outputs ?? const <LayerOutput>[],
      strip: () => (side: _lastOutputs.side, thickness: _lastOutputs.thickness),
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
          ),
        );
        unawaited(_control!.start());
      },
    ).run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final watcher in _watchers) {
      unawaited(watcher.dispose());
    }
    unawaited(_control?.dispose());
    unawaited(_menuBloc.close());
    unawaited(_barMenuBloc.close());
    unawaited(_appsMenuBloc.close());
    unawaited(_calendarBloc.close());
    unawaited(_volumeSliderBloc.close());
    unawaited(_volumeOsdBloc.close());
    unawaited(_tooltipBloc.close());
    _overlayCoordinator.dispose();
    unawaited(_wallpaperAccent.close());
    super.dispose();
  }

  // The engine adds a FlutterView per layer surface; a view change must
  // rebuild the root so the new surface gets its own strip.
  @override
  void didChangeMetrics() {
    if (!mounted) {
      return;
    }
    setState(() {});
    // Menu and tooltip surfaces add and remove views too; only bar-view
    // changes matter. Their remembered views are trimmed to the live set so
    // a reused id never keeps rendering an overlay.
    final liveViewIds = WidgetsBinding.instance.platformDispatcher.views
        .map((view) => view.viewId)
        .toSet();
    _menuBloc.add(TrayMenuViewsRetained(liveViewIds));
    _barMenuBloc.add(BarMenuViewsRetained(liveViewIds));
    _appsMenuBloc.add(AppsMenuViewsRetained(liveViewIds));
    _calendarBloc.add(CalendarViewsRetained(liveViewIds));
    _volumeSliderBloc.add(VolumeSliderViewsRetained(liveViewIds));
    _volumeOsdBloc.add(VolumeOsdViewsRetained(liveViewIds));
    _tooltipBloc.add(OverlayTooltipViewsRetained(liveViewIds));
    final barViews = liveViewIds
        .where(
          (viewId) =>
              !_menuBloc.state.isMenuView(viewId) &&
              !_barMenuBloc.state.isBarMenuView(viewId) &&
              !_appsMenuBloc.state.isAppsMenuView(viewId) &&
              !_calendarBloc.state.isCalendarView(viewId) &&
              !_volumeSliderBloc.state.isSliderView(viewId) &&
              !_volumeOsdBloc.state.isOsdView(viewId) &&
              !_tooltipBloc.state.isTooltipView(viewId),
        )
        .toSet();
    if (!setEquals(barViews, _lastBarViews)) {
      _lastBarViews = barViews;
      unawaited(_reconcileOutputs(context.read<OutputsBloc>().state));
    }
  }

  /// Re-reads every config through the watcher's path. Returns null on a
  /// clean apply, or the parse error after keeping last-good state.
  String? _reload() {
    try {
      final loaded = Bootstrap.load(paths: widget.initial.paths, strict: true);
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
    final sessionChanged =
        loaded.session.layer != _lastSession.layer ||
        loaded.session.namespace != _lastSession.namespace ||
        loaded.session.keyboard != _lastSession.keyboard;
    final disruptive =
        loaded.outputs.side != _lastOutputs.side ||
        loaded.outputs.thickness != _lastOutputs.thickness ||
        sessionChanged;
    context.read<OutputsBloc>().add(OutputsLoaded(loaded.outputs));
    _lastOutputs = loaded.outputs;
    _lastSession = loaded.session;
    _applied = true;
    if (disruptive) {
      _requestRecreate(loaded);
    } else if (outputsChanged) {
      unawaited(_reconcileOutputs(loaded.outputs));
    }
  }

  /// Serializes disruptive surface recreation. While one run is in flight only
  /// the latest requested config is kept, so two quick edge/thickness/layer
  /// reloads cannot interleave destroy and configure on the same strip. This
  /// mirrors [_reconcileOutputs]: the in-flight run finishes, then the newest
  /// config runs once.
  void _requestRecreate(RuntimeConfig loaded) {
    if (_recreating) {
      _recreatePending = loaded;
      return;
    }
    _recreatePending = null;
    unawaited(_recreateSurfaces(loaded));
  }

  /// Rebuilds every strip for a disruptive change (edge, thickness, layer,
  /// keyboard). Strips are destroyed before replacements are created: the
  /// engine survives on its bootstrap view, and two mapped strips on one
  /// monitor would make GTK abort waiting for a frame of the new size.
  Future<void> _recreateSurfaces(RuntimeConfig loaded) async {
    _recreating = true;
    try {
      var next = loaded;
      while (true) {
        // Destroy first: applying a new size to mapped strips makes GTK wait
        // for a frame of the new size while Flutter still renders the old one,
        // which aborts. The engine survives on its bootstrap view.
        final outputs = await _layerShell.outputs();
        for (final output in outputs) {
          if (output.viewId > 0) {
            _hiddenSurfaces.remove(output.viewId);
            await _layerShell.destroySurface(viewId: output.viewId);
          }
        }
        await _layerShell.configure(
          outputs: next.outputs,
          session: next.session,
        );
        await _reconcileOutputs(next.outputs);
        final pending = _recreatePending;
        _recreatePending = null;
        if (pending == null || !mounted) {
          return;
        }
        next = pending;
      }
    } finally {
      _recreating = false;
    }
  }

  /// Creates, hides, or destroys strip surfaces so exactly the hosted
  /// outputs carry one, following monitor hotplug and connector changes.
  Future<void> _reconcileOutputs(OutputsConfig config) async {
    if (_reconciling) {
      _reconcileAgain = true;
      return;
    }
    _reconciling = true;
    try {
      do {
        _reconcileAgain = false;
        final outputs = await _layerShell.outputs();
        if (!mounted) {
          return;
        }
        final changed = !setEquals(
          outputs.map((output) => output.name).toSet(),
          (_outputs ?? const <LayerOutput>[])
              .map((output) => output.name)
              .toSet(),
        );
        setState(() => _outputs = outputs);
        if (changed) {
          // A new display set resamples screencopy accents.
          _wallpaperAccent.add(const WallpaperAccentSampleRequested());
        }
        for (final output in outputs) {
          if (config.hosts(output.name)) {
            if (output.viewId < 0) {
              await _layerShell.createSurface(connector: output.name);
            } else if (_hiddenSurfaces.remove(output.viewId)) {
              await _layerShell.setSurfaceVisible(
                viewId: output.viewId,
                visible: true,
              );
            }
          } else if (output.viewId == 0) {
            if (_hiddenSurfaces.add(0)) {
              await _layerShell.setSurfaceVisible(viewId: 0, visible: false);
            }
          } else if (output.viewId > 0) {
            await _layerShell.destroySurface(viewId: output.viewId);
          }
        }
      } while (_reconcileAgain && mounted);
    } finally {
      _reconciling = false;
    }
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
            builder: (context, outputs) {
              final views = WidgetsBinding.instance.platformDispatcher.views;
              // One View per layer surface, all sharing this single engine and
              // the module blocs above the collection. A menu lives on its own
              // fullscreen overlay surface, so the strip surface never resizes.
              final blur =
                  context.select((CapabilitiesBloc bloc) => bloc.state.blur) &&
                  context.select(
                    (SettingsBloc bloc) => bloc.state.appearance.blur,
                  );
              // Null until the native enumeration lands: show every strip in the
              // meantime rather than flashing an empty desktop. Overlay surfaces
              // (menus, tooltips) belong to no output's strip, so they are always
              // attached once the engine adds their views.
              final hostedViewIds = _outputs == null
                  ? null
                  : <int>{
                      for (final output in hostedOutputs(_outputs!, outputs))
                        output.viewId,
                      for (final view in views)
                        if (_menuBloc.state.isMenuView(view.viewId) ||
                            _barMenuBloc.state.isBarMenuView(view.viewId) ||
                            _appsMenuBloc.state.isAppsMenuView(view.viewId) ||
                            _calendarBloc.state.isCalendarView(view.viewId) ||
                            _volumeSliderBloc.state.isSliderView(view.viewId) ||
                            _volumeOsdBloc.state.isOsdView(view.viewId) ||
                            _tooltipBloc.state.isTooltipView(view.viewId))
                          view.viewId,
                    };
              final viewOutputs = <int, String>{
                for (final output in _outputs ?? const <LayerOutput>[])
                  if (output.viewId >= 0) output.viewId: output.name,
              };
              return BlocProvider<TrayMenuBloc>.value(
                value: _menuBloc,
                child: BlocProvider<BarMenuBloc>.value(
                  value: _barMenuBloc,
                  child: BlocProvider<CalendarBloc>.value(
                    value: _calendarBloc,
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
                                    views: outputs.active
                                        ? <Widget>[
                                            for (final view in views)
                                              if (hostedViewIds == null ||
                                                  hostedViewIds.contains(
                                                    view.viewId,
                                                  ))
                                                _ViewSurface(
                                                  key: ValueKey<int>(
                                                    view.viewId,
                                                  ),
                                                  view: view,
                                                  layerShell: _layerShell,
                                                  blur: blur,
                                                  output:
                                                      viewOutputs[view.viewId],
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
    super.key,
  });

  final FlutterView view;
  final LayerShell layerShell;
  final bool blur;
  final String? output;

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
  }

  /// Whether this surface hosts an overlay instead of the strip.
  bool get _isOverlayView {
    return context.read<TrayMenuBloc>().state.isMenuView(widget.view.viewId) ||
        context.read<BarMenuBloc>().state.isBarMenuView(widget.view.viewId) ||
        context.read<AppsMenuBloc>().state.isAppsMenuView(widget.view.viewId) ||
        context.read<CalendarBloc>().state.isCalendarView(widget.view.viewId) ||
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
        child: _BarSurface(output: widget.output),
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
  const _BarSurface({required this.output});

  final String? output;

  @override
  Widget build(BuildContext context) {
    final layout = context.watch<OutputsBloc>().state;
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
          side: layout.side,
          thickness: layout.thickness,
          output: output,
          onOpenPowerSettings: openPowerSettings,
        ),
      ),
    );
  }
}
