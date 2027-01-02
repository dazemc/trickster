import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/brightness.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/cpu.dart';
import 'package:trickster/src/bar/crescent_divider.dart';
import 'package:trickster/src/bar/media.dart';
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
import 'package:trickster/src/theme/tokens.dart';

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

ModulesBloc _modulesOf(WidgetTester tester) {
  return tester.element(find.byType(ModulesPage)).read<ModulesBloc>();
}

/// Starts a drag from [source]'s center, crosses the drag slop, auto-scrolls
/// [target] into view, and leaves the pointer over [target]'s center.
Future<TestGesture> _dragHover(
  WidgetTester tester,
  Finder source,
  Finder target,
) async {
  await tester.ensureVisible(source);
  await tester.pumpAndSettle();
  final start = tester.getCenter(source);
  final initial = tester.getRect(target);
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 120));
  final slop = Offset(0, initial.center.dy >= start.dy ? 24 : -24);
  await gesture.moveBy(slop);
  await tester.pump(const Duration(milliseconds: 60));

  for (var step = 0; step < 40; step++) {
    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    final rect = tester.getRect(target);
    if (rect.bottom > viewport.top + 8 && rect.top < viewport.bottom - 8) {
      break;
    }
    final edge = rect.center.dy < viewport.center.dy
        ? viewport.top + 12
        : viewport.bottom - 12;
    await gesture.moveTo(Offset(viewport.center.dx, edge));
    await tester.pump(const Duration(milliseconds: 80));
  }

  final viewport = tester.getRect(find.byType(SingleChildScrollView));
  final rect = tester.getRect(target);
  final end = Offset(
    rect.center.dx.clamp(viewport.left + 8, viewport.right - 8),
    rect.center.dy.clamp(viewport.top + 8, viewport.bottom - 8),
  );
  await gesture.moveTo(end);
  await tester.pump(const Duration(milliseconds: 60));
  return gesture;
}

Future<void> _dragAndDrop(
  WidgetTester tester,
  Finder source,
  Finder target,
) async {
  final gesture = await _dragHover(tester, source, target);
  await gesture.up();
  await tester.pumpAndSettle();
  await _settle(tester);
}

Color? _surfaceBorderColor(WidgetTester tester, String key) {
  final box = tester.widget<DecoratedBox>(_key(key));
  final decoration = box.decoration as BoxDecoration;
  final border = decoration.border as Border?;
  return border?.top.color;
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

    test('normalizes duplicates and overlaps and keeps one-member groups', () {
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
        ['clock'],
        ['cpu'],
        ['ram'],
        ['network'],
      ]);
      // A dropped empty group does not claim anything against a later group.
      final later = BarSettings.decode(
        '{"revision": 1, "module_groups": ['
        '[], ["clock", "cpu"]]}',
      );
      expect(later.moduleGroups, [
        ['clock', 'cpu'],
      ]);
      // A singleton round-trips so the settings page can hold a New group
      // open for another drop; duplicates keep the first occurrence.
      const singleton = BarSettings(
        revision: 2,
        moduleGroups: [
          ['clock'],
          ['cpu', 'ram'],
        ],
      );
      final roundTripped = BarSettings.decode(singleton.encode());
      expect(roundTripped.moduleGroups, [
        ['clock'],
        ['cpu', 'ram'],
      ]);
      expect(roundTripped, singleton);
      // An unknown module is rejected, not silently dropped.
      for (final json in const [
        '{"revision": 1, "module_groups": "clock"}',
        '{"revision": 1, "module_groups": [null]}',
        '{"revision": 1, "module_groups": [{"clock": "cpu"}]}',
        '{"revision": 1, "module_groups": [["clock", 3]]}',
        '{"revision": 1, "module_groups": [["clock", "forecast"]]}',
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

    testWidgets('hidden media drops out of a group when auto-hide is on', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'media'],
          moduleGroups: [
            ['clock', 'media'],
          ],
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsNothing);
      expect(find.byType(MediaPill), findsNothing);
      expect(find.byType(ClockPill), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('idle media stays grouped when auto-hide is off', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        settings: const BarSettings(
          modules: ['clock', 'media'],
          moduleGroups: [
            ['clock', 'media'],
          ],
          media: MediaOptions(mode: MediaMode.full, autoHide: false),
        ),
        settle: const Duration(milliseconds: 500),
      );

      expect(find.byType(ModuleGroupPill), findsOneWidget);
      expect(_key('module-group-divider-clock-media'), findsOneWidget);
      expect(_key('module-group-member-media'), findsOneWidget);
      expect(find.byType(MediaPill), findsOneWidget);
      expect(find.text('Nothing playing'), findsOneWidget);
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
    testWidgets(
      'drags modules onto rows and groups to create and grow groups',
      (tester) async {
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

        expect(_key('module-group-new'), findsNothing);

        await _dragAndDrop(
          tester,
          _key('module-drag-clock@default'),
          _key('module-row-cpu@default'),
        );
        expect(bloc.settings.moduleGroups, [
          ['clock', 'cpu'],
        ]);
        expect(_key('module-group-row-clock+cpu@default'), findsOneWidget);
        expect(_key('module-group-chip-clock@default'), findsOneWidget);
        expect(_key('module-group-chip-cpu@default'), findsOneWidget);
        expect(BarSettings.decode(transport.document.json).moduleGroups, [
          ['clock', 'cpu'],
        ]);

        await _dragAndDrop(
          tester,
          _key('module-drag-ram@default'),
          _key('module-group-row-clock+cpu@default'),
        );
        expect(bloc.settings.moduleGroups, [
          ['clock', 'cpu', 'ram'],
        ]);
        expect(_key('module-group-row-clock+cpu+ram@default'), findsOneWidget);

        await _tapKey(tester, 'module-group-remove-cpu@default');
        expect(bloc.settings.moduleGroups, [
          ['clock', 'ram'],
        ]);
        await _settle(tester);
        expect(BarSettings.decode(transport.document.json).moduleGroups, [
          ['clock', 'ram'],
        ]);

        await _tapKey(tester, 'module-group-ungroup-clock+ram@default');
        expect(bloc.settings.moduleGroups, isEmpty);
        expect(_key('module-group-row-clock+ram@default'), findsNothing);
        await _settle(tester);
        final persisted = BarSettings.decode(transport.document.json);
        expect(persisted.moduleGroups, isEmpty);
        expect(transport.document.json, isNot(contains('module_groups')));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('moves member chips between groups and out to a lane', (
      tester,
    ) async {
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

      await _dragAndDrop(
        tester,
        _key('module-group-chip-clock@default'),
        _key('module-group-row-ram+network@default'),
      );
      expect(bloc.settings.moduleGroups, [
        ['cpu'],
        ['ram', 'network', 'clock'],
      ]);
      expect(_key('module-group-row-cpu@default'), findsOneWidget);
      expect(
        _key('module-group-row-ram+network+clock@default'),
        findsOneWidget,
      );
      expect(_key('module-group-chip-clock@default'), findsOneWidget);

      // Drag the singleton group's chip out to an empty lane: it leaves the
      // group, the emptied group dissolves, and the module moves to leading.
      await _dragAndDrop(
        tester,
        _key('module-group-chip-cpu@default'),
        _key('module-lane-leading@default'),
      );
      expect(bloc.settings.moduleGroups, [
        ['ram', 'network', 'clock'],
      ]);
      expect(bloc.settings.zoneFor('cpu'), ModuleZone.leading);
      expect(_key('module-row-cpu@default'), findsOneWidget);
      expect(
        _key('module-group-row-ram+network+clock@default'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a singleton group renders as a one-member group card', (
      tester,
    ) async {
      final transport = _MemorySettingsTransport(
        const BarSettings(
          revision: 2,
          modules: ['clock', 'cpu'],
          moduleGroups: [
            ['clock'],
          ],
        ),
      );
      final bloc = _settingsBloc(transport);
      addTearDown(bloc.close);
      bloc.add(const SettingsAppLoadRequested());
      await bloc.stream.firstWhere((state) => state.loaded);
      await _pumpModulesPage(tester, bloc);

      expect(_key('module-group-row-clock@default'), findsOneWidget);
      expect(_key('module-group-chip-clock@default'), findsOneWidget);
      expect(_key('module-row-clock@default'), findsNothing);
      expect(_key('module-row-cpu@default'), findsOneWidget);
      expect(bloc.settings.moduleGroups, [
        ['clock'],
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'dragging over a group target clears lane preview and highlights',
      (tester) async {
        final transport = _MemorySettingsTransport(
          const BarSettings(
            revision: 2,
            modules: ['clock', 'cpu', 'ram', 'network'],
            moduleGroups: [
              ['clock', 'cpu'],
            ],
          ),
        );
        final bloc = _settingsBloc(transport);
        addTearDown(bloc.close);
        bloc.add(const SettingsAppLoadRequested());
        await bloc.stream.firstWhere((state) => state.loaded);
        await _pumpModulesPage(tester, bloc);

        final gesture = await _dragHover(
          tester,
          _key('module-drag-ram@default'),
          _key('module-group-row-clock+cpu@default'),
        );
        expect(_modulesOf(tester).state.previewZone, isNull);
        expect(_key('module-drop-preview'), findsNothing);
        expect(
          _surfaceBorderColor(
            tester,
            'module-group-row-surface-clock+cpu@default',
          ),
          ShellBrandColors.defaultAccent,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        await _settle(tester);
        expect(bloc.settings.moduleGroups, [
          ['clock', 'cpu', 'ram'],
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('an available module cannot be dropped into a group', (
      tester,
    ) async {
      final transport = _MemorySettingsTransport(
        const BarSettings(
          revision: 2,
          modules: ['cpu', 'ram', 'network'],
          moduleGroups: [
            ['clock', 'cpu'],
          ],
        ),
      );
      final bloc = _settingsBloc(transport);
      addTearDown(bloc.close);
      bloc.add(const SettingsAppLoadRequested());
      await bloc.stream.firstWhere((state) => state.loaded);
      await _pumpModulesPage(tester, bloc);

      expect(bloc.settings.includes('clock'), isFalse);
      expect(_key('module-group-row-cpu@default'), findsOneWidget);

      final gesture = await _dragHover(
        tester,
        _key('module-palette-chip-clock@default'),
        _key('module-group-row-cpu@default'),
      );
      expect(_modulesOf(tester).state.draggingFromPool, isTrue);
      expect(
        _surfaceBorderColor(tester, 'module-group-row-surface-cpu@default'),
        isNot(ShellBrandColors.defaultAccent),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      await _settle(tester);

      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu'],
      ]);
      expect(bloc.settings.includes('clock'), isFalse);
      expect(_key('module-group-row-clock+cpu@default'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('group events group, move, persist singletons, and dissolve', (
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
      final modules = ModulesBloc(
        settings: bloc,
        availabilityProbe: () => const <ModuleAvailability>[],
      );
      addTearDown(modules.close);

      modules.add(
        const ModulesGroupedWith(
          module: 'clock',
          other: 'cpu',
          barId: 'default',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu'],
      ]);

      modules.add(
        const ModulesGroupedWith(
          module: 'ram',
          other: 'clock',
          barId: 'default',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu', 'ram'],
      ]);

      modules.add(
        const ModulesGroupedWith(
          module: 'ram',
          other: 'network',
          barId: 'default',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, [
        ['clock', 'cpu'],
        ['ram', 'network'],
      ]);

      modules.add(
        const ModulesGroupMemberRemoved(member: 'cpu', barId: 'default'),
      );
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, [
        ['clock'],
        ['ram', 'network'],
      ]);

      modules.add(
        const ModulesGroupUngrouped(module: 'clock', barId: 'default'),
      );
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, [
        ['ram', 'network'],
      ]);

      modules.add(const ModulesGroupUngrouped(module: 'ram', barId: 'default'));
      await tester.pump();
      await tester.pump();
      expect(bloc.settings.moduleGroups, isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(BarSettings.decode(transport.document.json).moduleGroups, isEmpty);
    });
  });
}
