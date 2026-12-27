import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/brightness.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/cpu.dart';
import 'package:trickster/src/bar/crescent_divider.dart';
import 'package:trickster/src/bar/module_group.dart';
import 'package:trickster/src/bar/network.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/ram.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/brightness.dart';
import 'package:trickster/src/services/network.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/modules_bloc.dart';
import 'package:trickster/src/settings/pages/modules.dart';

import 'support/strip_harness.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

class _MemorySettingsTransport implements SettingsDocumentTransport {
  _MemorySettingsTransport(BarSettings settings)
    : _document = SettingsDocument(
        revision: settings.revision,
        json: settings.encode(),
      );

  SettingsDocument _document;

  SettingsDocument get document => _document;

  @override
  Future<SettingsDocument> read() async => _document;

  @override
  Future<SettingsDocument> write({
    required int expectedRevision,
    required String document,
  }) async {
    if (expectedRevision != _document.revision) {
      throw SettingsRevisionConflict(
        expected: expectedRevision,
        actual: _document.revision,
      );
    }
    final decoded = BarSettings.decode(document);
    _document = SettingsDocument(
      revision: decoded.revision,
      json: document.endsWith('\n') ? document : '$document\n',
    );
    return _document;
  }
}

class _MemoryOutputsTransport implements OutputsDocumentTransport {
  String _document = const OutputsConfig().encode();

  @override
  Future<String> read() async => _document;

  @override
  Future<String> write(String document) async {
    _document = document;
    return document;
  }
}

class _EmptyLayerShell extends LayerShell {
  _EmptyLayerShell() : super(channel: const MethodChannel('test/trickster'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[];
}

SettingsAppBloc _settingsBloc(_MemorySettingsTransport transport) {
  return SettingsAppBloc(
    socket: transport,
    file: FileSettingsTransport(File('/nonexistent/trickster-settings.json')),
    outputsSocket: _MemoryOutputsTransport(),
    outputsFile: FileOutputsTransport(
      File('/nonexistent/trickster-outputs.conf'),
    ),
    layerShell: _EmptyLayerShell(),
  );
}

Future<void> _pumpModulesPage(WidgetTester tester, SettingsAppBloc bloc) async {
  final modules = ModulesBloc(
    settings: bloc,
    availabilityProbe: () => const <ModuleAvailability>[],
  );
  addTearDown(modules.close);
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: BlocProvider.value(
        value: modules,
        child: TricksterLocalizationScope(
          locale: const Locale('en'),
          child: MediaQuery(
            data: const MediaQueryData(size: Size(900, 900)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Overlay(
                initialEntries: [
                  OverlayEntry(
                    builder: (context) => SizedBox(
                      width: 900,
                      child: const SingleChildScrollView(child: ModulesPage()),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = _key(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  group('BarSettings.moduleGroups', () {
    test('round-trips canonical groups and defaults empty', () {
      expect(const BarSettings().moduleGroups, isEmpty);
      expect(
        const BarSettings().toJson().containsKey('module_groups'),
        isFalse,
      );
      expect(BarSettings.decode('{"revision": 1}').moduleGroups, isEmpty);

      const settings = BarSettings(
        revision: 2,
        moduleGroups: [
          ['clock', 'cpu'],
          ['ram', 'network'],
        ],
      );
      expect(settings.toJson()['module_groups'], [
        ['clock', 'cpu'],
        ['ram', 'network'],
      ]);
      final decoded = BarSettings.decode(settings.encode());
      expect(decoded.moduleGroups, [
        ['clock', 'cpu'],
        ['ram', 'network'],
      ]);
      expect(decoded, settings);
      expect(
        const BarSettings(
          revision: 2,
          moduleGroups: [
            ['cpu', 'clock'],
            ['ram', 'network'],
          ],
        ),
        isNot(equals(settings)),
      );
      expect(
        settings.copyWith(accent: const Color(0xff112233)).moduleGroups,
        settings.moduleGroups,
      );
    });

    test('normalizes duplicates and overlaps and trims small groups', () {
      final decoded = BarSettings.decode(
        '{"revision": 1, "module_groups": ['
        '["clock", "clock"], '
        '["clock", "cpu"], '
        '["cpu", "ram", "clock"], '
        '["network"], '
        '[]'
        ']}',
      );
      expect(decoded.moduleGroups, [
        ['clock', 'cpu'],
      ]);
      // A dropped singleton does not claim its module against a later group.
      final later = BarSettings.decode(
        '{"revision": 1, "module_groups": ['
        '["clock", "clock"], ["clock", "cpu"]]}',
      );
      expect(later.moduleGroups, [
        ['clock', 'cpu'],
      ]);
      // An unknown module is rejected, not silently dropped.
      for (final json in const [
        '{"revision": 1, "module_groups": "clock"}',
        '{"revision": 1, "module_groups": [null]}',
        '{"revision": 1, "module_groups": [{"clock": "cpu"}]}',
        '{"revision": 1, "module_groups": [["clock", 3]]}',
        '{"revision": 1, "module_groups": [["clock", "weather"]]}',
        '{"revision": 1, "module_groups": [["tray", "clock"]]}',
        '{"revision": 1, "module_groups": [["clock", "cpu"], "ram"]}',
      ]) {
        expect(
          () => BarSettings.decode(json),
          throwsFormatException,
          reason: json,
        );
      }
    });

    test('resolve active members, placement, and station order', () {
      const settings = BarSettings(
        modules: ['ram', 'clock', 'cpu', 'network'],
        moduleGroups: [
          ['cpu', 'clock'],
          ['ram', 'network'],
        ],
        modulePlacement: {
          'cpu': ModuleZone.center,
          'clock': ModuleZone.trailing,
          'ram': ModuleZone.leading,
          'network': ModuleZone.trailing,
        },
      );
      expect(settings.enabledModuleGroups, [
        ['cpu', 'clock'],
        ['ram', 'network'],
      ]);
      final stations = settings.moduleStations;
      expect(stations, hasLength(2));
      // Groups order by their earliest member in modules; members keep stored
      // order; each group takes its first member's zone.
      expect(stations[0].modules, ['ram', 'network']);
      expect(stations[0].zone, ModuleZone.leading);
      expect(stations[0].position, 0);
      expect(stations[0].isGroup, isTrue);
      expect(stations[1].modules, ['cpu', 'clock']);
      expect(stations[1].zone, ModuleZone.center);
      expect(stations[1].position, 1);
    });

    test('disabled members drop out; groups below two members dissolve', () {
      const partial = BarSettings(
        modules: ['clock', 'cpu', 'ram'],
        moduleGroups: [
          ['clock', 'cpu', 'ram'],
        ],
      );
      final withoutCpu = partial.copyWith(modules: const ['clock', 'ram']);
      expect(withoutCpu.enabledModuleGroups, [
        ['clock', 'ram'],
      ]);
      expect(withoutCpu.moduleStations.single.modules, ['clock', 'ram']);

      const collapsed = BarSettings(
        modules: ['clock'],
        moduleGroups: [
          ['clock', 'cpu'],
        ],
      );
      expect(collapsed.enabledModuleGroups, isEmpty);
      final stations = collapsed.moduleStations;
      expect(stations.single.isGroup, isFalse);
      expect(stations.single.modules, ['clock']);
      expect(stations.single.zone, defaultModuleZone('clock'));
    });
  });

  group('grouped bar rendering', () {
    testWidgets('renders grouped members in one card with one divider', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'cpu', 'ram'],
          moduleGroups: [
            ['clock', 'cpu'],
          ],
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsOneWidget);
      expect(_key('module-group-card-clock+cpu'), findsOneWidget);
      expect(_key('module-group-divider-clock-cpu'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ModuleGroupPill),
          matching: find.byType(SystemBarEntrance),
        ),
        findsNothing,
      );
      expect(find.byType(ClockPill), findsOneWidget);
      expect(find.byType(CpuPill), findsOneWidget);
      expect(find.byType(RamPill), findsOneWidget);
      expect(
        tester
            .widgetList<SystemBarEntrance>(find.byType(SystemBarEntrance))
            .map((entrance) => entrance.index),
        containsAll(<int>[0, 2]),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('ungrouped modules render their own cards and no divider', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(modules: ['clock', 'cpu']),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsNothing);
      expect(find.byType(SystemBarCard), findsNWidgets(2));
      expect(find.byType(SystemBarEntrance), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty members produce no divider or gap', (tester) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'cpu', 'network'],
          moduleGroups: [
            ['clock', 'cpu', 'network'],
          ],
        ),
        networkInitial: const NetworkSample.none(),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsOneWidget);
      expect(_key('module-group-divider-clock-cpu'), findsOneWidget);
      expect(_key('module-group-divider-cpu-network'), findsNothing);
      expect(_key('module-group-member-network'), findsNothing);
      expect(find.byType(NetworkPill), findsNothing);
      expect(find.byType(SystemBarEntrance), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty-only group renders nothing', (tester) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['network', 'brightness'],
          moduleGroups: [
            ['network', 'brightness'],
          ],
        ),
        networkInitial: const NetworkSample.none(),
        brightnessInitial: const BrightnessSample(),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsNothing);
      expect(find.byType(NetworkPill), findsNothing);
      expect(find.byType(BrightnessPill), findsNothing);
      expect(find.byType(SystemBarEntrance), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disabled members drop out of the group', (tester) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'ram'],
          moduleGroups: [
            ['clock', 'cpu', 'ram'],
          ],
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsOneWidget);
      expect(_key('module-group-divider-clock-ram'), findsOneWidget);
      expect(_key('module-group-member-cpu'), findsNothing);
      expect(find.byType(CpuPill), findsNothing);
      expect(find.byType(ClockPill), findsOneWidget);
      expect(find.byType(RamPill), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a lone surviving member renders as an ordinary module', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'network'],
          moduleGroups: [
            ['clock', 'network'],
          ],
        ),
        networkInitial: const NetworkSample.none(),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsNothing);
      expect(find.byType(CrossedCrescentDivider), findsNothing);
      expect(find.byType(ClockPill), findsOneWidget);
      expect(find.byType(SystemBarCard), findsOneWidget);
      expect(find.byType(SystemBarEntrance), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('group station takes first-member zone and earliest slot', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['ram', 'clock', 'cpu'],
          moduleGroups: [
            ['clock', 'cpu'],
          ],
          modulePlacement: {
            'clock': ModuleZone.center,
            'cpu': ModuleZone.leading,
            'ram': ModuleZone.trailing,
          },
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('strip-zone-center')),
          matching: find.byType(ModuleGroupPill),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('strip-zone-leading')),
          matching: find.byType(ModuleGroupPill),
        ),
        findsNothing,
      );
      final entrances = tester
          .widgetList<SystemBarEntrance>(find.byType(SystemBarEntrance))
          .toList();
      expect(entrances, hasLength(2));
      expect(
        entrances.map((entrance) => entrance.index),
        containsAll(<int>[0, 1]),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('vertical strips render grouped modules without overflow', (
      tester,
    ) async {
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'cpu'],
          moduleGroups: [
            ['clock', 'cpu'],
          ],
        ),
        side: SystemBarSide.left,
        thickness: 72,
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsOneWidget);
      expect(_key('module-group-divider-clock-cpu'), findsOneWidget);
      expect(find.byType(ClockPill), findsOneWidget);
      expect(find.byType(CpuPill), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('settings module grouping', () {
    testWidgets('creates, joins, removes, ungroups, and saves groups', (
      tester,
    ) async {
      final transport = _MemorySettingsTransport(
        const BarSettings(
          revision: 2,
          modules: ['clock', 'cpu', 'ram', 'network'],
        ),
      );
      final bloc = _settingsBloc(transport);
      addTearDown(bloc.close);
      bloc.add(const SettingsAppLoadRequested());
      await bloc.stream.firstWhere((state) => state.loaded);
      await _pumpModulesPage(tester, bloc);

      expect(_key('module-groups-card'), findsNothing);
      await _tapKey(tester, 'module-group-action-clock');
      expect(_key('module-group-with-clock-cpu'), findsOneWidget);
      expect(_key('module-group-with-clock-ram'), findsOneWidget);
      await _tapKey(tester, 'module-group-with-clock-cpu');

      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu'],
      ]);
      expect(_key('module-group-row-clock+cpu'), findsOneWidget);
      expect(_key('module-group-chip-clock'), findsOneWidget);
      expect(_key('module-group-chip-cpu'), findsOneWidget);

      await _tapKey(tester, 'module-group-action-clock');
      expect(_key('module-group-with-clock-cpu'), findsNothing);
      await _tapKey(tester, 'module-group-with-clock-ram');
      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu', 'ram'],
      ]);

      await _tapKey(tester, 'module-group-remove-cpu');
      expect(bloc.settings.moduleGroups, [
        ['clock', 'ram'],
      ]);
      await _settle(tester);
      expect(BarSettings.decode(transport.document.json).moduleGroups, [
        ['clock', 'ram'],
      ]);

      await _tapKey(tester, 'module-group-ungroup-clock+ram');
      expect(bloc.settings.moduleGroups, isEmpty);
      expect(_key('module-groups-card'), findsNothing);
      await _settle(tester);
      final persisted = BarSettings.decode(transport.document.json);
      expect(persisted.moduleGroups, isEmpty);
      expect(transport.document.json, isNot(contains('module_groups')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('grouping another module merges two groups', (tester) async {
      final transport = _MemorySettingsTransport(
        const BarSettings(
          revision: 2,
          modules: ['clock', 'cpu', 'ram', 'network'],
          moduleGroups: [
            ['clock', 'cpu'],
            ['ram', 'network'],
          ],
        ),
      );
      final bloc = _settingsBloc(transport);
      addTearDown(bloc.close);
      bloc.add(const SettingsAppLoadRequested());
      await bloc.stream.firstWhere((state) => state.loaded);
      await _pumpModulesPage(tester, bloc);
      await _tapKey(tester, 'module-group-action-clock');
      expect(_key('module-group-with-clock-cpu'), findsNothing);
      await _tapKey(tester, 'module-group-with-clock-ram');
      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu', 'ram', 'network'],
      ]);
      expect(_key('module-group-row-clock+cpu+ram+network'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
