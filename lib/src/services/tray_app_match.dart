import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/status_notifier_models.dart';

/// Minimum normalized identity length for a containment match between a tray
/// item and an app. Short generic names must match exactly, so a tray item
/// titled `App` never swallows an unrelated `AppImage` pin.
const int minTrayAppContainmentLength = 4;

const String _sniIdPrefix = 'status-notifier:';
final RegExp _numericIdentity = RegExp(r'^\d+(\.\d+)*$');

/// The normalized identities a tray item advertises for app deduplication:
/// its title, icon name, and the non-unique parts of its StatusNotifier id.
///
/// A D-Bus unique bus name such as `:1.23` is ignored, as are the protocol
/// wrapper and object path. Well-known bus-name segments survive (`org` is
/// noise, `qBittorrent` is not), and generic `StatusNotifierItem` plumbing is
/// dropped so Qt's numeric bus suffix cannot become an app identity.
Set<String> trayItemIdentities(SystemTrayItem item) {
  final identities = <String>{};
  void add(String value) {
    final normalized = normalizeAppIdentity(value);
    if (normalized.isNotEmpty) {
      identities.add(normalized);
    }
  }

  add(item.title);
  add(item.iconName);
  for (final part in _trayIdIdentityParts(item.id)) {
    add(part);
  }
  return identities;
}

Iterable<String> _trayIdIdentityParts(String id) sync* {
  var value = id.trim();
  if (value.isEmpty) {
    return;
  }
  if (value.startsWith(_sniIdPrefix)) {
    value = value.substring(_sniIdPrefix.length);
  }
  // The object path starts at `:/`; nothing after it identifies the app.
  final pathStart = value.indexOf(':/');
  if (pathStart >= 0) {
    value = value.substring(0, pathStart);
  }
  for (final raw in value.split(RegExp(r'[:/]'))) {
    final part = raw.trim();
    if (part.isEmpty || part.startsWith(':')) {
      continue;
    }
    if (_numericIdentity.hasMatch(part)) {
      continue;
    }
    if (normalizeAppIdentity(part).contains('statusnotifier')) {
      continue;
    }
    yield part;
    final dotParts = part.split('.');
    if (dotParts.length > 1) {
      for (final segment in dotParts.skip(1)) {
        if (segment.isEmpty ||
            normalizeAppIdentity(segment).contains('statusnotifier')) {
          continue;
        }
        yield segment;
      }
    }
  }
}

/// True when any app identity matches one of [trayIdentities]: normalized
/// exact equality, or containment where both normalized strings are at least
/// [minTrayAppContainmentLength] characters. Self-identities are normalized
/// inside this function, and the tray side wins on a match.
bool appMatchesTrayIdentities(
  Iterable<String> appIdentities,
  Set<String> trayIdentities,
) {
  for (final raw in appIdentities) {
    final app = normalizeAppIdentity(raw);
    if (app.isEmpty) {
      continue;
    }
    for (final tray in trayIdentities) {
      if (app == tray) {
        return true;
      }
      if (app.length >= minTrayAppContainmentLength &&
          tray.length >= minTrayAppContainmentLength &&
          (app.contains(tray) || tray.contains(app))) {
        return true;
      }
    }
  }
  return false;
}

/// The desktop-file id without a directory or `.desktop` suffix, as stored in
/// pins and matched against tray identities.
String desktopIdBase(String desktopId) {
  final slash = desktopId.lastIndexOf('/');
  final base = slash < 0 ? desktopId : desktopId.substring(slash + 1);
  return base.endsWith('.desktop')
      ? base.substring(0, base.length - '.desktop'.length)
      : base;
}

/// The cached identities an [AppPin] exposes to tray matching: its desktop-id
/// base, cached display name, and `wm_class` when present.
Set<String> pinTrayIdentities(AppPin pin) {
  final identities = <String>{desktopIdBase(pin.desktopId), pin.name};
  if (pin.wmClass.isNotEmpty) {
    identities.add(pin.wmClass);
  }
  return identities;
}

/// The identities a desktop entry exposes to tray matching: its full desktop
/// id, basename, name, and `StartupWMClass` when declared.
Set<String> desktopAppTrayIdentities(DesktopApp app) {
  final identities = <String>{
    app.desktopId,
    desktopIdBase(app.desktopId),
    app.name,
  };
  final wmClass = app.wmClass;
  if (wmClass != null && wmClass.isNotEmpty) {
    identities.add(wmClass);
  }
  return identities;
}

/// True when [pin] represents the same app as one of [trayIdentities].
bool pinMatchesTrayIdentities(AppPin pin, Set<String> trayIdentities) =>
    appMatchesTrayIdentities(pinTrayIdentities(pin), trayIdentities);

/// True when [app] represents the same app as one of [trayIdentities].
bool desktopAppMatchesTrayIdentities(
  DesktopApp app,
  Set<String> trayIdentities,
) => appMatchesTrayIdentities(desktopAppTrayIdentities(app), trayIdentities);
