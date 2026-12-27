import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/apps.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/pip_artwork.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

const _alacritty = DesktopApp(
  desktopId: 'Alacritty.desktop',
  name: 'Alacritty',
  icon: 'Alacritty',
  exec: 'alacritty',
  wmClass: 'Alacritty',
  desktopFilePath: '/apps/Alacritty.desktop',
);

const _firefox = DesktopApp(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  exec: 'firefox',
  desktopFilePath: '/apps/firefox.desktop',
);

const _alacrittyPin = AppPin(
  desktopId: 'Alacritty.desktop',
  name: 'Alacritty',
  icon: 'Alacritty',
  wmClass: 'Alacritty',
);

class _FakeCatalog extends AppCatalog {
  _FakeCatalog(this.apps);

  final List<DesktopApp> apps;

  @override
  Future<List<DesktopApp>> load() async => apps;

  @override
  Future<String?> resolveIcon(DesktopApp app) async =>
      '/icons/${app.desktopId}.png';
}

class _RecordingAppsBloc extends AppsBloc {
  _RecordingAppsBloc({
    required List<DesktopApp> catalog,
    required super.initial,
  }) : super(catalog: _FakeCatalog(catalog));

  final List<AppsEvent> events = <AppsEvent>[];

  @override
  void add(AppsEvent event) {
    events.add(event);
    if (event is! AppsLaunchRequested) {
      super.add(event);
    }
  }

  @override
  DesktopApp? desktopForWindow(WindowInfo window) => matchDesktopApp(
    _FakeCatalogCache.apps,
    appId: window.appId,
    title: window.title,
  );

  @override
  Future<String?> iconPathForWindow(WindowInfo window) async => null;

  @override
  Future<String?> iconPathForPin(AppPin pin) async => null;
}

/// A tiny holder so the recording bloc can match without async loading.
class _FakeCatalogCache {
  static List<DesktopApp> apps = const <DesktopApp>[];
}

class _RecordingWindowsBloc extends WindowsBloc {
  _RecordingWindowsBloc({required super.initial});

  final List<WindowsEvent> events = <WindowsEvent>[];

  @override
  void add(WindowsEvent event) {
    events.add(event);
  }
}

class _NoArtworkCache extends PipArtworkCache {
  @override
  Future<PipArtwork?> load(String path) async => null;
}

Future<void> _pump(
  WidgetTester tester, {
  required AppsBloc appsBloc,
  required WindowsBloc windowsBloc,
  required AppsState apps,
  required WindowsState windows,
  bool disableAnimations = false,
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(800, 600),
        disableAnimations: disableAnimations,
      ),
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<AppsBloc>.value(value: appsBloc),
              BlocProvider<WindowsBloc>.value(value: windowsBloc),
            ],
            child: Center(
              child: AppsPill(
                accent: _accent,
                apps: apps,
                windows: windows,
                side: SystemBarSide.top,
                thickness: 32,
                artwork: _NoArtworkCache(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _motionTransform(Finder indicator) =>
    find.ancestor(of: indicator, matching: find.byType(Transform));

double _rotationOf(WidgetTester tester, Finder indicator) {
  final transform = tester.widget<Transform>(_motionTransform(indicator).first);
  final m = transform.transform.storage;
  return math.atan2(m[1], m[0]);
}

void main() {
  setUp(() => _FakeCatalogCache.apps = const [_alacritty, _firefox]);

  testWidgets('a running pin stays in place with an accent indicator', (
    tester,
  ) async {
    final apps = const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final windows = const WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
        focused: true,
      ),
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty, _firefox],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );

    // The pinned app keeps its slot and shows an accent running crescent; its
    // window is not duplicated as a separate running icon.
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    expect(pin, findsOneWidget);
    final indicator = find.byKey(
      const ValueKey<String>('apps-running-Alacritty.desktop'),
    );
    expect(indicator, findsOneWidget);
    final crescent = tester.widget<RunningCrescent>(indicator);
    expect(crescent.color, _accent.color);
    expect(crescent.side, RunningCrescentSide.bottom);
    expect(tester.getSize(indicator), const Size(22, 22));
    expect(tester.takeException(), isNull);
    final paint = tester.widget<CustomPaint>(
      find.descendant(of: indicator, matching: find.byType(CustomPaint)),
    );
    final painter = paint.painter! as RunningCrescentPainter;
    expect(painter.color, _accent.color);
    expect(
      painter.shouldRepaint(RunningCrescentPainter(color: _accent.color)),
      isFalse,
    );
    expect(find.byKey(const ValueKey<String>('apps-window-w1')), findsNothing);
    final window = find.byKey(const ValueKey<String>('apps-window-w2'));
    expect(window, findsOneWidget);
    // The unpinned running window is also a running app and paints the same
    // accent bottom crescent under its own key.
    final windowIndicator = find.byKey(
      const ValueKey<String>('apps-window-running-w2'),
    );
    expect(windowIndicator, findsOneWidget);
    final windowCrescent = tester.widget<RunningCrescent>(windowIndicator);
    expect(windowCrescent.color, _accent.color);
    expect(windowCrescent.side, RunningCrescentSide.right);
    expect(tester.getSize(windowIndicator), const Size(22, 22));
    expect(
      find.byKey(const ValueKey<String>('apps-pins-divider')),
      findsNothing,
    );
    expect(tester.getTopLeft(pin).dx, lessThan(tester.getTopLeft(window).dx));
  });

  testWidgets('the running crescent hugs the lower 3/4 circle and tapers', (
    tester,
  ) async {
    final apps = const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final windows = const WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );

    final indicator = find.byKey(
      const ValueKey<String>('apps-running-Alacritty.desktop'),
    );
    expect(indicator, findsOneWidget);
    expect(tester.getSize(indicator), const Size(22, 22));
    expect(tester.takeException(), isNull);

    // A 270° crescent: upper right tip, around the bottom, upper left tip.
    expect(RunningCrescentPainter.startAngle, closeTo(-math.pi / 4, 1e-9));
    expect(RunningCrescentPainter.sweepAngle, closeTo(3 * math.pi / 2, 1e-9));
    expect(RunningCrescentPainter.bottomThickness, closeTo(2.0, 0.01));

    // Thickest at bottom center, thinner at the sides, pointed at the tips.
    final bottom = RunningCrescentPainter.thicknessAt(math.pi / 2);
    final side = RunningCrescentPainter.thicknessAt(0);
    final rightTip = RunningCrescentPainter.thicknessAt(-math.pi / 4);
    final leftTip = RunningCrescentPainter.thicknessAt(5 * math.pi / 4);
    expect(bottom, closeTo(2.0, 0.01));
    expect(side, greaterThan(0.5));
    expect(side, lessThan(bottom));
    expect(rightTip, lessThan(0.05));
    expect(leftTip, lessThan(0.05));

    const cell = Size(22, 22);
    final painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: indicator,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as RunningCrescentPainter;
    final path = painter.buildPath(cell);
    // Sample every contour: the whole crescent stays inside the 22x22 cell
    // (Path.getBounds is conservative for arc conics, so measure tight).
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d <= metric.length; d += 0.25) {
        final point = metric.getTangentForOffset(d)!.position;
        minX = math.min(minX, point.dx);
        maxX = math.max(maxX, point.dx);
        minY = math.min(minY, point.dy);
        maxY = math.max(maxY, point.dy);
        expect(point.dx, inInclusiveRange(0, cell.width));
        expect(point.dy, inInclusiveRange(0, cell.height));
      }
    }
    expect(minX, closeTo(0.2, 0.1));
    expect(maxX, closeTo(21.8, 0.1));
    expect(minY, closeTo(3.36, 0.1));
    expect(maxY, closeTo(21.8, 0.1));
    // The inner hole clears the 10x10 icon by ~2 logical px even at the
    // icon's closest bottom corner, and the crescent never covers it.
    const iconRadius = AppsPill.iconExtent / 2;
    expect(RunningCrescentPainter.innerRadius, greaterThan(iconRadius + 2));
    final innerCenter = Offset(0, -RunningCrescentPainter.innerOffset);
    final cornerGap =
        RunningCrescentPainter.innerRadius -
        (const Offset(iconRadius, iconRadius) - innerCenter).distance;
    expect(cornerGap, closeTo(2.03, 0.1));
    expect(cornerGap, greaterThanOrEqualTo(1.9));
    // The band wraps the bottom edge without covering the icon face or top.
    expect(path.contains(const Offset(11, 21)), isTrue);
    expect(path.contains(const Offset(21.4, 11)), isTrue);
    expect(path.contains(const Offset(11, 11)), isFalse);
    expect(path.contains(const Offset(11, 2)), isFalse);
    expect(path.contains(const Offset(16, 16)), isFalse);

    // Idle pins paint no crescent at all.
    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    expect(
      find.byKey(const ValueKey<String>('apps-running-Alacritty.desktop')),
      findsNothing,
    );
  });

  testWidgets('every unpinned running window paints a right crescent', (
    tester,
  ) async {
    const apps = AppsState(resolved: [_alacritty, _firefox]);
    const windows = WindowsState([
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
      ),
      WindowInfo(
        id: 'w3',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty, _firefox],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );

    for (final id in ['w2', 'w3']) {
      final indicator = find.byKey(ValueKey<String>('apps-window-running-$id'));
      expect(indicator, findsOneWidget);
      final crescent = tester.widget<RunningCrescent>(indicator);
      expect(crescent.color, _accent.color);
      expect(crescent.side, RunningCrescentSide.right);
      expect(tester.getSize(indicator), const Size(22, 22));
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: indicator,
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as RunningCrescentPainter;
      expect(painter.side, RunningCrescentSide.right);
      expect(painter.color, _accent.color);
      final path = painter.buildPath(const Size(22, 22));
      expect(path.contains(const Offset(21, 11)), isTrue);
      expect(path.contains(const Offset(1, 11)), isFalse);
      expect(path.contains(const Offset(11, 11)), isFalse);
    }
    expect(tester.takeException(), isNull);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    expect(find.byType(RunningCrescent), findsNothing);
  });

  testWidgets('bottom, top, and right crescents share geometry and gap', (
    tester,
  ) async {
    const cell = Size(22, 22);
    final color = _accent.color;
    final bottom = RunningCrescentPainter(color: color);
    final top = RunningCrescentPainter(
      color: color,
      side: RunningCrescentSide.top,
    );
    final right = RunningCrescentPainter(
      color: color,
      side: RunningCrescentSide.right,
    );
    final bottomPath = bottom.buildPath(cell);
    final topPath = top.buildPath(cell);
    final rightPath = right.buildPath(cell);

    expect(bottomPath.contains(const Offset(11, 21)), isTrue);
    expect(bottomPath.contains(const Offset(11, 1)), isFalse);
    expect(topPath.contains(const Offset(11, 1)), isTrue);
    expect(topPath.contains(const Offset(11, 21)), isFalse);
    expect(rightPath.contains(const Offset(21, 11)), isTrue);
    expect(rightPath.contains(const Offset(1, 11)), isFalse);
    expect(bottomPath.contains(const Offset(11, 11)), isFalse);
    expect(topPath.contains(const Offset(11, 11)), isFalse);
    expect(rightPath.contains(const Offset(11, 11)), isFalse);

    // Each orientation is thickest at the centre of its side and pointed at
    // its two ±45° tips.
    expect(RunningCrescentPainter.thicknessAt(math.pi / 2), closeTo(2.0, 0.01));
    expect(
      RunningCrescentPainter.thicknessAt(
        -math.pi / 2,
        side: RunningCrescentSide.top,
      ),
      closeTo(2.0, 0.01),
    );
    expect(
      RunningCrescentPainter.thicknessAt(0, side: RunningCrescentSide.right),
      closeTo(2.0, 0.01),
    );
    expect(RunningCrescentPainter.thicknessAt(-math.pi / 2), lessThan(0.05));
    expect(
      RunningCrescentPainter.thicknessAt(
        math.pi / 2,
        side: RunningCrescentSide.top,
      ),
      lessThan(0.05),
    );
    expect(
      RunningCrescentPainter.thicknessAt(
        3 * math.pi / 4,
        side: RunningCrescentSide.right,
      ),
      lessThan(0.05),
    );
    expect(
      RunningCrescentPainter.thicknessAt(
        -3 * math.pi / 4,
        side: RunningCrescentSide.right,
      ),
      lessThan(0.05),
    );
    expect(
      RunningCrescentPainter.thicknessAt(0, side: RunningCrescentSide.top),
      closeTo(RunningCrescentPainter.thicknessAt(0), 1e-9),
    );

    // Every path stays inside the cell without clipping.
    for (final path in [bottomPath, topPath, rightPath]) {
      for (final metric in path.computeMetrics()) {
        for (var d = 0.0; d <= metric.length; d += 0.25) {
          final point = metric.getTangentForOffset(d)!.position;
          expect(point.dx, inInclusiveRange(0, cell.width));
          expect(point.dy, inInclusiveRange(0, cell.height));
        }
      }
    }

    // The inner circle clears the 10x10 icon by ~2 logical px in all three
    // orientations: closest corner is the bottom corner for bottom, the top
    // corner for top, and either right corner for right.
    const iconRadius = AppsPill.iconExtent / 2;
    expect(RunningCrescentPainter.innerRadius, greaterThan(iconRadius + 2));
    const cellCenter = Offset(11, 11);
    final bottomInnerCenter =
        cellCenter + Offset(0, -RunningCrescentPainter.innerOffset);
    final topInnerCenter =
        cellCenter + Offset(0, RunningCrescentPainter.innerOffset);
    final rightInnerCenter =
        cellCenter + Offset(-RunningCrescentPainter.innerOffset, 0);
    final bottomCornerGap =
        RunningCrescentPainter.innerRadius -
        ((cellCenter + const Offset(iconRadius, iconRadius)) -
                bottomInnerCenter)
            .distance;
    final topCornerGap =
        RunningCrescentPainter.innerRadius -
        ((cellCenter + const Offset(iconRadius, -iconRadius)) - topInnerCenter)
            .distance;
    final rightCornerGap =
        RunningCrescentPainter.innerRadius -
        ((cellCenter + const Offset(iconRadius, iconRadius)) - rightInnerCenter)
            .distance;
    expect(bottomCornerGap, closeTo(2.03, 0.1));
    expect(topCornerGap, closeTo(2.03, 0.1));
    expect(rightCornerGap, closeTo(2.03, 0.1));
    expect(rightCornerGap, greaterThanOrEqualTo(1.9));

    expect(
      bottom.shouldRepaint(
        RunningCrescentPainter(color: color, side: RunningCrescentSide.right),
      ),
      isTrue,
    );
    expect(
      top.shouldRepaint(
        RunningCrescentPainter(color: color, side: RunningCrescentSide.top),
      ),
      isFalse,
    );
  });

  test('pendulum amplitude grows, reverses, and loops', () {
    expect(RunningCrescentPendulum.startAmplitude, 0.75);
    final extrema = [
      for (var k = 0; k <= 6; k++) RunningCrescentPendulum.rotationAt(k / 6),
    ];
    expect(
      extrema.first,
      closeTo(RunningCrescentPendulum.maxSweep * 0.75, 1e-9),
    );
    expect(extrema.first, greaterThan(0));
    for (var k = 0; k < 6; k++) {
      expect(extrema[k] * extrema[k + 1], lessThan(0));
    }
    final magnitudes = extrema.map((angle) => angle.abs()).toList();
    expect(magnitudes[0], lessThan(magnitudes[1]));
    expect(magnitudes[1], lessThan(magnitudes[2]));
    expect(magnitudes[2], lessThan(magnitudes[3]));
    expect(magnitudes[3], greaterThan(magnitudes[4]));
    expect(magnitudes[4], greaterThan(magnitudes[5]));
    expect(magnitudes[5], greaterThan(magnitudes[6]));
    expect(RunningCrescentPendulum.rotationAt(1), closeTo(extrema.first, 1e-9));
    expect(
      RunningCrescentPendulum.rotationAt(3.25),
      closeTo(RunningCrescentPendulum.rotationAt(0.25), 1e-9),
    );
    expect(
      (RunningCrescentPendulum.rotationAt(0.002) - extrema.first).abs(),
      lessThan(0.01),
    );
  });

  testWidgets('clicking an idle pin launches immediately and pendulums once', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    const indicatorKey = ValueKey<String>('apps-running-Alacritty.desktop');
    expect(find.byKey(indicatorKey), findsNothing);

    await tester.tap(pin);
    // The launch is dispatched synchronously; the pendulum never awaits it.
    expect(appsBloc.events.single, isA<AppsLaunchRequested>());
    await tester.pump();
    final indicator = find.byKey(indicatorKey);
    expect(indicator, findsOneWidget);
    expect(
      tester.widget<RunningCrescent>(indicator).side,
      RunningCrescentSide.bottom,
    );
    expect(appsOrbitDuration, const Duration(milliseconds: 800));

    // Launch motion is the pendulum, not a circular orbit.
    final startAngle = _rotationOf(tester, indicator);
    expect(startAngle, closeTo(RunningCrescentPendulum.rotationAt(0), 0.15));
    await tester.pump(const Duration(milliseconds: 400));
    final oppositeAngle = _rotationOf(tester, indicator);
    expect(
      oppositeAngle,
      closeTo(RunningCrescentPendulum.rotationAt(1 / 6), 0.15),
    );
    expect(oppositeAngle, lessThan(0));
    expect(oppositeAngle.abs(), greaterThan(startAngle.abs()));
    await tester.pump(const Duration(milliseconds: 400));
    // Still swinging at 800 ms, where a one-shot orbit would have finished.
    expect(indicator, findsOneWidget);
    expect(
      _rotationOf(tester, indicator),
      closeTo(RunningCrescentPendulum.rotationAt(1 / 3), 0.15),
    );

    // One pendulum cycle later the idle pin returns to having no crescent.
    await tester.pump(RunningCrescentPendulum.period);
    await tester.pump();
    expect(indicator, findsNothing);
    expect(_motionTransform(indicator), findsNothing);
  });

  testWidgets('an urgent running window loops a right-crescent pendulum', (
    tester,
  ) async {
    const apps = AppsState(resolved: [_firefox]);
    const windows = WindowsState([
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
        urgent: true,
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_firefox],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );
    await tester.pump();
    final indicator = find.byKey(
      const ValueKey<String>('apps-window-running-w2'),
    );
    expect(indicator, findsOneWidget);
    final crescent = tester.widget<RunningCrescent>(indicator);
    expect(crescent.side, RunningCrescentSide.right);
    expect(crescent.color, _accent.color);
    expect(
      _rotationOf(tester, indicator),
      closeTo(RunningCrescentPendulum.rotationAt(0), 0.15),
    );

    await tester.pump(const Duration(milliseconds: 400));
    final opposite = _rotationOf(tester, indicator);
    expect(opposite, closeTo(RunningCrescentPendulum.rotationAt(1 / 6), 0.15));
    expect(opposite, lessThan(0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      _rotationOf(tester, indicator),
      closeTo(RunningCrescentPendulum.rotationAt(1 / 3), 0.15),
    );

    // Clicking focuses immediately while the pendulum keeps looping.
    await tester.tap(find.byKey(const ValueKey<String>('apps-window-w2')));
    expect(windowsBloc.events.single, isA<WindowsFocusRequested>());
    await tester.pump(const Duration(milliseconds: 400));
    expect(_motionTransform(indicator), findsOneWidget);
    await tester.pump(RunningCrescentPendulum.period);
    expect(_motionTransform(indicator), findsOneWidget);
    expect(
      tester.widget<RunningCrescent>(indicator).side,
      RunningCrescentSide.right,
    );
  });

  testWidgets('an urgent matching pinned window loops a bottom pendulum', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    const focused = WindowInfo(
      id: 'w-focused',
      title: 'Terminal',
      appId: 'Alacritty',
      workspaceId: '2',
      workspaceName: '2',
      focused: true,
    );
    const urgent = WindowInfo(
      id: 'w-urgent',
      title: 'htop',
      appId: 'Alacritty',
      workspaceId: '3',
      workspaceName: '3',
      urgent: true,
    );
    const windows = WindowsState([focused, urgent]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );
    await tester.pump();
    final indicator = find.byKey(
      const ValueKey<String>('apps-running-Alacritty.desktop'),
    );
    expect(indicator, findsOneWidget);
    expect(
      tester.widget<RunningCrescent>(indicator).side,
      RunningCrescentSide.bottom,
    );
    expect(
      _rotationOf(tester, indicator),
      closeTo(RunningCrescentPendulum.rotationAt(0), 0.15),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      _rotationOf(tester, indicator),
      closeTo(RunningCrescentPendulum.rotationAt(1 / 6), 0.15),
    );
    await tester.pump(RunningCrescentPendulum.period);
    expect(indicator, findsOneWidget);
    expect(_motionTransform(indicator), findsOneWidget);
  });

  testWidgets('a newly shown running indicator orbits once then stays static', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    const running = WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    const indicatorKey = ValueKey<String>('apps-running-Alacritty.desktop');
    expect(find.byKey(indicatorKey), findsNothing);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: running,
    );
    await tester.pump();
    expect(find.byKey(indicatorKey), findsOneWidget);
    expect(
      tester.widget<RunningCrescent>(find.byKey(indicatorKey)).side,
      RunningCrescentSide.bottom,
    );
    final indicator = find.byKey(indicatorKey);
    await tester.pump(const Duration(milliseconds: 100));
    // Running-state motion is a single circular orbit: it starts near zero
    // and sweeps forward, unlike the pendulum's side extremum.
    final orbitAngle = _rotationOf(tester, indicator);
    expect(orbitAngle, greaterThan(0));
    expect(orbitAngle, lessThan(1.2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_motionTransform(indicator), findsOneWidget);
    await tester.pump(appsOrbitDuration);
    await tester.pump();
    // Static bottom crescent stays; the orbit has settled.
    expect(indicator, findsOneWidget);
    expect(_motionTransform(indicator), findsNothing);
    expect(
      tester.widget<RunningCrescent>(indicator).side,
      RunningCrescentSide.bottom,
    );
  });

  testWidgets('disableAnimations skips motion but keeps static indicators', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    const running = WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
      disableAnimations: true,
    );
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    const indicatorKey = ValueKey<String>('apps-running-Alacritty.desktop');

    await tester.tap(pin);
    expect(appsBloc.events.single, isA<AppsLaunchRequested>());
    await tester.pump();
    expect(find.byKey(indicatorKey), findsNothing);
    await tester.pump(appsOrbitDuration);
    expect(find.byKey(indicatorKey), findsNothing);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: running,
      disableAnimations: true,
    );
    await tester.pump();
    final indicator = find.byKey(indicatorKey);
    expect(indicator, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_motionTransform(indicator), findsNothing);
    expect(indicator, findsOneWidget);

    // An urgent window shows its static crescent without pendulum motion.
    const urgentWindows = WindowsState([
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
        urgent: true,
      ),
    ]);
    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: const AppsState(resolved: [_firefox]),
      windows: urgentWindows,
      disableAnimations: true,
    );
    await tester.pump();
    final urgentIndicator = find.byKey(
      const ValueKey<String>('apps-window-running-w2'),
    );
    expect(urgentIndicator, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_motionTransform(urgentIndicator), findsNothing);
    expect(
      tester.widget<RunningCrescent>(urgentIndicator).side,
      RunningCrescentSide.right,
    );
  });

  testWidgets('hovered app icon pops out at 2x above the card unclipped', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);
    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );

    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    final card = find.byType(SystemBarCard);
    final overlay = find.byKey(
      const ValueKey<String>('apps-pin-hover-Alacritty.desktop'),
    );
    final beforeRect = tester.getRect(pin);
    final beforeCardRect = tester.getRect(card);
    expect(overlay, findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(pin));
    await tester.pump();
    await tester.pump();
    expect(overlay, findsOneWidget);
    final scaleTransition = find.ancestor(
      of: overlay,
      matching: find.byType(ScaleTransition),
    );
    double scale() =>
        tester.widget<ScaleTransition>(scaleTransition.first).scale.value;
    expect(scale(), closeTo(1.0, 0.05));
    await tester.pump(const Duration(milliseconds: 75));
    expect(scale(), greaterThan(1.0));
    expect(scale(), lessThan(2.0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(scale(), closeTo(2.0, 0.01));

    // Painted in the overlay above the card chrome, not clipped by it: the
    // portal's render object is reparented into the Overlay theater rather
    // than living under the card's render subtree.
    final cardRender = tester.renderObject(card);
    RenderObject? ancestor = tester.renderObject(overlay).parent;
    var underCard = false;
    while (ancestor != null) {
      if (ancestor == cardRender) {
        underCard = true;
        break;
      }
      ancestor = ancestor.parent;
    }
    expect(underCard, isFalse);
    final overlayAncestor = find.ancestor(
      of: overlay,
      matching: find.byType(Overlay),
    );
    expect(overlayAncestor, findsWidgets);
    expect(
      tester.widget<Overlay>(overlayAncestor.first).clipBehavior,
      Clip.none,
    );
    expect(
      find.ancestor(of: overlay, matching: find.byType(ClipRRect)),
      findsNothing,
    );
    expect(
      find.ancestor(of: overlay, matching: find.byType(ClipRect)),
      findsNothing,
    );
    final overlayRect = tester.getRect(overlay);
    expect(overlayRect.width, closeTo(20, 0.5));
    expect(overlayRect.height, closeTo(20, 0.5));
    expect(overlayRect.center.dx, closeTo(beforeRect.center.dx, 0.5));
    expect(overlayRect.center.dy, closeTo(beforeRect.center.dy, 0.5));
    expect(tester.getRect(pin), beforeRect);
    expect(tester.getRect(card), beforeCardRect);
    expect(tester.getSize(pin), const Size(22, 22));
    expect(tester.takeException(), isNull);

    await gesture.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(scale(), lessThan(2.0));
    expect(scale(), greaterThan(1.0));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(overlay, findsNothing);
    expect(tester.getRect(pin), beforeRect);
    expect(tester.getRect(card), beforeCardRect);
  });

  testWidgets('hover scale is disabled under disableAnimations', (
    tester,
  ) async {
    const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);
    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
      disableAnimations: true,
    );
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    final beforeRect = tester.getRect(pin);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(pin));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey<String>('apps-pin-hover-Alacritty.desktop')),
      findsNothing,
    );
    expect(tester.getRect(pin), beforeRect);
  });

  testWidgets('a running pin focuses its window; idle pin launches', (
    tester,
  ) async {
    final apps = const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final running = const WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: running);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: running,
    );
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    expect(pin, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('apps-running-Alacritty.desktop')),
      findsOneWidget,
    );
    await tester.tap(pin);
    await tester.pump();
    expect(windowsBloc.events.single, isA<WindowsFocusRequested>());
    expect(
      (windowsBloc.events.single as WindowsFocusRequested).window.id,
      'w1',
    );
    expect(appsBloc.events, isEmpty);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    expect(
      find.byKey(const ValueKey<String>('apps-running-Alacritty.desktop')),
      findsNothing,
    );
    await tester.tap(pin);
    await tester.pump();
    expect(appsBloc.events.single, isA<AppsLaunchRequested>());
    expect(
      (appsBloc.events.single as AppsLaunchRequested).pin.desktopId,
      'Alacritty.desktop',
    );
  });

  testWidgets('a window click requests its workspace focus', (tester) async {
    final apps = const AppsState(resolved: [_firefox]);
    final windows = const WindowsState([
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_firefox],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );
    await tester.tap(find.byKey(const ValueKey<String>('apps-window-w2')));
    await tester.pump();

    expect(windowsBloc.events.single, isA<WindowsFocusRequested>());
    expect(
      (windowsBloc.events.single as WindowsFocusRequested).window.id,
      'w2',
    );
  });

  testWidgets('an app with no artwork falls back to the app-window glyph', (
    tester,
  ) async {
    final apps = const AppsState(
      pins: [_alacrittyPin],
      resolved: [
        DesktopApp(
          desktopId: 'Alacritty.desktop',
          name: 'Alacritty',
          icon: 'Alacritty',
          exec: 'alacritty',
          wmClass: 'Alacritty',
        ),
      ],
    );
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );

    expect(find.byIcon(LucideIcons.appWindow), findsOneWidget);
  });

  testWidgets('tooltips carry the idle pin state and window workspace', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final apps = const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final windows = const WindowsState([
      WindowInfo(
        id: 'w2',
        title: 'Inbox',
        appId: 'firefox',
        workspaceId: '1',
        workspaceName: '1',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty, _firefox],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: windows);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: windows,
    );

    expect(find.bySemanticsLabel('Alacritty — not running'), findsOneWidget);
    expect(find.bySemanticsLabel('Inbox — 1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('apps-pins-divider')),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('a running pin reports running and clears when closed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final apps = const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
    final running = const WindowsState([
      WindowInfo(
        id: 'w1',
        title: 'Terminal',
        appId: 'Alacritty',
        workspaceId: '2',
        workspaceName: '2',
      ),
    ]);
    final appsBloc = _RecordingAppsBloc(
      catalog: const [_alacritty],
      initial: apps,
    );
    final windowsBloc = _RecordingWindowsBloc(initial: running);
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: running,
    );
    expect(find.bySemanticsLabel('Alacritty — running'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('apps-running-Alacritty.desktop')),
      findsOneWidget,
    );

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: apps,
      windows: const WindowsState(),
    );
    expect(find.bySemanticsLabel('Alacritty — not running'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('apps-running-Alacritty.desktop')),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('an empty module renders nothing', (tester) async {
    final appsBloc = _RecordingAppsBloc(
      catalog: const <DesktopApp>[],
      initial: const AppsState(),
    );
    final windowsBloc = _RecordingWindowsBloc(initial: const WindowsState());
    addTearDown(appsBloc.close);
    addTearDown(windowsBloc.close);

    await _pump(
      tester,
      appsBloc: appsBloc,
      windowsBloc: windowsBloc,
      apps: const AppsState(),
      windows: const WindowsState(),
    );

    expect(find.byType(AppsPill), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('apps-pin-Alacritty.desktop')),
      findsNothing,
    );
  });
}
