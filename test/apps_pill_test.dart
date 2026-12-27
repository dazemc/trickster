import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/apps.dart';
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
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: Size(800, 600)),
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
    // Sample every contour: the whole crescent stays inside the 20x18 cell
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
