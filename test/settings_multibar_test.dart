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
  await tester.tap(find.bySemanticsLabel('Modules'));
  await tester.pumpAndSettle();
}

/// Opens the overflow actions panel from the keyboard, then activates one
/// action from the keyboard.
Future<void> _keyboardAction(
  WidgetTester tester,
  String module,
  String barId,
  String actionKey,
) async {
  final trigger = _key('module-actions-$module@$barId');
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

/// Starts a drag from [source], auto-scrolls until [target] is visible, then
/// hovers at [alignment] within the target. The caller releases the gesture.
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
  // Auto-scroll can still move the page under the pointer; aim once more.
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

      // Empty rename keeps the document unchanged and shows an inline error.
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

      // Duplicate rename is rejected as well.
      await tester.enterText(renameField, 'default');
      await tester.tap(
        find.byKey(const ValueKey<String>('bar-rename-apply-bar-2')),
      );
      await tester.pump();
      expect(find.text(l10n.settingsBarRenameDuplicate), findsOneWidget);
      expect(_stored(file).bars.map((bar) => bar.id), ['default', 'bar-2']);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      // A unique name is committed and persisted.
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

      // Reorder up swaps the two bars.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('bar-up-secondary')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('bar-up-secondary')));
      await tester.pumpAndSettle();
      stored = _stored(file);
      expect(stored.bars.map((bar) => bar.id), ['secondary', 'default']);

      // Removing down to zero bars is expressible as bars: [].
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

      // A new bar still gets a generated unique id.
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
    'shows every bar at once and keeps layouts independent across reload',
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

      expect(_key('module-bar-card@default'), findsOneWidget);
      expect(_key('module-bar-card@bar-2'), findsOneWidget);
      expect(_key('module-bar-selector'), findsNothing);
      expect(_key('module-bar-default'), findsNothing);
      expect(_key('module-options-inspector'), findsNothing);

      // Disable GPU on the default bar only.
      final gpuToggle = _key('module-toggle-gpu@default');
      await tester.ensureVisible(gpuToggle);
      await tester.tap(gpuToggle);
      await _settleEdits(tester);
      var bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[0].modules, isNot(contains('gpu')));
      expect(bars[0].modules, contains('cpu'));
      expect(bars[1].modules, contains('gpu'));
      expect(bars[1].modules, contains('cpu'));
      expect(bloc.settings.modules, isNot(contains('gpu')));

      // Disable CPU on bar-2 only; default keeps it and the mirror follows
      // only the default bar.
      final cpuToggle = _key('module-toggle-cpu@bar-2');
      await tester.ensureVisible(cpuToggle);
      await tester.tap(cpuToggle);
      await _settleEdits(tester);
      bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[0].modules, isNot(contains('gpu')));
      expect(bars[0].modules, contains('cpu'));
      expect(bars[1].modules, contains('gpu'));
      expect(bars[1].modules, isNot(contains('cpu')));
      expect(bloc.settings.modules, contains('cpu'));
      expect(bloc.settings.modules, isNot(contains('gpu')));

      // Module options stay global on the document, not per bar.
      final gear = _key('module-options-clock@default');
      await tester.ensureVisible(gear);
      await tester.tap(gear);
      await tester.pumpAndSettle();
      await tester.tap(_key('clock-format-24h'));
      await _settleEdits(tester);
      expect(bloc.settings.clock.format, ClockFormat.hour24);
      expect(_key('module-options-inspector-close'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _settleEdits(tester);

      final stored = _stored(file);
      expect(stored.clock.format, ClockFormat.hour24);
      expect(stored.bars, hasLength(2));
      expect(stored.bars[0].modules, isNot(contains('gpu')));
      expect(stored.bars[0].modules, contains('cpu'));
      expect(stored.bars[1].modules, contains('gpu'));
      expect(stored.bars[1].modules, isNot(contains('cpu')));

      final reloaded = await _loadBloc(file);
      addTearDown(reloaded.close);
      final reloadedBars = reloaded.settings.effectiveBars(reloaded.outputs);
      expect(reloadedBars, hasLength(2));
      expect(reloadedBars[0].id, 'default');
      expect(reloadedBars[0].modules, isNot(contains('gpu')));
      expect(reloadedBars[0].modules, contains('cpu'));
      expect(reloadedBars[1].id, 'bar-2');
      expect(reloadedBars[1].modules, contains('gpu'));
      expect(reloadedBars[1].modules, isNot(contains('cpu')));
      expect(reloaded.settings.clock.format, ClockFormat.hour24);
    },
  );

  testWidgets(
    'drag from available enables in a lane and drag across zones reorders',
    (tester) async {
      file.writeAsStringSync(const BarSettings(revision: 2).encode());
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc);
      await _openModules(tester);

      // The synthesized legacy bar renders as a card and its first edit
      // writes canonical bars and mirrors the default bar top-level keys.
      expect(_key('module-bar-card@default'), findsOneWidget);
      expect(bloc.settings.barsDefined, isFalse);
      final networkToggle = _key('module-toggle-network@default');
      await tester.ensureVisible(networkToggle);
      await tester.tap(networkToggle);
      await _settleEdits(tester);
      expect(bloc.settings.includes('network'), isFalse);

      await _dragAndDrop(
        tester,
        _key('module-drag-network@default'),
        _key('module-lane-center@default'),
        alignment: Alignment.topCenter,
      );
      expect(bloc.settings.includes('network'), isTrue);
      expect(bloc.settings.zoneFor('network'), ModuleZone.center);
      var stored = _stored(file);
      expect(stored.barsDefined, isTrue);
      expect(stored.bars.single.id, 'default');
      expect(stored.bars.single.includes('network'), isTrue);
      expect(stored.bars.single.zoneFor('network'), ModuleZone.center);
      expect(stored.modules, contains('network'));
      expect(stored.zoneFor('network'), ModuleZone.center);

      await _dragAndDrop(
        tester,
        _key('module-drag-clock@default'),
        _key('module-lane-leading@default'),
        alignment: Alignment.topCenter,
      );
      expect(bloc.settings.zoneFor('clock'), ModuleZone.leading);
      expect(
        bloc.settings.modules.indexOf('clock'),
        lessThan(bloc.settings.modules.indexOf('apps')),
      );
      stored = _stored(file);
      expect(stored.zoneFor('clock'), ModuleZone.leading);
      expect(
        stored.modules.indexOf('clock'),
        lessThan(stored.modules.indexOf('apps')),
      );
    },
  );

  testWidgets('drag a module from bar A lane to bar B lane moves it', (
    tester,
  ) async {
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

    // bar-2 starts without GPU.
    final gpuToggle = _key('module-toggle-gpu@bar-2');
    await tester.ensureVisible(gpuToggle);
    await tester.tap(gpuToggle);
    await _settleEdits(tester);
    expect(
      bloc.settings.effectiveBars(bloc.outputs)[1].includes('gpu'),
      isFalse,
    );

    await _dragAndDrop(
      tester,
      _key('module-drag-gpu@default'),
      _key('module-lane-leading@bar-2'),
      alignment: Alignment.topCenter,
    );
    final bars = bloc.settings.effectiveBars(bloc.outputs);
    expect(bars[0].includes('gpu'), isFalse);
    expect(bars[1].includes('gpu'), isTrue);
    expect(bars[1].zoneFor('gpu'), ModuleZone.leading);
    // Default changed, so the top-level mirror lost GPU too.
    final stored = _stored(file);
    expect(stored.modules, isNot(contains('gpu')));
    expect(stored.bars[1].includes('gpu'), isTrue);
    expect(stored.bars[1].zoneFor('gpu'), ModuleZone.leading);
  });

  testWidgets('an unavailable module in the pool is not draggable', (
    tester,
  ) async {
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
    await _pump(
      tester,
      bloc,
      availabilityProbe: () => const [
        ModuleAvailability(
          module: 'gpu',
          reason: ModuleUnavailableReason.noGpu,
        ),
      ],
    );
    await _openModules(tester);

    final gpuToggle = _key('module-toggle-gpu@default');
    await tester.ensureVisible(gpuToggle);
    await tester.tap(gpuToggle);
    await _settleEdits(tester);
    expect(bloc.settings.includes('gpu'), isFalse);

    final handle = _key('module-drag-gpu@default');
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _key('module-available@default'),
        matching: find.text('No GPU usage source detected'),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: handle,
        matching: find.byWidgetPredicate((widget) => widget is Draggable),
      ),
      findsNothing,
    );
  });

  testWidgets('keyboard actions add, move, group, and ungroup modules', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        modules: ['clock', 'cpu', 'ram', 'network'],
      ).encode(),
    );
    final bloc = await _loadBloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);

    // Disable network from the keyboard, then add it to leading from its
    // overflow actions menu using only focus and Enter/Space.
    await _keyboardPress(tester, 'module-toggle-network@default');
    expect(bloc.settings.includes('network'), isFalse);
    await _keyboardAction(
      tester,
      'network',
      'default',
      'module-action-add-leading-network@default',
    );
    expect(bloc.settings.includes('network'), isTrue);
    expect(bloc.settings.zoneFor('network'), ModuleZone.leading);

    // Move CPU earlier from the actions menu.
    final cpuBefore = bloc.settings.modules.indexOf('cpu');
    await _keyboardAction(
      tester,
      'cpu',
      'default',
      'module-action-up-cpu@default',
    );
    expect(bloc.settings.modules.indexOf('cpu'), lessThan(cpuBefore));

    // Group ram with cpu through the actions menu, then ungroup from the
    // group card's keyboard-activatable control.
    await _keyboardAction(
      tester,
      'ram',
      'default',
      'module-action-group-ram-with-cpu@default',
    );
    expect(bloc.settings.moduleGroups, [
      ['cpu', 'ram'],
    ]);
    expect(_key('module-group-row-cpu+ram@default'), findsOneWidget);

    await _keyboardPress(tester, 'module-group-ungroup-cpu+ram@default');
    expect(bloc.settings.moduleGroups, isEmpty);
    expect(_key('module-group-row-cpu+ram@default'), findsNothing);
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
    expect(_key('module-bar-card@default'), findsNothing);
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
    // The union is only for probing; the stored top-level list is untouched.
    expect(settings.settings.modules, BarSettings.knownModules);
    expect(
      configuredModulesAcrossBars(settings.settings, settings.outputs),
      unorderedEquals(<String>['clock', 'cpu']),
    );
  });
}
