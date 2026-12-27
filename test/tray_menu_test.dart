import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Divider;
import 'package:trickster/src/bar/tray.dart';
import 'package:trickster/src/bar/tray_menu.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/shell_keys.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/tray_menu.dart';
import 'package:trickster/src/theme/accent.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

const _item = SystemTrayItem(
  id: 'item',
  title: 'Test Tray',
  status: SystemTrayStatus.active,
  iconName: 'icon',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
  menuPath: '/Menu',
);

const _entries = <SystemTrayMenuEntry>[
  SystemTrayMenuEntry(
    id: 10,
    label: 'Play',
    enabled: true,
    visible: true,
    separator: false,
    toggleType: SystemTrayMenuToggleType.none,
    toggleState: 0,
    destructive: false,
    children: <SystemTrayMenuEntry>[],
  ),
  SystemTrayMenuEntry(
    id: 20,
    label: 'Delete',
    enabled: true,
    visible: true,
    separator: false,
    toggleType: SystemTrayMenuToggleType.none,
    toggleState: 0,
    destructive: true,
    children: <SystemTrayMenuEntry>[],
  ),
];

const _qbittorrentApp = DesktopApp(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  exec: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
  desktopFilePath: '/apps/org.qbittorrent.qBittorrent.desktop',
);

const _firefoxApp = DesktopApp(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  exec: 'firefox',
  desktopFilePath: '/apps/firefox.desktop',
);

const _qbittorrentPin = AppPin(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
);

const _firefoxPin = AppPin(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  wmClass: '',
);

const _qbittorrentTray = SystemTrayItem(
  id: 'status-notifier:org.qbittorrent.qBittorrent:/StatusNotifierItem',
  title: 'qBittorrent',
  status: SystemTrayStatus.active,
  iconName: 'qbittorrent',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
);

const _uniqueTray = SystemTrayItem(
  id: 'status-notifier::1.23:/StatusNotifierItem',
  title: '',
  status: SystemTrayStatus.active,
  iconName: '',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: false,
  primaryOpensMenu: false,
);

class _FakeCatalog extends AppCatalog {
  _FakeCatalog(this.apps);

  final List<DesktopApp> apps;

  @override
  Future<List<DesktopApp>> load() async => apps;

  @override
  Future<String?> resolveIcon(DesktopApp app) async => null;
}

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell() : super(channel: const MethodChannel('test/trickster'));

  final opened = <int>[];
  final shown = <int>[];
  final closed = <int>[];
  var nextViewId = 100;
  var failOpen = false;

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async {
    opened.add(barViewId);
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

class _FakeTrayService extends StatusNotifierService {
  _FakeTrayService(this.entries);

  final List<SystemTrayMenuEntry>? entries;
  final invoked = <SystemTrayAction>[];
  final activated = <int>[];

  @override
  Future<void> start() async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<bool> invoke(
    SystemTrayItem item,
    SystemTrayAction action,
    Offset position,
  ) async {
    invoked.add(action);
    return true;
  }

  @override
  Future<List<SystemTrayMenuEntry>?> loadMenu(SystemTrayItem item) async =>
      entries;

  @override
  Future<bool> activateMenuEntry(SystemTrayItem item, int entryId) async {
    activated.add(entryId);
    return true;
  }
}

const _click = Offset(120, 10);

/// The menu bloc wired like the app: a failed surface falls back to the
/// item's own D-Bus context menu through the tray bloc.
TrayMenuBloc _menuBloc(_FakeLayerShell shell, TrayBloc tray) {
  return TrayMenuBloc(
    layerShell: shell,
    onUnavailable: (item, position) {
      unawaited(tray.invoke(item, SystemTrayAction.contextMenu, position));
    },
  );
}

/// Queues the menu request; tests pump (or drain) to let the bloc open the
/// surface.
void _request(
  TrayMenuBloc menu, {
  SystemTrayItem item = _item,
  List<SystemTrayMenuEntry> entries = _entries,
}) {
  menu.add(
    TrayMenuRequested(
      barViewId: 0,
      item: item,
      entries: entries,
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

Future<void> _pumpMenu(
  WidgetTester tester,
  TrayMenuBloc menu,
  TrayBloc bloc, {
  SettingsBloc? settings,
  AppsBloc? apps,
  SystemTrayItem item = _item,
  List<SystemTrayMenuEntry> entries = _entries,
}) async {
  _request(menu, item: item, entries: entries);
  final settingsBloc = settings ?? SettingsBloc();
  final appsBloc = apps ?? AppsBloc(catalog: _FakeCatalog(const []));
  if (settings == null) {
    addTearDown(settingsBloc.close);
  }
  if (apps == null) {
    addTearDown(appsBloc.close);
  }
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TrayBloc>.value(value: bloc),
        BlocProvider<TrayMenuBloc>.value(value: menu),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
        BlocProvider<AppsBloc>.value(value: appsBloc),
      ],
      child: TricksterLocalizationScope(
        child: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: TapRegionSurface(
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (context) =>
                      BlocBuilder<TrayMenuBloc, TrayMenuState>(
                        builder: (context, state) {
                          final session = state.session;
                          if (session == null) {
                            return const SizedBox.shrink();
                          }
                          return TrayMenuSurface(session: session);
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
}

Future<void> _pumpPill(
  WidgetTester tester,
  TrayMenuBloc menu,
  TrayBloc bloc,
  _FakeLayerShell shell, {
  bool menuAvailable = true,
}) {
  return tester.pumpWidget(
    BlocProvider<TrayBloc>.value(
      value: bloc,
      child: BlocProvider<TrayMenuBloc>.value(
        value: menu,
        child: BlocProvider<OverlayTooltipBloc>(
          create: (_) => OverlayTooltipBloc(layerShell: shell),
          child: Shortcuts(
            shortcuts: shellShortcuts,
            child: Actions(
              actions: WidgetsApp.defaultActions,
              child: FocusScope(
                autofocus: true,
                child: TricksterLocalizationScope(
                  child: Center(
                    child: TrayPill(
                      accent: _accent,
                      items: [
                        SystemTrayItem(
                          id: _item.id,
                          title: _item.title,
                          status: _item.status,
                          iconName: _item.iconName,
                          iconThemePath: _item.iconThemePath,
                          iconPixmap: _item.iconPixmap,
                          menuAvailable: menuAvailable,
                          primaryOpensMenu: _item.primaryOpensMenu,
                        ),
                      ],
                      onActivate: (item, position) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<AppsBloc> _loadedApps(
  WidgetTester tester,
  List<DesktopApp> catalog, {
  required List<AppPin> pins,
}) async {
  final apps = AppsBloc(catalog: _FakeCatalog(catalog));
  addTearDown(apps.close);
  apps.add(AppsConfigured(pins));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  return apps;
}

void main() {
  testWidgets('menu surface renders entries and activates the selected one', (
    tester,
  ) async {
    final shell = _FakeLayerShell();
    final service = _FakeTrayService(_entries);
    final bloc = TrayBloc(service: service);
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpMenu(tester, menu, bloc);
    await tester.pumpAndSettle();

    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);

    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();

    expect(service.activated, [10]);
    expect(menu.state.session, isNull);
    expect(shell.closed, contains(100));
  });

  testWidgets('tapping outside dismisses the menu surface', (tester) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpMenu(tester, menu, bloc);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text('Play'), findsNothing);
    expect(shell.closed, contains(100));
  });

  testWidgets('a secondary click outside dismisses the menu surface', (
    tester,
  ) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpMenu(tester, menu, bloc);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(find.text('Play'), findsNothing);
    expect(shell.closed, contains(100));
  });

  testWidgets('escape dismisses the menu surface', (tester) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpMenu(tester, menu, bloc);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Play'), findsNothing);
    expect(shell.closed, contains(100));
  });

  testWidgets('right-click hands the loaded menu to the controller', (
    tester,
  ) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpPill(tester, menu, bloc, shell);

    await tester.tap(
      find.byKey(const ValueKey<String>('tray-item-item')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(shell.opened, [tester.view.viewId]);
    expect(menu.state.session?.entries, hasLength(2));
    expect(shell.shown, contains(menu.state.session!.viewId));
  });

  testWidgets('items without a menu fall back to the D-Bus context menu', (
    tester,
  ) async {
    final shell = _FakeLayerShell();
    final service = _FakeTrayService(null);
    final bloc = TrayBloc(service: service);
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpPill(tester, menu, bloc, shell, menuAvailable: false);

    await tester.tap(
      find.byKey(const ValueKey<String>('tray-item-item')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(shell.opened, isEmpty);
    expect(service.invoked, [SystemTrayAction.contextMenu]);
  });

  testWidgets('a failed surface falls back to the D-Bus context menu', (
    tester,
  ) async {
    final shell = _FakeLayerShell()..failOpen = true;
    final service = _FakeTrayService(_entries);
    final bloc = TrayBloc(service: service);
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpPill(tester, menu, bloc, shell);

    await tester.tap(
      find.byKey(const ValueKey<String>('tray-item-item')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(shell.opened, isNotEmpty);
    expect(menu.state.session, isNull);
    expect(service.invoked, [SystemTrayAction.contextMenu]);
  });

  testWidgets('shift+F10 opens the focused item menu', (tester) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpPill(tester, menu, bloc, shell);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(shell.opened, [tester.view.viewId]);
    expect(menu.state.session?.entries, hasLength(2));
  });

  testWidgets('the Menu key opens the focused item menu', (tester) async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);
    await _pumpPill(tester, menu, bloc, shell);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();

    expect(shell.opened, [tester.view.viewId]);
    expect(menu.state.session, isNotNull);
  });

  test('opening a menu destroys the previous surface', () async {
    final shell = _FakeLayerShell();
    final bloc = TrayBloc(service: _FakeTrayService(_entries));
    addTearDown(bloc.close);
    final menu = _menuBloc(shell, bloc);
    addTearDown(menu.close);

    _request(menu);
    await pumpEventQueue();
    final first = menu.state.session!.viewId;
    _request(menu);
    await pumpEventQueue();

    expect(shell.closed, contains(first));
    expect(menu.state.session!.viewId, isNot(first));
  });

  group('tray pin footer', () {
    testWidgets(
      'a matched tray item offers Pin, appends one pin, and dismisses',
      (tester) async {
        final shell = _FakeLayerShell();
        final service = _FakeTrayService(_entries);
        final bloc = TrayBloc(service: service);
        addTearDown(bloc.close);
        final menu = _menuBloc(shell, bloc);
        addTearDown(menu.close);
        final apps = await _loadedApps(
          tester,
          const [_qbittorrentApp, _firefoxApp],
          pins: const [_firefoxPin],
        );
        final settings = SettingsBloc(
          const BarSettings(apps: AppsOptions(pins: [_firefoxPin])),
        );
        addTearDown(settings.close);

        await _pumpMenu(
          tester,
          menu,
          bloc,
          settings: settings,
          apps: apps,
          item: _qbittorrentTray,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('tray-menu-pin')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('tray-menu-unpin')),
          findsNothing,
        );
        expect(find.text('Pin to bar'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('tray-menu-pin')));
        await tester.pumpAndSettle();

        expect(settings.state.apps.pins, const [_firefoxPin, _qbittorrentPin]);
        expect(menu.state.session, isNull);
        expect(shell.closed, contains(100));
      },
    );

    testWidgets(
      'a pinned tray item offers Unpin, removes the pin, and dismisses',
      (tester) async {
        final shell = _FakeLayerShell();
        final service = _FakeTrayService(_entries);
        final bloc = TrayBloc(service: service);
        addTearDown(bloc.close);
        final menu = _menuBloc(shell, bloc);
        addTearDown(menu.close);
        final apps = await _loadedApps(
          tester,
          const [_qbittorrentApp],
          pins: const [_qbittorrentPin],
        );
        final settings = SettingsBloc(
          const BarSettings(apps: AppsOptions(pins: [_qbittorrentPin])),
        );
        addTearDown(settings.close);

        await _pumpMenu(
          tester,
          menu,
          bloc,
          settings: settings,
          apps: apps,
          item: _qbittorrentTray,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('tray-menu-unpin')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('tray-menu-pin')),
          findsNothing,
        );
        expect(find.text('Unpin'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('tray-menu-unpin')));
        await tester.pumpAndSettle();

        expect(settings.state.apps.pins, isEmpty);
        expect(menu.state.session, isNull);
        expect(shell.closed, contains(100));
      },
    );

    testWidgets('an unmatched tray item has no pin footer', (tester) async {
      final shell = _FakeLayerShell();
      final service = _FakeTrayService(_entries);
      final bloc = TrayBloc(service: service);
      addTearDown(bloc.close);
      final menu = _menuBloc(shell, bloc);
      addTearDown(menu.close);
      final apps = await _loadedApps(
        tester,
        const [_firefoxApp],
        pins: const [_firefoxPin],
      );
      final settings = SettingsBloc(
        const BarSettings(apps: AppsOptions(pins: [_firefoxPin])),
      );
      addTearDown(settings.close);

      await _pumpMenu(
        tester,
        menu,
        bloc,
        settings: settings,
        apps: apps,
        item: _qbittorrentTray,
      );
      await tester.pumpAndSettle();

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('tray-menu-pin')), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('tray-menu-unpin')),
        findsNothing,
      );
      expect(find.text('Pin to bar'), findsNothing);
      expect(find.text('Unpin'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      final uniqueShell = _FakeLayerShell();
      final uniqueBloc = TrayBloc(service: _FakeTrayService(_entries));
      addTearDown(uniqueBloc.close);
      final uniqueMenu = _menuBloc(uniqueShell, uniqueBloc);
      addTearDown(uniqueMenu.close);
      final uniqueApps = await _loadedApps(
        tester,
        const [_qbittorrentApp],
        pins: const [_qbittorrentPin],
      );
      await _pumpMenu(
        tester,
        uniqueMenu,
        uniqueBloc,
        settings: settings,
        apps: uniqueApps,
        item: _uniqueTray,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('tray-menu-pin')), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('tray-menu-unpin')),
        findsNothing,
      );
    });

    testWidgets('keeps app entries, separators, and submenus with the footer', (
      tester,
    ) async {
      const entries = <SystemTrayMenuEntry>[
        SystemTrayMenuEntry(
          id: 10,
          label: 'Open',
          enabled: true,
          visible: true,
          separator: false,
          toggleType: SystemTrayMenuToggleType.none,
          toggleState: 0,
          destructive: false,
          children: <SystemTrayMenuEntry>[
            SystemTrayMenuEntry(
              id: 11,
              label: 'Child',
              enabled: true,
              visible: true,
              separator: false,
              toggleType: SystemTrayMenuToggleType.none,
              toggleState: 0,
              destructive: false,
              children: <SystemTrayMenuEntry>[],
            ),
          ],
        ),
        SystemTrayMenuEntry(
          id: 20,
          label: '',
          enabled: true,
          visible: true,
          separator: true,
          toggleType: SystemTrayMenuToggleType.none,
          toggleState: 0,
          destructive: false,
          children: <SystemTrayMenuEntry>[],
        ),
        SystemTrayMenuEntry(
          id: 30,
          label: 'Quit',
          enabled: true,
          visible: true,
          separator: false,
          toggleType: SystemTrayMenuToggleType.none,
          toggleState: 0,
          destructive: true,
          children: <SystemTrayMenuEntry>[],
        ),
      ];
      final shell = _FakeLayerShell();
      final service = _FakeTrayService(entries);
      final bloc = TrayBloc(service: service);
      addTearDown(bloc.close);
      final menu = _menuBloc(shell, bloc);
      addTearDown(menu.close);
      final apps = await _loadedApps(tester, const [
        _qbittorrentApp,
      ], pins: const <AppPin>[]);
      final settings = SettingsBloc();
      addTearDown(settings.close);

      await _pumpMenu(
        tester,
        menu,
        bloc,
        settings: settings,
        apps: apps,
        item: _qbittorrentTray,
        entries: entries,
      );
      await tester.pumpAndSettle();

      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Quit'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('tray-menu-pin')),
        findsOneWidget,
      );
      expect(find.byType(Divider), findsNWidgets(2));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Child'), findsOneWidget);

      await tester.tap(find.text('Child'));
      await tester.pumpAndSettle();

      expect(service.activated, [11]);
      expect(menu.state.session, isNull);
    });

    testWidgets('pinning does not duplicate an existing desktop pin', (
      tester,
    ) async {
      final shell = _FakeLayerShell();
      final service = _FakeTrayService(_entries);
      final bloc = TrayBloc(service: service);
      addTearDown(bloc.close);
      final menu = _menuBloc(shell, bloc);
      addTearDown(menu.close);
      final apps = await _loadedApps(
        tester,
        const [_qbittorrentApp, _firefoxApp],
        pins: const [_firefoxPin],
      );
      // The settings document already carries the pin while AppsBloc has not
      // observed it yet; the Pin action must still not append a second entry.
      final settings = SettingsBloc(
        const BarSettings(apps: AppsOptions(pins: [_qbittorrentPin])),
      );
      addTearDown(settings.close);

      await _pumpMenu(
        tester,
        menu,
        bloc,
        settings: settings,
        apps: apps,
        item: _qbittorrentTray,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('tray-menu-pin')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey<String>('tray-menu-pin')));
      await tester.pumpAndSettle();

      expect(settings.state.apps.pins, const [_qbittorrentPin]);
      expect(menu.state.session, isNull);
    });

    testWidgets('reuses entries and adds the footer when apps state loads', (
      tester,
    ) async {
      final shell = _FakeLayerShell();
      final service = _FakeTrayService(_entries);
      final bloc = TrayBloc(service: service);
      addTearDown(bloc.close);
      final menu = _menuBloc(shell, bloc);
      addTearDown(menu.close);
      final apps = AppsBloc(
        catalog: _FakeCatalog(const [_qbittorrentApp, _firefoxApp]),
      );
      addTearDown(apps.close);
      final settings = SettingsBloc();
      addTearDown(settings.close);

      await _pumpMenu(
        tester,
        menu,
        bloc,
        settings: settings,
        apps: apps,
        item: _qbittorrentTray,
      );
      await tester.pumpAndSettle();

      expect(find.text('Play'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('tray-menu-pin')), findsNothing);

      apps.add(const AppsConfigured([_firefoxPin]));
      await tester.pumpAndSettle();

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('tray-menu-pin')),
        findsOneWidget,
      );
    });
  });
}
