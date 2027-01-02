import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/l10n/generated/app_localizations_en.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/layout/shell_keys.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/app.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/modules_bloc.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell() : super(channel: const MethodChannel('test/trickster'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[
    LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
    LayerOutput(name: 'HDMI-A-1', width: 2560, height: 1440),
  ];
}

Future<SettingsAppBloc> _loadBloc(File file) async {
  final bloc = SettingsAppBloc(
    socket: SocketSettingsTransport(
      socketPath: '${file.parent.path}/no-bar.sock',
    ),
    file: FileSettingsTransport(file, asyncLock: false),
    outputsSocket: SocketOutputsTransport(
      socketPath: '${file.parent.path}/no-bar.sock',
    ),
    outputsFile: FileOutputsTransport(File('${file.parent.path}/outputs.conf')),
    layerShell: _FakeLayerShell(),
  );
  bloc.add(const SettingsAppLoadRequested());
  await bloc.stream.firstWhere((state) => state.loaded);
  return bloc;
}

Future<void> _pump(
  WidgetTester tester,
  SettingsAppBloc bloc, {
  Size size = const Size(1100, 1000),
  List<ModuleAvailability> Function()? availabilityProbe,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: BlocProvider<WallpaperAccentBloc>(
        create: (_) => WallpaperAccentBloc(watch: false),
        child: TricksterLocalizationScope(
          locale: const Locale('en'),
          child: MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: Shortcuts(
              shortcuts: shellShortcuts,
              child: Actions(
                actions: WidgetsApp.defaultActions,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (context) => SettingsHome(
                          availabilityProbe:
                              availabilityProbe ??
                              () => const <ModuleAvailability>[],
                        ),
                      ),
                    ],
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

Future<void> _settleEdits(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pumpAndSettle();
}

BarSettings _stored(File file) => BarSettings.decode(file.readAsStringSync());

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _openModules(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(SettingsNav),
      matching: find.text('Modules'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openGroupsTab(WidgetTester tester) async {
  await tester.tap(_key('module-tab-groups'));
  await tester.pumpAndSettle();
}

Future<void> _selectBar(WidgetTester tester, String barId) async {
  final chip = _key('module-bar-$barId');
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

Future<void> _keyboardAction(
  WidgetTester tester,
  String triggerKey,
  String actionKey,
) async {
  final trigger = _key(triggerKey);
  await tester.ensureVisible(trigger);
  await tester.pumpAndSettle();
  final triggerAction = tester.widget<FocusableActionDetector>(
    find.descendant(
      of: trigger,
      matching: find.byType(FocusableActionDetector),
    ),
  );
  triggerAction.focusNode!.requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();

  final action = _key(actionKey);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  final actionDetector = tester.widget<FocusableActionDetector>(
    find.descendant(of: action, matching: find.byType(FocusableActionDetector)),
  );
  actionDetector.focusNode!.requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.space);
  await tester.pumpAndSettle();
  await _settleEdits(tester);
}

Future<void> _keyboardPress(WidgetTester tester, String key) async {
  final finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  final detector = tester.widget<FocusableActionDetector>(
    find.descendant(of: finder, matching: find.byType(FocusableActionDetector)),
  );
  detector.focusNode!.requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  await _settleEdits(tester);
}

Future<TestGesture> _dragHover(
  WidgetTester tester,
  Finder source,
  Finder target, {
  Alignment alignment = Alignment.center,
}) async {
  await tester.ensureVisible(source);
  await tester.pumpAndSettle();
  final start = tester.getCenter(source);
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 120));
  await gesture.moveBy(const Offset(0, 24));
  await tester.pump(const Duration(milliseconds: 60));
  for (var step = 0; step < 160; step += 1) {
    final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
    final rect = tester.getRect(target);
    final center = alignment.alongSize(rect.size) + rect.topLeft;
    if (center.dy > viewport.top + 32 && center.dy < viewport.bottom - 32) {
      break;
    }
    final edge = center.dy < viewport.center.dy
        ? viewport.top + 12
        : viewport.bottom - 12;
    await gesture.moveTo(Offset(viewport.center.dx, edge));
    await tester.pump(const Duration(milliseconds: 60));
  }
  final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
  final rect = tester.getRect(target);
  final point = alignment.alongSize(rect.size) + rect.topLeft;
  final clamped = Offset(
    point.dx.clamp(viewport.left + 8, viewport.right - 8),
    point.dy.clamp(viewport.top + 8, viewport.bottom - 8),
  );
  await gesture.moveTo(clamped);
  await tester.pump(const Duration(milliseconds: 80));
  final settledRect = tester.getRect(target);
  final settledViewport = tester.getRect(
    find.byType(SingleChildScrollView).first,
  );
  final settledPoint =
      alignment.alongSize(settledRect.size) + settledRect.topLeft;
  final settled = Offset(
    settledPoint.dx.clamp(settledViewport.left + 8, settledViewport.right - 8),
    settledPoint.dy.clamp(settledViewport.top + 8, settledViewport.bottom - 8),
  );
  if ((settled - clamped).distance > 1) {
    await gesture.moveTo(settled);
    await tester.pump(const Duration(milliseconds: 80));
  }
  return gesture;
}

Future<void> _dragAndDrop(
  WidgetTester tester,
  Finder source,
  Finder target, {
  Alignment alignment = Alignment.center,
}) async {
  final gesture = await _dragHover(
    tester,
    source,
    target,
    alignment: alignment,
  );
  await gesture.up();
  await tester.pumpAndSettle();
  await _settleEdits(tester);
}

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trickster-multibar');
    file = File('${directory.path}/settings.json')
      ..writeAsStringSync(const BarSettings(revision: 2).encode());
  });

  tearDown(() => directory.delete(recursive: true));

  testWidgets(
    'Displays adds, validates rename, reorders, removes to zero, and persists bars',
    (tester) async {
      final l10n = AppLocalizationsEn();
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc);
      await tester.tap(find.bySemanticsLabel(l10n.settingsDisplaysTitle));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('bar-card-default')),
        findsOneWidget,
      );
      expect(File('${directory.path}/outputs.conf').existsSync(), isFalse);

      await tester.tap(find.byKey(const ValueKey<String>('bar-add')));
      await tester.pumpAndSettle();
      var stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['default', 'bar-2']);
      final added = stored.bars.last;
      expect(added.side, SystemBarSide.top);
      expect(added.thickness, 32);
      expect(added.connectors, isEmpty);

      final renameField = find.byKey(
        const ValueKey<String>('bar-rename-field-bar-2'),
      );
      await tester.ensureVisible(renameField);
      await tester.enterText(renameField, '');
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-rename-apply-bar-2')),
      );
      await tester.pump();
      expect(find.text(l10n.settingsBarRenameEmpty), findsOneWidget);
      expect(_stored(file).bars.map((bar) => bar.id), ['default', 'bar-2']);

      await tester.enterText(renameField, 'default');
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-rename-apply-bar-2')),
      );
      await tester.pump();
      expect(find.text(l10n.settingsBarRenameDuplicate), findsOneWidget);
      expect(_stored(file).bars.map((bar) => bar.id), ['default', 'bar-2']);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.enterText(renameField, 'secondary');
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-rename-apply-bar-2')),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsBarRenameDuplicate), findsNothing);
      stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['default', 'secondary']);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('bar-up-secondary')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('bar-up-secondary')));
      await tester.pumpAndSettle();
      stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['secondary', 'default']);

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('bar-remove-default')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-remove-default')),
      );
      await tester.pumpAndSettle();
      stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['secondary']);

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('bar-remove-secondary')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-remove-secondary')),
      );
      await tester.pumpAndSettle();
      stored = _stored(file);
      expect(stored.barsDefined, isTrue);
      expect(stored.bars, isEmpty);
      expect(stored.toJson().containsKey('bars'), isTrue);
      expect(find.byKey(const ValueKey<String>('bars-empty')), findsOneWidget);
      expect(find.text(l10n.settingsBarsEmpty), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('bar-add')));
      await tester.pumpAndSettle();
      stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['bar-2']);
      expect(File('${directory.path}/outputs.conf').existsSync(), isFalse);
    },
  );

  testWidgets('per-bar side, thickness, and connectors edit only that bar', (
    tester,
  ) async {
    file.writeAsStringSync(
      BarSettings(
        revision: 5,
        bars: [
          BarDefinition(id: 'default'),
          BarDefinition(id: 'bar-2'),
        ],
      ).encode(),
    );
    final l10n = AppLocalizationsEn();
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel(l10n.settingsDisplaysTitle));
    await tester.pumpAndSettle();

    final bottom = find.byKey(const ValueKey<String>('side-bottom@bar-2'));
    await tester.ensureVisible(bottom);
    await tester.tap(bottom);
    await tester.pumpAndSettle();

    final output = find.byKey(const ValueKey<String>('output-eDP-1@bar-2'));
    await tester.ensureVisible(output);
    await tester.tap(output);
    await tester.pumpAndSettle();

    final slider = find.byKey(const ValueKey<String>('thickness-slider@bar-2'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.right - 2, rect.center.dy));
    await tester.pumpAndSettle();

    final stored = _stored(file);
    expect(stored.bars, hasLength(2));
    final first = stored.bars[0];
    final second = stored.bars[1];
    expect(first.id, 'default');
    expect(first.side, SystemBarSide.top);
    expect(first.thickness, 32);
    expect(first.connectors, isEmpty);
    expect(second.id, 'bar-2');
    expect(second.side, SystemBarSide.bottom);
    expect(second.connectors, ['HDMI-A-1']);
    expect(second.thickness, isNot(32));
    expect(File('${directory.path}/outputs.conf').existsSync(), isFalse);
  });

  testWidgets(
    'bar selector edits one bar at a time and keeps layouts independent across reload',
    (tester) async {
      file.writeAsStringSync(
        BarSettings(
          revision: 3,
          bars: [
            BarDefinition(id: 'default'),
            BarDefinition(id: 'bar-2'),
          ],
        ).encode(),
      );
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc);
      await _openModules(tester);

      expect(_key('module-tabs'), findsOneWidget);
      expect(_key('module-tab-modules'), findsOneWidget);
      expect(_key('module-tab-groups'), findsOneWidget);
      expect(_key('module-bar-selector'), findsOneWidget);
      expect(_key('module-bar-default'), findsOneWidget);
      expect(_key('module-bar-bar-2'), findsOneWidget);
      expect(_key('module-lane-leading@default'), findsOneWidget);
      expect(_key('module-lane-leading@bar-2'), findsNothing);
      expect(_key('module-palette@default'), findsOneWidget);
      expect(_key('module-palette@bar-2'), findsNothing);
      expect(_key('module-options-inspector'), findsNothing);

      await _keyboardPress(tester, 'module-remove-gpu@default');
      expect(bloc.settings.effectiveBars(bloc.outputs)[0].includes('gpu'), isFalse);
      expect(bloc.settings.effectiveBars(bloc.outputs)[1].includes('gpu'), isTrue);
      expect(bloc.settings.modules, isNot(contains('gpu')));

      await _selectBar(tester, 'bar-2');
      expect(_key('module-lane-leading@bar-2'), findsOneWidget);
      expect(_key('module-lane-leading@default'), findsNothing);
      expect(_key('module-palette@bar-2'), findsOneWidget);

      await _keyboardPress(tester, 'module-remove-cpu@bar-2');
      final bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[0].includes('cpu'), isTrue);
      expect(bars[1].includes('cpu'), isFalse);
      expect(bars[1].includes('gpu'), isTrue);
      expect(bloc.settings.modules, contains('cpu'));
      expect(bloc.settings.modules, isNot(contains('gpu')));

      final stored = _stored(file);
      expect(stored.bars, hasLength(2));
      expect(stored.bars[0].includes('gpu'), isFalse);
      expect(stored.bars[0].includes('cpu'), isTrue);
      expect(stored.bars[1].includes('cpu'), isFalse);
      expect(stored.modules, isNot(contains('gpu')));
      expect(stored.modules, contains('cpu'));

      final reloaded = await _loadBloc(file);
      addTearDown(reloaded.close);
      final reloadedBars = reloaded.settings.effectiveBars(reloaded.outputs);
      expect(reloadedBars[0].includes('gpu'), isFalse);
      expect(reloadedBars[1].includes('cpu'), isFalse);
      await _settleEdits(tester);
    },
  );

  testWidgets(
    'palette drag enables only selected bar; row drags reorder and drag to palette removes',
    (tester) async {
      file.writeAsStringSync(
        BarSettings(
          revision: 3,
          modules: const ['clock'],
          bars: [
            BarDefinition(id: 'default', modules: const ['clock']),
            BarDefinition(id: 'bar-2', modules: const ['clock']),
          ],
          barsDefined: true,
        ).encode(),
      );
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc);
      await _openModules(tester);
      await _selectBar(tester, 'bar-2');

      final cpuChip = _key('module-palette-chip-cpu@bar-2');
      expect(cpuChip, findsOneWidget);
      await _dragAndDrop(
        tester,
        cpuChip,
        _key('module-lane-leading@bar-2'),
        alignment: Alignment.topCenter,
      );
      var bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[1].includes('cpu'), isTrue);
      expect(bars[1].zoneFor('cpu'), ModuleZone.leading);
      expect(bars[0].modules, ['clock']);

      // Move clock from trailing into leading; then reorder cpu after clock.
      await _dragAndDrop(
        tester,
        _key('module-drag-clock@bar-2'),
        _key('module-lane-leading@bar-2'),
        alignment: const Alignment(0, 0.99),
      );
      bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[1].zoneFor('clock'), ModuleZone.leading);
      expect(
        bars[1].modules.indexOf('clock'),
        greaterThan(bars[1].modules.indexOf('cpu')),
      );
      await _dragAndDrop(
        tester,
        _key('module-drag-cpu@bar-2'),
        _key('module-lane-leading@bar-2'),
        alignment: const Alignment(0, 0.99),
      );
      bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(
        bars[1].modules.indexOf('cpu'),
        greaterThan(bars[1].modules.indexOf('clock')),
      );

      // Drag the cpu row back onto the shared palette to remove it.
      await _dragAndDrop(
        tester,
        _key('module-drag-cpu@bar-2'),
        _key('module-palette@bar-2'),
      );
      bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[1].includes('cpu'), isFalse);
      expect(bars[0].modules, ['clock']);
      expect(_key('module-palette-chip-cpu@bar-2'), findsOneWidget);
      await _settleEdits(tester);
      final stored = _stored(file);
      expect(stored.bars[1].includes('cpu'), isFalse);
      expect(stored.modules, ['clock']);
    },
  );

  testWidgets('unavailable palette chip is marked and not draggable; group stays visible', (
    tester,
  ) async {
    file.writeAsStringSync(
      BarSettings(
        revision: 3,
        bars: [
          BarDefinition(
            id: 'default',
            modules: const ['clock', 'cpu'],
            moduleGroups: const [
              ['clock', 'cpu'],
            ],
          ),
        ],
        barsDefined: true,
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      availabilityProbe: () => const [
        ModuleAvailability(
          module: 'cpu',
          reason: ModuleUnavailableReason.noGpu,
        ),
        ModuleAvailability(
          module: 'gpu',
          reason: ModuleUnavailableReason.noGpu,
        ),
      ],
    );
    await _openModules(tester);

    // Group card still renders both enabled members, including the
    // unavailable one (availability is display metadata, never a filter).
    expect(_key('module-group-row-clock+cpu@default'), findsOneWidget);
    expect(_key('module-group-chip-cpu@default'), findsOneWidget);
    // The unavailable chip is non-draggable but keeps its keyboard actions.
    final gpuChip = _key('module-palette-chip-gpu@default');
    expect(gpuChip, findsOneWidget);
    expect(
      find.ancestor(
        of: gpuChip,
        matching: find.byWidgetPredicate((widget) => widget is Draggable),
      ),
      findsNothing,
    );
    expect(_key('module-actions-gpu@default'), findsOneWidget);

    // Both modules are explicitly enabled, so switching to Groups shows the
    // configured group even though cpu is unavailable.
    await _openGroupsTab(tester);
    expect(_key('module-group-row-clock+cpu@default'), findsOneWidget);
    expect(_key('module-group-chip-cpu@default'), findsOneWidget);
    expect(_key('module-group-unavailable-cpu@default'), findsOneWidget);
    await _settleEdits(tester);
  });

  testWidgets(
    'group is always visible in Groups tab when all members are disabled or unavailable',
    (tester) async {
      file.writeAsStringSync(
        BarSettings(
          revision: 3,
          bars: [
            BarDefinition(
              id: 'default',
              modules: const ['clock'],
              moduleGroups: const [
                ['battery', 'network'],
              ],
            ),
          ],
          barsDefined: true,
        ).encode(),
      );
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(
        tester,
        bloc,
        availabilityProbe: () => const [
          ModuleAvailability(
            module: 'battery',
            reason: ModuleUnavailableReason.noBattery,
          ),
        ],
      );
      await _openModules(tester);
      // Not in the lanes when no member is enabled...
      expect(_key('module-group-row-battery+network@default'), findsNothing);
      await _openGroupsTab(tester);
      // ...but always listed and editable in Groups.
      expect(_key('module-group-row-battery+network@default'), findsOneWidget);
      expect(_key('module-group-chip-battery@default'), findsOneWidget);
      expect(_key('module-group-chip-network@default'), findsOneWidget);
      expect(
        _key('module-group-unavailable-battery@default'),
        findsOneWidget,
      );
      expect(_key('module-group-disabled-battery@default'), findsOneWidget);
      expect(_key('module-group-disabled-network@default'), findsOneWidget);
      await _keyboardPress(tester, 'module-group-ungroup-battery+network@default');
      expect(bloc.settings.moduleGroups, isEmpty);
      await _settleEdits(tester);
    },
  );

  testWidgets('Groups tab drags add, move between groups, remove, and ungroup', (
    tester,
  ) async {
    file.writeAsStringSync(
      BarSettings(
        revision: 3,
        bars: [
          BarDefinition(
            id: 'default',
            modules: const ['clock', 'cpu', 'ram', 'network'],
            moduleGroups: const [
              ['clock', 'cpu'],
              ['ram', 'network'],
            ],
          ),
        ],
        barsDefined: true,
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await _openGroupsTab(tester);

    expect(_key('module-group-row-clock+cpu@default'), findsOneWidget);
    expect(_key('module-group-row-ram+network@default'), findsOneWidget);
    expect(_key('module-group-palette-chip-clock@default'), findsNothing);

    // Drag a member from one group card onto the other: moves to the end.
    await _dragAndDrop(
      tester,
      _key('module-group-chip-clock@default'),
      _key('module-group-row-ram+network@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['cpu'],
      ['ram', 'network', 'clock'],
    ]);

    // Drag a member chip out to the ungrouped palette: stays enabled,
    // leaves the group.
    await _dragAndDrop(
      tester,
      _key('module-group-chip-clock@default'),
      _key('module-group-palette@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['cpu'],
      ['ram', 'network'],
    ]);
    expect(bloc.settings.modules, contains('clock'));
    expect(
      _key('module-group-palette-chip-clock@default'),
      findsOneWidget,
    );

    // Drag ungrouped clock onto a group card: joins it.
    await _dragAndDrop(
      tester,
      _key('module-group-chip-cpu@default'),
      _key('module-group-row-ram+network@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['ram', 'network', 'cpu'],
    ]);
    await _dragAndDrop(
      tester,
      _key('module-group-palette-chip-clock@default'),
      _key('module-group-row-ram+network+cpu@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['ram', 'network', 'cpu', 'clock'],
    ]);

    // Drag a member chip onto another member chip to reorder within a group.
    await _dragAndDrop(
      tester,
      _key('module-group-chip-clock@default'),
      _key('module-group-chip-ram@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'ram', 'network', 'cpu'],
    ]);

    // New group target: drag an ungrouped module onto it.
    await _keyboardPress(
      tester,
      'module-group-ungroup-clock+ram+network+cpu@default',
    );
    expect(bloc.settings.moduleGroups, isEmpty);
    // Palette has all four enabled modules; create a new group with the
    // button (first ungrouped) and add another by drag.
    await _keyboardPress(tester, 'module-group-new-button@default');
    expect(bloc.settings.moduleGroups, [
      ['clock'],
    ]);
    await _dragAndDrop(
      tester,
      _key('module-group-palette-chip-cpu@default'),
      _key('module-group-new@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['clock'],
      ['cpu'],
    ]);
    await _dragAndDrop(
      tester,
      _key('module-group-palette-chip-ram@default'),
      _key('module-group-row-clock@default'),
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'ram'],
      ['cpu'],
    ]);
    await _keyboardPress(tester, 'module-group-ungroup-clock+ram@default');
    expect(bloc.settings.moduleGroups, [
      ['cpu'],
    ]);
    await _settleEdits(tester);
    expect(BarSettings.decode(file.readAsStringSync()).moduleGroups, [
      ['cpu'],
    ]);
  });

  testWidgets('Groups tab keyboard-only reorder, move, add, and remove', (
    tester,
  ) async {
    file.writeAsStringSync(
      BarSettings(
        revision: 3,
        bars: [
          BarDefinition(
            id: 'default',
            modules: const ['clock', 'cpu', 'ram'],
            moduleGroups: const [
              ['clock', 'cpu'],
            ],
          ),
        ],
        barsDefined: true,
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await _openGroupsTab(tester);

    // Ungrouped ram -> start a new group from its actions menu, then add it
    // to the existing clock+cpu group.
    await _keyboardAction(
      tester,
      'module-group-palette-actions-ram@default',
      'module-group-palette-action-new-ram@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'cpu'],
      ['ram'],
    ]);

    await _keyboardAction(
      tester,
      'module-group-actions-ram@default',
      'module-group-action-move-clock+cpu-ram@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'cpu', 'ram'],
    ]);

    // Reorder ram before cpu, then before clock.
    await _keyboardAction(
      tester,
      'module-group-actions-ram@default',
      'module-group-action-up-ram@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'ram', 'cpu'],
    ]);
    await _keyboardAction(
      tester,
      'module-group-actions-ram@default',
      'module-group-action-up-ram@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['ram', 'clock', 'cpu'],
    ]);
    // Move ram later.
    await _keyboardAction(
      tester,
      'module-group-actions-ram@default',
      'module-group-action-down-ram@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'ram', 'cpu'],
    ]);

    // Remove cpu from the group via its actions menu.
    await _keyboardAction(
      tester,
      'module-group-actions-cpu@default',
      'module-group-action-remove-cpu@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['clock', 'ram'],
    ]);
    expect(_key('module-group-palette-chip-cpu@default'), findsOneWidget);
    await _settleEdits(tester);
  });

  testWidgets('keyboard-only row actions add, move, group, and remove modules', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        modules: ['clock', 'cpu', 'ram'],
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);

    // Palette action adds network to leading from the keyboard.
    await _keyboardAction(
      tester,
      'module-actions-network@default',
      'module-action-add-leading-network@default',
    );
    expect(bloc.settings.includes('network'), isTrue);
    expect(bloc.settings.zoneFor('network'), ModuleZone.leading);

    // Row actions reorder CPU earlier.
    final cpuBefore = bloc.settings.modules.indexOf('cpu');
    await _keyboardAction(
      tester,
      'module-actions-cpu@default',
      'module-action-up-cpu@default',
    );
    expect(bloc.settings.modules.indexOf('cpu'), lessThan(cpuBefore));

    // Group ram with cpu through the actions menu, then ungroup from the
    // group card's keyboard-activatable control.
    await _keyboardAction(
      tester,
      'module-actions-ram@default',
      'module-action-group-ram-with-cpu@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['cpu', 'ram'],
    ]);
    expect(_key('module-group-row-cpu+ram@default'), findsOneWidget);
    await _keyboardPress(tester, 'module-group-ungroup-cpu+ram@default');
    expect(bloc.settings.moduleGroups, isEmpty);

    // Row action removes network from the bar.
    await _keyboardAction(
      tester,
      'module-actions-network@default',
      'module-action-remove-network@default',
    );
    expect(bloc.settings.includes('network'), isFalse);
    expect(_key('module-palette-chip-network@default'), findsOneWidget);
    // Keyboard activation of the palette chip itself adds it back.
    await _keyboardPress(tester, 'module-palette-chip-network@default');
    expect(bloc.settings.includes('network'), isTrue);
    await _settleEdits(tester);
  });

  testWidgets('options inspector opens, edits global options, closes and restores focus', (
    tester,
  ) async {
    file.writeAsStringSync(
      BarSettings(
        revision: 3,
        bars: [
          BarDefinition(id: 'default', modules: const ['clock']),
          BarDefinition(id: 'bar-2', modules: const ['clock']),
        ],
        barsDefined: true,
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await _selectBar(tester, 'bar-2');

    final gear = _key('module-options-clock@bar-2');
    await tester.ensureVisible(gear);
    await tester.pumpAndSettle();
    final detector = tester.widget<FocusableActionDetector>(
      find.descendant(of: gear, matching: find.byType(FocusableActionDetector)),
    );
    final node = detector.focusNode!;
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_key('module-options-inspector'), findsOneWidget);

    await tester.tap(_key('clock-format-24h'));
    await _settleEdits(tester);
    expect(bloc.settings.clock.format, ClockFormat.hour24);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('module-options-inspector'), findsNothing);
    expect(node.hasFocus, isTrue);

    final stored = _stored(file);
    expect(stored.clock.format, ClockFormat.hour24);
    expect(stored.bars[0].modules, ['clock']);
    expect(stored.bars[1].modules, ['clock']);
    expect(stored.modules, containsAll(<String>['clock']));
    await _settleEdits(tester);
  });

  testWidgets('Modules shows an empty state when bars is empty', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(revision: 2, bars: [], barsDefined: true).encode(),
    );
    final l10n = AppLocalizationsEn();
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);

    expect(find.text(l10n.settingsModulesNoBars), findsOneWidget);
    expect(_key('module-bars-empty'), findsOneWidget);
    expect(_key('reset-modules@default'), findsNothing);
    expect(_key('module-lane-leading@default'), findsNothing);
    expect(_key('module-bar-selector'), findsNothing);
  });

  test('availability probe receives the union of every bar modules', () async {
    final settings = SettingsAppBloc();
    addTearDown(settings.close);
    final document = BarSettings(
      bars: [
        BarDefinition(id: 'a', modules: const ['clock']),
        BarDefinition(id: 'b', modules: const ['cpu']),
      ],
      barsDefined: true,
    );
    final previewed = settings.stream.firstWhere(
      (state) => state.settings.bars.isNotEmpty,
    );
    settings.add(SettingsAppPreviewed(document));
    await previewed;
    final probed = Completer<BarSettings>();
    final modules = ModulesBloc(
      settings: settings,
      availabilityLoader: (document) async {
        if (!probed.isCompleted) {
          probed.complete(document);
        }
        return const <ModuleAvailability>[];
      },
    );
    addTearDown(modules.close);
    final probeDocument = await probed.future.timeout(
      const Duration(seconds: 2),
    );
    expect(probeDocument.modules, containsAll(<String>['clock', 'cpu']));
    expect(probeDocument.modules, everyElement(isIn(<String>['clock', 'cpu'])));
    expect(settings.settings.modules, BarSettings.knownModules);
    expect(
      configuredModulesAcrossBars(settings.settings, settings.outputs),
      unorderedEquals(<String>['clock', 'cpu']),
    );
  });
}
