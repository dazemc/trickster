import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart'
    show InkWell, Material, MaterialType, NoSplash, SystemMouseCursors;

import 'package:trickster/src/bar/apps_menu.dart';
import 'package:trickster/src/bar/flow.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/tray.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/pip_artwork.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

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

Set<String> _pinTrayIdentities(AppPin pin) => <String>{
  _desktopIdBase(pin.desktopId),
  pin.name,
  if (pin.wmClass.isNotEmpty) pin.wmClass,
};

Set<String> _windowTrayIdentities(WindowInfo window, DesktopApp? desktop) {
  return <String>{
    window.appId,
    if (desktop != null) ...[
      desktop.desktopId,
      _desktopIdBase(desktop.desktopId),
      desktop.name,
      if (desktop.wmClass != null && desktop.wmClass!.isNotEmpty)
        desktop.wmClass!,
    ],
  };
}

String _desktopIdBase(String desktopId) {
  final slash = desktopId.lastIndexOf('/');
  final base = slash < 0 ? desktopId : desktopId.substring(slash + 1);
  return base.endsWith('.desktop')
      ? base.substring(0, base.length - '.desktop'.length)
      : base;
}

/// Key on the divider between the system-tray and pinned-app segments.
const Key appsTrayDividerKey = ValueKey<String>('apps-tray-divider');

/// Key on the divider between the pinned-app and running-window segments.
const Key appsPinsDividerKey = ValueKey<String>('apps-pins-divider');

/// The segments of the tray/apps cluster. Pinned icons are idle-only; every
/// running window is in [runningWindows], including windows belonging to a
/// pinned app. Tray items win over both app sections.
class AppsTraySegments {
  const AppsTraySegments({
    this.trayItems = const <SystemTrayItem>[],
    this.idlePins = const <AppPin>[],
    this.runningWindows = const <WindowInfo>[],
  });

  final List<SystemTrayItem> trayItems;
  final List<AppPin> idlePins;
  final List<WindowInfo> runningWindows;

  bool get hasTray => trayItems.isNotEmpty;
  bool get hasIdlePins => idlePins.isNotEmpty;
  bool get hasRunningWindows => runningWindows.isNotEmpty;
  bool get isEmpty => !hasTray && !hasIdlePins && !hasRunningWindows;
}

/// Splits tray items, configured pins, and running windows into the pill's
/// three segments.
///
/// A pin is idle unless one of its windows is open; a running pin is hidden
/// from the idle segment and its windows show in the running segment. A tray
/// item representing an app hides both that app's pin and its running
/// windows, so the tray icon is the single representative.
AppsTraySegments resolveAppsTraySegments({
  required List<SystemTrayItem> trayItems,
  required AppsState apps,
  required WindowsState windows,
  required AppPin? Function(WindowInfo window) pinForWindow,
  required DesktopApp? Function(WindowInfo window) desktopForWindow,
}) {
  final trayIdentities = <String>{
    for (final item in trayItems) ...trayItemIdentities(item),
  };
  final hiddenPins = <String>{
    for (final pin in apps.pins)
      if (trayIdentities.isNotEmpty &&
          appMatchesTrayIdentities(_pinTrayIdentities(pin), trayIdentities))
        pin.desktopId,
  };
  final candidates = <(WindowInfo, AppPin?)>[];
  for (final window in windows.windows) {
    final pin = pinForWindow(window);
    final matchesTray =
        trayIdentities.isNotEmpty &&
        appMatchesTrayIdentities(
          _windowTrayIdentities(window, desktopForWindow(window)),
          trayIdentities,
        );
    if (matchesTray) {
      if (pin != null) {
        hiddenPins.add(pin.desktopId);
      }
      continue;
    }
    if (pin != null && hiddenPins.contains(pin.desktopId)) {
      continue;
    }
    candidates.add((window, pin));
  }
  final runningPins = <String>{};
  final runningWindows = <WindowInfo>[];
  for (final (window, pin) in candidates) {
    if (pin != null && hiddenPins.contains(pin.desktopId)) {
      continue;
    }
    if (pin != null) {
      runningPins.add(pin.desktopId);
    }
    runningWindows.add(window);
  }
  final idlePins = <AppPin>[
    for (final pin in apps.pins)
      if (!hiddenPins.contains(pin.desktopId) &&
          !runningPins.contains(pin.desktopId))
        pin,
  ];
  return AppsTraySegments(
    trayItems: List<SystemTrayItem>.unmodifiable(trayItems),
    idlePins: List<AppPin>.unmodifiable(idlePins),
    runningWindows: List<WindowInfo>.unmodifiable(runningWindows),
  );
}

/// Builds the idle pinned-launcher cells: click launches, right-click opens
/// the pin menu (Launch, Unpin).
List<Widget> _buildPinCells(
  BuildContext context, {
  required WallpaperAccent accent,
  required List<AppPin> pins,
  required Map<String, DesktopApp> resolved,
  required SystemBarSide side,
  required double thickness,
  required PipArtworkCache cache,
}) {
  final bloc = context.read<AppsBloc>();
  final l10n = context.l10n;
  return <Widget>[
    for (final pin in pins)
      _AppCell(
        key: ValueKey<String>('apps-pin-${pin.desktopId}'),
        accent: accent,
        label: l10n.appsPinTooltipIdle(pin.name),
        icon: _AppIcon(
          path: resolved[pin.desktopId]?.iconPath,
          resolve: () => bloc.iconPathForPin(pin),
          token: 'pin:${pin.desktopId}:${resolved[pin.desktopId]?.iconPath}',
          cache: cache,
          dimension: AppsPill._iconExtent,
          fallback: _fallbackGlyph(),
        ),
        onTap: () => context.read<AppsBloc>().add(AppsLaunchRequested(pin)),
        onSecondaryTap: (position) => openAppsMenu(
          context: context,
          target: AppsMenuPinTarget(pin),
          accent: accent,
          click: position,
          side: side,
          thickness: thickness,
        ),
      ),
  ];
}

/// Builds the running-window cells: click focuses, right-click opens the
/// window's apps menu (Close, Send to workspace, Pin to bar).
List<Widget> _buildWindowCells(
  BuildContext context, {
  required WallpaperAccent accent,
  required List<WindowInfo> windows,
  required SystemBarSide side,
  required double thickness,
  required PipArtworkCache cache,
}) {
  final bloc = context.read<AppsBloc>();
  final l10n = context.l10n;
  return <Widget>[
    for (final window in windows)
      Builder(
        builder: (context) {
          final desktop = bloc.desktopForWindow(window);
          final workspace = window.workspaceName.isEmpty
              ? window.workspaceId
              : window.workspaceName;
          final title = window.title.isEmpty ? window.appId : window.title;
          return _AppCell(
            key: ValueKey<String>('apps-window-${window.id}'),
            accent: accent,
            label: l10n.appsWindowTooltip(title, workspace),
            icon: _AppIcon(
              path: desktop?.iconPath,
              resolve: () => bloc.iconPathForWindow(window),
              token: 'window:${window.id}:${desktop?.desktopId ?? ''}',
              cache: cache,
              dimension: AppsPill._iconExtent,
              fallback: _fallbackGlyph(),
            ),
            onTap: () =>
                context.read<WindowsBloc>().add(WindowsFocusRequested(window)),
            onSecondaryTap: (position) => openAppsMenu(
              context: context,
              target: AppsMenuWindowTarget(window),
              accent: accent,
              click: position,
              side: side,
              thickness: thickness,
            ),
          );
        },
      ),
  ];
}

Widget _fallbackGlyph() => const Icon(
  LucideIcons.appWindow,
  size: 13,
  color: ShellMediaColors.lightForegroundSecondary,
);

Widget _cellSegment({
  required bool vertical,
  required List<Widget> cells,
  double spacing = 0,
}) {
  return BarFlow(
    horizontal: !vertical,
    alignment: MainAxisAlignment.start,
    spacing: spacing,
    children: cells,
  );
}

Widget _segmentDivider({
  required Key key,
  required bool vertical,
  required WallpaperAccent accent,
}) {
  const thickness = 2.0;
  const length = 22.0;
  const radius = BorderRadius.all(Radius.circular(thickness / 2));
  final decoration = BoxDecoration(
    color: accent.color,
    borderRadius: radius,
  );
  if (vertical) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        key: key,
        width: length,
        height: thickness,
        decoration: decoration,
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Container(
      key: key,
      width: thickness,
      height: length,
      decoration: decoration,
    ),
  );
}

Map<String, DesktopApp> _resolvedByDesktopId(AppsState apps) =>
    <String, DesktopApp>{for (final app in apps.resolved) app.desktopId: app};

/// The Apps pill: idle pinned launchers first, then every running window
/// (including windows of pinned apps). A divider separates the two when both
/// are present. Each icon keeps a fixed cell so live window churn never
/// resizes an icon.
class AppsPill extends StatelessWidget {
  const AppsPill({
    required this.accent,
    required this.apps,
    required this.windows,
    required this.side,
    required this.thickness,
    this.vertical = false,
    this.artwork,
    super.key,
  });

  static const double itemWidth = 20;
  static const double crossExtent = 18;
  static const double _iconExtent = 16;

  final WallpaperAccent accent;
  final AppsState apps;
  final WindowsState windows;
  final SystemBarSide side;
  final double thickness;
  final bool vertical;

  /// Artwork cache; null uses the process-wide cache.
  final PipArtworkCache? artwork;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<AppsBloc>();
    final segments = resolveAppsTraySegments(
      trayItems: const <SystemTrayItem>[],
      apps: apps,
      windows: windows,
      pinForWindow: bloc.pinForWindow,
      desktopForWindow: bloc.desktopForWindow,
    );
    if (!segments.hasIdlePins && !segments.hasRunningWindows) {
      return const SizedBox.shrink();
    }
    final cache = artwork ?? PipArtworkCache.shared;
    final resolved = _resolvedByDesktopId(apps);
    final pinCells = _buildPinCells(
      context,
      accent: accent,
      pins: segments.idlePins,
      resolved: resolved,
      side: side,
      thickness: thickness,
      cache: cache,
    );
    final windowCells = _buildWindowCells(
      context,
      accent: accent,
      windows: segments.runningWindows,
      side: side,
      thickness: thickness,
      cache: cache,
    );
    final children = <Widget>[
      if (pinCells.isNotEmpty)
        _cellSegment(vertical: vertical, cells: pinCells),
      if (pinCells.isNotEmpty && windowCells.isNotEmpty)
        _segmentDivider(
          key: appsPinsDividerKey,
          vertical: vertical,
          accent: accent,
        ),
      if (windowCells.isNotEmpty)
        _cellSegment(vertical: vertical, cells: windowCells),
    ];
    return SystemBarCard(
      accent: accent,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Flex(
        direction: vertical ? Axis.vertical : Axis.horizontal,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: children,
      ),
    );
  }
}

/// The unified Apps module pill: system-tray items, a divider, idle pinned
/// launchers, another divider, then running windows. Empty segments and
/// dividers adjacent to them disappear; a divider only sits between two
/// non-empty segments. Tray items win over matching pins and running windows.
/// One Apps toggle owns the whole cluster.
class AppsTrayPill extends StatelessWidget {
  const AppsTrayPill({
    required this.accent,
    required this.apps,
    required this.windows,
    required this.trayItems,
    required this.onActivateTray,
    required this.side,
    required this.thickness,
    this.vertical = false,
    this.artwork,
    super.key,
  });

  static const Key trayDividerKey = appsTrayDividerKey;
  static const Key pinsDividerKey = appsPinsDividerKey;

  final WallpaperAccent accent;
  final AppsState apps;
  final WindowsState windows;
  final List<SystemTrayItem> trayItems;
  final void Function(SystemTrayItem item, Offset position) onActivateTray;
  final SystemBarSide side;
  final double thickness;
  final bool vertical;

  /// Artwork cache; null uses the process-wide cache.
  final PipArtworkCache? artwork;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<AppsBloc>();
    final segments = resolveAppsTraySegments(
      trayItems: trayItems,
      apps: apps,
      windows: windows,
      pinForWindow: bloc.pinForWindow,
      desktopForWindow: bloc.desktopForWindow,
    );
    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }
    final cache = artwork ?? PipArtworkCache.shared;
    final resolved = _resolvedByDesktopId(apps);
    final traySegment = _cellSegment(
      vertical: vertical,
      spacing: 2,
      cells: [
        for (final item in segments.trayItems)
          TrayItemButton(
            key: ValueKey<String>('tray-item-${item.id}'),
            accent: accent,
            item: item,
            onActivate: onActivateTray,
            side: side,
            thickness: thickness,
          ),
      ],
    );
    final pinCells = _buildPinCells(
      context,
      accent: accent,
      pins: segments.idlePins,
      resolved: resolved,
      side: side,
      thickness: thickness,
      cache: cache,
    );
    final windowCells = _buildWindowCells(
      context,
      accent: accent,
      windows: segments.runningWindows,
      side: side,
      thickness: thickness,
      cache: cache,
    );
    final ordered = <(String, Widget)>[
      if (segments.hasTray) ('tray', traySegment),
      if (pinCells.isNotEmpty)
        ('pins', _cellSegment(vertical: vertical, cells: pinCells)),
      if (windowCells.isNotEmpty)
        ('running', _cellSegment(vertical: vertical, cells: windowCells)),
    ];
    final children = <Widget>[];
    for (var index = 0; index < ordered.length; index += 1) {
      if (index > 0) {
        final left = ordered[index - 1].$1;
        children.add(
          _segmentDivider(
            key: left == 'pins' ? appsPinsDividerKey : appsTrayDividerKey,
            vertical: vertical,
            accent: accent,
          ),
        );
      }
      children.add(ordered[index].$2);
    }
    return SystemBarCard(
      accent: accent,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: BarFlow(
        horizontal: !vertical,
        alignment: MainAxisAlignment.start,
        spacing: 0,
        children: children,
      ),
    );
  }
}

class _AppCell extends StatelessWidget {
  const _AppCell({
    required this.accent,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.onSecondaryTap,
    super.key,
  });

  final WallpaperAccent accent;
  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    return PillTooltip(
      accent: accent,
      label: label,
      child: Semantics(
        button: true,
        label: label,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: const BorderRadius.all(Radius.circular(999)),
              mouseCursor: SystemMouseCursors.click,
              splashFactory: NoSplash.splashFactory,
              overlayColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.focused)) {
                  return accent.color.withValues(alpha: 0.12);
                }
                if (states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.pressed)) {
                  return accent.color.withValues(alpha: 0.08);
                }
                return ShellMediaColors.transparentDark;
              }),
              onTap: onTap,
              onSecondaryTapUp: (details) =>
                  onSecondaryTap(details.globalPosition),
              child: SizedBox(
                width: AppsPill.itemWidth,
                height: AppsPill.crossExtent,
                child: Stack(alignment: Alignment.center, children: [icon]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loads the resolved desktop icon through [PipArtworkCache], resolving the
/// path on demand for windows whose app was never pinned. The fallback glyph
/// paints until the file lands and whenever it fails.
class _AppIcon extends StatefulWidget {
  const _AppIcon({
    required this.path,
    required this.resolve,
    required this.token,
    required this.cache,
    required this.dimension,
    required this.fallback,
  });

  final String? path;
  final Future<String?> Function() resolve;

  /// Identity for re-resolution: a window's app match or a pin's artwork
  /// path changes; a rebuild with the same identity reuses the loaded image.
  final String token;
  final PipArtworkCache cache;
  final double dimension;
  final Widget fallback;

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  PipArtwork? _artwork;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant _AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token || oldWidget.path != widget.path) {
      _artwork = null;
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final generation = ++_generation;
    var path = widget.path;
    if (path == null) {
      try {
        path = await widget.resolve();
      } on Object {
        path = null;
      }
    }
    if (!mounted || generation != _generation) {
      return;
    }
    if (path == null) {
      return;
    }
    final artwork = await widget.cache.load(path);
    if (!mounted || generation != _generation) {
      return;
    }
    setState(() => _artwork = artwork);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final artwork = _artwork;
    if (artwork == null) {
      return widget.fallback;
    }
    return RawImage(
      image: artwork.image,
      width: widget.dimension,
      height: widget.dimension,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }
}
