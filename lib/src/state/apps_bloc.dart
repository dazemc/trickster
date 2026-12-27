import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/logging.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/tray_app_match.dart';
import 'package:trickster/src/services/workspaces.dart';

sealed class AppsEvent extends Equatable {
  const AppsEvent();

  @override
  List<Object?> get props => [];
}

class AppsStarted extends AppsEvent {
  const AppsStarted();
}

/// Terminal for this bloc: the catalog is dropped and later lifecycle,
/// configure, and launch events are ignored.
class AppsStopped extends AppsEvent {
  const AppsStopped();
}

class AppsConfigured extends AppsEvent {
  const AppsConfigured(this.pins);

  final List<AppPin> pins;

  @override
  List<Object?> get props => [...pins];
}

class AppsLaunchRequested extends AppsEvent {
  const AppsLaunchRequested(this.pin);

  final AppPin pin;

  @override
  List<Object?> get props => [pin];
}

/// The pin list plus the catalog entries those pins resolve to, in pin order.
/// A pin whose desktop file disappeared stays in [pins] with its cached
/// identity but has no entry in [resolved].
class AppsState extends Equatable {
  const AppsState({
    this.pins = const <AppPin>[],
    this.resolved = const <DesktopApp>[],
  });

  final List<AppPin> pins;
  final List<DesktopApp> resolved;

  @override
  List<Object?> get props => [...pins, ...resolved];

  Map<String, Object?> toJson() => {
    'pins': [for (final pin in pins) pin.toJson()],
    'resolved': [for (final app in resolved) app.toJson()],
  };

  static AppsState fromJson(Map<String, dynamic> json) {
    final pins = AppsOptions.fromJson(<String, dynamic>{
      'pins': json['pins'],
    }).pins;
    final resolved = <DesktopApp>[];
    final value = json['resolved'];
    if (value is List) {
      for (final entry in value) {
        final app = DesktopApp.fromJson(entry);
        if (app != null) {
          resolved.add(app);
        }
      }
    }
    return AppsState(
      pins: pins,
      resolved: List<DesktopApp>.unmodifiable(resolved),
    );
  }
}

/// Owns the pinned launchers and their catalog resolution. The catalog is
/// loaded once per bloc, on the first start or configure event; no timer and
/// no subscription runs afterwards. Launch failures are logged, never thrown.
class AppsBloc extends Bloc<AppsEvent, AppsState> {
  AppsBloc({
    AppCatalog? catalog,
    this._starter,
    AppsState initial = const AppsState(),
    void Function(String message)? log,
  }) : _catalog = catalog ?? AppCatalog(),
       _log = log ?? _stderrLog,
       super(initial) {
    on<AppsStarted>(_onStarted);
    on<AppsStopped>(_onStopped);
    on<AppsConfigured>(_onConfigured);
    on<AppsLaunchRequested>(_onLaunchRequested);
  }

  final AppCatalog _catalog;
  final AppStarter? _starter;
  final void Function(String message) _log;
  Future<List<DesktopApp>>? _apps;
  List<DesktopApp> _catalogApps = const <DesktopApp>[];
  final Map<String, DesktopApp?> _windowMatches = <String, DesktopApp?>{};
  final Map<String, String?> _iconPaths = <String, String?>{};
  final Map<String, String?> _appIdIconPaths = <String, String?>{};
  final Map<String, String?> _pinIconPaths = <String, String?>{};
  var _stopped = false;

  Future<List<DesktopApp>> _load() => _apps ??= _catalog.load().then((apps) {
    _catalogApps = apps;
    _windowMatches.clear();
    return apps;
  });

  /// The catalog entry that best matches [window], using the same matching
  /// rules the launcher uses. Synchronous once the catalog has loaded; null
  /// before that or when no entry matches. Matches are cached per app id and
  /// title so a rebuild does not rescan the catalog for every window.
  DesktopApp? desktopForWindow(WindowInfo window) {
    final key = '${window.appId}\u0000${window.title}';
    if (_windowMatches.containsKey(key)) {
      return _windowMatches[key];
    }
    final app = matchDesktopApp(
      _catalogApps,
      appId: window.appId,
      title: window.title,
    );
    _windowMatches[key] = app;
    return app;
  }

  /// The pin that represents [window], when one is pinned. Falls back to the
  /// pin's cached identity so a vanished desktop file still folds its window
  /// into the pin instead of drawing a second icon.
  AppPin? pinForWindow(WindowInfo window) {
    final desktop = desktopForWindow(window);
    if (desktop != null) {
      for (final pin in state.pins) {
        if (pin.desktopId == desktop.desktopId) {
          return pin;
        }
      }
      return null;
    }
    final identity = normalizeAppIdentity(window.appId);
    if (identity.isEmpty) {
      return null;
    }
    for (final pin in state.pins) {
      if (pin.wmClass.isNotEmpty &&
          normalizeAppIdentity(pin.wmClass) == identity) {
        return pin;
      }
      if (normalizeAppIdentity(_withoutDesktopSuffix(pin.desktopId)) ==
              identity ||
          normalizeAppIdentity(pin.name) == identity) {
        return pin;
      }
    }
    return null;
  }

  /// The catalog entry that best matches [item]'s tray identities using the
  /// same rules the tray/apps dedupe uses. Null until the catalog has loaded
  /// or when nothing matches.
  DesktopApp? desktopForTrayItem(SystemTrayItem item) {
    final identities = trayItemIdentities(item);
    if (identities.isEmpty) {
      return null;
    }
    for (final app in _catalogApps) {
      if (desktopAppMatchesTrayIdentities(app, identities)) {
        return app;
      }
    }
    return null;
  }

  /// The pinned launcher that represents [item], when one matches its tray
  /// identities with the same rules the merged pill uses to hide duplicates.
  AppPin? pinForTrayItem(SystemTrayItem item) {
    final identities = trayItemIdentities(item);
    if (identities.isEmpty) {
      return null;
    }
    for (final pin in state.pins) {
      if (pinMatchesTrayIdentities(pin, identities)) {
        return pin;
      }
    }
    return null;
  }

  /// Resolves the desktop icon for a running window, caching the path per
  /// desktop id. When no entry matches, or the matched entry carries no `Icon`
  /// (or one no theme ships), the compositor class is resolved directly so a
  /// window still paints its own artwork. Null only when nothing is found.
  Future<String?> iconPathForWindow(WindowInfo window) async {
    final desktop = desktopForWindow(window) ?? await _matchAfterLoad(window);
    if (desktop != null) {
      final path = await _desktopIconPath(desktop);
      if (path != null) {
        return path;
      }
    }
    return _iconPathForAppId(window.appId);
  }

  /// The icon for [pin]: the resolved catalog entry first, then the pin's
  /// cached `Icon` name, then the class and desktop id, so a pin whose desktop
  /// file disappeared keeps its artwork. Cached per desktop id.
  Future<String?> iconPathForPin(AppPin pin) async {
    for (final app in state.resolved) {
      if (app.desktopId == pin.desktopId && app.iconPath != null) {
        return app.iconPath;
      }
    }
    if (_pinIconPaths.containsKey(pin.desktopId)) {
      return _pinIconPaths[pin.desktopId];
    }
    String? found;
    if (pin.icon.isNotEmpty) {
      found = await _catalog.icons.resolve(pin.icon);
    }
    if (found == null && pin.wmClass.isNotEmpty) {
      found = await _iconPathForAppId(pin.wmClass);
    }
    found ??= await _iconPathForAppId(_withoutDesktopSuffix(pin.desktopId));
    _pinIconPaths[pin.desktopId] = found;
    return found;
  }

  Future<String?> _desktopIconPath(DesktopApp desktop) async {
    if (_iconPaths.containsKey(desktop.desktopId)) {
      return _iconPaths[desktop.desktopId];
    }
    final path = desktop.iconPath ?? await _catalog.resolveIcon(desktop);
    _iconPaths[desktop.desktopId] = path;
    return path;
  }

  Future<String?> _iconPathForAppId(String appId) async {
    if (_appIdIconPaths.containsKey(appId)) {
      return _appIdIconPaths[appId];
    }
    String? found;
    for (final name in iconNamesForAppId(appId)) {
      found = await _catalog.icons.resolve(name);
      if (found != null) {
        break;
      }
    }
    _appIdIconPaths[appId] = found;
    return found;
  }

  Future<DesktopApp?> _matchAfterLoad(WindowInfo window) async {
    await _load();
    return desktopForWindow(window);
  }

  Future<void> _onStarted(AppsStarted event, Emitter<AppsState> emit) async {
    if (_stopped) {
      return;
    }
    emit(await _resolve(state.pins));
  }

  void _onStopped(AppsStopped event, Emitter<AppsState> emit) {
    _stopped = true;
  }

  Future<void> _onConfigured(
    AppsConfigured event,
    Emitter<AppsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    emit(await _resolve(List<AppPin>.unmodifiable(event.pins)));
  }

  Future<AppsState> _resolve(List<AppPin> pins) async {
    final byId = <String, DesktopApp>{
      for (final app in await _load()) app.desktopId: app,
    };
    final resolved = <DesktopApp>[];
    for (final pin in pins) {
      final app = byId[pin.desktopId];
      if (app == null) {
        continue;
      }
      final iconPath = app.iconPath ?? await _catalog.resolveIcon(app);
      _iconPaths[app.desktopId] = iconPath;
      resolved.add(app.copyWith(iconPath: iconPath));
    }
    return AppsState(
      pins: pins,
      resolved: List<DesktopApp>.unmodifiable(resolved),
    );
  }

  Future<void> _onLaunchRequested(
    AppsLaunchRequested event,
    Emitter<AppsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    try {
      final apps = await _load();
      DesktopApp? target;
      for (final app in apps) {
        if (app.desktopId == event.pin.desktopId) {
          target = app;
          break;
        }
      }
      if (target == null) {
        _log('trickster: ${event.pin.name} is not installed');
        return;
      }
      final launched = await launchDesktopApp(target, starter: _starter);
      if (!launched) {
        _log('trickster: could not launch ${event.pin.name}');
      }
    } on Object catch (error) {
      _log('trickster: could not launch ${event.pin.name}: $error');
    }
  }

  @override
  Future<void> close() async {
    _stopped = true;
    return super.close();
  }
}

String _withoutDesktopSuffix(String value) =>
    value.endsWith('.desktop') ? value.substring(0, value.length - 8) : value;

void _stderrLog(String message) => logError(message);
