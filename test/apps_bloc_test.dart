import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';

class _FakeCatalog extends AppCatalog {
  _FakeCatalog(this.apps);

  final List<DesktopApp> apps;
  var loads = 0;

  @override
  Future<List<DesktopApp>> load() async {
    loads += 1;
    return apps;
  }

  @override
  Future<String?> resolveIcon(DesktopApp app) async =>
      '/icons/${app.desktopId}.png';
}

const _terminal = DesktopApp(
  desktopId: 'Alacritty.desktop',
  name: 'Alacritty',
  icon: 'Alacritty',
  exec: 'alacritty',
  wmClass: 'Alacritty',
  desktopFilePath: '/apps/Alacritty.desktop',
);

const _browser = DesktopApp(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  exec: 'firefox',
  desktopFilePath: '/apps/firefox.desktop',
);

const _terminalPin = AppPin(
  desktopId: 'Alacritty.desktop',
  name: 'Alacritty',
  icon: 'Alacritty',
  wmClass: 'Alacritty',
);

const _browserPin = AppPin(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  wmClass: '',
);

const _missingPin = AppPin(
  desktopId: 'gone.desktop',
  name: 'Gone',
  icon: 'gone',
  wmClass: '',
);

void main() {
  group('AppsBloc', () {
    blocTest<AppsBloc, AppsState>(
      'configure resolves installed pins and skips missing entries',
      build: () => AppsBloc(catalog: _FakeCatalog(const [_terminal, _browser])),
      act: (bloc) => bloc.add(
        const AppsConfigured([_terminalPin, _missingPin, _browserPin]),
      ),
      expect: () => [
        AppsState(
          pins: const [_terminalPin, _missingPin, _browserPin],
          resolved: const [
            DesktopApp(
              desktopId: 'Alacritty.desktop',
              name: 'Alacritty',
              icon: 'Alacritty',
              iconPath: '/icons/Alacritty.desktop.png',
              exec: 'alacritty',
              wmClass: 'Alacritty',
              desktopFilePath: '/apps/Alacritty.desktop',
            ),
            DesktopApp(
              desktopId: 'firefox.desktop',
              name: 'Firefox',
              icon: 'firefox',
              iconPath: '/icons/firefox.desktop.png',
              exec: 'firefox',
              desktopFilePath: '/apps/firefox.desktop',
            ),
          ],
        ),
      ],
    );

    test('start loads the catalog once for the initial pins', () async {
      final catalog = _FakeCatalog(const [_terminal, _browser]);
      final bloc = AppsBloc(
        catalog: catalog,
        initial: const AppsState(pins: [_browserPin]),
      );
      addTearDown(bloc.close);

      final resolved = bloc.stream.firstWhere(
        (state) => state.resolved.isNotEmpty,
      );
      bloc
        ..add(const AppsStarted())
        ..add(const AppsStarted());
      final state = await resolved;
      await Future<void>.delayed(Duration.zero);

      expect(catalog.loads, 1);
      expect(state.pins, const [_browserPin]);
      expect(state.resolved.single.desktopId, 'firefox.desktop');
    });

    test('launch runs the resolved catalog entry', () async {
      final calls = <(String, List<String>)>[];
      final launched = Completer<void>();
      final bloc = AppsBloc(
        catalog: _FakeCatalog(const [_terminal, _browser]),
        starter: (executable, arguments) async {
          calls.add((executable, arguments));
          if (!launched.isCompleted) {
            launched.complete();
          }
          return true;
        },
      );
      addTearDown(bloc.close);

      bloc.add(const AppsLaunchRequested(_terminalPin));
      await launched.future;
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'gio');
      expect(calls.single.$2, ['launch', '/apps/Alacritty.desktop']);
    });

    test('a failed launch is logged, not thrown', () async {
      final logs = <String>[];
      final failed = Completer<void>();
      final bloc = AppsBloc(
        catalog: _FakeCatalog(const [_terminal]),
        starter: (executable, arguments) async {
          if (executable == 'gtk-launch' && !failed.isCompleted) {
            failed.complete();
          }
          return false;
        },
        log: logs.add,
      );
      addTearDown(bloc.close);

      bloc.add(const AppsLaunchRequested(_terminalPin));
      await failed.future;
      await Future<void>.delayed(Duration.zero);
      expect(logs, ['trickster: could not launch Alacritty']);
    });

    test('an uninstalled pin logs instead of launching', () async {
      final logs = <String>[];
      var started = false;
      final bloc = AppsBloc(
        catalog: _FakeCatalog(const [_terminal]),
        starter: (executable, arguments) async {
          started = true;
          return true;
        },
        log: logs.add,
      );
      addTearDown(bloc.close);

      bloc.add(const AppsLaunchRequested(_missingPin));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(started, isFalse);
      expect(logs, ['trickster: Gone is not installed']);
    });
  });

  group('AppsBloc icon resolution', () {
    Directory iconsRoot() {
      final root = Directory.systemTemp.createTempSync('trickster-app-icons');
      addTearDown(() => root.deleteSync(recursive: true));
      return root;
    }

    Directory appsRoot() {
      final root = Directory.systemTemp.createTempSync('trickster-app-entries');
      addTearDown(() => root.deleteSync(recursive: true));
      return root;
    }

    File write(Directory root, String relative, String contents) {
      final file = File('${root.path}/$relative');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(contents);
      return file;
    }

    test('a window with no desktop entry resolves its own class icon', () async {
      final icons = iconsRoot();
      final icon = write(icons, 'hicolor/scalable/apps/qbittorrent.svg', '<svg/>');
      final bloc = AppsBloc(
        catalog: AppCatalog(
          applicationRoots: const <String>[],
          icons: AppIconResolver(roots: [icons.path]),
        ),
      );
      addTearDown(bloc.close);

      const window = WindowInfo(
        id: 'w1',
        appId: 'org.qbittorrent.qBittorrent',
        title: 'qBittorrent v5.3.1',
      );

      expect(await bloc.iconPathForWindow(window), icon.path);
      // The resolved path is cached; a redraw does not rescan the icon roots.
      icon.deleteSync();
      expect(await bloc.iconPathForWindow(window), icon.path);
    });

    test('the matched desktop entry icon wins over the class icon', () async {
      final apps = appsRoot();
      final icons = iconsRoot();
      write(apps, 'browser.desktop', '''
[Desktop Entry]
Type=Application
Name=Browser
Icon=entry-art
Exec=browser
''');
      final entryIcon = write(
        icons,
        'hicolor/scalable/apps/entry-art.svg',
        '<svg/>',
      );
      write(icons, 'hicolor/scalable/apps/browser.svg', '<svg/>');
      final bloc = AppsBloc(
        catalog: AppCatalog(
          applicationRoots: [apps.path],
          icons: AppIconResolver(roots: [icons.path]),
        ),
      );
      addTearDown(bloc.close);

      expect(
        await bloc.iconPathForWindow(
          const WindowInfo(id: 'w1', appId: 'browser'),
        ),
        entryIcon.path,
      );
    });

    test('an entry without an Icon key falls back to the class icon', () async {
      final apps = appsRoot();
      final icons = iconsRoot();
      write(apps, 'qutebrowser.desktop', '''
[Desktop Entry]
Type=Application
Name=Qutebrowser
Exec=qutebrowser
''');
      final classIcon = write(
        icons,
        'hicolor/scalable/apps/qutebrowser.svg',
        '<svg/>',
      );
      final bloc = AppsBloc(
        catalog: AppCatalog(
          applicationRoots: [apps.path],
          icons: AppIconResolver(roots: [icons.path]),
        ),
      );
      addTearDown(bloc.close);

      expect(
        await bloc.iconPathForWindow(
          const WindowInfo(id: 'w1', appId: 'qutebrowser'),
        ),
        classIcon.path,
      );
    });

    test('a pin resolves its cached Icon name when the entry is gone', () async {
      final icons = iconsRoot();
      final icon = write(icons, 'hicolor/scalable/apps/gone.svg', '<svg/>');
      const pin = AppPin(
        desktopId: 'gone.desktop',
        name: 'Gone',
        icon: 'gone',
        wmClass: '',
      );
      final bloc = AppsBloc(
        catalog: AppCatalog(
          applicationRoots: const <String>[],
          icons: AppIconResolver(roots: [icons.path]),
        ),
        initial: const AppsState(pins: [pin]),
      );
      addTearDown(bloc.close);

      expect(await bloc.iconPathForPin(pin), icon.path);
    });

    test('a pin prefers the resolved catalog artwork', () async {
      const pin = AppPin(
        desktopId: 'firefox.desktop',
        name: 'Firefox',
        icon: 'firefox',
        wmClass: '',
      );
      final bloc = AppsBloc(
        catalog: AppCatalog(applicationRoots: const <String>[]),
        initial: const AppsState(
          pins: [pin],
          resolved: [
            DesktopApp(
              desktopId: 'firefox.desktop',
              name: 'Firefox',
              icon: 'firefox',
              iconPath: '/icons/firefox.svg',
            ),
          ],
        ),
      );
      addTearDown(bloc.close);

      expect(await bloc.iconPathForPin(pin), '/icons/firefox.svg');
    });
  });

  group('AppsState', () {
    test('round-trips through json', () {
      const state = AppsState(
        pins: [_terminalPin, _browserPin],
        resolved: [_terminal, _browser],
      );
      final decoded = AppsState.fromJson(
        Map<String, dynamic>.from(state.toJson()),
      );
      expect(decoded, state);
    });

    test('tolerates absent or malformed resolved entries', () {
      final state = AppsState.fromJson(const {
        'pins': [
          {
            'desktop_id': 'Alacritty.desktop',
            'name': 'Alacritty',
            'icon': 'Alacritty',
            'wm_class': 'Alacritty',
          },
        ],
        'resolved': [
          {'name': 'no id'},
          'not a map',
        ],
      });
      expect(state.pins, const [_terminalPin]);
      expect(state.resolved, isEmpty);
    });
  });
}
