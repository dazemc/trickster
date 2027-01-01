import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/paths.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/state/settings_bloc.dart';

void main() {
  group('BarDefinition', () {
    test('round-trips through JSON with normalized fields', () {
      final bar = BarDefinition(
        id: 'left',
        side: SystemBarSide.left,
        thickness: 48,
        connectors: const ['DP-1', ' DP-1 ', 'HDMI-A-1', ''],
        modules: const ['clock', 'cpu', 'clock', 'tray'],
        modulePlacement: const {
          'clock': ModuleZone.leading,
          'cpu': ModuleZone.center,
          'tray': ModuleZone.trailing,
        },
        moduleGroups: const [
          ['clock', 'cpu'],
          ['clock'],
        ],
      );
      expect(bar.connectors, const ['DP-1', 'HDMI-A-1']);
      expect(bar.modules, const ['clock', 'cpu', 'apps']);
      expect(bar.modulePlacement, const {
        'clock': ModuleZone.leading,
        'cpu': ModuleZone.center,
        'apps': ModuleZone.trailing,
      });
      expect(bar.moduleGroups, const [
        ['clock', 'cpu'],
      ]);

      final encoded = jsonDecode(jsonEncode(bar.toJson()));
      final decoded = BarDefinition.fromJson(encoded as Map<String, dynamic>);
      expect(decoded, bar);
      expect(decoded.id, 'left');
      expect(decoded.side, SystemBarSide.left);
      expect(decoded.thickness, 48);
      expect(decoded.hosts('DP-1'), isTrue);
      expect(decoded.hosts('eDP-1'), isFalse);
      expect(decoded.active, isTrue);
    });

    test('normalizes thickness and rejects an empty id', () {
      expect(
        BarDefinition(id: 'x', thickness: double.nan).thickness,
        OutputsConfig.defaultThickness,
      );
      expect(
        BarDefinition(
          id: 'x',
          thickness: OutputsConfig.maxThickness + 10,
        ).thickness,
        OutputsConfig.maxThickness,
      );
      expect(() => BarDefinition(id: '   '), throwsFormatException);
      expect(
        () => BarDefinition(id: 'side', side: SystemBarSide.hidden).active,
        returnsNormally,
      );
      expect(
        BarDefinition(id: 'side', side: SystemBarSide.hidden).active,
        isFalse,
      );
    });

    test('stations, zones, and groups match BarSettings semantics', () {
      final bar = BarDefinition(
        id: 'dock',
        side: SystemBarSide.bottom,
        connectors: const [],
        modules: const ['clock', 'cpu', 'workspaces'],
        modulePlacement: const {'clock': ModuleZone.leading},
        moduleGroups: const [
          ['clock', 'cpu'],
        ],
      );
      expect(bar.hosts('anything'), isTrue);
      expect(bar.includes('cpu'), isTrue);
      expect(bar.includes('battery'), isFalse);
      expect(bar.zoneFor('clock'), ModuleZone.leading);
      expect(bar.zoneFor('workspaces'), ModuleZone.center);
      expect(bar.zoneFor('cpu'), ModuleZone.trailing);
      expect(bar.enabledModuleGroups, const [
        ['clock', 'cpu'],
      ]);
      final stations = bar.moduleStations;
      expect(stations.map((station) => station.modules).toList(), const [
        ['clock', 'cpu'],
        ['workspaces'],
      ]);
      expect(stations.first.zone, ModuleZone.leading);
      expect(stations.first.position, 0);
      expect(stations.last.zone, ModuleZone.center);
      expect(stations.last.position, 2);
    });

    test('rejects malformed JSON shapes', () {
      expect(() => BarDefinition.fromJson({'id': ''}), throwsFormatException);
      expect(
        () => BarDefinition.fromJson({'side': 'top'}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({'id': 'a', 'side': 3}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({'id': 'a', 'side': 'diagonal'}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({'id': 'a', 'thickness': '32'}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({'id': 'a', 'connectors': 'DP-1'}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({
          'id': 'a',
          'connectors': [1],
        }),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({'id': 'a', 'modules': 'clock'}),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({
          'id': 'a',
          'module_placement': {'clock': 'middle'},
        }),
        throwsFormatException,
      );
      expect(
        () => BarDefinition.fromJson({
          'id': 'a',
          'module_groups': [
            ['unknown'],
          ],
        }),
        throwsFormatException,
      );
    });
  });

  group('BarSettings.bars', () {
    test('omits bars from JSON when undefined', () {
      const settings = BarSettings(revision: 2, modules: ['clock']);
      final json = settings.toJson();
      expect(json.containsKey('bars'), isFalse);
      expect(settings.bars, isEmpty);
      expect(settings.barsDefined, isFalse);
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.bars, isEmpty);
      expect(decoded.barsDefined, isFalse);
      expect(decoded, settings);
    });

    test('round-trips configured bars and preserves top-level keys', () {
      final settings = BarSettings(
        revision: 5,
        modules: const ['clock', 'cpu'],
        modulePlacement: const {'clock': ModuleZone.leading},
        bars: [
          BarDefinition(
            id: 'main',
            side: SystemBarSide.top,
            thickness: 36,
            connectors: const ['eDP-1'],
            modules: const ['workspaces', 'clock'],
            modulePlacement: const {'clock': ModuleZone.center},
            moduleGroups: const [
              ['workspaces', 'clock'],
            ],
          ),
          BarDefinition(
            id: 'side',
            side: SystemBarSide.right,
            thickness: 64,
            connectors: const [],
            modules: const ['cpu'],
          ),
        ],
        barsDefined: true,
      );
      final json = jsonDecode(settings.encode()) as Map<String, dynamic>;
      expect(json['bars'], isA<List<dynamic>>());
      expect((json['bars'] as List<dynamic>).length, 2);
      expect(json['modules'], const ['clock', 'cpu']);
      expect(json['module_placement'], {'clock': 'leading'});

      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.bars, settings.bars);
      expect(decoded.barsDefined, isTrue);
      expect(decoded, settings);
    });

    test('explicit empty bars list stays defined and yields no bars', () {
      final decoded = BarSettings.decode('{"revision": 1, "bars": []}');
      expect(decoded.bars, isEmpty);
      expect(decoded.barsDefined, isTrue);
      expect(decoded.toJson()['bars'], isEmpty);
      expect(decoded.effectiveBars(const OutputsConfig()), isEmpty);
    });

    test('rejects non-list, bad entries, and duplicate or empty ids', () {
      for (final source in const [
        '{"revision": 1, "bars": null}',
        '{"revision": 1, "bars": {}}',
        '{"revision": 1, "bars": "all"}',
        '{"revision": 1, "bars": [1]}',
        '{"revision": 1, "bars": [{"side": "top"}]}',
        '{"revision": 1, "bars": [{"id": ""}]}',
        '{"revision": 1, "bars": [{"id": "   "}]}',
        '{"revision": 1, "bars": [{"id": "a"}, {"id": "a"}]}',
        '{"revision": 1, "bars": [{"id": "a"}, {"id": " a "}]}',
        '{"revision": 1, "bars": [{"id": "a", "side": "north"}]}',
      ]) {
        expect(
          () => BarSettings.decode(source),
          throwsFormatException,
          reason: source,
        );
      }
    });

    test('synthesizes one legacy bar from outputs and top-level keys', () {
      const settings = BarSettings(
        revision: 1,
        modules: ['clock', 'cpu', 'tray'],
        modulePlacement: {
          'clock': ModuleZone.leading,
          'tray': ModuleZone.center,
        },
        moduleGroups: [
          ['clock', 'cpu'],
        ],
      );
      const outputs = OutputsConfig(
        side: SystemBarSide.bottom,
        thickness: 40,
        connectors: ['DP-1'],
      );
      final bars = settings.effectiveBars(outputs);
      expect(bars, hasLength(1));
      final bar = bars.single;
      expect(bar.id, 'default');
      expect(bar.side, SystemBarSide.bottom);
      expect(bar.thickness, 40);
      expect(bar.connectors, const ['DP-1']);
      expect(bar.modules, const ['clock', 'cpu', 'apps']);
      expect(bar.modulePlacement, const {
        'clock': ModuleZone.leading,
        'apps': ModuleZone.center,
      });
      expect(bar.moduleGroups, const [
        ['clock', 'cpu'],
      ]);
      expect(bar.hosts('DP-1'), isTrue);
      expect(bar.hosts('HDMI-A-1'), isFalse);
    });

    test('configured bars are canonical and ignore legacy outputs', () {
      final bar = BarDefinition(
        id: 'only',
        side: SystemBarSide.top,
        thickness: 32,
      );
      final settings = BarSettings(revision: 1, bars: [bar], barsDefined: true);
      const outputs = OutputsConfig(
        side: SystemBarSide.left,
        thickness: 80,
        connectors: ['HDMI-A-1'],
      );
      expect(settings.effectiveBars(outputs), [bar]);
    });

    test('copyWith and accent/locale helpers carry bars', () {
      final bar = BarDefinition(id: 'a', side: SystemBarSide.bottom);
      final settings = BarSettings(revision: 3, bars: [bar], barsDefined: true);
      expect(settings.copyWith(revision: 4).bars, [bar]);
      expect(settings.copyWith(revision: 4).barsDefined, isTrue);
      expect(settings.withAccent(null).bars, [bar]);
      expect(settings.withLocale('zh').bars, [bar]);
      expect(settings.withAccentWallpaperPick('#112233').bars, [bar]);
      expect(settings.withLocale('zh').barsDefined, isTrue);
      final replaced = settings.copyWith(bars: [BarDefinition(id: 'b')]);
      expect(replaced.bars.single.id, 'b');
      expect(replaced.barsDefined, isTrue);
    });
  });

  group('RuntimeConfig.bars', () {
    late Directory home;

    setUp(() {
      home = Directory.systemTemp.createTempSync('trickster-multibar');
    });

    tearDown(() {
      home.deleteSync(recursive: true);
    });

    test('legacy load synthesizes from outputs placement', () {
      final paths = ConfigPaths(configHome: home.path);
      Directory(paths.root).createSync(recursive: true);
      File(paths.outputs).writeAsStringSync('system_bar=bottom,40,eDP-1\n');
      File(paths.settings).writeAsStringSync(
        const BarSettings(revision: 2, modules: ['clock']).encode(),
      );

      final runtime = Bootstrap.load(paths: paths);
      expect(runtime.bars, hasLength(1));
      final bar = runtime.bars.single;
      expect(bar.id, 'default');
      expect(bar.side, SystemBarSide.bottom);
      expect(bar.thickness, 40);
      expect(bar.connectors, const ['eDP-1']);
      expect(bar.modules, const ['clock']);
    });

    test('--edge overrides the side of every configured bar', () {
      final paths = ConfigPaths(configHome: home.path);
      Directory(paths.root).createSync(recursive: true);
      File(paths.outputs).writeAsStringSync('system_bar=top,32\n');
      final settings = BarSettings(
        revision: 2,
        bars: [
          BarDefinition(
            id: 'a',
            side: SystemBarSide.top,
            thickness: 36,
            connectors: const ['eDP-1'],
          ),
          BarDefinition(
            id: 'b',
            side: SystemBarSide.hidden,
            thickness: 40,
            connectors: const ['DP-1'],
          ),
        ],
        barsDefined: true,
      );
      File(paths.settings).writeAsStringSync(settings.encode());

      final runtime = Bootstrap.load(paths: paths, edge: 'bottom');
      expect(runtime.bars, hasLength(2));
      expect(runtime.bars.map((bar) => bar.side), [
        SystemBarSide.bottom,
        SystemBarSide.bottom,
      ]);
      expect(runtime.bars.map((bar) => bar.thickness), [36, 40]);
      expect(runtime.bars.first.connectors, const ['eDP-1']);
      expect(runtime.bars.last.connectors, const ['DP-1']);
      expect(runtime.bars.every((bar) => bar.active), isTrue);
    });

    test('--edge overrides a synthesized legacy bar too', () {
      final paths = ConfigPaths(configHome: home.path);
      Directory(paths.root).createSync(recursive: true);
      File(paths.outputs).writeAsStringSync('system_bar=hidden\n');
      File(paths.settings).writeAsStringSync('{"revision": 1}');

      final runtime = Bootstrap.load(paths: paths, edge: 'left');
      expect(runtime.bars, hasLength(1));
      expect(runtime.bars.single.side, SystemBarSide.left);
      expect(runtime.bars.single.thickness, OutputsConfig.defaultThickness);
      expect(runtime.bars.single.active, isTrue);
    });

    test('direct construction computes effective bars without edge', () {
      final runtime = RuntimeConfig(
        paths: ConfigPaths(configHome: home.path),
        session: const SessionConfig(),
        outputs: const OutputsConfig(side: SystemBarSide.right, thickness: 44),
        settings: const BarSettings(revision: 1, modules: ['clock']),
      );
      expect(runtime.bars.single.id, 'default');
      expect(runtime.bars.single.side, SystemBarSide.right);
      expect(runtime.bars.single.thickness, 44);
    });
  });

  test(
    'SettingsBarsChanged replaces the bars list and marks it defined',
    () async {
      final bloc = SettingsBloc(const BarSettings(revision: 1));
      addTearDown(bloc.close);
      final bar = BarDefinition(id: 'dock', side: SystemBarSide.bottom);
      bloc.add(SettingsBarsChanged([bar]));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.bars, [bar]);
      expect(bloc.state.barsDefined, isTrue);
    },
  );
}
