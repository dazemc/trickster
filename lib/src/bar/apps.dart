import 'dart:async';
import 'dart:math' as math;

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
import 'package:trickster/src/services/tray_app_match.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

export 'package:trickster/src/services/tray_app_match.dart'
    show
        appMatchesTrayIdentities,
        minTrayAppContainmentLength,
        trayItemIdentities;

/// Key on the divider between the system-tray and apps segments.
const Key appsTrayDividerKey = ValueKey<String>('apps-tray-divider');

Set<String> _windowTrayIdentities(WindowInfo window, DesktopApp? desktop) {
  return <String>{
    window.appId,
    if (desktop != null) ...desktopAppTrayIdentities(desktop),
  };
}

/// The segments of the tray/apps cluster. Pinned launchers stay in [pins] in
/// config order whether idle or running; [runningPins] maps each visible
/// running pin to the window a click focuses. [runningWindows] holds only
/// unpinned windows that are not represented by a tray item. Tray items win
/// over both app sections.
class AppsTraySegments {
  const AppsTraySegments({
    this.trayItems = const <SystemTrayItem>[],
    this.pins = const <AppPin>[],
    this.runningPins = const <String, WindowInfo>{},
    this.runningWindows = const <WindowInfo>[],
  });

  final List<SystemTrayItem> trayItems;
  final List<AppPin> pins;
  final Map<String, WindowInfo> runningPins;
  final List<WindowInfo> runningWindows;

  bool get hasTray => trayItems.isNotEmpty;
  bool get hasPins => pins.isNotEmpty;
  bool get hasRunningWindows => runningWindows.isNotEmpty;
  bool get hasApps => hasPins || hasRunningWindows;
  bool get isEmpty => !hasTray && !hasApps;

  bool isRunning(AppPin pin) => runningPins.containsKey(pin.desktopId);

  WindowInfo? runningWindowFor(AppPin pin) => runningPins[pin.desktopId];
}

/// Splits tray items, configured pins, and running windows into the pill's
/// tray and apps segments.
///
/// Pins stay in the apps segment in config order whether idle or running. A
/// running pin keeps its place and gets an entry in
/// [AppsTraySegments.runningPins]; its windows are not duplicated in
/// [AppsTraySegments.runningWindows]. A tray item representing an app hides
/// both that app's pin and its running windows, so the tray icon is the single
/// representative.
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
      if (pinMatchesTrayIdentities(pin, trayIdentities)) pin.desktopId,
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
  final runningPins = <String, WindowInfo>{};
  final runningWindows = <WindowInfo>[];
  for (final (window, pin) in candidates) {
    if (pin != null && hiddenPins.contains(pin.desktopId)) {
      continue;
    }
    if (pin == null) {
      runningWindows.add(window);
      continue;
    }
    // Prefer the focused window when an app has several open windows.
    final previous = runningPins[pin.desktopId];
    if (previous == null || (!previous.focused && window.focused)) {
      runningPins[pin.desktopId] = window;
    }
  }
  final pins = <AppPin>[
    for (final pin in apps.pins)
      if (!hiddenPins.contains(pin.desktopId)) pin,
  ];
  return AppsTraySegments(
    trayItems: List<SystemTrayItem>.unmodifiable(trayItems),
    pins: List<AppPin>.unmodifiable(pins),
    runningPins: Map<String, WindowInfo>.unmodifiable(runningPins),
    runningWindows: List<WindowInfo>.unmodifiable(runningWindows),
  );
}

/// Builds the pinned-launcher cells in config order: click launches an idle
/// pin or focuses a running pin's matched window; right-click opens the pin
/// menu (Launch, Unpin). A running pin shows an accent-colored crescent.
List<Widget> _buildPinCells(
  BuildContext context, {
  required WallpaperAccent accent,
  required List<AppPin> pins,
  required Map<String, WindowInfo> runningPins,
  required Map<String, DesktopApp> resolved,
  required SystemBarSide side,
  required double thickness,
  required PipArtworkCache cache,
}) {
  final bloc = context.read<AppsBloc>();
  final l10n = context.l10n;
  return <Widget>[
    for (final pin in pins)
      Builder(
        builder: (context) {
          final running = runningPins[pin.desktopId];
          final isRunning = running != null;
          return _AppCell(
            key: ValueKey<String>('apps-pin-${pin.desktopId}'),
            accent: accent,
            label: isRunning
                ? l10n.appsPinTooltipRunning(pin.name)
                : l10n.appsPinTooltipIdle(pin.name),
            running: isRunning,
            runningKey: ValueKey<String>('apps-running-${pin.desktopId}'),
            icon: _AppIcon(
              path: resolved[pin.desktopId]?.iconPath,
              resolve: () => bloc.iconPathForPin(pin),
              token:
                  'pin:${pin.desktopId}:${resolved[pin.desktopId]?.iconPath}',
              cache: cache,
              dimension: AppsPill.iconExtent,
              fallback: _fallbackGlyph(),
            ),
            onTap: () {
              if (running != null) {
                context.read<WindowsBloc>().add(WindowsFocusRequested(running));
              } else {
                context.read<AppsBloc>().add(AppsLaunchRequested(pin));
              }
            },
            onSecondaryTap: (position) => openAppsMenu(
              context: context,
              target: AppsMenuPinTarget(pin),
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
              dimension: AppsPill.iconExtent,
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
  final decoration = BoxDecoration(color: accent.color, borderRadius: radius);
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

/// The Apps pill: pinned launchers in config order, then unpinned running
/// windows, all in one segment with no divider. Running pins show their
/// running indicator in place. Each icon keeps a fixed cell so live window
/// churn never resizes an icon.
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

  static const double itemWidth = 22;
  static const double crossExtent = 22;
  static const double iconExtent = 10;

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
    if (!segments.hasPins && !segments.hasRunningWindows) {
      return const SizedBox.shrink();
    }
    final cache = artwork ?? PipArtworkCache.shared;
    final resolved = _resolvedByDesktopId(apps);
    final pinCells = _buildPinCells(
      context,
      accent: accent,
      pins: segments.pins,
      runningPins: segments.runningPins,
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
    return SystemBarCard(
      accent: accent,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: _cellSegment(
        vertical: vertical,
        cells: <Widget>[...pinCells, ...windowCells],
      ),
    );
  }
}

/// The unified Apps module pill: system-tray items, then one apps segment
/// with pinned launchers in config order (running or idle) followed by
/// unpinned running windows. A single accent-colored divider separates the
/// tray from the apps segment only when both sides are non-empty. Running
/// pins show an accent-colored running indicator in place and are not
/// duplicated as running-window icons. Tray items win over matching pins and
/// running windows. One Apps toggle owns the whole cluster.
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
      pins: segments.pins,
      runningPins: segments.runningPins,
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
    final appCells = <Widget>[...pinCells, ...windowCells];
    final children = <Widget>[
      if (segments.hasTray) traySegment,
      if (segments.hasTray && appCells.isNotEmpty)
        _segmentDivider(
          key: appsTrayDividerKey,
          vertical: vertical,
          accent: accent,
        ),
      if (appCells.isNotEmpty)
        _cellSegment(vertical: vertical, cells: appCells),
    ];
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
    this.running = false,
    this.runningKey,
    super.key,
  });

  final WallpaperAccent accent;
  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;
  final bool running;
  final Key? runningKey;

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
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    icon,
                    if (running)
                      Positioned.fill(
                        child: RunningCrescent(
                          key: runningKey,
                          color: accent.color,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The accent running-pin indicator: a crescent-moon band hugging the bottom
/// of the icon cell, thickest at bottom center and tapering to pointed tips
/// that wrap up the sides. It sits outside the icon with a visible gap.
class RunningCrescent extends StatelessWidget {
  const RunningCrescent({required this.color, super.key});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(painter: RunningCrescentPainter(color: color)),
    );
  }
}

/// Paints the crescent as the boundary of an outer circle minus an upward
/// offset inner circle. The outer arc spans the lower 3/4 circle from the
/// upper-right to the upper-left tip; the inner circle intersects it exactly
/// at those tips, so the band is [bottomThickness] thick at bottom center and
/// tapers smoothly to zero at both ends. The inner hole stays outside the
/// centered [AppsPill.iconExtent] icon with a ~2 px gap.
class RunningCrescentPainter extends CustomPainter {
  const RunningCrescentPainter({required this.color});

  final Color color;

  static const double outerRadius = 10.8;
  static const double bottomThickness = 2.0;
  static const double startAngle = -math.pi / 4;
  static const double sweepAngle = 3 * math.pi / 2;

  /// Upward offset of the inner circle center that puts the circle
  /// intersections at the ±45° outer arc tips while keeping
  /// [bottomThickness]. The inner circle clears the centered 10x10 icon with
  /// ~2 logical px of empty space at its closest (bottom-corner) point.
  static double get innerOffset {
    const r = outerRadius;
    const t = bottomThickness;
    return (2 * r * t - t * t) / (2 * r - 2 * t + math.sqrt(2) * r);
  }

  static double get innerRadius => outerRadius - bottomThickness + innerOffset;

  /// Radial thickness of the crescent at [angle] (screen coordinates: 0 is
  /// right, +π/2 is bottom). Zero at the two tips, maximal at bottom center.
  static double thicknessAt(double angle) {
    final offset = innerOffset;
    final radius = innerRadius;
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    final innerHit =
        -offset * sin +
        math.sqrt(math.max(0, radius * radius - offset * offset * cos * cos));
    return math.max(0, outerRadius - innerHit);
  }

  /// Builds the closed crescent path for a cell of [size].
  Path buildPath(Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = Rect.fromCircle(center: center, radius: outerRadius);
    final inner = Rect.fromCircle(
      center: Offset(center.dx, center.dy - innerOffset),
      radius: innerRadius,
    );
    final tipX = outerRadius * math.cos(math.pi / 4);
    final tipY = -outerRadius * math.sin(math.pi / 4);
    final innerTipY = tipY + innerOffset;
    final innerStart = math.atan2(innerTipY, -tipX);
    final innerEnd = math.atan2(innerTipY, tipX);
    final innerSweep = -(2 * math.pi - (innerEnd - innerStart));
    return Path()
      ..arcTo(outer, startAngle, sweepAngle, true)
      ..arcTo(inner, innerStart, innerSweep, false)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      buildPath(size),
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant RunningCrescentPainter oldDelegate) =>
      oldDelegate.color != color;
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
