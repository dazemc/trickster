import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/tray_app_match.dart';

const _qbittorrent = DesktopApp(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  exec: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
);

const _qbittorrentPin = AppPin(
  desktopId: 'org.qbittorrent.qBittorrent.desktop',
  name: 'qBittorrent',
  icon: 'qbittorrent',
  wmClass: 'org.qbittorrent.qBittorrent',
);

const _firefox = DesktopApp(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: 'firefox',
  exec: 'firefox',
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

const _firefoxTray = SystemTrayItem(
  id: 'status-notifier:firefox:/StatusNotifierItem',
  title: 'Firefox',
  status: SystemTrayStatus.active,
  iconName: 'firefox',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
);

const _shortAppTray = SystemTrayItem(
  id: 'status-notifier:app:/StatusNotifierItem',
  title: 'App',
  status: SystemTrayStatus.active,
  iconName: 'app',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: false,
  primaryOpensMenu: false,
);

void main() {
  group('tray app identity matching', () {
    test('matches a qBittorrent-like tray item to its desktop app and pin', () {
      final identities = trayItemIdentities(_qbittorrentTray);
      expect(identities, contains('qbittorrent'));
      expect(trayItemIdentities(_firefoxTray), contains('firefox'));

      expect(desktopAppMatchesTrayIdentities(_qbittorrent, identities), isTrue);
      expect(pinMatchesTrayIdentities(_qbittorrentPin, identities), isTrue);
      expect(desktopAppMatchesTrayIdentities(_firefox, identities), isFalse);
      expect(pinMatchesTrayIdentities(_firefoxPin, identities), isFalse);
    });

    test('matches through the desktop id basename, name, or wm class', () {
      const byName = DesktopApp(
        desktopId: 'different-id.desktop',
        name: 'qBittorrent',
      );
      const byWmClass = DesktopApp(
        desktopId: 'another-id.desktop',
        name: 'Torrent',
        wmClass: 'qBittorrent',
      );
      const byId = DesktopApp(
        desktopId: 'qBittorrent.desktop',
        name: 'Torrent',
      );
      final identities = trayItemIdentities(_qbittorrentTray);
      for (final app in const [byName, byWmClass, byId]) {
        expect(desktopAppMatchesTrayIdentities(app, identities), isTrue);
      }
    });

    test('does not match unrelated or short generic names', () {
      expect(
        appMatchesTrayIdentities(['Application'], <String>{'app'}),
        isFalse,
      );
      expect(
        pinMatchesTrayIdentities(
          const AppPin(
            desktopId: 'appimage.desktop',
            name: 'AppImage',
            icon: 'appimage',
            wmClass: '',
          ),
          trayItemIdentities(_shortAppTray),
        ),
        isFalse,
      );
      expect(
        desktopAppMatchesTrayIdentities(
          _firefox,
          trayItemIdentities(_qbittorrentTray),
        ),
        isFalse,
      );
    });

    test('ignores unique D-Bus names and generic StatusNotifier plumbing', () {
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
      expect(
        desktopAppMatchesTrayIdentities(
          _qbittorrent,
          trayItemIdentities(unique),
        ),
        isFalse,
      );
      expect(
        pinMatchesTrayIdentities(_qbittorrentPin, trayItemIdentities(unique)),
        isFalse,
      );
    });
  });
}
