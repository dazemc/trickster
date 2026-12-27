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

    // The pinned app keeps its slot and shows an accent running dot; its
    // window is not duplicated as a separate running icon.
    final pin = find.byKey(
      const ValueKey<String>('apps-pin-Alacritty.desktop'),
    );
    expect(pin, findsOneWidget);
    final indicator = find.byKey(
      const ValueKey<String>('apps-running-Alacritty.desktop'),
    );
    expect(indicator, findsOneWidget);
    final decoration =
        tester.widget<Container>(indicator).decoration! as BoxDecoration;
    expect(decoration.color, _accent.color);
    expect(decoration.shape, BoxShape.circle);
    expect(tester.getSize(indicator), const Size(10, 10));
    expect(decoration.border, isA<Border>());
    expect((decoration.border! as Border).top.width, 1.5);
    expect(find.byKey(const ValueKey<String>('apps-window-w1')), findsNothing);
    final window = find.byKey(const ValueKey<String>('apps-window-w2'));
    expect(window, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('apps-pins-divider')),
      findsNothing,
    );
    expect(tester.getTopLeft(pin).dx, lessThan(tester.getTopLeft(window).dx));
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
