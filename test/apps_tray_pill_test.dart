import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/apps.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/pill.dart';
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
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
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

const _qbittorrent = DesktopApp(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  exec: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
  desktopFilePath: '/apps/org.qbittorrent.qBittorrent.desktop',
);

const _alacrittyPin = AppPin(
  desktopId: 'Alacritty.desktop',
  name: 'Alacritty',
  icon: 'Alacritty',
  wmClass: 'Alacritty',
);

const _qbittorrentPin = AppPin(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
);

const _trayQbittorrent = SystemTrayItem(
  id: 'status-notifier:org.qbittorrent.qBittorrent:/StatusNotifierItem',
  title: 'qBittorrent',
  status: SystemTrayStatus.active,
  iconName: 'qbittorrent',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
);

const _trayFirefox = SystemTrayItem(
  id: 'status-notifier:firefox:/StatusNotifierItem',
  title: 'Firefox',
  status: SystemTrayStatus.active,
  iconName: 'firefox',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
);

const _trayAlacritty = SystemTrayItem(
  id: 'status-notifier:Alacritty:/StatusNotifierItem',
  title: 'Alacritty',
  status: SystemTrayStatus.active,
  iconName: 'Alacritty',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
);

const _qbittorrentWindow = WindowInfo(
  id: 'w-qb',
  title: 'qBittorrent 4.6',
  appId: 'org.qbittorrent.qBittorrent',
  workspaceId: '2',
  workspaceName: '2',
  focused: true,
);

const _firefoxWindow = WindowInfo(
  id: 'w-ff',
  title: 'Inbox',
  appId: 'firefox',
  workspaceId: '1',
  workspaceName: '1',
);

const _alacrittyWindow = WindowInfo(
  id: 'w-alacritty',
  title: 'Terminal',
  appId: 'Alacritty',
  workspaceId: '2',
  workspaceName: '2',
);

const _alacrittyWindow2 = WindowInfo(
  id: 'w-alacritty-2',
  title: 'htop',
  appId: 'Alacritty',
  workspaceId: '3',
  workspaceName: '3',
);

const _trayQbittorrentKey = ValueKey<String>(
  'tray-item-status-notifier:org.qbittorrent.qBittorrent:/StatusNotifierItem',
);
const _trayFirefoxKey = ValueKey<String>(
  'tray-item-status-notifier:firefox:/StatusNotifierItem',
);
const _trayAlacrittyKey = ValueKey<String>(
  'tray-item-status-notifier:Alacritty:/StatusNotifierItem',
);
const _alacrittyPinKey = ValueKey<String>('apps-pin-Alacritty.desktop');
const _qbittorrentPinKey = ValueKey<String>(
  'apps-pin-org.qbittorrent.qBittorrent.desktop',
);
const _firefoxWindowKey = ValueKey<String>('apps-window-w-ff');
const _qbittorrentWindowKey = ValueKey<String>('apps-window-w-qb');
const _alacrittyWindowKey = ValueKey<String>('apps-window-w-alacritty');
const _alacrittyWindow2Key = ValueKey<String>('apps-window-w-alacritty-2');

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
  _RecordingAppsBloc({required this.catalogApps, required super.initial})
    : super(catalog: _FakeCatalog(catalogApps));

  final List<DesktopApp> catalogApps;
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
      matchDesktopApp(catalogApps, appId: window.appId, title: window.title);

  @override
  Future<String?> iconPathForWindow(WindowInfo window) async => null;

  @override
  Future<String?> iconPathForPin(AppPin pin) async => null;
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

typedef _MergedHarness = ({
  _RecordingAppsBloc apps,
  _RecordingWindowsBloc windows,
});

Future<_MergedHarness> _pumpMerged(
  WidgetTester tester, {
  required AppsState apps,
  required WindowsState windows,
  required List<SystemTrayItem> trayItems,
  List<DesktopApp> catalog = const <DesktopApp>[],
  void Function(SystemTrayItem item, Offset position)? onActivateTray,
  bool vertical = false,
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
}) async {
  final appsBloc = _RecordingAppsBloc(catalogApps: catalog, initial: apps);
  final windowsBloc = _RecordingWindowsBloc(initial: windows);
  final trayBloc = TrayBloc(initial: TrayState(trayItems));
  addTearDown(appsBloc.close);
  addTearDown(windowsBloc.close);
  addTearDown(trayBloc.close);
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: Size(800, 600)),
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<AppsBloc>.value(value: appsBloc),
              BlocProvider<WindowsBloc>.value(value: windowsBloc),
              BlocProvider<TrayBloc>.value(value: trayBloc),
            ],
            child: Center(
              child: AppsTrayPill(
                accent: _accent,
                apps: apps,
                windows: windows,
                trayItems: trayItems,
                onActivateTray: onActivateTray ?? (item, position) {},
                side: side,
                thickness: thickness,
                vertical: vertical,
                artwork: _NoArtworkCache(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return (apps: appsBloc, windows: windowsBloc);
}

void main() {
  group('tray/app deduplication identities', () {
    test('keeps app names from the id, ignores unique and SNI bus names', () {
      const unique = SystemTrayItem(
        id: 'status-notifier::1.23:/StatusNotifierItem',
        title: '',
        status: SystemTrayStatus.active,
        iconName: '',
        iconThemePath: '',
        iconPixmap: null,
        menuAvailable: false,
        primaryOpensMenu: false,
      );
      const generic = SystemTrayItem(
        id: 'status-notifier:org.kde.StatusNotifierItem-123-1:/StatusNotifierItem',
        title: '',
        status: SystemTrayStatus.active,
        iconName: '',
        iconThemePath: '',
        iconPixmap: null,
        menuAvailable: false,
        primaryOpensMenu: false,
      );
      expect(trayItemIdentities(unique), isEmpty);
      expect(trayItemIdentities(generic), isEmpty);
      expect(trayItemIdentities(_trayQbittorrent), contains('qbittorrent'));
    });

    test('matches exact names and meaningful containment, not short names', () {
      expect(
        appMatchesTrayIdentities(
          ['org.qbittorrent.qBittorrent'],
          <String>{'qbittorrent'},
        ),
        isTrue,
      );
      expect(
        appMatchesTrayIdentities(['Alacritty'], <String>{'alacritty'}),
        isTrue,
      );
      expect(
        appMatchesTrayIdentities(['Alacritty'], <String>{'firefox'}),
        isFalse,
      );
      expect(
        appMatchesTrayIdentities(['Application'], <String>{'app'}),
        isFalse,
      );
    });
  });

  group('segment mapping', () {
    AppPin? pinFor(WindowInfo window) =>
        window.appId == 'Alacritty' ? _alacrittyPin : null;
    DesktopApp? desktopFor(WindowInfo window) => matchDesktopApp(
      const [_alacritty, _firefox, _qbittorrent],
      appId: window.appId,
      title: window.title,
    );

    test('launch moves a pin to running; close returns it to idle', () {
      const apps = AppsState(pins: [_alacrittyPin], resolved: [_alacritty]);
      final idle = resolveAppsTraySegments(
        trayItems: const [],
        apps: apps,
        windows: const WindowsState(),
        pinForWindow: pinFor,
        desktopForWindow: desktopFor,
      );
      expect(idle.idlePins, [_alacrittyPin]);
      expect(idle.runningWindows, isEmpty);

      final running = resolveAppsTraySegments(
        trayItems: const [],
        apps: apps,
        windows: const WindowsState([_alacrittyWindow, _alacrittyWindow2]),
        pinForWindow: pinFor,
        desktopForWindow: desktopFor,
      );
      expect(running.idlePins, isEmpty);
      expect(running.runningWindows, [_alacrittyWindow, _alacrittyWindow2]);

      final closed = resolveAppsTraySegments(
        trayItems: const [],
        apps: apps,
        windows: const WindowsState(),
        pinForWindow: pinFor,
        desktopForWindow: desktopFor,
      );
      expect(closed.idlePins, [_alacrittyPin]);
      expect(closed.runningWindows, isEmpty);
    });

    test('tray preference hides the matching pin and its windows', () {
      const apps = AppsState(
        pins: [_alacrittyPin, _qbittorrentPin],
        resolved: [_alacritty, _qbittorrent],
      );
      final segments = resolveAppsTraySegments(
        trayItems: const [_trayQbittorrent],
        apps: apps,
        windows: const WindowsState([_qbittorrentWindow, _firefoxWindow]),
        pinForWindow: (window) => window.appId == 'org.qbittorrent.qBittorrent'
            ? _qbittorrentPin
            : null,
        desktopForWindow: desktopFor,
      );
      expect(segments.trayItems, [_trayQbittorrent]);
      expect(segments.idlePins, [_alacrittyPin]);
      expect(segments.runningWindows, [_firefoxWindow]);
    });

    test('a running unpinned window stays in the running segment', () {
      final segments = resolveAppsTraySegments(
        trayItems: const [],
        apps: const AppsState(pins: [_alacrittyPin], resolved: [_alacritty]),
        windows: const WindowsState([_firefoxWindow]),
        pinForWindow: pinFor,
        desktopForWindow: desktopFor,
      );
      expect(segments.idlePins, [_alacrittyPin]);
      expect(segments.runningWindows, [_firefoxWindow]);
    });
  });

  group('AppsTrayPill', () {
    testWidgets('renders tray, divider, pins, divider, running in one card', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_firefoxWindow]),
        trayItems: const [_trayQbittorrent],
        catalog: const [_alacritty, _firefox, _qbittorrent],
      );

      expect(find.byType(SystemBarCard), findsOneWidget);
      final tray = find.byKey(_trayQbittorrentKey);
      final trayDivider = find.byKey(appsTrayDividerKey);
      final pin = find.byKey(_alacrittyPinKey);
      final pinsDivider = find.byKey(appsPinsDividerKey);
      final window = find.byKey(_firefoxWindowKey);
      expect(tray, findsOneWidget);
      expect(trayDivider, findsOneWidget);
      expect(pin, findsOneWidget);
      expect(pinsDivider, findsOneWidget);
      expect(window, findsOneWidget);
      expect(tester.getSize(trayDivider), const Size(2, 22));
      expect(tester.getSize(pinsDivider), const Size(2, 22));
      for (final divider in [trayDivider, pinsDivider]) {
        final box = tester.widget<Container>(divider);
        final decoration = box.decoration! as BoxDecoration;
        expect(decoration.color, _accent.color);
        expect(
          decoration.borderRadius,
          const BorderRadius.all(Radius.circular(1)),
        );
      }
      expect(
        tester.getCenter(tray).dx,
        lessThan(tester.getCenter(trayDivider).dx),
      );
      expect(
        tester.getCenter(trayDivider).dx,
        lessThan(tester.getCenter(pin).dx),
      );
      expect(
        tester.getCenter(pin).dx,
        lessThan(tester.getCenter(pinsDivider).dx),
      );
      expect(
        tester.getCenter(pinsDivider).dx,
        lessThan(tester.getCenter(window).dx),
      );
    });

    testWidgets('draws only dividers between non-empty adjacent segments', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );

      // No tray: pinned | divider | running.
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_firefoxWindow]),
        trayItems: const [],
        catalog: const [_alacritty, _firefox],
      );
      expect(find.byKey(appsTrayDividerKey), findsNothing);
      expect(find.byKey(appsPinsDividerKey), findsOneWidget);

      // No pins: tray | divider | running.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpMerged(
        tester,
        apps: const AppsState(),
        windows: const WindowsState([_firefoxWindow]),
        trayItems: const [_trayQbittorrent],
        catalog: const [_firefox, _qbittorrent],
      );
      expect(find.byKey(appsTrayDividerKey), findsOneWidget);
      expect(find.byKey(appsPinsDividerKey), findsNothing);

      // No running: tray | divider | pinned.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState(),
        trayItems: const [_trayQbittorrent],
        catalog: const [_alacritty, _qbittorrent],
      );
      expect(find.byKey(appsTrayDividerKey), findsOneWidget);
      expect(find.byKey(appsPinsDividerKey), findsNothing);

      // One segment only: no divider.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState(),
        trayItems: const [],
        catalog: const [_alacritty],
      );
      expect(find.byKey(appsTrayDividerKey), findsNothing);
      expect(find.byKey(appsPinsDividerKey), findsNothing);
      expect(find.byKey(_alacrittyPinKey), findsOneWidget);
    });

    testWidgets('renders nothing when every segment is empty', (tester) async {
      await _pumpMerged(
        tester,
        apps: const AppsState(),
        windows: const WindowsState(),
        trayItems: const [],
      );
      expect(find.byType(SystemBarCard), findsNothing);
      expect(find.byKey(appsTrayDividerKey), findsNothing);
      expect(find.byKey(appsPinsDividerKey), findsNothing);
      expect(tester.getSize(find.byType(AppsTrayPill)), Size.zero);
    });

    testWidgets('vertical layout stacks segments with horizontal dividers', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_firefoxWindow]),
        trayItems: const [_trayQbittorrent],
        catalog: const [_alacritty, _firefox, _qbittorrent],
        vertical: true,
        side: SystemBarSide.left,
        thickness: 72,
      );

      final tray = find.byKey(_trayQbittorrentKey);
      final trayDivider = find.byKey(appsTrayDividerKey);
      final pin = find.byKey(_alacrittyPinKey);
      final pinsDivider = find.byKey(appsPinsDividerKey);
      final window = find.byKey(_firefoxWindowKey);
      expect(tester.getSize(trayDivider), const Size(22, 2));
      expect(tester.getSize(pinsDivider), const Size(22, 2));
      for (final divider in [trayDivider, pinsDivider]) {
        final box = tester.widget<Container>(divider);
        final decoration = box.decoration! as BoxDecoration;
        expect(decoration.color, _accent.color);
        expect(
          decoration.borderRadius,
          const BorderRadius.all(Radius.circular(1)),
        );
      }
      expect(
        tester.getCenter(tray).dy,
        lessThan(tester.getCenter(trayDivider).dy),
      );
      expect(
        tester.getCenter(trayDivider).dy,
        lessThan(tester.getCenter(pin).dy),
      );
      expect(
        tester.getCenter(pin).dy,
        lessThan(tester.getCenter(pinsDivider).dy),
      );
      expect(
        tester.getCenter(pinsDivider).dy,
        lessThan(tester.getCenter(window).dy),
      );
    });

    testWidgets('prefers the tray over matching pins and windows', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin, _qbittorrentPin],
        resolved: [_alacritty, _qbittorrent],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_qbittorrentWindow, _firefoxWindow]),
        trayItems: const [_trayQbittorrent],
        catalog: const [_alacritty, _firefox, _qbittorrent],
      );

      expect(find.byKey(_trayQbittorrentKey), findsOneWidget);
      expect(find.byKey(_qbittorrentPinKey), findsNothing);
      expect(find.byKey(_qbittorrentWindowKey), findsNothing);
      expect(find.byKey(_alacrittyPinKey), findsOneWidget);
      expect(find.byKey(_firefoxWindowKey), findsOneWidget);
      expect(find.byKey(appsTrayDividerKey), findsOneWidget);
      expect(find.byKey(appsPinsDividerKey), findsOneWidget);
    });

    testWidgets('drops an exact-name pin and its windows in favor of tray', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_alacrittyWindow]),
        trayItems: const [_trayAlacritty],
        catalog: const [_alacritty],
      );

      expect(find.byKey(_alacrittyPinKey), findsNothing);
      expect(find.byKey(_alacrittyWindowKey), findsNothing);
      expect(find.byKey(_trayAlacrittyKey), findsOneWidget);
      expect(find.byKey(appsTrayDividerKey), findsNothing);
      expect(find.byKey(appsPinsDividerKey), findsNothing);
    });

    testWidgets('shows a running pinned app in running and hides its pin', (
      tester,
    ) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState([_alacrittyWindow, _alacrittyWindow2]),
        trayItems: const [],
        catalog: const [_alacritty],
      );

      expect(find.byKey(_alacrittyPinKey), findsNothing);
      expect(find.byKey(_alacrittyWindowKey), findsOneWidget);
      expect(find.byKey(_alacrittyWindow2Key), findsOneWidget);
      // Only the running segment is present.
      expect(find.byKey(appsPinsDividerKey), findsNothing);
      expect(find.byKey(appsTrayDividerKey), findsNothing);
    });

    testWidgets('keeps unrelated apps beside the tray', (tester) async {
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      await _pumpMerged(
        tester,
        apps: apps,
        windows: const WindowsState(),
        trayItems: const [_trayFirefox],
        catalog: const [_alacritty, _firefox],
      );

      expect(find.byKey(_trayFirefoxKey), findsOneWidget);
      expect(find.byKey(_alacrittyPinKey), findsOneWidget);
      expect(find.byKey(appsTrayDividerKey), findsOneWidget);
      expect(find.byKey(appsPinsDividerKey), findsNothing);
    });

    testWidgets('preserves tray and apps interactions and keys', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final activated = <(SystemTrayItem, Offset)>[];
      final apps = const AppsState(
        pins: [_alacrittyPin],
        resolved: [_alacritty],
      );
      const windows = WindowsState([_firefoxWindow]);
      final harness = await _pumpMerged(
        tester,
        apps: apps,
        windows: windows,
        trayItems: const [_trayQbittorrent],
        catalog: const [_alacritty, _firefox, _qbittorrent],
        onActivateTray: (item, position) => activated.add((item, position)),
      );

      await tester.tap(find.byKey(_trayQbittorrentKey));
      await tester.pump();
      expect(activated.single.$1.id, _trayQbittorrent.id);

      await tester.tap(find.byKey(_alacrittyPinKey));
      await tester.pump();
      expect(harness.apps.events.single, isA<AppsLaunchRequested>());
      expect(
        (harness.apps.events.single as AppsLaunchRequested).pin.desktopId,
        'Alacritty.desktop',
      );

      await tester.tap(find.byKey(_firefoxWindowKey));
      await tester.pump();
      expect(harness.windows.events.single, isA<WindowsFocusRequested>());
      expect(
        (harness.windows.events.single as WindowsFocusRequested).window.id,
        'w-ff',
      );

      expect(find.bySemanticsLabel('qBittorrent'), findsOneWidget);
      expect(find.bySemanticsLabel('Alacritty — not running'), findsOneWidget);
      expect(find.bySemanticsLabel('Inbox — 1'), findsOneWidget);

      final context = tester.element(find.byType(AppsTrayPill));
      final menu = context.read<AppsMenuBloc>();
      await tester.tap(
        find.byKey(_alacrittyPinKey),
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(menu.state.isOpen, isTrue);
      expect(
        (menu.state.session!.target as AppsMenuPinTarget).pin.desktopId,
        'Alacritty.desktop',
      );
      menu.add(const AppsMenuDismissed());
      await tester.pump();
      await tester.pump();

      await tester.tap(
        find.byKey(_firefoxWindowKey),
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(menu.state.isOpen, isTrue);
      expect(
        (menu.state.session!.target as AppsMenuWindowTarget).window.id,
        'w-ff',
      );
      menu.add(const AppsMenuDismissed());
      await tester.pump();
      semantics.dispose();
    });
  });

  group('bar wiring', () {
    testWidgets('apps alone renders the unified tray/pins/running pill', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(modules: ['apps']),
        trayBuilder: () =>
            TrayBloc(initial: const TrayState([_trayQbittorrent])),
        appsBuilder: () => _RecordingAppsBloc(
          catalogApps: const [_alacritty, _firefox, _qbittorrent],
          initial: const AppsState(
            pins: [_alacrittyPin],
            resolved: [_alacritty],
          ),
        ),
        windowsBuilder: (_) => _RecordingWindowsBloc(
          initial: const WindowsState([_firefoxWindow]),
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(AppsTrayPill), findsOneWidget);
      expect(find.byType(TrayPill), findsNothing);
      expect(find.byType(AppsPill), findsNothing);
      expect(find.byKey(_trayQbittorrentKey), findsOneWidget);
      expect(find.byKey(_alacrittyPinKey), findsOneWidget);
      expect(find.byKey(_firefoxWindowKey), findsOneWidget);
      expect(find.byKey(appsTrayDividerKey), findsOneWidget);
      expect(find.byKey(appsPinsDividerKey), findsOneWidget);

      final leading = find.byKey(const ValueKey<String>('strip-zone-leading'));
      final trailing = find.byKey(
        const ValueKey<String>('strip-zone-trailing'),
      );
      expect(
        find.descendant(of: leading, matching: find.byType(AppsTrayPill)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: trailing, matching: find.byType(AppsTrayPill)),
        findsNothing,
      );
      expect(tester.getSize(trailing).width, 0);
    });

    testWidgets('legacy tray-only document decodes and renders as apps', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final legacy = BarSettings.decode(
        '{"revision": 1, "modules": ["clock", "tray"], '
        '"module_placement": {"tray": "center"}}',
      );
      expect(legacy.includes('tray'), isFalse);
      expect(legacy.includes('apps'), isTrue);
      expect(legacy.zoneFor('apps'), ModuleZone.center);

      await pumpBarHarness(
        tester,
        settings: legacy,
        trayBuilder: () =>
            TrayBloc(initial: const TrayState([_trayQbittorrent])),
        settle: const Duration(milliseconds: 500),
      );
      expect(find.byType(AppsTrayPill), findsOneWidget);
      expect(find.byType(TrayPill), findsNothing);
      expect(find.byType(AppsPill), findsNothing);
      expect(find.byKey(_trayQbittorrentKey), findsOneWidget);
      final center = find.byKey(const ValueKey<String>('strip-zone-center'));
      expect(
        find.descendant(of: center, matching: find.byType(AppsTrayPill)),
        findsOneWidget,
      );
    });

    testWidgets('disabling apps removes tray, pins, and running windows', (
      tester,
    ) async {
      await pumpBarHarness(
        tester,
        settings: const BarSettings(modules: ['apps']),
        trayBuilder: () =>
            TrayBloc(initial: const TrayState([_trayQbittorrent])),
        appsBuilder: () => _RecordingAppsBloc(
          catalogApps: const [_alacritty, _firefox, _qbittorrent],
          initial: const AppsState(
            pins: [_alacrittyPin],
            resolved: [_alacritty],
          ),
        ),
        windowsBuilder: (_) => _RecordingWindowsBloc(
          initial: const WindowsState([_firefoxWindow]),
        ),
        settle: const Duration(milliseconds: 500),
      );
      expect(find.byType(AppsTrayPill), findsOneWidget);
      expect(find.byKey(_trayQbittorrentKey), findsOneWidget);
      expect(find.byKey(_alacrittyPinKey), findsOneWidget);
      expect(find.byKey(_firefoxWindowKey), findsOneWidget);

      final settingsBloc = tester
          .element(find.byType(TricksterBarStrip))
          .read<SettingsBloc>();
      settingsBloc.add(const SettingsModulesChanged(['clock']));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(AppsTrayPill), findsNothing);
      expect(find.byType(TrayPill), findsNothing);
      expect(find.byType(AppsPill), findsNothing);
      expect(find.byKey(_trayQbittorrentKey), findsNothing);
      expect(find.byKey(_alacrittyPinKey), findsNothing);
      expect(find.byKey(_firefoxWindowKey), findsNothing);
    });

    testWidgets('vertical strip supports the unified column without overflow', (
      tester,
    ) async {
      await pumpBarHarness(
        tester,
        settings: const BarSettings(modules: ['apps']),
        side: SystemBarSide.left,
        thickness: 72,
        trayBuilder: () =>
            TrayBloc(initial: const TrayState([_trayQbittorrent])),
        appsBuilder: () => _RecordingAppsBloc(
          catalogApps: const [_alacritty, _firefox, _qbittorrent],
          initial: const AppsState(
            pins: [_alacrittyPin],
            resolved: [_alacritty],
          ),
        ),
        windowsBuilder: (_) => _RecordingWindowsBloc(
          initial: const WindowsState([_firefoxWindow]),
        ),
        settle: const Duration(milliseconds: 500),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(AppsTrayPill), findsOneWidget);
      expect(tester.getSize(find.byKey(appsTrayDividerKey)), const Size(22, 2));
      expect(tester.getSize(find.byKey(appsPinsDividerKey)), const Size(22, 2));
    });
  });
}
