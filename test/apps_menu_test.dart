import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/apps_menu.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));
const _click = Offset(120, 10);

const _window = WindowInfo(
  id: 'w2',
  title: 'Inbox',
  appId: 'firefox',
  workspaceId: '1',
  workspaceName: '1',
);

const _firefox = DesktopApp(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  exec: 'firefox',
  desktopFilePath: '/apps/firefox.desktop',
);

const _firefoxPin = AppPin(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  wmClass: '',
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
  }) : _catalogApps = catalog,
       super(catalog: _FakeCatalog(catalog));

  final List<DesktopApp> _catalogApps;
  final List<AppsEvent> events = <AppsEvent>[];

  @override
  void add(AppsEvent event) {
    events.add(event);
    if (event is! AppsLaunchRequested) {
      super.add(event);
    }
  }

  @override
  DesktopApp? desktopForWindow(WindowInfo window) =>
      matchDesktopApp(_catalogApps, appId: window.appId, title: window.title);

  @override
  Future<String?> iconPathForWindow(WindowInfo window) async => null;
}

class _RecordingWindowsBloc extends WindowsBloc {
  _RecordingWindowsBloc() : super(initial: const WindowsState([_window]));

  final List<WindowsEvent> events = <WindowsEvent>[];

  @override
  void add(WindowsEvent event) {
    events.add(event);
  }
}

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell()
    : super(channel: const MethodChannel('test/trickster/apps'));

  final opened = <(int, String)>[];
  final shown = <int>[];
  final closed = <int>[];
  var nextViewId = 300;
  var failOpen = false;

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async {
    opened.add((barViewId, side));
    if (failOpen) {
      return null;
    }
    return nextViewId++;
  }

  @override
  Future<void> showMenuSurface({required int viewId}) async {
    shown.add(viewId);
  }

  @override
  Future<void> closeMenuSurface({required int viewId}) async {
    closed.add(viewId);
  }
}

void _request(AppsMenuBloc menu, AppsMenuTarget target) {
  menu.add(
    AppsMenuRequested(
      barViewId: 0,
      target: target,
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

class _Harness {
  _Harness({
    required this.menu,
    required this.shell,
    required this.apps,
    required this.windows,
    required this.settings,
    required this.workspaces,
    required this.saved,
  });

  final AppsMenuBloc menu;
  final _FakeLayerShell shell;
  final _RecordingAppsBloc apps;
  final _RecordingWindowsBloc windows;
  final SettingsBloc settings;
  final WorkspacesBloc workspaces;
  final List<BarSettings> saved;

  static _Harness create({List<AppPin> pins = const <AppPin>[]}) {
    final shell = _FakeLayerShell();
    final saved = <BarSettings>[];
    return _Harness(
      menu: AppsMenuBloc(layerShell: shell),
      shell: shell,
      apps: _RecordingAppsBloc(
        catalog: const [_firefox],
        initial: AppsState(pins: pins),
      ),
      windows: _RecordingWindowsBloc(),
      settings: SettingsBloc(
        BarSettings(apps: AppsOptions(pins: pins)),
        (next) async => saved.add(next),
      ),
      workspaces: WorkspacesBloc(
        initial: const WorkspacesState([
          Workspace(id: '1', name: '1'),
          Workspace(id: '2', name: '2'),
        ]),
      ),
      saved: saved,
    );
  }
}

Future<_Harness> _pumpMenu(
  WidgetTester tester, {
  required AppsMenuTarget target,
  List<AppPin> pins = const <AppPin>[],
}) async {
  final harness = _Harness.create(pins: pins);
  _request(harness.menu, target);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<AppsMenuBloc>.value(value: harness.menu),
        BlocProvider<AppsBloc>.value(value: harness.apps),
        BlocProvider<WindowsBloc>.value(value: harness.windows),
        BlocProvider<SettingsBloc>.value(value: harness.settings),
        BlocProvider<WorkspacesBloc>.value(value: harness.workspaces),
      ],
      child: TricksterLocalizationScope(
        child: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: TapRegionSurface(
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (context) =>
                      BlocBuilder<AppsMenuBloc, AppsMenuState>(
                        builder: (context, state) {
                          final session = state.session;
                          if (session == null) {
                            return const SizedBox.shrink();
                          }
                          return AppsMenuSurface(session: session);
                        },
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(harness.menu.close);
  addTearDown(harness.apps.close);
  addTearDown(harness.windows.close);
  addTearDown(harness.settings.close);
  addTearDown(harness.workspaces.close);
  return harness;
}

void main() {
  group('AppsMenuBloc', () {
    test('opens one overlay surface and keeps the session', () async {
      final shell = _FakeLayerShell();
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);

      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      expect(shell.opened, [(0, 'top')]);
      expect(shell.shown, [300]);
      expect(menu.state.session!.viewId, 300);
      expect(menu.state.isAppsMenuView(300), isTrue);
    });

    test('a duplicate request never opens a second surface', () async {
      final shell = _FakeLayerShell();
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);

      _request(menu, const AppsMenuWindowTarget(_window));
      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      expect(shell.opened, hasLength(1));
      expect(shell.shown, hasLength(1));
    });

    test('dismissing closes the native surface', () async {
      final shell = _FakeLayerShell();
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);
      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      menu.add(const AppsMenuDismissed());
      await pumpEventQueue();

      expect(menu.state.session, isNull);
      expect(shell.closed, [300]);
    });

    test('a failed surface leaves no session', () async {
      final shell = _FakeLayerShell()..failOpen = true;
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);

      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      expect(menu.state.session, isNull);
      expect(shell.shown, isEmpty);
    });

    test('a missing retained view drops the session', () async {
      final shell = _FakeLayerShell();
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);
      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      menu.add(const AppsMenuViewsRetained(<int>{999}));
      await pumpEventQueue();

      expect(menu.state.session, isNull);
      expect(menu.state.menuViewIds, isEmpty);
    });

    test('state json round-trips its view bookkeeping', () async {
      final shell = _FakeLayerShell();
      final menu = AppsMenuBloc(layerShell: shell);
      addTearDown(menu.close);
      _request(menu, const AppsMenuWindowTarget(_window));
      await pumpEventQueue();

      final decoded = AppsMenuState.fromJson(menu.state.toJson());

      expect(decoded.menuViewIds, menu.state.menuViewIds);
      expect(decoded.session, isNull);
    });
  });

  group('apps menu surface', () {
    testWidgets('a window offers close, move, and pin', (tester) async {
      await _pumpMenu(tester, target: const AppsMenuWindowTarget(_window));

      expect(find.text('Close'), findsOneWidget);
      expect(find.text('Send to workspace'), findsOneWidget);
      expect(find.text('Pin to bar'), findsOneWidget);
    });

    testWidgets('close dispatches before dismissing', (tester) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuWindowTarget(_window),
      );

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(harness.windows.events.single, isA<WindowsCloseRequested>());
      expect(
        (harness.windows.events.single as WindowsCloseRequested).window.id,
        'w2',
      );
      expect(harness.menu.state.session, isNull);
      expect(harness.shell.closed, [300]);
    });

    testWidgets('move lists every other workspace and dispatches it', (
      tester,
    ) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuWindowTarget(_window),
      );

      await tester.tap(find.text('Send to workspace'));
      await tester.pumpAndSettle();
      expect(find.text('Workspace 1'), findsNothing);
      await tester.tap(find.text('Workspace 2'));
      await tester.pumpAndSettle();

      final move = harness.windows.events.single;
      expect(move, isA<WindowsMoveRequested>());
      expect((move as WindowsMoveRequested).workspace.id, '2');
      expect((move).window.id, 'w2');
    });

    testWidgets('pin writes the matched desktop entry to settings', (
      tester,
    ) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuWindowTarget(_window),
      );

      await tester.tap(find.text('Pin to bar'));
      await tester.pumpAndSettle();

      expect(harness.settings.state.apps.pins, hasLength(1));
      final pin = harness.settings.state.apps.pins.single;
      expect(pin.desktopId, 'firefox.desktop');
      expect(pin.name, 'Firefox');
      expect(pin.icon, 'firefox');
      expect(harness.saved.single.apps.pins, [pin]);
      expect(harness.menu.state.session, isNull);
    });

    testWidgets('an already pinned window offers no pin entry', (tester) async {
      await _pumpMenu(
        tester,
        target: const AppsMenuWindowTarget(_window),
        pins: const [_firefoxPin],
      );

      expect(find.text('Pin to bar'), findsNothing);
    });

    testWidgets('a pin offers launch and unpin', (tester) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuPinTarget(_firefoxPin),
        pins: const [_firefoxPin],
      );

      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();
      expect(harness.apps.events.single, isA<AppsLaunchRequested>());
      expect(harness.menu.state.session, isNull);
    });

    testWidgets('unpin removes the pin from settings', (tester) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuPinTarget(_firefoxPin),
        pins: const [_firefoxPin],
      );

      await tester.tap(find.text('Unpin'));
      await tester.pumpAndSettle();

      expect(harness.settings.state.apps.pins, isEmpty);
      expect(harness.saved.single.apps.pins, isEmpty);
      expect(harness.menu.state.session, isNull);
    });

    testWidgets('Escape dismisses and tapping outside dismisses', (
      tester,
    ) async {
      final harness = await _pumpMenu(
        tester,
        target: const AppsMenuWindowTarget(_window),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(harness.menu.state.session, isNull);

      harness.menu.add(
        AppsMenuRequested(
          barViewId: 0,
          target: const AppsMenuWindowTarget(_window),
          accent: _accent,
          click: _click,
          side: SystemBarSide.top,
          thickness: 32,
        ),
      );
      await tester.pumpAndSettle();
      expect(harness.menu.state.session, isNotNull);

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(harness.menu.state.session, isNull);
    });
  });
}
