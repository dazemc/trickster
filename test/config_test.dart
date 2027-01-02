import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/cli.dart';
import 'package:trickster/src/config/key_value.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';

void main() {
  group('KeyValueDocument', () {
    test('parses pairs and skips comments', () {
      const source = '# comment\nA=1\n\nB = two \n';
      final document = KeyValueDocument.parse(source);
      expect(document['A'], '1');
      expect(document['B'], 'two');
      expect(document['missing'], isNull);
    });

    test('rejects lines without a separator', () {
      expect(() => KeyValueDocument.parse('nope'), throwsFormatException);
      expect(() => KeyValueDocument.parse('=x'), throwsFormatException);
    });
  });

  group('OutputsConfig', () {
    test('defaults to a top 32 strip', () {
      const config = OutputsConfig();
      expect(config.side, SystemBarSide.top);
      expect(config.thickness, 32);
      expect(config.active, isTrue);
    });

    test('parses Denial grammar', () {
      final config = OutputsConfig.parse('system_bar=bottom,40,eDP-1\n');
      expect(config.side, SystemBarSide.bottom);
      expect(config.thickness, 40);
      expect(config.hosts('eDP-1'), isTrue);
      expect(config.hosts('DP-1'), isFalse);
    });

    test('hidden disables the strip', () {
      final config = OutputsConfig.parse('system_bar=hidden\n');
      expect(config.side, SystemBarSide.hidden);
      expect(config.active, isFalse);
    });

    test('rejects unknown sides and bad thickness', () {
      expect(
        () => OutputsConfig.parse('system_bar=diagonal,32\n'),
        throwsFormatException,
      );
      expect(
        () => OutputsConfig.parse('system_bar=top,0\n'),
        throwsFormatException,
      );
    });

    test('rejects non-finite and negative thickness', () {
      for (final value in const [
        'NaN',
        'Infinity',
        '-Infinity',
        '1e999',
        '-1',
        '0',
      ]) {
        expect(
          () => OutputsConfig.parse('system_bar=top,$value\n'),
          throwsFormatException,
          reason: value,
        );
      }
    });

    test('accepts a sane thickness and rejects an oversized one', () {
      expect(
        OutputsConfig.parse(
          'system_bar=top,${OutputsConfig.maxThickness.round()}\n',
        ).thickness,
        OutputsConfig.maxThickness,
      );
      expect(
        () => OutputsConfig.parse(
          'system_bar=top,${OutputsConfig.maxThickness.round() + 1}\n',
        ),
        throwsFormatException,
      );
      expect(
        () => OutputsConfig.parse('system_bar=bottom,100000\n'),
        throwsFormatException,
      );
    });

    test('trims and dedupes connectors but rejects empty names', () {
      final config = OutputsConfig.parse(
        'system_bar=top,32, eDP-1 , HDMI-A-1 ,eDP-1\n',
      );
      expect(config.connectors, ['eDP-1', 'HDMI-A-1']);
      expect(config.hosts('eDP-1'), isTrue);
      expect(config.hosts('HDMI-A-1'), isTrue);

      for (final document in const [
        'system_bar=top,32,\n',
        'system_bar=top,32,eDP-1,\n',
        'system_bar=top,32,eDP-1,,HDMI-A-1\n',
      ]) {
        expect(
          () => OutputsConfig.parse(document),
          throwsFormatException,
          reason: document,
        );
      }
    });

    test('encode drops empty and duplicate programmatic connectors', () {
      expect(
        const OutputsConfig(connectors: ['', ' eDP-1 ', 'eDP-1', 'HDMI-A-1'])
            .encode(),
        contains('system_bar=top,32,eDP-1,HDMI-A-1\n'),
      );
    });

    test('encode never throws for an invalid programmatic thickness', () {
      expect(
        const OutputsConfig(thickness: double.nan).encode(),
        contains('system_bar=top,32'),
      );
      expect(
        const OutputsConfig(thickness: double.infinity).encode(),
        contains('system_bar=top,32'),
      );
      expect(
        const OutputsConfig(thickness: -4).encode(),
        contains('system_bar=top,32'),
      );
      expect(
        const OutputsConfig(thickness: 100000).encode(),
        contains('system_bar=top,${OutputsConfig.maxThickness.round()}'),
      );
      // Whatever encode emits must load again.
      expect(
        OutputsConfig.parse(const OutputsConfig(thickness: double.nan).encode())
            .thickness,
        OutputsConfig.defaultThickness,
      );
    });
  });

  group('SessionConfig', () {
    test('parses machine overrides', () {
      const source =
          'TRICKSTER_LAYER=overlay\n'
          'TRICKSTER_NAMESPACE=trickster-test\n'
          'TRICKSTER_KEYBOARD=exclusive\n'
          'TRICKSTER_ACCENT=#ff0000\n';
      final config = SessionConfig.parse(source);
      expect(config.layer, TricksterLayer.overlay);
      expect(config.namespace, 'trickster-test');
      expect(config.keyboard, TricksterKeyboard.exclusive);
      expect(config.accent?.toARGB32(), 0xffff0000);
    });

    test('keyboard values round-trip through json with wire spellings', () {
      for (final keyboard in TricksterKeyboard.values) {
        final config = SessionConfig(keyboard: keyboard);
        final json = Map<String, dynamic>.from(config.toJson());
        expect(json['keyboard'], keyboard.wire);
        expect(SessionConfig.fromJson(json).keyboard, keyboard);
      }
      expect(const SessionConfig().toJson()['keyboard'], 'on_demand');
    });

    test('legacy onDemand json still parses', () {
      final config = SessionConfig.fromJson(const <String, dynamic>{
        'keyboard': 'onDemand',
      });
      expect(config.keyboard, TricksterKeyboard.onDemand);
    });

    test('accepts and ignores the retired TRICKSTER_LOG key', () {
      const source =
          'TRICKSTER_NAMESPACE=logless\n'
          'TRICKSTER_KEYBOARD=exclusive\n'
          'TRICKSTER_LOG=trickster=debug\n';
      final config = SessionConfig.parse(source);
      expect(config.namespace, 'logless');
      expect(config.keyboard, TricksterKeyboard.exclusive);
      expect(config.toJson(), isNot(contains('log')));
      expect(SessionConfig.fromJson(config.toJson()), config);

      final fromEnvironment = SessionConfig.fromEnvironment(
        defaults: config,
        environment: const {
          'TRICKSTER_LAYER': 'overlay',
          'TRICKSTER_LOG': 'trickster=debug',
        },
      );
      expect(fromEnvironment.layer, TricksterLayer.overlay);
      expect(fromEnvironment.namespace, 'logless');
      expect(fromEnvironment.toJson(), isNot(contains('log')));
      expect(SessionConfig.fromJson(fromEnvironment.toJson()), fromEnvironment);
    });

    test('rejects bad enum values', () {
      expect(
        () => SessionConfig.parse('TRICKSTER_LAYER=sideways\n'),
        throwsFormatException,
      );
      expect(
        () => SessionConfig.parse('TRICKSTER_ACCENT=red\n'),
        throwsFormatException,
      );
    });
  });

  group('BarSettings', () {
    test('round-trips through json', () {
      const settings = BarSettings(revision: 3, modules: ['clock', 'cpu']);
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.revision, 3);
      expect(decoded.modules, ['clock', 'cpu']);
    });

    test('duplicate modules keep the first occurrence; unknown names wait', () {
      final decoded = BarSettings.decode(
        '{"revision": 1, "modules": ["clock", "forecast", "clock", "cpu"]}',
      );
      expect(decoded.modules, ['clock', 'forecast', 'cpu']);
      expect(BarSettings.renderableModules(decoded.modules), ['clock', 'cpu']);
    });

    test('missing modules default; an empty list stays empty', () {
      expect(
        BarSettings.decode('{"revision": 1}').modules,
        BarSettings.knownModules,
      );
      expect(
        BarSettings.decode('{"revision": 1, "modules": []}').modules,
        isEmpty,
      );
    });

    test('non-list modules are rejected instead of enabling defaults', () {
      for (final value in ['"clock"', '{}', 'null', '7', 'true']) {
        expect(
          () => BarSettings.decode('{"revision": 1, "modules": $value}'),
          throwsFormatException,
          reason: 'modules=$value must be rejected',
        );
      }
    });

    test('non-string module entries are rejected instead of skipped', () {
      for (final value in ['["clock", 7, "cpu"]', '[null]', '["clock", {}]']) {
        expect(
          () => BarSettings.decode('{"revision": 1, "modules": $value}'),
          throwsFormatException,
          reason: 'modules=$value must be rejected',
        );
      }
    });

    test('module order and unknown names round-trip', () {
      const settings = BarSettings(
        revision: 5,
        modules: ['forecast', 'clock', 'cpu'],
      );
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.modules, ['forecast', 'clock', 'cpu']);
      expect(BarSettings.renderableModules(decoded.modules), ['clock', 'cpu']);
    });

    test('placement-only changes compare unequal', () {
      const base = BarSettings();
      final moved = BarSettings(modulePlacement: {'clock': ModuleZone.leading});
      expect(moved, isNot(equals(base)));
      expect(base, isNot(equals(moved)));
      expect(
        BarSettings(modulePlacement: const {'clock': ModuleZone.leading}),
        equals(moved),
      );
    });

    test('rejects non-positive revisions', () {
      expect(
        () => BarSettings.decode('{"revision": 0, "modules": []}'),
        throwsFormatException,
      );
      expect(() => BarSettings.decode('[]'), throwsFormatException);
    });

    test('the retired workspaces chain keys are dropped', () {
      // Chain settings retired: old documents still decode, their keys are
      // dropped, and workspace placement belongs to the compositor. Only the
      // pip look survives in the section.
      const legacy =
          '{"revision": 1, "workspaces": {'
          '"workspace_count": 7, '
          '"per_output": {"HDMI-A-1": 6}, '
          '"display_order": ["HDMI-A-1", "HDMI-A-2"]}}';
      final decoded = BarSettings.decode(legacy);
      expect(decoded.revision, 1);
      expect(decoded.workspaces.pipStyle, PipStyle.number);
      final encoded = decoded.encode();
      expect(encoded, isNot(contains('workspace_count')));
      expect(encoded, isNot(contains('per_output')));
      expect(encoded, isNot(contains('display_order')));
    });

    test('per-display appearance round-trips and falls back', () {
      const settings = BarSettings(
        revision: 2,
        accent: Color(0xff112233),
        accentSource: AccentSource.custom,
        accentWallpaperPick: '#445566',
        displayAppearance: {
          'HDMI-A-1': DisplayAppearance(
            accent: Color(0xff778899),
            accentSource: AccentSource.wallpaper,
            accentWallpaperPick: '#AABBCC',
          ),
          'HDMI-A-2': DisplayAppearance(accentSource: AccentSource.custom),
        },
      );
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.displayAppearance.length, 2);
      expect(decoded.accentFor('HDMI-A-1'), const Color(0xff778899));
      expect(decoded.accentSourceFor('HDMI-A-1'), AccentSource.wallpaper);
      expect(decoded.accentWallpaperPickFor('HDMI-A-1'), '#AABBCC');
      // Unset fields fall back to the global keys.
      expect(decoded.accentFor('HDMI-A-2'), const Color(0xff112233));
      expect(decoded.accentWallpaperPickFor('HDMI-A-2'), '#445566');
      expect(decoded.accentSourceFor('HDMI-A-2'), AccentSource.custom);
      expect(decoded.accentFor('eDP-1'), const Color(0xff112233));
      expect(decoded.usesWallpaperAccent, isTrue);

      expect(
        () => BarSettings.decode(
          '{"revision": 1, "display_appearance": {"HDMI-A-1": 3}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "display_appearance": '
          '{"HDMI-A-1": {"accent": "nope"}}}',
        ),
        throwsFormatException,
      );
    });

    test('module placement round-trips and validates', () {
      const settings = BarSettings(
        revision: 2,
        modulePlacement: {
          'apps': ModuleZone.trailing,
          'clock': ModuleZone.leading,
        },
      );
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.modulePlacement, {
        'apps': ModuleZone.trailing,
        'clock': ModuleZone.leading,
      });
      expect(decoded.zoneFor('apps'), ModuleZone.trailing);
      const bare = BarSettings();
      expect(bare.zoneFor('apps'), ModuleZone.leading);
      expect(bare.zoneFor('workspaces'), ModuleZone.center);
      expect(bare.zoneFor('clock'), ModuleZone.trailing);
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "module_placement": {"apps": "left"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "module_placement": {"tray": "left"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "module_placement": []}'),
        throwsFormatException,
      );
    });

    test('legacy tray module folds into apps at the same position', () {
      final trayOnly = BarSettings.decode(
        '{"revision": 1, "modules": ["clock", "tray", "cpu"], '
        '"module_placement": {"tray": "center"}}',
      );
      expect(trayOnly.modules, ['clock', 'apps', 'cpu']);
      expect(trayOnly.modulePlacement, {'apps': ModuleZone.center});
      expect(trayOnly.includes('tray'), isFalse);
      expect(trayOnly.includes('apps'), isTrue);
      expect(trayOnly.zoneFor('apps'), ModuleZone.center);
      final canonical = trayOnly.encode();
      expect(canonical, isNot(contains('"tray"')));
      expect(BarSettings.decode(canonical), trayOnly);
    });

    test('legacy tray plus apps keeps apps once and drops tray', () {
      final both = BarSettings.decode(
        '{"revision": 1, "modules": ["tray", "clock", "apps", "cpu"], '
        '"module_placement": {"tray": "center", "apps": "leading"}}',
      );
      expect(both.modules, ['clock', 'apps', 'cpu']);
      expect(both.modulePlacement, {'apps': ModuleZone.leading});
      expect(both.zoneFor('apps'), ModuleZone.leading);

      final trayPlacementOnly = BarSettings.decode(
        '{"revision": 1, "modules": ["tray", "apps"], '
        '"module_placement": {"tray": "center"}}',
      );
      expect(trayPlacementOnly.modules, ['apps']);
      expect(trayPlacementOnly.modulePlacement, {'apps': ModuleZone.center});
    });

    test('legacy tray-only and repeated tray decode to one apps', () {
      final trayOnly = BarSettings.decode(
        '{"revision": 1, "modules": ["tray"]}',
      );
      expect(trayOnly.modules, ['apps']);
      expect(trayOnly.modulePlacement, isEmpty);

      final repeated = BarSettings.decode(
        '{"revision": 1, "modules": ["tray", "clock", "tray"]}',
      );
      expect(repeated.modules, ['apps', 'clock']);
    });

    test('documents without tray keep modules and placement unchanged', () {
      final decoded = BarSettings.decode(
        '{"revision": 1, "modules": ["clock", "apps", "cpu"], '
        '"module_placement": {"apps": "trailing", "clock": "leading"}}',
      );
      expect(decoded.modules, ['clock', 'apps', 'cpu']);
      expect(decoded.modulePlacement, {
        'apps': ModuleZone.trailing,
        'clock': ModuleZone.leading,
      });
      expect(BarSettings.knownModules, isNot(contains('tray')));
      expect(
        BarSettings.renderableModules(const ['tray', 'apps']),
        ['apps'],
      );
    });

    test('module options round-trip and validate', () {
      const settings = BarSettings(
        revision: 4,
        cpu: CpuOptions(
          warn: 0.7,
          critical: 0.9,
          captionSource: MeterCaptionSource.custom,
          captionPrefix: 'CPU0',
          warnColor: Color(0xffffff00),
          criticalColor: Color(0xffff00ff),
          sparkline: false,
          showLoadAverage: false,
        ),
        ram: RamOptions(
          warn: 0.6,
          critical: 0.8,
          captionSource: MeterCaptionSource.custom,
          captionPrefix: 'MEM',
          warnColor: Color(0xff00ffff),
          criticalColor: Color(0xffff8800),
          sparkline: false,
        ),
        temperature: TemperatureOptions(
          warn: 70,
          critical: 90,
          captionSource: MeterCaptionSource.custom,
          captionPrefix: 'TEMP0',
          warnColor: Color(0xffff00aa),
          criticalColor: Color(0xffaa00ff),
          sparkline: false,
        ),
        disk: DiskOptions(
          path: '/data',
          warn: 0.7,
          critical: 0.9,
          captionSource: MeterCaptionSource.custom,
          captionPrefix: 'ROOT',
          warnColor: Color(0xff112233),
          criticalColor: Color(0xff445566),
        ),
        clock: ClockOptions(
          format: ClockFormat.hour24,
          showDate: false,
          showSeconds: true,
          dateStyle: ClockDateStyle.weekday,
        ),
        battery: BatteryOptions(warn: 30, critical: 15),
        network: NetworkOptions(interface: 'wlan0', showRates: false),
        gpu: GpuOptions(
          warn: 0.6,
          critical: 0.8,
          captionSource: MeterCaptionSource.custom,
          captionPrefix: 'GPU0',
          warnColor: Color(0xffffaa00),
          criticalColor: Color(0xffff0000),
          sparkline: false,
        ),
        vram: VramOptions(
          warn: 0.5,
          critical: 0.7,
          captionSource: MeterCaptionSource.device,
          captionPrefix: 'VRAM0',
          warnColor: Color(0xff00ff00),
          criticalColor: Color(0xff0000ff),
          sparkline: false,
        ),
        appearance: AppearanceOptions(blur: false),
        media: MediaOptions(
          mode: MediaMode.compact,
          bars: 7,
          volumeStep: 9,
          volumeOsd: false,
          autoHide: false,
        ),
        opencode: OpencodeOptions(
          meter: OpencodeMeter.monthly,
          showCost: false,
        ),
        weather: WeatherOptions(
          location: 'Tokyo',
          units: WeatherUnits.fahrenheit,
        ),
      );
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.cpu.warn, 0.7);
      expect(decoded.cpu.critical, 0.9);
      expect(decoded.clock.format, ClockFormat.hour24);
      expect(decoded.clock.showDate, isFalse);
      expect(decoded.clock.showSeconds, isTrue);
      expect(decoded.clock.dateStyle, ClockDateStyle.weekday);
      expect(decoded.battery.warn, 30);
      expect(decoded.battery.critical, 15);
      expect(decoded.network.interface, 'wlan0');
      expect(decoded.network.showRates, isFalse);
      expect(decoded.cpu.captionSource, MeterCaptionSource.custom);
      expect(decoded.cpu.captionPrefix, 'CPU0');
      expect(decoded.cpu.sparkline, isFalse);
      expect(decoded.cpu.showLoadAverage, isFalse);
      expect(const CpuOptions().showLoadAverage, isTrue);
      expect(decoded.ram.warn, 0.6);
      expect(decoded.ram.critical, 0.8);
      expect(decoded.ram.captionSource, MeterCaptionSource.custom);
      expect(decoded.ram.captionPrefix, 'MEM');
      expect(decoded.ram.warnColor, const Color(0xff00ffff));
      expect(decoded.ram.criticalColor, const Color(0xffff8800));
      expect(decoded.ram.sparkline, isFalse);
      expect(decoded.temperature.warn, 70);
      expect(decoded.temperature.critical, 90);
      expect(decoded.temperature.captionSource, MeterCaptionSource.custom);
      expect(decoded.temperature.captionPrefix, 'TEMP0');
      expect(decoded.temperature.warnColor, const Color(0xffff00aa));
      expect(decoded.temperature.criticalColor, const Color(0xffaa00ff));
      expect(decoded.temperature.sparkline, isFalse);
      expect(decoded.disk.path, '/data');
      expect(decoded.disk.warn, 0.7);
      expect(decoded.disk.critical, 0.9);
      expect(decoded.disk.captionSource, MeterCaptionSource.custom);
      expect(decoded.disk.captionPrefix, 'ROOT');
      expect(decoded.disk.warnColor, const Color(0xff112233));
      expect(decoded.disk.criticalColor, const Color(0xff445566));
      expect(decoded.gpu.captionSource, MeterCaptionSource.custom);
      expect(decoded.gpu.captionPrefix, 'GPU0');
      expect(decoded.gpu.warn, 0.6);
      expect(decoded.gpu.critical, 0.8);
      expect(decoded.gpu.warnColor, const Color(0xffffaa00));
      expect(decoded.gpu.criticalColor, const Color(0xffff0000));
      expect(decoded.vram.warn, 0.5);
      expect(decoded.vram.critical, 0.7);
      expect(decoded.vram.captionSource, MeterCaptionSource.device);
      expect(decoded.vram.captionPrefix, 'VRAM0');
      expect(decoded.vram.warnColor, const Color(0xff00ff00));
      expect(decoded.vram.criticalColor, const Color(0xff0000ff));
      expect(decoded.vram.sparkline, isFalse);
      expect(decoded.cpu.warnColor, const Color(0xffffff00));
      expect(decoded.cpu.criticalColor, const Color(0xffff00ff));
      expect(decoded.gpu.sparkline, isFalse);
      expect(decoded.appearance.blur, isFalse);
      expect(decoded.media.mode, MediaMode.compact);
      expect(decoded.media.bars, 7);
      expect(decoded.media.volumeStep, 9);
      expect(decoded.media.volumeOsd, isFalse);
      expect(decoded.media.autoHide, isFalse);
      expect(
        const MediaOptions().toJson()['auto_hide'],
        MediaOptions.defaultAutoHide,
      );
      expect(decoded.opencode.meter, OpencodeMeter.monthly);
      expect(decoded.opencode.showCost, isFalse);
      expect(decoded.weather.location, 'Tokyo');
      expect(decoded.weather.units, WeatherUnits.fahrenheit);
      expect(
        MediaOptions.fromJson(<String, dynamic>{'bars': 99}).bars,
        MediaOptions.maxBars,
      );
      expect(
        MediaOptions.fromJson(<String, dynamic>{'bars': 1}).bars,
        MediaOptions.minBars,
      );
      expect(
        MediaOptions.fromJson(<String, dynamic>{'volume_step': 99}).volumeStep,
        MediaOptions.maxVolumeStep,
      );
      expect(
        MediaOptions.fromJson(<String, dynamic>{'volume_step': 0}).volumeStep,
        MediaOptions.minVolumeStep,
      );
      const bare = BarSettings();
      expect(bare.cpu.warn, 0.85);
      expect(bare.clock.format, ClockFormat.locale);
      expect(bare.clock.showDate, isTrue);
      expect(bare.clock.showSeconds, isFalse);
      expect(bare.clock.dateStyle, ClockDateStyle.short);
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "clock": {"date_style": "huge"}}',
        ),
        throwsFormatException,
      );
      expect(bare.battery.critical, 10);
      expect(bare.network.interface, isNull);
      expect(bare.network.showRates, isTrue);
      expect(bare.modules, contains('network'));
      expect(
        bare.modules.indexOf('network'),
        bare.modules.indexOf('battery') + 1,
        reason: 'network follows battery in the default order',
      );
      expect(bare.cpu.captionSource, MeterCaptionSource.generic);
      expect(bare.cpu.captionPrefix, isNull);
      expect(bare.cpu.sparkline, isTrue);
      expect(bare.ram.warn, 0.85);
      expect(bare.ram.critical, 0.95);
      expect(bare.ram.captionSource, MeterCaptionSource.generic);
      expect(bare.ram.captionPrefix, isNull);
      expect(bare.ram.sparkline, isTrue);
      expect(bare.vram.warn, 0.85);
      expect(bare.vram.critical, 0.95);
      expect(bare.vram.captionSource, MeterCaptionSource.generic);
      expect(bare.vram.captionPrefix, isNull);
      expect(bare.vram.sparkline, isTrue);
      expect(bare.temperature.warn, 80);
      expect(bare.temperature.critical, 95);
      expect(bare.temperature.captionSource, MeterCaptionSource.generic);
      expect(bare.temperature.captionPrefix, isNull);
      expect(bare.temperature.sparkline, isTrue);
      expect(bare.disk.path, '/');
      expect(bare.disk.warn, 0.80);
      expect(bare.disk.critical, 0.95);
      expect(bare.disk.captionSource, MeterCaptionSource.generic);
      expect(bare.disk.captionPrefix, isNull);
      expect(bare.modules, contains('disk'));
      expect(
        bare.modules.indexOf('disk'),
        bare.modules.indexOf('temperature') + 1,
        reason: 'disk follows temperature in the default order',
      );
      expect(bare.modules, contains('keyboard_layout'));
      expect(
        bare.modules.indexOf('keyboard_layout'),
        bare.modules.indexOf('disk') + 1,
        reason: 'keyboard_layout follows disk in the default order',
      );
      expect(bare.modules, contains('brightness'));
      expect(
        bare.modules.indexOf('brightness'),
        bare.modules.indexOf('keyboard_layout') + 1,
        reason: 'brightness follows keyboard_layout in the default order',
      );
      expect(bare.modules, contains('ram'));
      expect(bare.modules, contains('temperature'));
      expect(
        bare.modules.indexOf('temperature'),
        bare.modules.indexOf('ram') + 1,
        reason: 'temperature follows ram in the default order',
      );
      expect(bare.modules, contains('vram'));
      expect(
        bare.modules.indexOf('vram'),
        bare.modules.indexOf('gpu') + 1,
        reason: 'vram follows gpu in the default order',
      );
      expect(bare.gpu.captionSource, MeterCaptionSource.generic);
      expect(bare.gpu.sparkline, isTrue);
      expect(bare.appearance.blur, isTrue);
      expect(bare.media.mode, MediaMode.semi);
      expect(bare.opencode.meter, OpencodeMeter.rolling);
      expect(bare.opencode.showCost, isTrue);
      expect(bare.modules.last, 'weather');
      expect(defaultModuleZone('weather'), ModuleZone.trailing);
      expect(bare.weather.location, isNull);
      expect(bare.weather.units, WeatherUnits.celsius);
      expect(const WeatherOptions().toJson(), isEmpty);
      expect(
        BarSettings.decode('{"revision": 1, "weather": {"location": "Tokyo"}}')
            .weather
            .location,
        'Tokyo',
      );
      expect(
        BarSettings.decode('{"revision": 1, "weather": {}}').weather,
        const WeatherOptions(),
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "weather": {"units": "kelvin"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "weather": {"location": 7}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "media": {"mode": "tiny"}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "opencode": {"meter": "hourly"}}',
        ),
        throwsFormatException,
      );
    });

    test(
      'appearance accent image round-trips, trims, and rejects non-strings',
      () {
        const defaults = AppearanceOptions();
        expect(defaults.blur, isTrue);
        expect(defaults.accentImage, isNull);

        const configured = AppearanceOptions(
          blur: false,
          accentImage: '/tmp/accent.gif',
        );
        final encoded = BarSettings(
          revision: 3,
          appearance: configured,
        ).encode();
        expect(encoded, contains('"accent_image": "/tmp/accent.gif"'));
        final decoded = BarSettings.decode(encoded);
        expect(decoded.appearance, configured);
        expect(decoded.appearance.blur, isFalse);
        expect(decoded.appearance.accentImage, '/tmp/accent.gif');

        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": "  /tmp/a.gif  "}}',
          ).appearance.accentImage,
          '/tmp/a.gif',
        );
        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": "   "}}',
          ).appearance.accentImage,
          isNull,
        );
        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": null}}',
          ).appearance.accentImage,
          isNull,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": 3}}',
          ),
          throwsFormatException,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": true}}',
          ),
          throwsFormatException,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"accent_image": ["/tmp/a.gif"]}}',
          ),
          throwsFormatException,
        );

        expect(configured.copyWith().accentImage, '/tmp/accent.gif');
        expect(configured.copyWith(blur: true).accentImage, '/tmp/accent.gif');
        expect(configured.copyWith(accentImage: null).accentImage, isNull);
        expect(configured.copyWith(accentImage: null).blur, isFalse);
        expect(
          const AppearanceOptions()
              .copyWith(accentImage: '/tmp/b.png')
              .accentImage,
          '/tmp/b.png',
        );
      },
    );

    test(
      'appearance popup opacity round-trips, clamps, and rejects non-numbers',
      () {
        const defaults = AppearanceOptions();
        expect(defaults.popupOpacity, 1);
        expect(defaults.toJson()['popup_opacity'], 1);

        const configured = AppearanceOptions(blur: false, popupOpacity: 0.5);
        final encoded = BarSettings(
          revision: 3,
          appearance: configured,
        ).encode();
        expect(encoded, contains('"popup_opacity": 0.5'));
        final decoded = BarSettings.decode(encoded);
        expect(decoded.appearance, configured);
        expect(decoded.appearance.popupOpacity, 0.5);

        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": 1.5}}',
          ).appearance.popupOpacity,
          1,
        );
        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": -0.25}}',
          ).appearance.popupOpacity,
          0,
        );
        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": 0}}',
          ).appearance.popupOpacity,
          0,
        );
        expect(
          BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": 1}}',
          ).appearance.popupOpacity,
          1,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": "0.5"}}',
          ),
          throwsFormatException,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": true}}',
          ),
          throwsFormatException,
        );
        expect(
          () => BarSettings.decode(
            '{"revision": 1, "appearance": {"popup_opacity": []}}',
          ),
          throwsFormatException,
        );

        expect(configured.copyWith().popupOpacity, 0.5);
        expect(configured.copyWith(blur: true).popupOpacity, 0.5);
        expect(configured.copyWith(popupOpacity: 0.25).popupOpacity, 0.25);
        expect(configured.copyWith(popupOpacity: 2).popupOpacity, 1);
        expect(defaults.copyWith(popupOpacity: -1).popupOpacity, 0);
      },
    );

    test('pip styles round-trip and reject unknown values', () {
      for (final style in PipStyle.values) {
        final settings = BarSettings(
          workspaces: WorkspaceOptions(
            pipStyle: style,
            imageSource: '/tmp/pip.png',
            imageByWorkspace: const {'web': '/tmp/web.svg'},
            tintSvg: style == PipStyle.image,
          ),
        );
        final decoded = BarSettings.decode(settings.encode());
        expect(decoded.workspaces.pipStyle, style);
        expect(decoded.workspaces.imageSource, '/tmp/pip.png');
        expect(decoded.workspaces.imageByWorkspace, const {
          'web': '/tmp/web.svg',
        });
        expect(decoded.workspaces.tintSvg, style == PipStyle.image);
      }
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "workspaces": {"pip_style": "stars"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "workspaces": {"image_source": 7}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "workspaces": {"image_by_workspace": []}}',
        ),
        throwsFormatException,
      );
      const bare = BarSettings();
      expect(bare.workspaces.pipStyle, PipStyle.number);
      expect(bare.workspaces.imageSource, isNull);
      expect(
        () =>
            BarSettings.decode('{"revision": 1, "cpu": {"caption_prefix": 7}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "ram": "fast"}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "ram": {"warn": 0.9, "critical": 0.5}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "ram": {"caption_source": "device"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "vram": "fast"}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "vram": {"warn": 0.9, "critical": 0.5}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "vram": {"caption_source": "hourly"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "temperature": "hot"}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "temperature": {"warn": 95, "critical": 80}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "temperature": {"warn": "hot"}}',
        ),
        throwsFormatException,
      );
      expect(
        () =>
            BarSettings.decode('{"revision": 1, "temperature": {"warn": 200}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "temperature": {"caption_source": "device"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "disk": "fast"}'),
        throwsFormatException,
      );
      expect(
        () =>
            BarSettings.decode('{"revision": 1, "disk": {"path": "relative"}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "disk": {"warn": 0.96, "critical": 0.95}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "disk": {"caption_source": "device"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "network": "wlan0"}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "network": {"interface": "bad name"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "network": {"interface": "waytoolongname123456"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "network": {"interface": "../x"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "network": {"interface": "eth0:1"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "network": {"show_rates": "yes"}}',
        ),
        throwsFormatException,
      );
      final networkDefaults = BarSettings.decode(
        '{"revision": 1, "network": {"interface": "", "show_rates": true}}',
      );
      expect(networkDefaults.network.interface, isNull);
      expect(networkDefaults.network.showRates, isTrue);
      expect(
        const NetworkOptions()
            .copyWith(interface: 'wlan0')
            .copyWith(interface: null)
            .interface,
        isNull,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "gpu": {"critical_color": "not a color"}}',
        ),
        throwsFormatException,
      );
    });

    test('media and opencode options reject wrong scalar types', () {
      expect(
        () => MediaOptions.fromJson(<String, dynamic>{'bars': 'seven'}),
        throwsFormatException,
      );
      expect(
        () => MediaOptions.fromJson(<String, dynamic>{'volume_step': 'fast'}),
        throwsFormatException,
      );
      expect(
        () => MediaOptions.fromJson(<String, dynamic>{'volume_osd': 'yes'}),
        throwsFormatException,
      );
      expect(
        () => MediaOptions.fromJson(<String, dynamic>{'auto_hide': 'yes'}),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'settings.media.auto_hide must be a boolean',
          ),
        ),
      );
      expect(
        () => OpencodeOptions.fromJson(<String, dynamic>{'show_cost': 'yes'}),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "media": {"auto_hide": 1}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "media": {"bars": "seven"}}'),
        throwsFormatException,
      );
      expect(
        () =>
            BarSettings.decode('{"revision": 1, "opencode": {"show_cost": 1}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "weather": {"units": 1}}'),
        throwsFormatException,
      );
      expect(
        () => WeatherOptions.fromJson(<String, dynamic>{'location': true}),
        throwsFormatException,
      );

      // Absent keys keep their defaults; valid values still parse.
      expect(const MediaOptions().bars, MediaOptions.defaultBars);
      expect(const MediaOptions().volumeOsd, MediaOptions.defaultVolumeOsd);
      expect(const MediaOptions().autoHide, isTrue);
      expect(const MediaOptions().autoHide, MediaOptions.defaultAutoHide);
      expect(
        MediaOptions.fromJson(const <String, dynamic>{'auto_hide': false})
            .autoHide,
        isFalse,
      );
      expect(const MediaOptions().copyWith(autoHide: false).autoHide, isFalse);
      expect(
        const MediaOptions(autoHide: false).copyWith(autoHide: true).autoHide,
        isTrue,
      );
      expect(
        const MediaOptions(autoHide: false)
            .copyWith(mode: MediaMode.full)
            .autoHide,
        isFalse,
      );
      expect(MediaOptions.fromJson(const <String, dynamic>{'bars': 6}).bars, 6);
      expect(
        MediaOptions.fromJson(const <String, dynamic>{'volume_step': 9})
            .volumeStep,
        9,
      );
      expect(
        MediaOptions.fromJson(const <String, dynamic>{'volume_osd': false})
            .volumeOsd,
        isFalse,
      );
      expect(const OpencodeOptions().showCost, isTrue);
      expect(
        OpencodeOptions.fromJson(const <String, dynamic>{'show_cost': false})
            .showCost,
        isFalse,
      );
      final absent = BarSettings.decode('{"revision": 1}');
      expect(absent.media.bars, MediaOptions.defaultBars);
      expect(absent.media.volumeStep, MediaOptions.defaultVolumeStep);
      expect(absent.media.volumeOsd, MediaOptions.defaultVolumeOsd);
      expect(absent.media.autoHide, MediaOptions.defaultAutoHide);
      expect(absent.opencode.showCost, isTrue);
    });

    test('the retired shared meter options migrate into both meters', () {
      final decoded = BarSettings.decode(
        '{"revision": 1, "meter": {"caption_source": "device", '
        '"sparkline": false}}',
      );
      expect(decoded.cpu.captionSource, MeterCaptionSource.device);
      expect(decoded.cpu.captionPrefix, isNull);
      expect(decoded.cpu.sparkline, isFalse);
      expect(decoded.gpu.captionSource, MeterCaptionSource.device);
      expect(decoded.gpu.captionPrefix, isNull);
      expect(decoded.gpu.sparkline, isFalse);

      // Per-meter keys win over the legacy object.
      final explicit = BarSettings.decode(
        '{"revision": 1, "meter": {"caption_source": "device"}, '
        '"cpu": {"caption_source": "generic", "sparkline": true}}',
      );
      expect(explicit.cpu.captionSource, MeterCaptionSource.generic);
      expect(explicit.cpu.sparkline, isTrue);
      expect(explicit.gpu.captionSource, MeterCaptionSource.device);
      expect(explicit.ram.captionSource, MeterCaptionSource.generic);
      expect(explicit.ram.sparkline, isTrue);
      expect(explicit.vram.captionSource, MeterCaptionSource.generic);
      expect(explicit.vram.sparkline, isTrue);
      expect(explicit.temperature.captionSource, MeterCaptionSource.generic);
      expect(explicit.temperature.sparkline, isTrue);
      expect(explicit.disk.path, '/');
      expect(explicit.disk.captionSource, MeterCaptionSource.generic);
    });

    test('the accent source round-trips and rejects unknown values', () {
      const settings = BarSettings(
        revision: 4,
        accentSource: AccentSource.wallpaper,
      );
      expect(
        BarSettings.decode(settings.encode()).accentSource,
        AccentSource.wallpaper,
      );
      expect(const BarSettings().accentSource, AccentSource.custom);
      expect(
        () => BarSettings.decode('{"revision": 1, "accent_source": "auto"}'),
        throwsFormatException,
      );
    });

    test('the wallpaper pick round-trips and rejects malformed hex', () {
      const settings = BarSettings(
        revision: 4,
        accentSource: AccentSource.wallpaper,
        accentWallpaperPick: '#2050e0',
      );
      expect(
        BarSettings.decode(settings.encode()).accentWallpaperPick,
        '#2050e0',
      );
      expect(const BarSettings().accentWallpaperPick, isNull);
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "accent_wallpaper_pick": "blue"}',
        ),
        throwsFormatException,
      );
    });

    test('the locale round-trips and rejects unknown tags', () {
      const settings = BarSettings(revision: 4, locale: 'zh');
      expect(BarSettings.decode(settings.encode()).locale, 'zh');
      expect(const BarSettings().locale, isNull);
      expect(
        () => BarSettings.decode('{"revision": 1, "locale": "fr"}'),
        throwsFormatException,
      );
    });

    test('invalid module options are rejected at decode', () {
      expect(
        () => BarSettings.decode('{"revision": 1, "cpu": {"warn": 2}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "cpu": {"warn": 0.9, "critical": 0.5}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode('{"revision": 1, "clock": {"format": "25h"}}'),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "battery": {"warn": 5, "critical": 20}}',
        ),
        throwsFormatException,
      );
      expect(
        () => BarSettings.decode(
          '{"revision": 1, "meter": {"caption_source": "vendor"}}',
        ),
        throwsFormatException,
      );
    });

    test('apps pins round-trip, deduplicate, and reject malformed entries', () {
      const firefox = AppPin(
        desktopId: 'firefox.desktop',
        name: 'Firefox',
        icon: 'firefox',
        wmClass: 'firefox',
      );
      const terminal = AppPin(
        desktopId: 'Alacritty.desktop',
        name: 'Alacritty',
        icon: '',
        wmClass: 'Alacritty',
      );
      final settings = BarSettings(
        revision: 2,
        apps: const AppsOptions(pins: [firefox, terminal, firefox]),
      );
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.apps.pins, const [firefox, terminal]);
      expect(decoded.apps.isEmpty, isFalse);
      expect(decoded.includes('apps'), isTrue);
      expect(decoded.zoneFor('apps'), ModuleZone.leading);
      expect(decoded.withLocale('en').apps, decoded.apps);
      expect(decoded.withAccent(const Color(0xff123456)).apps, decoded.apps);
      expect(decoded.withAccentWallpaperPick('#654321').apps, decoded.apps);
      expect(decoded.copyWith(revision: 3).apps, decoded.apps);

      expect(
        BarSettings.decode('{"revision": 1}').apps.isEmpty,
        isTrue,
        reason: 'documents written before the Apps module decode unchanged',
      );
      expect(
        BarSettings.decode('{"revision": 1, "apps": {}}').apps.isEmpty,
        isTrue,
      );
      for (final source in [
        '{"revision": 1, "apps": {"pins": [null]}}',
        '{"revision": 1, "apps": {"pins": [3]}}',
        '{"revision": 1, "apps": {"pins": {}}}',
        '{"revision": 1, "apps": {"pins": [{"desktop_id": "a.desktop", '
            '"name": "A", "icon": "a"}]}}',
        '{"revision": 1, "apps": {"pins": [{"desktop_id": "", '
            '"name": "A", "icon": "a", "wm_class": ""}]}}',
        '{"revision": 1, "apps": {"pins": [{"desktop_id": "a.desktop", '
            '"name": "", "icon": "a", "wm_class": ""}]}}',
        '{"revision": 1, "apps": {"pins": [{"desktop_id": "a.desktop", '
            '"name": "A", "icon": 7, "wm_class": ""}]}}',
        '{"revision": 1, "apps": {"pins": [{"desktop_id": "a.desktop", '
            '"name": "A", "icon": "a", "wm_class": 7}]}}',
        '{"revision": 1, "apps": []}',
      ]) {
        expect(
          () => BarSettings.decode(source),
          throwsFormatException,
          reason: source,
        );
      }
    });
  });

  group('Cli', () {
    test('parses flags and key=value forms', () {
      final cli = Cli.parse(['--check', '--edge=bottom']);
      expect(cli.check, isTrue);
      expect(cli.edge, 'bottom');
      expect(cli.version, isFalse);
    });

    test('rejects unknown arguments', () {
      expect(() => Cli.parse(['--frobnicate']), throwsFormatException);
    });

    test('parses the settings mode flag', () {
      final cli = Cli.parse(['--settings']);
      expect(cli.settings, isTrue);
      expect(cli.check, isFalse);
      expect(Cli.parse(const []).settings, isFalse);
    });
  });
}
