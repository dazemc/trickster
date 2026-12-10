import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:trickster/src/services/app_launcher.dart';

Directory _tempRoot(String prefix) =>
    Directory.systemTemp.createTempSync('trickster-$prefix');

File _write(Directory root, String relative, String contents) {
  final file = File('${root.path}/$relative');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(contents);
  return file;
}

void main() {
  group('AppCatalog', () {
    test('parses the Desktop Entry group and skips non-apps', () async {
      final root = _tempRoot('apps');
      addTearDown(() => root.deleteSync(recursive: true));
      _write(root, 'alpha.desktop', '''
[Desktop Entry]
Type=Application
Name=Alpha
Name[de]=Alpha Deutsch
Comment=First
Icon=alpha
Exec=alpha %U
StartupWMClass=AlphaClass
''');
      _write(
        root,
        'hidden.desktop',
        '[Desktop Entry]\nType=Application\nName=Hidden\nHidden=true\n',
      );
      _write(
        root,
        'nodisplay.desktop',
        '[Desktop Entry]\nType=Application\nName=NoDisplay\n'
            'NoDisplay=true\n',
      );
      _write(
        root,
        'link.desktop',
        '[Desktop Entry]\nType=Link\nName=Link\nURL=https://example.com\n',
      );
      _write(
        root,
        'nameless.desktop',
        '[Desktop Entry]\nType=Application\nExec=nameless\n',
      );
      _write(
        root,
        'other-group.desktop',
        '[Desktop Action Open]\nType=Application\nName=Wrong\n',
      );
      _write(
        root,
        'nested/beta.desktop',
        '[Desktop Entry]\nType=Application\nName=Beta\nExec=beta\n',
      );

      final apps = await AppCatalog(applicationRoots: [root.path]).load();

      expect(apps.map((app) => app.name), ['Alpha', 'Beta']);
      final alpha = apps.first;
      expect(alpha.desktopId, 'alpha.desktop');
      expect(alpha.icon, 'alpha');
      expect(alpha.iconPath, isNull);
      expect(alpha.exec, 'alpha %U');
      expect(alpha.wmClass, 'AlphaClass');
      expect(alpha.comment, 'First');
      expect(alpha.desktopFilePath, '${root.path}/alpha.desktop');
      expect(apps.last.desktopId, 'nested-beta.desktop');
    });

    test('earlier roots win duplicate desktop ids', () async {
      final first = _tempRoot('apps-first');
      final second = _tempRoot('apps-second');
      addTearDown(() {
        first.deleteSync(recursive: true);
        second.deleteSync(recursive: true);
      });
      _write(
        first,
        'shared.desktop',
        '[Desktop Entry]\nType=Application\nName=Winner\nExec=first\n',
      );
      _write(
        second,
        'shared.desktop',
        '[Desktop Entry]\nType=Application\nName=Loser\nExec=second\n',
      );

      final apps = await AppCatalog(
        applicationRoots: [first.path, second.path],
      ).load();

      expect(apps, hasLength(1));
      expect(apps.single.name, 'Winner');
      expect(apps.single.exec, 'first');
    });

    test('results are sorted by name', () async {
      final root = _tempRoot('apps-sort');
      addTearDown(() => root.deleteSync(recursive: true));
      for (final name in ['zeta', 'Alpha', 'middle']) {
        _write(
          root,
          '$name.desktop',
          '[Desktop Entry]\nType=Application\nName=$name\nExec=$name\n',
        );
      }
      final apps = await AppCatalog(applicationRoots: [root.path]).load();
      expect(apps.map((app) => app.name), ['Alpha', 'middle', 'zeta']);
    });

    test('a missing root is not an error', () async {
      final apps = await AppCatalog(
        applicationRoots: ['/nonexistent/trickster-apps'],
      ).load();
      expect(apps, isEmpty);
    });

    test('environment roots follow XDG precedence', () {
      final roots = applicationRootsFromEnvironment(
        environment: {
          'HOME': '/home/me',
          'XDG_DATA_HOME': '/home/me/.local/share',
          'XDG_DATA_DIRS': '/usr/local/share:/usr/share',
        },
      );
      expect(roots, [
        '/home/me/.local/share/applications',
        '/usr/local/share/applications',
        '/usr/share/applications',
      ]);
    });
  });

  group('AppIconResolver', () {
    test('prefers SVG over a larger raster', () async {
      final root = _tempRoot('icons');
      addTearDown(() => root.deleteSync(recursive: true));
      _write(root, '512x512/apps/mixed.png', 'png');
      _write(root, 'scalable/apps/mixed.svg', '<svg/>');
      final resolver = AppIconResolver(roots: [root.path]);
      expect(
        await resolver.resolve('mixed'),
        '${root.path}/scalable/apps/mixed.svg',
      );
    });

    test('prefers the largest nominal raster size', () async {
      final root = _tempRoot('icons-size');
      addTearDown(() => root.deleteSync(recursive: true));
      _write(root, '16x16/apps/tool.png', 'png');
      _write(root, '32x32/apps/tool.png', 'png');
      _write(root, '128x128/apps/tool.png', 'png');
      final resolver = AppIconResolver(roots: [root.path]);
      expect(
        await resolver.resolve('tool'),
        '${root.path}/128x128/apps/tool.png',
      );
    });

    test('root precedence beats a larger later icon', () async {
      final first = _tempRoot('icons-first');
      final second = _tempRoot('icons-second');
      addTearDown(() {
        first.deleteSync(recursive: true);
        second.deleteSync(recursive: true);
      });
      _write(first, '16x16/apps/thing.png', 'png');
      _write(second, '512x512/apps/thing.png', 'png');
      final resolver = AppIconResolver(roots: [first.path, second.path]);
      expect(
        await resolver.resolve('thing'),
        '${first.path}/16x16/apps/thing.png',
      );
    });

    test('probes hicolor directly even when the walk budget is useless', () async {
      // Live /usr/share/icons holds 44 213 entities, 20 037 of them in one
      // theme, so a 20 000-file walk can exhaust before it reaches hicolor.
      final root = _tempRoot('icons-starved');
      addTearDown(() => root.deleteSync(recursive: true));
      for (var index = 0; index < 40; index += 1) {
        _write(root, 'breeze/apps/32/decoy$index.png', 'png');
      }
      final icon = _write(root, 'hicolor/scalable/apps/star.svg', '<svg/>');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 4);

      expect(await resolver.resolve('star'), icon.path);
    });

    test('probes a theme size bucket even when the walk is disabled', () async {
      final root = _tempRoot('icons-direct-size');
      addTearDown(() => root.deleteSync(recursive: true));
      final icon = _write(root, 'hicolor/128x128/apps/bucket.png', 'png');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 0);

      expect(await resolver.resolve('bucket'), icon.path);
    });

    test('prefers hicolor artwork before another theme', () async {
      final root = _tempRoot('icons-hicolor-first');
      addTearDown(() => root.deleteSync(recursive: true));
      _write(root, 'Adwaita/48x48/apps/chat.png', 'png');
      final hicolor = _write(root, 'hicolor/scalable/apps/chat.svg', '<svg/>');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 0);

      expect(await resolver.resolve('chat'), hicolor.path);
    });

    test('probes the KDE apps/<size> layout directly', () async {
      final root = _tempRoot('icons-breeze');
      addTearDown(() => root.deleteSync(recursive: true));
      final icon = _write(root, 'breeze/apps/32/system.svg', '<svg/>');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 0);

      expect(await resolver.resolve('system'), icon.path);
    });

    test('probes a flat pixmap root directly', () async {
      final root = _tempRoot('icons-pixmaps');
      addTearDown(() => root.deleteSync(recursive: true));
      final icon = _write(root, 'flat.png', 'png');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 0);

      expect(await resolver.resolve('flat'), icon.path);
    });

    test('probes a container root\'s flat artwork', () async {
      final root = _tempRoot('icons-flat-container');
      addTearDown(() => root.deleteSync(recursive: true));
      final icon = _write(root, 'launcher.png', 'png');
      _write(root, 'hicolor/scalable/apps/other.svg', '<svg/>');

      final resolver = AppIconResolver(roots: [root.path], maxFiles: 0);

      expect(await resolver.resolve('launcher'), icon.path);
    });

    test('still falls back to the walk for a non-standard layout', () async {
      final root = _tempRoot('icons-walk');
      addTearDown(() => root.deleteSync(recursive: true));
      final icon = _write(root, 'odd/nested/place/custom.png', 'png');

      final resolver = AppIconResolver(roots: [root.path]);

      expect(await resolver.resolve('custom'), icon.path);
    });

    test('uses an absolute Icon path directly', () async {
      final root = _tempRoot('icons-direct');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = _write(root, 'custom.svg', '<svg/>');
      final resolver = AppIconResolver(roots: const []);
      expect(await resolver.resolve(file.path), file.path);
    });

    test('caches a resolved name and a miss', () async {
      final root = _tempRoot('icons-cache');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = _write(root, 'cached.png', 'png');
      final resolver = AppIconResolver(roots: [root.path]);

      expect(await resolver.resolve('cached'), file.path);
      file.deleteSync();
      expect(await resolver.resolve('cached'), file.path);

      expect(await resolver.resolve('missing'), isNull);
      expect(await resolver.resolve('missing'), isNull);
      expect(resolver.cacheLength, 2);
    });

    test('rejects theme names that are not plain names', () async {
      final resolver = AppIconResolver(roots: const []);
      expect(await resolver.resolve('../escape'), isNull);
      expect(await resolver.resolve(''), isNull);
      expect(await resolver.resolve(null), isNull);
    });
  });

  group('launchDesktopApp', () {
    test('gio launch is tried first', () async {
      final calls = <(String, List<String>)>[];
      final app = DesktopApp(
        desktopId: 'alpha.desktop',
        name: 'Alpha',
        exec: 'alpha',
        desktopFilePath: '/tmp/alpha.desktop',
      );
      final launched = await launchDesktopApp(
        app,
        starter: (executable, arguments) async {
          calls.add((executable, arguments));
          return true;
        },
      );
      expect(launched, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'gio');
      expect(calls.single.$2, ['launch', '/tmp/alpha.desktop']);
    });

    test('falls back to gtk-launch with the desktop id', () async {
      final calls = <(String, List<String>)>[];
      final app = DesktopApp(
        desktopId: 'org.example.Beta.desktop',
        name: 'Beta',
        exec: 'beta',
        desktopFilePath: '/tmp/beta.desktop',
      );
      final launched = await launchDesktopApp(
        app,
        starter: (executable, arguments) async {
          calls.add((executable, arguments));
          return executable == 'gtk-launch';
        },
      );
      expect(launched, isTrue);
      expect(calls, hasLength(2));
      expect(calls[0].$1, 'gio');
      expect(calls[0].$2, ['launch', '/tmp/beta.desktop']);
      expect(calls[1].$1, 'gtk-launch');
      expect(calls[1].$2, ['org.example.Beta.desktop']);
    });

    test('reports failure when both launchers fail', () async {
      final calls = <String>[];
      final launched = await launchDesktopApp(
        const DesktopApp(
          desktopId: 'gamma.desktop',
          name: 'Gamma',
          exec: 'gamma',
        ),
        starter: (executable, arguments) async {
          calls.add(executable);
          return false;
        },
      );
      expect(launched, isFalse);
      expect(calls, ['gtk-launch']);
    });
  });

  group('matchDesktopApp', () {
    const terminal = DesktopApp(
      desktopId: 'Alacritty.desktop',
      name: 'Alacritty',
      exec: 'alacritty',
      wmClass: 'Alacritty',
    );
    const files = DesktopApp(
      desktopId: 'org.gnome.Nautilus.desktop',
      name: 'Files',
      exec: 'nautilus',
      wmClass: 'org.gnome.Nautilus',
    );
    const browser = DesktopApp(
      desktopId: 'firefox.desktop',
      name: 'Firefox',
      exec: 'firefox',
    );
    const konsole = DesktopApp(
      desktopId: 'kde-konsole.desktop',
      name: 'Konsole',
      exec: 'konsole',
      desktopFilePath: '/usr/share/applications/konsole.desktop',
    );
    const apps = [terminal, files, browser, konsole];

    test('matches StartupWMClass before everything else', () {
      expect(matchDesktopApp(apps, appId: 'Alacritty'), terminal);
      expect(matchDesktopApp(apps, appId: 'org.gnome.Nautilus'), files);
    });

    test('matches a desktop-id basename', () {
      expect(matchDesktopApp(apps, appId: 'konsole'), konsole);
    });

    test('matches the display name case-insensitively', () {
      expect(matchDesktopApp(apps, appId: 'firefox'), browser);
    });

    test('falls back to the window title', () {
      expect(
        matchDesktopApp(
          apps,
          appId: 'Navigator',
          title: 'Mozilla Firefox — Wikipedia',
        ),
        browser,
      );
    });

    test('returns null when nothing matches', () {
      expect(matchDesktopApp(apps, appId: 'unknown'), isNull);
      expect(matchDesktopApp(apps, appId: ''), isNull);
    });
  });

  group('iconNamesForAppId', () {
    test('reduces a reverse-DNS Wayland class to the icon basename', () {
      expect(iconNamesForAppId('org.qbittorrent.qBittorrent'), [
        'org.qbittorrent.qBittorrent',
        'qBittorrent',
        'qbittorrent',
        'orgqbittorrentqbittorrent',
      ]);
    });

    test('keeps a plain class as the first candidate', () {
      expect(iconNamesForAppId('firefox'), ['firefox']);
      expect(iconNamesForAppId('kitty'), ['kitty']);
    });

    test('normalizes a hyphenated X11 class', () {
      expect(iconNamesForAppId('google-chrome'), [
        'google-chrome',
        'googlechrome',
      ]);
    });

    test('ignores empty and path-like classes', () {
      expect(iconNamesForAppId(''), isEmpty);
      expect(iconNamesForAppId('  '), isEmpty);
      expect(iconNamesForAppId('a/b'), isEmpty);
    });
  });
}
