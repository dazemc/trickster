import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart'
    show InkWell, Material, MaterialType, NoSplash, SystemMouseCursors;

import 'package:trickster/src/bar/apps_menu.dart';
import 'package:trickster/src/bar/flow.dart';
import 'package:trickster/src/bar/hover_icon_overlay.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/running_crescent.dart';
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

export 'package:trickster/src/bar/running_crescent.dart'
    show
        RunningCrescent,
        RunningCrescentPainter,
        RunningCrescentPendulum,
        RunningCrescentSide;
export 'package:trickster/src/services/tray_app_match.dart'
    show
        appMatchesTrayIdentities,
        minTrayAppContainmentLength,
        trayItemIdentities;

/// Key on the divider between the system-tray and apps segments.
const Key appsTrayDividerKey = ValueKey<String>('apps-tray-divider');

/// Duration of one launch/running-appearance crescent orbit around an icon.
const Duration appsOrbitDuration = Duration(milliseconds: 800);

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
  bool prefers(WindowInfo candidate, WindowInfo current) {
    if (candidate.urgent != current.urgent) {
      return candidate.urgent;
    }
    return !current.focused && candidate.focused;
  }

  final runningWindows = <WindowInfo>[];
  for (final (window, pin) in candidates) {
    if (pin != null && hiddenPins.contains(pin.desktopId)) {
      continue;
    }
    if (pin == null) {
      runningWindows.add(window);
      continue;
    }
    // Prefer an urgent window so its attention state reaches the pin, then
    // the focused window when an app has several open windows.
    final previous = runningPins[pin.desktopId];
    if (previous == null || prefers(window, previous)) {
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
/// menu (Launch, Unpin). A running pin shows an accent-colored bottom crescent;
/// clicking an idle pin launches immediately while one pendulum plays; an
/// urgent matching window makes the crescent pendulum loop attention.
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
            crescentSide: RunningCrescentSide.bottom,
            launchPendulumOnTap: !isRunning,
            attention: running?.urgent ?? false,
            hoverKey: ValueKey<String>('apps-pin-hover-${pin.desktopId}'),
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
/// window's apps menu (Close, Send to workspace, Pin to bar). Every unpinned
/// running window is a running app and paints the accent right-side crescent;
/// an urgent window makes it pendulum attention.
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
            running: true,
            runningKey: ValueKey<String>('apps-window-running-${window.id}'),
            crescentSide: RunningCrescentSide.right,
            attention: window.urgent,
            hoverKey: ValueKey<String>('apps-window-hover-${window.id}'),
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
  size: AppsPill.iconExtent,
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
  final size = vertical
      ? const Size(
          TrayAppsDividerPainter.motifHeight,
          TrayAppsDividerPainter.motifWidth,
        )
      : const Size(
          TrayAppsDividerPainter.motifWidth,
          TrayAppsDividerPainter.motifHeight,
        );
  final divider = CustomPaint(
    key: key,
    size: size,
    painter: TrayAppsDividerPainter(color: accent.color, vertical: vertical),
  );
  if (vertical) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: divider,
    );
  }
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: divider,
  );
}

/// The tray|apps divider mark: two slender accent crescents tilted in opposite
/// diagonals (±[tilt]) whose centers overlap, visibly crossing at the middle
/// to form an X-like twin-crescent mark. On a horizontal strip it occupies a
/// 16x22 box centered in the 22 px band; on a vertical strip the whole motif
/// rotates 90 degrees into a 22x16 box.
class TrayAppsDividerPainter extends CustomPainter {
  const TrayAppsDividerPainter({required this.color, this.vertical = false});

  final Color color;
  final bool vertical;

  static const double motifWidth = 16;
  static const double motifHeight = 22;

  /// Tilt of each crescent away from the vertical, ±40 degrees.
  static const double tilt = 40 * math.pi / 180;

  // Local parenthesis crescent centered on its bounding box before tilt:
  // pointed tips at y = ±11, outer bow +0.75, inner bow -0.35 (1.1 px thick
  // at the middle, tapering to zero).
  static const List<Offset> _localControls = <Offset>[
    Offset(-0.75, 11),
    Offset(2.25, 0),
    Offset(-0.75, -11),
    Offset(0.05, 0),
  ];

  static List<Offset> _rotatePoints(List<Offset> points, double angle) {
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    return <Offset>[
      for (final point in points)
        Offset(
          point.dx * cos - point.dy * sin,
          point.dx * sin + point.dy * cos,
        ),
    ];
  }

  static List<double> _axisBounds(double p0, double control, double p2) {
    var low = math.min(p0, p2);
    var high = math.max(p0, p2);
    final denominator = p0 - 2 * control + p2;
    if (denominator.abs() > 1e-9) {
      final t = (p0 - control) / denominator;
      if (t > 0 && t < 1) {
        final value =
            (1 - t) * (1 - t) * p0 + 2 * t * (1 - t) * control + t * t * p2;
        low = math.min(low, value);
        high = math.max(high, value);
      }
    }
    return <double>[low, high];
  }

  /// Exact bounds of the two quadratic curves in [points]
  /// (p0 -> control0 -> p2 -> control1 -> p0).
  static Rect _boundsOf(List<Offset> points) {
    final curves = <(Offset, Offset, Offset)>[
      (points[0], points[1], points[2]),
      (points[2], points[3], points[0]),
    ];
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final (p0, control, p2) in curves) {
      final xb = _axisBounds(p0.dx, control.dx, p2.dx);
      final yb = _axisBounds(p0.dy, control.dy, p2.dy);
      minX = math.min(minX, xb[0]);
      maxX = math.max(maxX, xb[1]);
      minY = math.min(minY, yb[0]);
      maxY = math.max(maxY, yb[1]);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static List<Offset> _centerPoints(List<Offset> points) {
    final bounds = _boundsOf(points);
    final offset = bounds.center;
    return <Offset>[for (final point in points) point - offset];
  }

  static Path _pathFrom(List<Offset> points, Offset center) {
    final top = points[0] + center;
    final outer = points[1] + center;
    final bottom = points[2] + center;
    final inner = points[3] + center;
    return Path()
      ..moveTo(top.dx, top.dy)
      ..quadraticBezierTo(outer.dx, outer.dy, bottom.dx, bottom.dy)
      ..quadraticBezierTo(inner.dx, inner.dy, top.dx, top.dy)
      ..close();
  }

  /// The two oppositely tilted crescent paths for a divider box of [size].
  List<Path> buildPaths(Size size) {
    var first = _centerPoints(_rotatePoints(_localControls, tilt));
    // The second crescent mirrors the first across the vertical midline:
    // opposite diagonal, coincident bounding center, overlapping at the middle.
    var second = <Offset>[
      for (final point in first) Offset(-point.dx, point.dy),
    ];
    if (vertical) {
      first = _centerPoints(_rotatePoints(first, math.pi / 2));
      second = _centerPoints(_rotatePoints(second, math.pi / 2));
    }
    final center = size.center(Offset.zero);
    return <Path>[_pathFrom(first, center), _pathFrom(second, center)];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    for (final path in buildPaths(size)) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant TrayAppsDividerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.vertical != vertical;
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
    return Overlay.wrap(
      clipBehavior: Clip.none,
      alwaysSizeToContent: true,
      child: SystemBarCard(
        accent: accent,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: _cellSegment(
          vertical: vertical,
          cells: <Widget>[...pinCells, ...windowCells],
        ),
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
    return Overlay.wrap(
      clipBehavior: Clip.none,
      alwaysSizeToContent: true,
      child: SystemBarCard(
        accent: accent,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: BarFlow(
          horizontal: !vertical,
          alignment: MainAxisAlignment.start,
          spacing: 0,
          children: children,
        ),
      ),
    );
  }
}

enum _CrescentMotion { none, orbit, launchPendulum, attentionPendulum }

class _AppCell extends StatefulWidget {
  const _AppCell({
    required this.accent,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.onSecondaryTap,
    this.running = false,
    this.runningKey,
    this.crescentSide = RunningCrescentSide.bottom,
    this.launchPendulumOnTap = false,
    this.attention = false,
    required this.hoverKey,
    super.key,
  });

  final WallpaperAccent accent;
  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;
  final bool running;
  final Key? runningKey;
  final RunningCrescentSide crescentSide;

  /// Runs one pendulum when tapped (idle pin launch). The tap action always
  /// fires immediately; the animation never delays it.
  final bool launchPendulumOnTap;

  /// Looping pendulum for an urgent window or urgent matching pin window.
  final bool attention;

  /// Key on the popped-out enlarged icon painted in the pill overlay.
  final Key hoverKey;

  @override
  State<_AppCell> createState() => _AppCellState();
}

class _AppCellState extends State<_AppCell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  var _disableAnimations = false;
  var _initialMotionHandled = false;
  var _motionMode = _CrescentMotion.none;
  var _hovered = false;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this, duration: appsOrbitDuration)
      ..addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disabled != _disableAnimations) {
      _disableAnimations = disabled;
      if (disabled) {
        _stopMotion();
      } else if (widget.attention) {
        _startAttentionPendulum();
      }
    }
    if (!_initialMotionHandled) {
      _initialMotionHandled = true;
      if (widget.attention) {
        _startAttentionPendulum();
      } else if (widget.running) {
        _startOrbit();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _AppCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final attentionChanged = oldWidget.attention != widget.attention;
    if (widget.attention) {
      if (attentionChanged) {
        _startAttentionPendulum();
      }
      return;
    }
    if (attentionChanged) {
      _stopMotion();
    }
    if (oldWidget.running && !widget.running) {
      _stopMotion();
    } else if (!oldWidget.running && widget.running) {
      _startOrbit();
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _motion.reset();
      _motionMode = _CrescentMotion.none;
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _stopMotion() {
    _motion.stop();
    _motion.duration = appsOrbitDuration;
    _motion.value = 0;
    _motionMode = _CrescentMotion.none;
  }

  void _startAttentionPendulum() {
    if (_disableAnimations) {
      return;
    }
    if (_motionMode == _CrescentMotion.attentionPendulum &&
        _motion.isAnimating) {
      return;
    }
    _motion.stop();
    _motion.duration = RunningCrescentPendulum.period;
    _motion.value = 0;
    _motionMode = _CrescentMotion.attentionPendulum;
    _motion.repeat();
  }

  void _startLaunchPendulum({bool rebuild = false}) {
    if (_disableAnimations || widget.attention) {
      return;
    }
    if (_motionMode == _CrescentMotion.launchPendulum && _motion.isAnimating) {
      return;
    }
    _motion.stop();
    _motion.duration = RunningCrescentPendulum.period;
    _motion.value = 0;
    _motionMode = _CrescentMotion.launchPendulum;
    _motion.forward(from: 0);
    if (rebuild) {
      setState(() {});
    }
  }

  void _startOrbit() {
    if (_disableAnimations || widget.attention) {
      return;
    }
    if (_motionMode == _CrescentMotion.orbit && _motion.isAnimating) {
      return;
    }
    _motion.stop();
    _motion.duration = appsOrbitDuration;
    _motion.value = 0;
    _motionMode = _CrescentMotion.orbit;
    _motion.forward(from: 0);
  }

  void _handleTap() {
    widget.onTap();
    if (widget.launchPendulumOnTap) {
      _startLaunchPendulum(rebuild: true);
    }
  }

  double _crescentAngle() {
    if (_disableAnimations) {
      return 0;
    }
    return switch (_motionMode) {
      _CrescentMotion.none => 0,
      _CrescentMotion.orbit => _motion.value * 2 * math.pi,
      _CrescentMotion.launchPendulum || _CrescentMotion.attentionPendulum =>
        RunningCrescentPendulum.rotationAt(_motion.value),
    };
  }

  @override
  void dispose() {
    _motion.removeStatusListener(_handleStatus);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showCrescent =
        widget.running ||
        widget.attention ||
        _motionMode != _CrescentMotion.none;
    return PillTooltip(
      accent: widget.accent,
      label: widget.label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Semantics(
          button: true,
          label: widget.label,
          onTap: _handleTap,
          child: ExcludeSemantics(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: const BorderRadius.all(Radius.circular(999)),
                mouseCursor: SystemMouseCursors.click,
                splashFactory: NoSplash.splashFactory,
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.focused)) {
                    return widget.accent.color.withValues(alpha: 0.12);
                  }
                  if (states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.pressed)) {
                    return widget.accent.color.withValues(alpha: 0.08);
                  }
                  return ShellMediaColors.transparentDark;
                }),
                onTap: _handleTap,
                onSecondaryTapUp: (details) =>
                    widget.onSecondaryTap(details.globalPosition),
                child: SizedBox(
                  width: AppsPill.itemWidth,
                  height: AppsPill.crossExtent,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      HoverIconOverlay(
                        hovered: _hovered,
                        enabled: !_disableAnimations,
                        icon: widget.icon,
                        overlayKey: widget.hoverKey,
                      ),
                      if (showCrescent)
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _motion,
                            builder: (context, child) {
                              final angle = _crescentAngle();
                              if (angle == 0) {
                                return child!;
                              }
                              return Transform.rotate(
                                angle: angle,
                                child: child,
                              );
                            },
                            child: RunningCrescent(
                              key: widget.runningKey,
                              color: widget.accent.color,
                              side: widget.crescentSide,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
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
