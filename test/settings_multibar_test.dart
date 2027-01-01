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
import 'package:trickster/src/settings/settings_theme.dart';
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
                          availabilityProbe: () => const <ModuleAvailability>[],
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
    'two bars keep independent module layouts across save and reload while options stay global',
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
      final l10n = AppLocalizationsEn();
      final bloc = await _loadBloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc);
      await tester.tap(find.bySemanticsLabel(l10n.settingsModulesTitle));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('module-bar-default')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('module-bar-bar-2')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SettingsChoiceChip>(
              find.byKey(const ValueKey<String>('module-bar-default')),
            )
            .selected,
        isTrue,
      );

      // Disable GPU on the default bar only.
      final gpuToggle = find.byKey(const ValueKey<String>('module-toggle-gpu'));
      await tester.ensureVisible(gpuToggle);
      await tester.tap(gpuToggle);
      await _settleEdits(tester);
      var bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[0].modules, isNot(contains('gpu')));
      expect(bars[0].modules, contains('cpu'));
      expect(bars[1].modules, contains('gpu'));
      expect(bars[1].modules, contains('cpu'));
      expect(bloc.settings.modules, isNot(contains('gpu')));

      // Switch to bar-2 and disable CPU there only.
      final bar2Chip = find.byKey(const ValueKey<String>('module-bar-bar-2'));
      await tester.ensureVisible(bar2Chip);
      await tester.tap(bar2Chip);
      await tester.pumpAndSettle();
      expect(tester.widget<SettingsChoiceChip>(bar2Chip).selected, isTrue);
      final cpuToggle = find.byKey(const ValueKey<String>('module-toggle-cpu'));
      await tester.ensureVisible(cpuToggle);
      await tester.tap(cpuToggle);
      await _settleEdits(tester);
      bars = bloc.settings.effectiveBars(bloc.outputs);
      expect(bars[0].modules, isNot(contains('gpu')));
      expect(bars[0].modules, contains('cpu'));
      expect(bars[1].modules, contains('gpu'));
      expect(bars[1].modules, isNot(contains('cpu')));

      // Module options stay global on the document, not per bar.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('module-options-clock')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('module-options-clock')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('clock-format-24h')));
      await _settleEdits(tester);
      expect(bloc.settings.clock.format, ClockFormat.hour24);
      expect(
        find.byKey(const ValueKey<String>('module-options-inspector-close')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _settleEdits(tester);

      // The saved document carries both independent layouts and the option.
      final stored = _stored(file);
      expect(stored.clock.format, ClockFormat.hour24);
      expect(stored.bars, hasLength(2));
      expect(stored.bars[0].modules, isNot(contains('gpu')));
      expect(stored.bars[0].modules, contains('cpu'));
      expect(stored.bars[1].modules, contains('gpu'));
      expect(stored.bars[1].modules, isNot(contains('cpu')));

      // Reloading from disk keeps both layouts independent and the option.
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
    await tester.tap(find.bySemanticsLabel(l10n.settingsModulesTitle));
    await tester.pumpAndSettle();

    expect(find.text(l10n.settingsModulesNoBars), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-bars-empty')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('reset-modules')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('module-zone-leading')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-bar-selector')),
      findsNothing,
    );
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
