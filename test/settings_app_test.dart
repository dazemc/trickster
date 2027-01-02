import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Scrollbar;
import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/l10n/generated/app_localizations_en.dart';
import 'package:trickster/src/cli.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/layout/shell_keys.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/wallpaper.dart';
import 'package:trickster/src/settings/app.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/color_format.dart';
import 'package:trickster/src/settings/color_wheel.dart';
import 'package:trickster/src/settings/module_options.dart';
import 'package:trickster/src/settings/modules_bloc.dart';
import 'package:trickster/src/settings/pages/about.dart';
import 'package:trickster/src/settings/pages/appearance.dart';
import 'package:trickster/src/settings/pages/displays.dart';
import 'package:trickster/src/settings/pages/modules.dart';
import 'package:trickster/src/settings/saver.dart';
import 'package:trickster/src/settings/settings_theme.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/theme/tokens.dart';

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell({
    this.reported = const <LayerOutput>[
      LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
      // A scaled output: 1280x720 logical is a 2560x1440 mode at scale 2.
      LayerOutput(name: 'HDMI-A-1', width: 1280, height: 720, scale: 2),
    ],
  }) : super(channel: const MethodChannel('test/trickster'));

  final List<LayerOutput> reported;

  @override
  Future<List<LayerOutput>> outputs() async => List<LayerOutput>.of(reported);
}

/// Holds a settings write open so a test can inspect the busy frame without
/// the revision changing underneath it.
class _GatedSettingsTransport implements SettingsDocumentTransport {
  _GatedSettingsTransport(this.inner);

  final SettingsDocumentTransport inner;
  Completer<void> _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) {
      _gate.complete();
    }
    _gate = Completer<void>();
  }

  @override
  Future<SettingsDocument> read() => inner.read();

  @override
  Future<SettingsDocument> write({
    required int expectedRevision,
    required String document,
  }) async {
    await _gate.future;
    return inner.write(expectedRevision: expectedRevision, document: document);
  }
}

Future<SettingsAppBloc> _bloc(
  File file, {
  LayerShell? layerShell,
  SettingsDocumentTransport? settingsFile,
  SettingsDocumentTransport? settingsTransport,
}) async {
  final directory = file.parent;
  final bloc = SettingsAppBloc(
    socket:
        settingsTransport ??
        SocketSettingsTransport(socketPath: '${directory.path}/no-bar.sock'),
    file: settingsFile ?? FileSettingsTransport(file, asyncLock: false),
    outputsSocket: SocketOutputsTransport(
      socketPath: '${directory.path}/no-bar.sock',
    ),
    outputsFile: FileOutputsTransport(File('${directory.path}/outputs.conf')),
    layerShell: layerShell ?? _FakeLayerShell(),
  );
  bloc.add(const SettingsAppLoadRequested());
  await bloc.stream.firstWhere((state) => state.loaded);
  return bloc;
}

Future<void> _pump(
  WidgetTester tester,
  SettingsAppBloc bloc, {
  VoidCallback? onClose,
  List<ModuleAvailability> Function()? availabilityProbe,
  Future<List<ModuleAvailability>> Function(BarSettings settings)?
  availabilityLoader,
  Future<List<String>> Function()? workspaceNames,
  bool disableAnimations = false,
  Size size = const Size(980, 720),
  double textScale = 1.0,
  Locale? locale,
  WallpaperAccentState wallpaper = const WallpaperAccentState(),
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: BlocProvider<WallpaperAccentBloc>(
        create: (_) => WallpaperAccentBloc(watch: false, initial: wallpaper),
        child: TricksterLocalizationScope(
          locale: locale,
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              disableAnimations: disableAnimations,
              textScaler: TextScaler.linear(textScale),
            ),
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
                          onClose: onClose,
                          availabilityProbe:
                              availabilityProbe ??
                              () => const <ModuleAvailability>[],
                          availabilityLoader: availabilityLoader,
                          workspaceNames: workspaceNames,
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

Future<void> _dragModuleTo(
  WidgetTester tester,
  String module,
  Finder target, {
  Alignment alignment = Alignment.center,
  String? sourceKey,
}) async {
  final handle = find.byKey(
    ValueKey<String>(sourceKey ?? 'module-drag-$module@default'),
  );
  await tester.ensureVisible(handle);
  await tester.pumpAndSettle();
  final start = tester.getCenter(handle);
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 120));
  // Cross the drag slop first so the recognizer claims the pointer.
  await gesture.moveBy(const Offset(0, 24));
  await tester.pump(const Duration(milliseconds: 60));

  // Let the product's edge auto-scroll bring an off-screen target into the
  // viewport, exactly as a real pointer drag does.
  for (var step = 0; step < 80; step++) {
    final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
    final rect = tester.getRect(target);
    final point = alignment.alongSize(rect.size) + rect.topLeft;
    if (point.dy > viewport.top + 32 && point.dy < viewport.bottom - 32) {
      break;
    }
    final edge = point.dy < viewport.center.dy
        ? viewport.top + 12
        : viewport.bottom - 12;
    await gesture.moveTo(Offset(viewport.center.dx, edge));
    await tester.pump(const Duration(milliseconds: 60));
  }

  final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
  final rect = tester.getRect(target);
  final point = alignment.alongSize(rect.size) + rect.topLeft;
  final end = Offset(
    point.dx.clamp(viewport.left + 8, viewport.right - 8),
    point.dy.clamp(viewport.top + 8, viewport.bottom - 8),
  );
  await gesture.moveTo(end);
  await tester.pump(const Duration(milliseconds: 60));
  // Auto-scroll may have kept moving the page while the pointer rested at an
  // edge; aim once more at the target's settled point, now away from the edge.
  final settledRect = tester.getRect(target);
  final settledPoint =
      alignment.alongSize(settledRect.size) + settledRect.topLeft;
  final settledViewport = tester.getRect(
    find.byType(SingleChildScrollView).first,
  );
  final settled = Offset(
    settledPoint.dx.clamp(settledViewport.left + 8, settledViewport.right - 8),
    settledPoint.dy.clamp(settledViewport.top + 8, settledViewport.bottom - 8),
  );
  if ((settled - end).distance > 1) {
    await gesture.moveTo(settled);
    await tester.pump(const Duration(milliseconds: 60));
  }
  await gesture.up();
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _dragModuleToLane(
  WidgetTester tester,
  String module,
  String laneKey, {
  Alignment alignment = Alignment.topCenter,
  String? sourceKey,
}) {
  return _dragModuleTo(
    tester,
    module,
    find.byKey(ValueKey<String>(laneKey)),
    alignment: alignment,
    sourceKey: sourceKey,
  );
}

/// The modules page's own vertical scroll view.
ScrollableState _pageScroll(WidgetTester tester) {
  return tester.state<ScrollableState>(_pageScrollable());
}

Finder _pageScrollable() {
  return find
      .descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Scrollable),
      )
      .first;
}

Future<void> _openModules(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(SettingsNav),
      matching: find.text('Modules'),
    ),
  );
  await tester.pump();
}

Finder _optionsInspector() {
  return find.byKey(const ValueKey<String>('module-options-inspector'));
}

ModulesBloc _modulesOf(WidgetTester tester) {
  return tester.element(find.byType(ModulesPage)).read<ModulesBloc>();
}

Future<void> _closeOptions(WidgetTester tester) async {
  if (_optionsInspector().evaluate().isEmpty) {
    return;
  }
  await tester.tap(
    find.byKey(const ValueKey<String>('module-options-inspector-close')),
  );
  await tester.pumpAndSettle();
}

Future<void> _openOptions(WidgetTester tester, String module) async {
  await _closeOptions(tester);
  final gear = find.byKey(ValueKey<String>('module-options-$module@default'));
  await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
  await tester.pumpAndSettle();
  await tester.tap(gear);
  await tester.pumpAndSettle();
}

void _expectNoException(WidgetTester tester) {
  expect(tester.takeException(), isNull);
}

String _fieldText(WidgetTester tester, Finder field) {
  return tester
      .widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      )
      .controller
      .text;
}

void _blur(WidgetTester tester) {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.binding.scheduleFrame();
}

class _GatedFileTransport implements SettingsDocumentTransport {
  _GatedFileTransport(this.file)
    : _inner = FileSettingsTransport(file, asyncLock: false);

  final File file;
  final FileSettingsTransport _inner;
  final gate = Completer<void>();
  final writeStarted = Completer<void>();
  var writes = 0;

  @override
  Future<SettingsDocument> read() => _inner.read();

  @override
  Future<SettingsDocument> write({
    required int expectedRevision,
    required String document,
  }) async {
    writes += 1;
    if (writes == 1) {
      writeStarted.complete();
      await gate.future;
    }
    return _inner.write(expectedRevision: expectedRevision, document: document);
  }
}

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trickster-appearance');
    file = File('${directory.path}/settings.json')
      ..writeAsStringSync(const BarSettings(revision: 2).encode());
  });

  tearDown(() => directory.delete(recursive: true));

  test('config events refresh only the edited documents', () {
    expect(
      isEditedDocumentEvent(
        FileSystemCreateEvent('/cfg/trickster/settings.json', false),
      ),
      isTrue,
    );
    expect(
      isEditedDocumentEvent(
        FileSystemCreateEvent('/cfg/trickster/outputs.conf', false),
      ),
      isTrue,
    );
    expect(
      isEditedDocumentEvent(
        FileSystemCreateEvent('/cfg/trickster/settings.json.tmp', false),
      ),
      isFalse,
    );
    expect(
      isEditedDocumentEvent(
        FileSystemCreateEvent('/cfg/trickster/settings.json.prev', false),
      ),
      isFalse,
    );
    expect(
      isEditedDocumentEvent(
        FileSystemCreateEvent('/cfg/trickster/other.conf', false),
      ),
      isFalse,
    );
    expect(
      isEditedDocumentEvent(
        FileSystemMoveEvent(
          '/cfg/trickster/settings.json.tmp',
          false,
          '/cfg/trickster/settings.json',
        ),
      ),
      isTrue,
    );
  });

  test('placement-only preview emits a new settings state', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final before = bloc.state.settings;
    final expectation = expectLater(
      bloc.stream,
      emits(
        isA<SettingsAppState>().having(
          (state) => state.settings.modulePlacement,
          'modulePlacement',
          {'clock': ModuleZone.leading},
        ),
      ),
    );
    bloc.add(
      SettingsAppPreviewed(
        before.copyWith(modulePlacement: const {'clock': ModuleZone.leading}),
      ),
    );
    await expectation.timeout(const Duration(seconds: 5));
  });

  test('same-slot drag previews do not emit a new state', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final modules = ModulesBloc(
      settings: bloc,
      availabilityProbe: () => const <ModuleAvailability>[],
    );
    addTearDown(modules.close);

    final zone = bloc.settings.zoneFor('clock');
    modules.add(
      ModulesDragStarted(module: 'clock', fromBarId: 'default', zone: zone),
    );
    await modules.stream.firstWhere((state) => state.dragging == 'clock');
    modules.add(
      ModulesDragPreviewed(
        barId: 'default',
        zone: zone,
        before: null,
        position: const Offset(10, 20),
      ),
    );
    await modules.stream.firstWhere((state) => state.previewZone == zone);
    var emits = 0;
    final subscription = modules.stream.listen((_) => emits += 1);

    modules
      ..add(
        ModulesDragPreviewed(
          barId: 'default',
          zone: zone,
          before: null,
          position: const Offset(10, 20),
        ),
      )
      ..add(
        ModulesDragPreviewed(
          barId: 'default',
          zone: zone,
          before: null,
          position: const Offset(30, 40),
        ),
      );
    await Future<void>.delayed(Duration.zero);
    expect(emits, 0);
    expect(modules.lastPointer, const Offset(30, 40));

    final changed = modules.stream.firstWhere(
      (state) => state.previewBefore != null,
    );
    modules.add(
      ModulesDragPreviewed(
        barId: 'default',
        zone: zone,
        before: 'battery',
        position: const Offset(50, 60),
      ),
    );
    await changed;
    expect(modules.state.lastPointer, const Offset(50, 60));
    await subscription.cancel();
  });

  testWidgets('settings shell shows the appearance page', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    expect(find.text('Trickster Settings'), findsOneWidget);
    expect(find.text('Appearance'), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('accent-preset-#D0BCFF')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Accent color'), findsOneWidget);
    expect(find.text('#D0BCFF'), findsOneWidget);
  });

  testWidgets('reduced motion zeroes every settings transition', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, disableAnimations: true);

    final containers = tester.widgetList<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    expect(containers, isNotEmpty);
    for (final container in containers) {
      expect(container.duration, Duration.zero);
    }
    final scales = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
    expect(scales, isNotEmpty);
    for (final scale in scales) {
      expect(scale.duration, Duration.zero);
    }
    final aligns = tester.widgetList<AnimatedAlign>(find.byType(AnimatedAlign));
    expect(aligns, isNotEmpty);
    for (final align in aligns) {
      expect(align.duration, Duration.zero);
    }

    // The selected nav entry lands on its first frame: no fill tween.
    final nav = find
        .descendant(
          of: find.byType(SettingsNav),
          matching: find.byType(AnimatedContainer),
        )
        .at(1);
    Color navFill() {
      final box = tester.widget<DecoratedBox>(
        find.descendant(of: nav, matching: find.byType(DecoratedBox)).first,
      );
      return (box.decoration as BoxDecoration).color!;
    }

    expect(navFill(), SettingsColors.surface);
    await tester.tap(find.bySemanticsLabel('Modules').first);
    await tester.pump();
    expect(navFill(), SettingsColors.surfaceHigh);
  });

  testWidgets('a preset writes the accent after the debounce', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-preset-#8AB4FF')),
    );
    await tester.pump();
    expect(bloc.settings.accent, const Color(0xff8ab4ff));
    expect(file.readAsStringSync(), isNot(contains('8ab4ff')));

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(file.readAsStringSync(), contains('8ab4ff'));
    expect(bloc.error, isNull);
  });

  testWidgets('a pending edit is flushed by a section switch', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-preset-#8AB4FF')),
    );
    await tester.pump();
    expect(bloc.settings.accent, const Color(0xff8ab4ff));
    expect(file.readAsStringSync(), isNot(contains('8ab4ff')));

    await tester.tap(find.bySemanticsLabel('Language'));
    await tester.pumpAndSettle();
    expect(file.readAsStringSync(), contains('8ab4ff'));
    expect(bloc.error, isNull);
  });

  testWidgets('a pending edit is flushed when the options inspector closes', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-clock@default'),
    );
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(gear);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('clock-format-24h')));
    await tester.pump();
    expect(bloc.settings.clock.format, ClockFormat.hour24);
    expect(
      BarSettings.decode(file.readAsStringSync()).clock.format,
      isNot(ClockFormat.hour24),
    );

    await _closeOptions(tester);
    expect(
      BarSettings.decode(file.readAsStringSync()).clock.format,
      ClockFormat.hour24,
    );
  });

  testWidgets('closing flushes the pending edit before onClose', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    var closed = 0;
    await _pump(tester, bloc, onClose: () => closed++);

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-preset-#8AB4FF')),
    );
    await tester.pump();
    expect(file.readAsStringSync(), isNot(contains('8ab4ff')));

    await tester.tap(find.byType(SettingsCloseButton));
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(file.readAsStringSync(), contains('8ab4ff'));
  });

  testWidgets('reset clears the accent', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    bloc.add(
      const SettingsAppSaveRequested(
        BarSettings(revision: 2, accent: Color(0xff8ab4ff)),
      ),
    );
    await bloc.stream.firstWhere((state) => !state.busy);
    await _pump(tester, bloc);
    expect(file.readAsStringSync(), contains('8ab4ff'));

    await tester.tap(find.byKey(const ValueKey<String>('reset-accent')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(bloc.settings.accent, isNull);
    expect(file.readAsStringSync(), isNot(contains('8ab4ff')));
  });

  testWidgets('the wheel reports pointer changes', (tester) async {
    final colors = <Color>[];
    await tester.pumpWidget(
      TricksterLocalizationScope(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(
              dimension: 160,
              child: HsvColorWheel(
                color: const Color(0xffd0bcff),
                onChanged: colors.add,
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tapAt(tester.getCenter(find.byType(HsvColorWheel)));
    await tester.pump();
    expect(colors, isNotEmpty);
    expect(colors.last, isNot(const Color(0xffd0bcff)));
  });

  testWidgets('modules page removes and reorders the strip', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();
    expect(
      find.text('Choose which pills the bar shows and in what order.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-gpu@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-remove-gpu@default')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('module-remove-gpu@default')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('module-remove-gpu@default')),
    );
    await tester.pump();
    expect(bloc.settings.modules, isNot(contains('gpu')));
    expect(
      find.byKey(const ValueKey<String>('module-row-gpu@default')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-palette-chip-gpu@default')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      BarSettings.decode(file.readAsStringSync()).modules,
      isNot(contains('gpu')),
    );

    final before = List<String>.of(bloc.settings.modules);
    await _dragModuleToLane(
      tester,
      'clock',
      'module-lane-trailing@default',
      alignment: Alignment.topCenter,
    );
    expect(
      bloc.settings.modules.indexOf('clock'),
      lessThan(before.indexOf('clock')),
    );

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.modules.indexOf('clock'), lessThan(before.indexOf('clock')));

    await _dragModuleToLane(
      tester,
      'clock',
      'module-lane-leading@default',
      alignment: Alignment.topCenter,
    );
    expect(bloc.settings.zoneFor('clock'), ModuleZone.leading);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(file.readAsStringSync(), contains('"module_placement"'));
    expect(
      BarSettings.decode(file.readAsStringSync()).zoneFor('clock'),
      ModuleZone.leading,
    );
  });

  testWidgets('modules page lays out at real surfaces', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    for (final size in const [
      Size(900, 600),
      Size(1280, 800),
      Size(1920, 1080),
    ]) {
      await _pump(tester, bloc, size: size);
      await _openModules(tester);
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(SettingsHome)), size);
      expect(find.byType(Scrollbar), findsOneWidget);
      expect(
        tester.getSize(find.byType(ModulesPage)).width,
        lessThanOrEqualTo(SettingsHome.maxContentWidth),
      );
      _expectNoException(tester);

      if (size.width == 900) {
        expect(_pageScroll(tester).position.maxScrollExtent, greaterThan(0));
      }
      for (final module in BarSettings.knownModules) {
        await tester.scrollUntilVisible(
          find.byKey(ValueKey<String>('module-row-$module@default')),
          120,
          scrollable: _pageScrollable(),
        );
        await tester.pump();
        expect(
          find.byKey(ValueKey<String>('module-row-$module@default')),
          findsOneWidget,
        );
        _expectNoException(tester);
      }
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('module-palette@default')),
        120,
        scrollable: _pageScrollable(),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('module-palette-chip-gpu@default')),
        findsOneWidget,
      );
      expect(find.text('Drag a module into a zone'), findsOneWidget);
      _expectNoException(tester);
    }
  });

  testWidgets('opening a bottom-row gear does not reflow the page', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-opencode@default'),
    );
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    final pageWidth = tester.getSize(find.byType(ModulesPage)).width;
    final scrollBefore = _pageScroll(tester).position.pixels;
    final rowBefore = tester.getTopLeft(
      find.byKey(const ValueKey<String>('module-row-clock@default')),
    );
    await tester.tap(gear);
    await tester.pumpAndSettle();

    expect(find.byType(ModuleOptionsPanel), findsOneWidget);
    expect(_optionsInspector(), findsOneWidget);
    expect(tester.getSize(find.byType(ModulesPage)).width, pageWidth);
    expect(_pageScroll(tester).position.pixels, scrollBefore);
    expect(
      tester.getTopLeft(
        find.byKey(const ValueKey<String>('module-row-clock@default')),
      ),
      rowBefore,
    );
    final rect = tester.getRect(_optionsInspector());
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(900));
    expect(rect.bottom, lessThanOrEqualTo(600));
    expect(rect.width, lessThanOrEqualTo(560));
    _expectNoException(tester);
  });

  testWidgets('options inspector holds its surface at every window size', (
    tester,
  ) async {
    for (final (size, textScale) in const [
      (Size(900, 600), 1.0),
      (Size(1280, 800), 1.0),
      (Size(1920, 1080), 1.0),
      (Size(900, 600), 2.0),
    ]) {
      final bloc = await _bloc(file);
      addTearDown(bloc.close);
      await _pump(tester, bloc, size: size, textScale: textScale);
      await _openModules(tester);
      await tester.pumpAndSettle();

      final pageWidth = tester.getSize(find.byType(ModulesPage)).width;
      final module = textScale == 2 ? 'cpu' : 'clock';
      final gear = find.byKey(
        ValueKey<String>('module-options-$module@default'),
      );
      await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
      await tester.pumpAndSettle();
      final scrollBefore = _pageScroll(tester).position.pixels;
      final rowBefore = tester.getTopLeft(
        find.byKey(ValueKey<String>('module-row-$module@default')),
      );
      final gearBefore = tester.getTopLeft(gear);
      await tester.tap(gear);
      await tester.pumpAndSettle();

      expect(find.byType(ModuleOptionsPanel), findsOneWidget);
      expect(_optionsInspector(), findsOneWidget);
      expect(tester.getSize(find.byType(ModulesPage)).width, pageWidth);
      expect(_pageScroll(tester).position.pixels, scrollBefore);
      expect(
        tester.getTopLeft(
          find.byKey(ValueKey<String>('module-row-$module@default')),
        ),
        rowBefore,
      );
      expect(tester.getTopLeft(gear), gearBefore);

      final rect = tester.getRect(_optionsInspector());
      expect(rect.top, 24);
      expect(rect.bottom, size.height - 24);
      expect(rect.right, size.width - 24);
      expect(rect.width, lessThanOrEqualTo(560));
      expect(rect.width, greaterThan(320));

      if (textScale == 2) {
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(
                  const ValueKey<String>('module-options-inspector-scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
      }
      await _closeOptions(tester);
      _expectNoException(tester);
    }
  });

  testWidgets('the inspector scrolls independently of the module page', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'cpu');

    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(
              const ValueKey<String>('module-options-inspector-scroll'),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final pageBefore = _pageScroll(tester).position.pixels;
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    final scrollView = find.byKey(
      const ValueKey<String>('module-options-inspector-scroll'),
    );
    await tester.dragFrom(
      tester.getTopLeft(scrollView) + const Offset(6, 12),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, greaterThan(0));
    expect(_pageScroll(tester).position.pixels, pageBefore);
    _expectNoException(tester);
  });

  testWidgets('inspector traps tab, closes with Escape and restores the gear', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-clock@default'),
    );
    final action = tester.widget<FocusableActionDetector>(
      find.descendant(of: gear, matching: find.byType(FocusableActionDetector)),
    );
    final gearNode = action.focusNode!;
    gearNode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsOneWidget);
    expect(gearNode.hasFocus, isFalse);

    bool focusInsideInspector() {
      final root = tester.element(_optionsInspector());
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) {
        return false;
      }
      if (identical(focusContext, root)) {
        return true;
      }
      var inside = false;
      focusContext.visitAncestorElements((element) {
        if (identical(element, root)) {
          inside = true;
          return false;
        }
        return true;
      });
      return inside;
    }

    expect(focusInsideInspector(), isTrue);
    var previousFocus = FocusManager.instance.primaryFocus;
    var moved = false;
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final currentFocus = FocusManager.instance.primaryFocus;
      if (!identical(currentFocus, previousFocus)) {
        moved = true;
      }
      previousFocus = currentFocus;
      expect(focusInsideInspector(), isTrue, reason: 'tab $i escaped');
    }
    expect(moved, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsNothing);
    expect(gearNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsNothing);
    expect(gearNode.hasFocus, isTrue);
  });

  testWidgets('the scrim blocks the page and cannot start a drag', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');

    final modules = _modulesOf(tester);
    final orderBefore = List<String>.of(bloc.settings.modules);
    final handle = find.byKey(
      const ValueKey<String>('module-drag-clock@default'),
    );
    final start = tester.getCenter(handle);
    final inspectorLeft = tester.getRect(_optionsInspector()).left;
    expect(start.dx, lessThan(inspectorLeft));

    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 60));
    expect(modules.state.dragging, isNull);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsOneWidget);
    expect(bloc.settings.modules, orderBefore);

    await tester.tapAt(start);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsNothing);
    expect(bloc.settings.modules, orderBefore);
    _expectNoException(tester);
  });

  testWidgets('only one options inspector can exist', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');

    final modules = _modulesOf(tester);
    modules.add(const ModulesOptionsToggled('ram'));
    await tester.pumpAndSettle();

    expect(find.byType(ModuleOptionsPanel), findsOneWidget);
    expect(_optionsInspector(), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-ram')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-clock')),
      findsNothing,
    );
    expect(modules.state.optionsModule, 'ram');

    modules.add(const ModulesOptionsClosed());
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsNothing);
    expect(modules.state.optionsModule, isNull);
  });

  testWidgets('enabled unavailable module keeps its row, gear, and inspector', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final refresh = Completer<List<ModuleAvailability>>();
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      availabilityProbe: () => const <ModuleAvailability>[],
      availabilityLoader: (_) => refresh.future,
    );
    await _openModules(tester);
    await tester.pumpAndSettle();

    await _openOptions(tester, 'network');
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-network')),
      findsOneWidget,
    );

    refresh.complete(const [
      ModuleAvailability(
        module: 'network',
        reason: ModuleUnavailableReason.noNetwork,
      ),
    ]);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(_optionsInspector(), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-network')),
      findsOneWidget,
    );
    expect(_modulesOf(tester).state.optionsModule, 'network');
    await _closeOptions(tester);
    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-availability-network@default')),
      findsOneWidget,
    );
    expect(find.text('No network interface detected'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-palette@default')),
      findsOneWidget,
    );
    _expectNoException(tester);
  });

  testWidgets('module catalog, order, and gears stay complete', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('module-row-apps@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-tray@default')),
      findsNothing,
    );
    expect(find.text('System tray'), findsNothing);

    final l10n = AppLocalizationsEn();
    for (final module in BarSettings.knownModules) {
      expect(
        find.text(moduleLabel(l10n, module)),
        findsWidgets,
        reason: 'missing label for $module',
      );
      expect(
        find.byKey(ValueKey<String>('module-row-$module@default')),
        findsOneWidget,
        reason: 'missing row for $module',
      );
      expect(
        find.byKey(ValueKey<String>('module-remove-$module@default')),
        findsOneWidget,
        reason: 'missing remove control for $module',
      );
      expect(
        find.byKey(ValueKey<String>('module-palette-chip-$module@default')),
        findsOneWidget,
        reason: 'missing palette chip for $module',
      );
      final gear = find.byKey(
        ValueKey<String>('module-options-$module@default'),
      );
      if (moduleHasOptions(module)) {
        expect(gear, findsOneWidget, reason: 'missing gear for $module');
      } else {
        expect(gear, findsNothing, reason: 'unexpected gear for $module');
      }
    }

    final groups = moduleGroups(const BarSettings(), const []);
    for (final entry in groups.entries) {
      var previous = double.negativeInfinity;
      for (final module in entry.value) {
        final y = tester
            .getTopLeft(
              find.byKey(ValueKey<String>('module-row-$module@default')),
            )
            .dy;
        expect(y, greaterThan(previous), reason: '${entry.key.wire} order');
        previous = y;
      }
    }
    _expectNoException(tester);
  });

  testWidgets('removed modules move to the palette and re-enable', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-network@default'),
    );
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(find.byType(ModuleOptionsPanel), findsOneWidget);

    await _closeOptions(tester);
    final remove = find.byKey(
      const ValueKey<String>('module-remove-network@default'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, isNot(contains('network')));
    expect(find.byType(ModuleOptionsPanel), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsNothing,
    );
    final chip = find.byKey(
      const ValueKey<String>('module-palette-chip-network@default'),
    );
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, contains('network'));
    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsOneWidget,
    );
    _expectNoException(tester);
  });

  testWidgets('gear and module remove activate from the keyboard', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-network@default'),
    );
    final gearAction = tester.widget<FocusableActionDetector>(
      find.descendant(of: gear, matching: find.byType(FocusableActionDetector)),
    );
    gearAction.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(ModuleOptionsPanel), findsOneWidget);
    expect(gearAction.focusNode!.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ModuleOptionsPanel), findsNothing);
    expect(gearAction.focusNode!.hasFocus, isTrue);

    final remove = find.byKey(
      const ValueKey<String>('module-remove-network@default'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    final removeAction = tester.widget<FocusableActionDetector>(
      find.descendant(
        of: remove,
        matching: find.byType(FocusableActionDetector),
      ),
    );
    removeAction.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(bloc.settings.modules, isNot(contains('network')));
  });

  testWidgets('an availability refresh keeps the row, gear, and inspector', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final refresh = Completer<List<ModuleAvailability>>();
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      availabilityProbe: () => const <ModuleAvailability>[],
      availabilityLoader: (_) => refresh.future,
    );
    await _openModules(tester);
    await tester.pumpAndSettle();

    final gear = find.byKey(
      const ValueKey<String>('module-options-clock@default'),
    );
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(find.byType(ModuleOptionsPanel), findsOneWidget);

    refresh.complete(const [
      ModuleAvailability(
        module: 'clock',
        reason: ModuleUnavailableReason.noBattery,
      ),
    ]);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(ModuleOptionsPanel), findsOneWidget);
    await _closeOptions(tester);
    expect(
      find.byKey(const ValueKey<String>('module-availability-clock@default')),
      findsOneWidget,
    );
    expect(find.text('No battery detected'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-row-clock@default')),
      findsOneWidget,
    );
  });

  testWidgets('keyboard drag handle reorders and changes zone', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final handle = find.byKey(
      const ValueKey<String>('module-drag-clock@default'),
    );
    await tester.scrollUntilVisible(handle, 120, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(handle);
    await tester.pump();

    final before = List<String>.of(bloc.settings.modules);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(
      bloc.settings.modules.indexOf('clock'),
      lessThan(before.indexOf('clock')),
    );

    await tester.tap(handle);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.settings.zoneFor('clock'), ModuleZone.center);
  });

  testWidgets('dragging near the page edge auto-scrolls to leading', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    final handle = find.byKey(
      const ValueKey<String>('module-drag-clock@default'),
    );
    await tester.scrollUntilVisible(handle, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    final scroll = _pageScroll(tester);
    final before = scroll.position.pixels;
    expect(before, greaterThan(0));

    final start = tester.getCenter(handle);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 60));
    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    await gesture.moveTo(Offset(viewport.center.dx, viewport.top + 12));
    await tester.pump(const Duration(milliseconds: 500));

    expect(scroll.position.pixels, lessThan(before));
    final leading = find.byKey(
      const ValueKey<String>('module-lane-leading@default'),
    );
    final leadingRect = tester.getRect(leading);
    expect(leadingRect.center.dx, inInclusiveRange(0, 900));
    expect(leadingRect.top, lessThan(600));

    final dropPoint = Offset(
      leadingRect.center.dx,
      (leadingRect.top + 6).clamp(8.0, 592.0),
    );
    await gesture.moveTo(dropPoint);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(bloc.settings.zoneFor('clock'), ModuleZone.leading);
    _expectNoException(tester);
  });

  testWidgets('modules page survives text scaling with unavailable rows', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      textScale: 2,
      availabilityProbe: () => const [
        ModuleAvailability(
          module: 'battery',
          reason: ModuleUnavailableReason.noBattery,
        ),
        ModuleAvailability(
          module: 'vram',
          reason: ModuleUnavailableReason.noVram,
        ),
        ModuleAvailability(
          module: 'temperature',
          reason: ModuleUnavailableReason.noTemperature,
        ),
        ModuleAvailability(
          module: 'disk',
          reason: ModuleUnavailableReason.noDisk,
        ),
        ModuleAvailability(
          module: 'network',
          reason: ModuleUnavailableReason.noNetwork,
        ),
        ModuleAvailability(
          module: 'keyboard_layout',
          reason: ModuleUnavailableReason.noKeyboardLayoutBackend,
        ),
      ],
    );
    await _openModules(tester);
    await tester.pumpAndSettle();

    final keyboardRow = find.byKey(
      const ValueKey<String>('module-row-keyboard_layout@default'),
    );
    await tester.scrollUntilVisible(
      keyboardRow,
      160,
      scrollable: _pageScrollable(),
    );
    await tester.pump();
    _expectNoException(tester);
    expect(find.text('No dedicated GPU memory detected'), findsOneWidget);
    expect(find.text('No temperature sensor detected'), findsOneWidget);
    expect(find.text('Configured disk path is unavailable'), findsOneWidget);
    expect(find.text('No network interface detected'), findsOneWidget);
    expect(find.text('No battery detected'), findsOneWidget);
    expect(
      find.text('No supported keyboard-layout backend detected'),
      findsOneWidget,
    );

    final gear = find.byKey(
      const ValueKey<String>('module-options-ram@default'),
    );
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(gear);
    await tester.pumpAndSettle();
    _expectNoException(tester);
  });

  testWidgets('meter sliders announce real units', (tester) async {
    final handle = tester.ensureSemantics();
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    Future<void> open(String module) => _openOptions(tester, module);

    await open('ram');
    expect(
      tester.getSemantics(find.byKey(const ValueKey('options-ram-warn'))).value,
      '85%',
    );
    await open('temperature');
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('options-temperature-warn')))
          .value,
      '80°C',
    );
    handle.dispose();
  });

  testWidgets('disk and network fields reset and reject invalid text', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600));
    await _openModules(tester);
    await tester.pumpAndSettle();

    Future<void> open(String module) => _openOptions(tester, module);

    await open('disk');
    final path = find.byKey(const ValueKey<String>('disk-path'));
    await tester.enterText(path, '/data');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bloc.settings.disk.path, '/data');

    final resetPath = find.byKey(const ValueKey<String>('reset-disk-path'));
    await tester.ensureVisible(resetPath);
    await tester.pumpAndSettle();
    await tester.tap(resetPath);
    await tester.pumpAndSettle();
    expect(bloc.settings.disk.path, '/');
    expect(_fieldText(tester, path), '/');

    await tester.enterText(path, 'relative');
    await tester.pump();
    expect(find.text('Use an absolute mount path'), findsOneWidget);
    expect(bloc.settings.disk.path, '/');
    _blur(tester);
    await tester.pumpAndSettle();
    expect(_fieldText(tester, path), '/');

    await open('network');
    final interface = find.byKey(const ValueKey<String>('network-interface'));
    await tester.enterText(interface, 'wlan0');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bloc.settings.network.interface, 'wlan0');
    final resetInterface = find.byKey(
      const ValueKey<String>('reset-network-interface'),
    );
    await tester.ensureVisible(resetInterface);
    await tester.pumpAndSettle();
    await tester.tap(resetInterface);
    await tester.pumpAndSettle();
    expect(bloc.settings.network.interface, isNull);

    await tester.enterText(interface, 'bad name!');
    await tester.pump();
    expect(find.text('Use a valid Linux interface name'), findsOneWidget);
    expect(bloc.settings.network.interface, isNull);
    _blur(tester);
    await tester.pumpAndSettle();
    expect(_fieldText(tester, interface), '');
  });

  testWidgets('every module option resets to its default', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    expect(find.text('Video memory'), findsWidgets);
    expect(find.text('Temperature'), findsWidgets);
    expect(find.text('Disk'), findsWidgets);
    expect(find.text('Keyboard layout'), findsWidgets);
    expect(find.text('Network'), findsWidgets);

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> openOptions(String module) => _openOptions(tester, module);

    Future<void> nudgeToMax(String sliderKey) async {
      await tester.ensureVisible(find.byKey(ValueKey<String>(sliderKey)));
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byKey(ValueKey<String>(sliderKey)));
      await tester.tapAt(Offset(rect.right - 2, rect.center.dy));
      await tester.pump();
      await settle();
    }

    Future<void> reset(String resetKey) async {
      await tester.ensureVisible(find.byKey(ValueKey<String>(resetKey)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey<String>(resetKey)));
      await tester.pump();
      await settle();
    }

    await openOptions('clock');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('clock-format-24h')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('clock-format-24h')));
    await tester.pump();
    await settle();
    expect(bloc.settings.clock.format, ClockFormat.hour24);
    await reset('reset-clock-format');
    expect(bloc.settings.clock.format, const ClockOptions().format);

    await openOptions('cpu');
    await nudgeToMax('options-cpu-warn');
    await reset('reset-cpu-warn');
    expect(bloc.settings.cpu.warn, const CpuOptions().warn);
    await reset('reset-cpu-critical');
    expect(bloc.settings.cpu.critical, const CpuOptions().critical);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('cpu-load-average')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('cpu-load-average')));
    await tester.pump();
    await settle();
    expect(bloc.settings.cpu.showLoadAverage, isFalse);
    await reset('reset-cpu-load-average');
    expect(bloc.settings.cpu.showLoadAverage, isTrue);

    await openOptions('ram');
    await nudgeToMax('options-ram-warn');
    await reset('reset-ram-warn');
    expect(bloc.settings.ram.warn, const RamOptions().warn);
    await reset('reset-ram-critical');
    expect(bloc.settings.ram.critical, const RamOptions().critical);
    expect(
      find.byKey(const ValueKey<String>('ram-meter-caption-device')),
      findsNothing,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('ram-meter-caption-custom')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('ram-meter-caption-custom')),
    );
    await tester.pump();
    await settle();
    expect(bloc.settings.ram.captionSource, MeterCaptionSource.custom);
    await reset('reset-ram-meter-caption');
    expect(bloc.settings.ram.captionSource, MeterCaptionSource.generic);

    await openOptions('temperature');
    await nudgeToMax('options-temperature-warn');
    await reset('reset-temperature-warn');
    expect(bloc.settings.temperature.warn, const TemperatureOptions().warn);
    await reset('reset-temperature-critical');
    expect(
      bloc.settings.temperature.critical,
      const TemperatureOptions().critical,
    );
    expect(
      find.byKey(const ValueKey<String>('temperature-meter-caption-device')),
      findsNothing,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('temperature-meter-caption-custom')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('temperature-meter-caption-custom')),
    );
    await tester.pump();
    await settle();
    expect(bloc.settings.temperature.captionSource, MeterCaptionSource.custom);
    await reset('reset-temperature-meter-caption');
    expect(bloc.settings.temperature.captionSource, MeterCaptionSource.generic);

    await openOptions('disk');
    final pathField = find.byKey(const ValueKey<String>('disk-path'));
    await tester.ensureVisible(pathField);
    await tester.pumpAndSettle();
    await tester.enterText(pathField, '/data');
    await tester.pump();
    await settle();
    expect(bloc.settings.disk.path, '/data');
    await nudgeToMax('options-disk-warn');
    await reset('reset-disk-warn');
    expect(bloc.settings.disk.warn, const DiskOptions().warn);
    await reset('reset-disk-critical');
    expect(bloc.settings.disk.critical, const DiskOptions().critical);

    await openOptions('network');
    final interfaceField = find.byKey(
      const ValueKey<String>('network-interface'),
    );
    await tester.ensureVisible(interfaceField);
    await tester.pumpAndSettle();
    await tester.enterText(interfaceField, 'wlan0');
    await tester.pump();
    await settle();
    expect(bloc.settings.network.interface, 'wlan0');
    final ratesToggle = find.byKey(
      const ValueKey<String>('network-show-rates'),
    );
    await tester.ensureVisible(ratesToggle);
    await tester.pumpAndSettle();
    await tester.tap(ratesToggle);
    await tester.pump();
    await settle();
    expect(bloc.settings.network.showRates, isFalse);
    await reset('reset-network-show-rates');
    expect(bloc.settings.network.showRates, isTrue);
    await tester.enterText(interfaceField, '');
    await tester.pump();
    await settle();
    expect(bloc.settings.network.interface, isNull);

    await openOptions('vram');
    await nudgeToMax('options-vram-warn');
    await reset('reset-vram-warn');
    expect(bloc.settings.vram.warn, const VramOptions().warn);
    await reset('reset-vram-critical');
    expect(bloc.settings.vram.critical, const VramOptions().critical);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('vram-meter-caption-device')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('vram-meter-caption-device')),
    );
    await tester.pump();
    await settle();
    expect(bloc.settings.vram.captionSource, MeterCaptionSource.device);
    await reset('reset-vram-meter-caption');
    expect(bloc.settings.vram.captionSource, MeterCaptionSource.generic);

    await openOptions('battery');
    await nudgeToMax('options-battery-warn');
    await reset('reset-battery-warn');
    expect(bloc.settings.battery.warn, const BatteryOptions().warn);
    await reset('reset-battery-critical');
    expect(bloc.settings.battery.critical, const BatteryOptions().critical);

    await openOptions('gpu');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('gpu-meter-caption-device')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('gpu-meter-caption-device')),
    );
    await tester.pump();
    await settle();
    expect(bloc.settings.gpu.captionSource, MeterCaptionSource.device);
    await reset('reset-gpu-meter-caption');
    expect(bloc.settings.gpu.captionSource, const GpuOptions().captionSource);

    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.clock.format, const ClockOptions().format);
    expect(decoded.cpu.warn, const CpuOptions().warn);
    expect(decoded.cpu.critical, const CpuOptions().critical);
    expect(decoded.ram.warn, const RamOptions().warn);
    expect(decoded.ram.critical, const RamOptions().critical);
    expect(decoded.temperature.warn, const TemperatureOptions().warn);
    expect(decoded.temperature.critical, const TemperatureOptions().critical);
    expect(decoded.disk.path, '/data');
    expect(decoded.disk.warn, const DiskOptions().warn);
    expect(decoded.disk.critical, const DiskOptions().critical);
    expect(decoded.network.interface, isNull);
    expect(decoded.network.showRates, isTrue);
    expect(decoded.vram.warn, const VramOptions().warn);
    expect(decoded.vram.critical, const VramOptions().critical);
    expect(decoded.battery.warn, const BatteryOptions().warn);
    expect(decoded.battery.critical, const BatteryOptions().critical);
    expect(decoded.gpu.captionSource, const GpuOptions().captionSource);

    await _closeOptions(tester);
    await tester.tap(find.bySemanticsLabel('Language'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('language-zh')));
    await tester.pump();
    await settle();
    expect(bloc.settings.locale, 'zh');
    await reset('reset-locale');
    expect(bloc.settings.locale, isNull);
    expect(BarSettings.decode(file.readAsStringSync()).locale, isNull);
  });

  testWidgets('meter thresholds keep one step at the slider ends', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> openOptions(String module) => _openOptions(tester, module);

    Future<void> tapEdge(String sliderKey, {required bool right}) async {
      final slider = find.byKey(ValueKey<String>(sliderKey));
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final rect = tester.getRect(slider);
      // Drive the endpoint itself, not a point safely inside it. This is the
      // boundary that used to collapse warn == critical.
      await tester.tapAt(
        Offset(right ? rect.right - 0.001 : rect.left + 0.001, rect.center.dy),
      );
      await tester.pump();
      await settle();
    }

    Future<void> reset(String resetKey) async {
      final button = find.byKey(ValueKey<String>(resetKey));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      await settle();
    }

    for (final module in [
      'cpu',
      'gpu',
      'disk',
      'ram',
      'vram',
      'temperature',
      'battery',
    ]) {
      bool ordered(BarSettings decoded) => switch (module) {
        'cpu' => decoded.cpu.warn < decoded.cpu.critical,
        'gpu' => decoded.gpu.warn < decoded.gpu.critical,
        'disk' => decoded.disk.warn < decoded.disk.critical,
        'ram' => decoded.ram.warn < decoded.ram.critical,
        'vram' => decoded.vram.warn < decoded.vram.critical,
        'battery' => decoded.battery.warn > decoded.battery.critical,
        _ => decoded.temperature.warn < decoded.temperature.critical,
      };

      await openOptions(module);
      await tapEdge('options-$module-warn', right: true);
      var decoded = BarSettings.decode(file.readAsStringSync());
      switch (module) {
        case 'cpu':
          expect(decoded.cpu.warn, closeTo(0.99, 1e-9));
          expect(decoded.cpu.critical, closeTo(1.0, 1e-9));
        case 'gpu':
          expect(decoded.gpu.warn, closeTo(0.99, 1e-9));
          expect(decoded.gpu.critical, closeTo(1.0, 1e-9));
        case 'disk':
          expect(decoded.disk.warn, closeTo(0.99, 1e-9));
          expect(decoded.disk.critical, closeTo(1.0, 1e-9));
        case 'ram':
          expect(decoded.ram.warn, closeTo(0.99, 1e-9));
          expect(decoded.ram.critical, closeTo(1.0, 1e-9));
        case 'vram':
          expect(decoded.vram.warn, closeTo(0.99, 1e-9));
          expect(decoded.vram.critical, closeTo(1.0, 1e-9));
        case 'temperature':
          expect(decoded.temperature.warn, 149);
          expect(decoded.temperature.critical, 150);
        case 'battery':
          expect(decoded.battery.warn, 100);
          expect(decoded.battery.critical, 10);
      }
      expect(ordered(decoded), isTrue);

      // Reset the neighbor while warning is pinned at its maximum.
      await reset('reset-$module-critical');
      decoded = BarSettings.decode(file.readAsStringSync());
      expect(ordered(decoded), isTrue);

      await tapEdge('options-$module-critical', right: false);
      decoded = BarSettings.decode(file.readAsStringSync());
      switch (module) {
        case 'cpu':
          expect(decoded.cpu.warn, 0);
          expect(decoded.cpu.critical, closeTo(0.01, 1e-9));
        case 'gpu':
          expect(decoded.gpu.warn, 0);
          expect(decoded.gpu.critical, closeTo(0.01, 1e-9));
        case 'disk':
          expect(decoded.disk.warn, 0);
          expect(decoded.disk.critical, closeTo(0.01, 1e-9));
        case 'ram':
          expect(decoded.ram.warn, 0);
          expect(decoded.ram.critical, closeTo(0.01, 1e-9));
        case 'vram':
          expect(decoded.vram.warn, 0);
          expect(decoded.vram.critical, closeTo(0.01, 1e-9));
        case 'temperature':
          expect(decoded.temperature.warn, 0);
          expect(decoded.temperature.critical, 1);
        case 'battery':
          expect(decoded.battery.warn, 100);
          expect(decoded.battery.critical, 1);
      }
      expect(ordered(decoded), isTrue);

      // Reset warning while critical is pinned at its minimum.
      await reset('reset-$module-warn');
      decoded = BarSettings.decode(file.readAsStringSync());
      expect(ordered(decoded), isTrue);
    }
  });

  testWidgets('displays page writes placement and output selection', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    await tester.tap(find.bySemanticsLabel('Displays'));
    await tester.pump();
    expect(find.text('eDP-1  1920×1080'), findsOneWidget);
    expect(find.text('HDMI-A-1  2560×1440'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('side-bottom')));
    await tester.pumpAndSettle();
    final outputs = File('${directory.path}/outputs.conf');
    expect(outputs.existsSync(), isFalse);
    var decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.barsDefined, isTrue);
    expect(decoded.bars.single.id, 'default');
    expect(decoded.bars.single.side, SystemBarSide.bottom);

    await tester.tap(find.byKey(const ValueKey<String>('output-eDP-1')));
    await tester.pumpAndSettle();
    decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.bars.single.connectors, const <String>['HDMI-A-1']);

    await tester.tap(find.byKey(const ValueKey<String>('output-eDP-1')));
    await tester.pumpAndSettle();
    decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.bars.single.connectors, isEmpty);
    expect(outputs.existsSync(), isFalse);
  });

  testWidgets('an unplugged connector never collapses to all outputs', (
    tester,
  ) async {
    final outputs = File('${directory.path}/outputs.conf')
      ..writeAsStringSync('system_bar=top,32,eDP-1,HDMI-A-1\n');
    final bloc = await _bloc(
      file,
      layerShell: _FakeLayerShell(
        reported: const <LayerOutput>[
          LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
        ],
      ),
    );
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Displays'));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('output-eDP-1')));
    await tester.pumpAndSettle();
    final decoded = BarSettings.decode(file.readAsStringSync());
    final bar = decoded.bars.single;
    expect(bar.connectors, ['HDMI-A-1']);
    expect(bar.hosts('eDP-1'), isFalse);
    expect(bar.hosts('HDMI-A-1'), isTrue);
    // outputs.conf is legacy input only once bars exist.
    expect(
      outputs.readAsStringSync(),
      contains('system_bar=top,32,eDP-1,HDMI-A-1'),
    );
  });

  test(
    'an external outputs change reloads unless a draft owns the page',
    () async {
      final bloc = await _bloc(file);
      addTearDown(bloc.close);
      final outputs = File('${directory.path}/outputs.conf')
        ..writeAsStringSync('system_bar=bottom,40\n');
      bloc.add(const SettingsAppOutputsChanged());
      final reloaded = await bloc.stream.firstWhere(
        (state) => state.outputs.side == SystemBarSide.bottom,
      );
      expect(reloaded.outputs.thickness, 40);

      bloc.add(
        const SettingsAppOutputsPreviewed(
          OutputsConfig(
            side: SystemBarSide.left,
            thickness: 80,
            connectors: ['eDP-1'],
          ),
        ),
      );
      await bloc.stream.firstWhere(
        (state) => state.outputs.side == SystemBarSide.left,
      );
      outputs.writeAsStringSync('system_bar=right,60\n');
      bloc.add(const SettingsAppOutputsChanged());
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bloc.outputs.side, SystemBarSide.left);
      expect(bloc.outputs.thickness, 80);
    },
  );

  test('a valid outputs document loads without a diagnostic', () async {
    final outputs = File('${directory.path}/outputs.conf')
      ..writeAsStringSync('system_bar=bottom,40\n');
    final bloc = await _bloc(file);
    addTearDown(bloc.close);

    expect(outputs.readAsStringSync(), contains('bottom'));
    expect(bloc.outputs.side, SystemBarSide.bottom);
    expect(bloc.outputs.thickness, 40);
    expect(bloc.outputsError, isNull);
  });

  test('a missing outputs document is a fresh install, not an error', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);

    expect(File('${directory.path}/outputs.conf').existsSync(), isFalse);
    expect(bloc.outputs, const OutputsConfig());
    expect(bloc.outputsError, isNull);
  });

  test('the comment-only outputs seed means defaults, not an error', () async {
    File('${directory.path}/outputs.conf')
        .writeAsStringSync('# Trickster output configuration\n');
    final bloc = await _bloc(file);
    addTearDown(bloc.close);

    expect(bloc.outputs, const OutputsConfig());
    expect(bloc.outputsError, isNull);
  });

  test(
    'a torn outputs document surfaces the default-placement fallback',
    () async {
      File('${directory.path}/outputs.conf')
          .writeAsStringSync('system_bar=nonsense\n');
      final bloc = await _bloc(file);
      addTearDown(bloc.close);

      expect(bloc.outputs, const OutputsConfig());
      expect(bloc.outputsError, contains('outputs.conf'));
      expect(bloc.outputsError, contains('default placement'));
    },
  );

  test(
    'a torn outputs document with a good snapshot loads the snapshot',
    () async {
      final outputs = File('${directory.path}/outputs.conf')
        ..writeAsStringSync('system_bar=nonsense\n');
      File('${outputs.path}.prev').writeAsStringSync('system_bar=bottom,40\n');
      final bloc = await _bloc(file);
      addTearDown(bloc.close);

      expect(bloc.outputs.side, SystemBarSide.bottom);
      expect(bloc.outputs.thickness, 40);
      expect(bloc.outputsError, isNull);
    },
  );

  test('an external outputs change surfaces a malformed document', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    expect(bloc.outputsError, isNull);

    File('${directory.path}/outputs.conf')
        .writeAsStringSync('system_bar=bogus\n');
    bloc.add(const SettingsAppOutputsChanged());
    final failed = await bloc.stream.firstWhere(
      (state) => state.outputsError != null,
    );
    expect(failed.outputsError, contains('default placement'));
    expect(failed.outputs, const OutputsConfig());
  });

  testWidgets('drag previews lane drops and clears over a grouping row', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    final handle = find.byKey(
      const ValueKey<String>('module-drag-media@default'),
    );
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 60));

    final preview = find.byKey(const ValueKey<String>('module-drop-preview'));
    final lane = find.byKey(
      const ValueKey<String>('module-lane-trailing@default'),
    );
    final laneRect = tester.getRect(lane);
    await gesture.moveTo(Offset(laneRect.center.dx, laneRect.bottom - 6));
    await tester.pump(const Duration(milliseconds: 60));
    expect(preview, findsOneWidget);

    final cpu = find.byKey(const ValueKey<String>('module-row-cpu@default'));
    await gesture.moveTo(tester.getCenter(cpu));
    await tester.pump(const Duration(milliseconds: 60));
    expect(preview, findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the first drag shows the proxy at segment width', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    final handle = find.byKey(
      const ValueKey<String>('module-drag-clock@default'),
    );
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 60));

    final feedback = find.byKey(const ValueKey<String>('module-drag-feedback'));
    expect(feedback, findsOneWidget);
    expect(tester.getSize(feedback).width, greaterThan(300));

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('mouse drag from the row body moves across zones', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    final row = find.byKey(const ValueKey<String>('module-row-clock@default'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(row),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 60));
    final lane = find.byKey(
      const ValueKey<String>('module-lane-leading@default'),
    );
    for (var step = 0; step < 80; step++) {
      final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
      final rect = tester.getRect(lane);
      if (rect.top > viewport.top + 16) {
        break;
      }
      await gesture.moveTo(Offset(viewport.center.dx, viewport.top + 12));
      await tester.pump(const Duration(milliseconds: 60));
    }
    final laneRect = tester.getRect(lane);
    await gesture.moveTo(Offset(laneRect.center.dx, laneRect.top + 8));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.zoneFor('clock'), ModuleZone.leading);
  });

  testWidgets('dragging previews the landing slot before release', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    final before = List<String>.of(bloc.settings.modules);
    final handle = find.byKey(
      const ValueKey<String>('module-drag-clock@default'),
    );
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 60));
    final lane = find.byKey(
      const ValueKey<String>('module-lane-center@default'),
    );
    for (var step = 0; step < 80; step++) {
      final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
      final rect = tester.getRect(lane);
      if (rect.top > viewport.top + 80) {
        break;
      }
      await gesture.moveTo(Offset(viewport.center.dx, viewport.top + 12));
      await tester.pump(const Duration(milliseconds: 60));
    }
    final laneRect = tester.getRect(lane);
    await gesture.moveTo(Offset(laneRect.center.dx, laneRect.top + 8));
    await tester.pump(const Duration(milliseconds: 60));

    // The lifted row leaves its slot and the landing slot previews.
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey<String>('module-row-clock@default')),
          )
          .height,
      0,
    );
    expect(
      find.byKey(const ValueKey<String>('module-drop-preview')),
      findsOneWidget,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('module-drop-preview')),
      findsNothing,
    );
    expect(
      bloc.settings.modules.indexOf('clock'),
      lessThan(before.indexOf('clock')),
    );
  });

  testWidgets('absent hardware keeps rows visible with availability notes', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      availabilityProbe: () => const [
        ModuleAvailability(
          module: 'battery',
          reason: ModuleUnavailableReason.noBattery,
        ),
        ModuleAvailability(
          module: 'gpu',
          reason: ModuleUnavailableReason.noGpu,
        ),
        ModuleAvailability(
          module: 'vram',
          reason: ModuleUnavailableReason.noVram,
        ),
        ModuleAvailability(
          module: 'keyboard_layout',
          reason: ModuleUnavailableReason.noKeyboardLayoutBackend,
        ),
      ],
    );
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    for (final module in ['battery', 'gpu', 'vram', 'keyboard_layout']) {
      expect(
        find.byKey(ValueKey<String>('module-row-$module@default')),
        findsOneWidget,
        reason: 'row $module stays visible when unavailable',
      );
      expect(
        find.byKey(ValueKey<String>('module-availability-$module@default')),
        findsOneWidget,
        reason: 'availability badge for $module',
      );
    }
    expect(find.text('No battery detected'), findsOneWidget);
    expect(find.text('No GPU usage source detected'), findsOneWidget);
    expect(find.text('No dedicated GPU memory detected'), findsOneWidget);
    expect(
      find.text('No supported keyboard-layout backend detected'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-remove-battery@default')),
      findsOneWidget,
    );
  });

  testWidgets('a removed module stays in the palette and re-adds on tap', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();

    final remove = find.byKey(
      const ValueKey<String>('module-remove-network@default'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, isNot(contains('network')));
    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-palette@default')),
      findsOneWidget,
    );
    final chip = find.byKey(
      const ValueKey<String>('module-palette-chip-network@default'),
    );
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(chip, findsOneWidget);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, contains('network'));
    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsOneWidget,
    );
    _expectNoException(tester);
  });

  testWidgets(
    'unavailable modules remove and re-add through the palette without duplicate rows',
    (tester) async {
      final bloc = await _bloc(file);
      addTearDown(bloc.close);
      await _pump(
        tester,
        bloc,
        availabilityProbe: () => const [
          ModuleAvailability(
            module: 'battery',
            reason: ModuleUnavailableReason.noBattery,
          ),
          ModuleAvailability(
            module: 'brightness',
            reason: ModuleUnavailableReason.noBacklight,
          ),
        ],
      );
      await _openModules(tester);
      await tester.pumpAndSettle();

      for (final (module, reason) in [
        ('battery', 'No battery detected'),
        ('brightness', 'No backlight detected'),
      ]) {
        final remove = find.byKey(
          ValueKey<String>('module-remove-$module@default'),
        );
        await tester.scrollUntilVisible(
          remove,
          160,
          scrollable: _pageScrollable(),
        );
        await tester.pumpAndSettle();
        expect(remove, findsOneWidget);
        expect(find.text(reason), findsOneWidget);

        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(bloc.settings.modules, isNot(contains(module)));
        expect(
          find.byKey(ValueKey<String>('module-row-$module@default')),
          findsNothing,
        );
        final chip = find.byKey(
          ValueKey<String>('module-palette-chip-$module@default'),
        );
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        expect(chip, findsOneWidget);

        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(bloc.settings.modules, contains(module));
        expect(
          find.byKey(ValueKey<String>('module-row-$module@default')),
          findsOneWidget,
        );
        expect(find.text(reason), findsOneWidget);
      }
      _expectNoException(tester);
    },
  );

  testWidgets('an availability refresh keeps a removed module in the palette', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final refresh = Completer<List<ModuleAvailability>>();
    await _pump(
      tester,
      bloc,
      availabilityProbe: () => const <ModuleAvailability>[],
      availabilityLoader: (_) => refresh.future,
    );
    await _openModules(tester);
    await tester.pumpAndSettle();

    final remove = find.byKey(
      const ValueKey<String>('module-remove-network@default'),
    );
    await tester.scrollUntilVisible(remove, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, isNot(contains('network')));

    refresh.complete(const [
      ModuleAvailability(
        module: 'network',
        reason: ModuleUnavailableReason.noNetwork,
      ),
    ]);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('module-row-network@default')),
      findsNothing,
    );
    final chip = find.byKey(
      const ValueKey<String>('module-palette-chip-network@default'),
    );
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, contains('network'));
    expect(find.text('No network interface detected'), findsOneWidget);
    _expectNoException(tester);
  });

  testWidgets('a corrected disk path re-probes while the row stays in place', (
    tester,
  ) async {
    final missing = '${directory.path}/missing-mount';
    file.writeAsStringSync(
      BarSettings(revision: 2, disk: DiskOptions(path: missing)).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      availabilityProbe: () => [
        if (!hasDiskMount(bloc.settings.disk.path))
          const ModuleAvailability(
            module: 'disk',
            reason: ModuleUnavailableReason.noDisk,
          ),
      ],
    );
    await _openModules(tester);
    await tester.pumpAndSettle();
    final row = find.byKey(
      const ValueKey<String>('module-row-disk@default'),
    );
    await tester.scrollUntilVisible(row, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(find.text('Configured disk path is unavailable'), findsOneWidget);

    // Unavailable rows keep their gear, so the path can be fixed in place.
    await _openOptions(tester, 'disk');
    final path = find.byKey(const ValueKey<String>('disk-path'));
    await tester.enterText(path, directory.path);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(bloc.settings.disk.path, directory.path);
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-disk')),
      findsOneWidget,
    );
    await _closeOptions(tester);
    expect(row, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-availability-disk@default')),
      findsNothing,
    );
    expect(find.text('Configured disk path is unavailable'), findsNothing);
    await DebouncedSaver.flushFor(bloc);
    await bloc.settled;
    _expectNoException(tester);
  });

  testWidgets('removed unavailable modules stay in the palette at real surfaces', (
    tester,
  ) async {
    for (final size in const [
      Size(900, 600),
      Size(1280, 800),
      Size(1920, 1080),
    ]) {
      file.writeAsStringSync(const BarSettings(revision:2).encode());
      final bloc = await _bloc(file);
      addTearDown(bloc.close);
      await _pump(
        tester,
        bloc,
        size: size,
        availabilityProbe: () => const [
          ModuleAvailability(
            module: 'battery',
            reason: ModuleUnavailableReason.noBattery,
          ),
          ModuleAvailability(
            module: 'brightness',
            reason: ModuleUnavailableReason.noBacklight,
          ),
        ],
      );
      await _openModules(tester);
      await tester.pumpAndSettle();

      for (final module in ['battery', 'brightness']) {
        final remove = find.byKey(
          ValueKey<String>('module-remove-$module@default'),
        );
        await tester.scrollUntilVisible(
          remove,
          160,
          scrollable: _pageScrollable(),
        );
        await tester.ensureVisible(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(bloc.settings.modules, isNot(contains(module)));
      }

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('module-palette@default')),
        160,
        scrollable: _pageScrollable(),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('module-palette-chip-battery@default')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('module-palette-chip-brightness@default'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('module-row-battery@default')),
        findsNothing,
      );
      expect(tester.getSize(find.byType(SettingsHome)), size);
      _expectNoException(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('legacy tray module shows as one Apps row', (tester) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["clock", "tray"], '
      '"module_placement": {"tray": "center"}}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();

    expect(bloc.settings.modules, ['clock', 'apps']);
    expect(bloc.settings.zoneFor('apps'), ModuleZone.center);
    expect(
      find.byKey(const ValueKey<String>('module-row-apps@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-tray@default')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-remove-apps@default')),
      findsOneWidget,
    );
    expect(find.text('System tray'), findsNothing);

    final remove = find.byKey(
      const ValueKey<String>('module-remove-apps@default'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.modules, ['clock']);
    expect(decoded.includes('tray'), isFalse);
    expect(
      find.byKey(const ValueKey<String>('module-row-apps@default')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-palette-chip-apps@default')),
      findsOneWidget,
    );
  });

  testWidgets('duplicate and unknown modules never multiply rows', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["clock", "forecast", "clock", "cpu"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('module-row-clock@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-cpu@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-forecast@default')),
      findsNothing,
    );
    expect(bloc.settings.modules, ['clock', 'forecast', 'cpu']);
  });

  testWidgets('lanes group modules by placement zone', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    final leading = find.byKey(
      const ValueKey<String>('module-lane-leading@default'),
    );
    final center = find.byKey(
      const ValueKey<String>('module-lane-center@default'),
    );
    expect(leading, findsOneWidget);
    expect(center, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-lane-trailing@default')),
      findsOneWidget,
    );

    final appsY = tester
        .getCenter(
          find.byKey(const ValueKey<String>('module-row-apps@default')),
        )
        .dy;
    final workspacesY = tester
        .getCenter(
          find.byKey(const ValueKey<String>('module-row-workspaces@default')),
        )
        .dy;
    final mediaY = tester
        .getCenter(
          find.byKey(const ValueKey<String>('module-row-media@default')),
        )
        .dy;
    expect(appsY, lessThan(workspacesY));
    expect(workspacesY, lessThan(mediaY));

    // Dragging Apps into the center lane changes its placement.
    await _dragModuleToLane(
      tester,
      'apps',
      'module-lane-center@default',
      alignment: Alignment.topCenter,
    );
    expect(bloc.settings.zoneFor('apps'), ModuleZone.center);

    // Removing a module turns it into a dim palette chip.
    final remove = find.byKey(
      const ValueKey<String>('module-remove-gpu@default'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final palette = find.byKey(
      const ValueKey<String>('module-palette@default'),
    );
    expect(palette, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('module-palette-chip-gpu@default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('module-row-gpu@default')),
      findsNothing,
    );
  });

  testWidgets('dropping at the lane bottom appends', (tester) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    // The empty leading zone carries the hint; populated zones do not.
    expect(find.text('Drop a module here'), findsWidgets);

    await _dragModuleToLane(
      tester,
      'workspaces',
      'module-lane-trailing@default',
      alignment: const Alignment(0, 0.99),
    );
    expect(bloc.settings.zoneFor('workspaces'), ModuleZone.trailing);
    expect(bloc.settings.modules.last, 'workspaces');
  });

  testWidgets('a hidden module never shifts the drop index', (tester) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["battery", "cpu", "gpu"]}',
    );
    final bloc = await _bloc(file);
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
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    // Battery is hidden in the unavailable segment; cpu is the first visible
    // trailing row. Dropping at the lane bottom must append after gpu, not
    // land one row early because battery still sits in the document.
    await _dragModuleToLane(
      tester,
      'cpu',
      'module-lane-trailing@default',
      alignment: const Alignment(0, 0.99),
    );
    expect(
      bloc.settings.modules.indexOf('cpu'),
      greaterThan(bloc.settings.modules.indexOf('gpu')),
    );
  });

  testWidgets('a palette module drags to the end of trailing', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();
    expect(bloc.settings.modules, isNot(contains('gpu')));

    await _dragModuleToLane(
      tester,
      'gpu',
      'module-lane-trailing@default',
      alignment: const Alignment(0, 0.99),
      sourceKey: 'module-palette-chip-gpu@default',
    );
    expect(bloc.settings.modules, contains('gpu'));
    expect(bloc.settings.modules.last, 'gpu');
    expect(bloc.settings.zoneFor('gpu'), ModuleZone.trailing);
  });

  testWidgets('a module appends to the end of its own zone', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    // Trailing holds media, cpu, gpu, battery, clock, opencode; media goes
    // last.
    await _dragModuleToLane(
      tester,
      'media',
      'module-lane-trailing@default',
      alignment: const Alignment(0, 0.99),
    );
    expect(bloc.settings.zoneFor('media'), ModuleZone.trailing);
    expect(bloc.settings.modules.last, 'media');
  });

  testWidgets('the shared palette is visible and accepts a drag to remove', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('module-palette@default')),
      findsOneWidget,
    );
    expect(find.text('Drop a module here'), findsWidgets);

    // Dragging the battery row onto the shared palette removes it.
    await _dragModuleTo(
      tester,
      'battery',
      find.byKey(const ValueKey<String>('module-palette@default')),
    );
    expect(bloc.settings.modules, isNot(contains('battery')));
    expect(
      find.byKey(const ValueKey<String>('module-row-battery@default')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('module-palette-chip-battery@default')),
      findsOneWidget,
    );
  });

  testWidgets('a palette module drags out to a zone', (tester) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();
    expect(bloc.settings.modules, isNot(contains('gpu')));

    await _dragModuleTo(
      tester,
      'gpu',
      find.byKey(const ValueKey<String>('module-lane-leading@default')),
      sourceKey: 'module-palette-chip-gpu@default',
    );
    expect(bloc.settings.modules, contains('gpu'));
    expect(bloc.settings.zoneFor('gpu'), ModuleZone.leading);
  });

  testWidgets('a palette module dropped on the page header stays disabled', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, isNot(contains('gpu')));

    // The reset button sits in the page header and is not a placement segment.
    await _dragModuleTo(
      tester,
      'gpu',
      find.byKey(const ValueKey<String>('reset-modules@default')),
      sourceKey: 'module-palette-chip-gpu@default',
    );
    expect(bloc.settings.modules, isNot(contains('gpu')));
    expect(bloc.settings.zoneFor('gpu'), ModuleZone.trailing);
    expect(_modulesOf(tester).state.previewZone, isNull);
    await DebouncedSaver.flushFor(bloc);
    await bloc.settled;
  });

  testWidgets('a palette module dropped inside a zone enables it', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"revision": 1, "modules": ["workspaces", "cpu", "battery"]}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await _openModules(tester);
    await tester.pumpAndSettle();
    expect(bloc.settings.modules, isNot(contains('gpu')));

    await _dragModuleTo(
      tester,
      'gpu',
      find.byKey(const ValueKey<String>('module-lane-leading@default')),
      sourceKey: 'module-palette-chip-gpu@default',
    );
    expect(bloc.settings.modules, contains('gpu'));
    expect(bloc.settings.zoneFor('gpu'), ModuleZone.leading);
    expect(_modulesOf(tester).state.previewZone, isNull);
    await DebouncedSaver.flushFor(bloc);
    await bloc.settled;
  });

  testWidgets('appearance resets restore the accent defaults', (tester) async {
    file.writeAsStringSync(
      '{"revision": 1, "accent_source": "wallpaper", '
      '"accent_wallpaper_pick": "#2050E0"}',
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> reset(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey<String>(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey<String>(key)));
      await tester.pump();
      await settle();
    }

    expect(bloc.settings.accentWallpaperPick, '#2050E0');
    await reset('reset-wallpaper-pick');
    expect(bloc.settings.accentWallpaperPick, isNull);

    await reset('reset-accent-source');
    expect(bloc.settings.accentSource, AccentSource.custom);

    final preset = ValueKey<String>(
      'accent-preset-${formatOpaqueColorHex(const Color(0xff8ab4ff))}',
    );
    await tester.ensureVisible(find.byKey(preset));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(preset));
    await settle();
    expect(bloc.settings.accent, const Color(0xff8ab4ff));
    await reset('reset-accent');
    expect(bloc.settings.accent, isNull);

    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.accent, isNull);
    expect(decoded.accentSource, AccentSource.custom);
    expect(decoded.accentWallpaperPick, isNull);
  });

  testWidgets('module resets restore order and placement', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> reset(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey<String>(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey<String>(key)));
      await tester.pump();
      await settle();
    }

    await _dragModuleToLane(
      tester,
      'clock',
      'module-lane-leading@default',
      alignment: Alignment.topCenter,
    );
    await _dragModuleToLane(
      tester,
      'apps',
      'module-lane-center@default',
      alignment: Alignment.topCenter,
    );
    expect(bloc.settings.modules, isNot(BarSettings.knownModules));
    expect(bloc.settings.zoneFor('apps'), ModuleZone.center);

    await reset('reset-modules@default');
    expect(bloc.settings.modules, BarSettings.knownModules);
    expect(bloc.settings.zoneFor('apps'), ModuleZone.leading);

    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.modules, BarSettings.knownModules);
    expect(decoded.modulePlacement, isEmpty);
  });

  testWidgets('display resets restore edge, thickness, and outputs', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Displays'));
    await tester.pump();

    final outputs = File('${directory.path}/outputs.conf');
    Future<BarDefinition> bar() async =>
        BarSettings.decode(file.readAsStringSync()).bars.single;
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('side-bottom')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('side-bottom')));
    await tester.pumpAndSettle();
    expect((await bar()).side, SystemBarSide.bottom);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('reset-side')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('reset-side')));
    await tester.pumpAndSettle();
    expect((await bar()).side, SystemBarSide.top);

    final slider = find.byKey(const ValueKey<String>('thickness-slider'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.right - 2, rect.center.dy));
    await tester.pumpAndSettle();
    expect((await bar()).thickness, isNot(32));

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('reset-thickness')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('reset-thickness')));
    await tester.pumpAndSettle();
    expect((await bar()).thickness, 32);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('output-eDP-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('output-eDP-1')));
    await tester.pumpAndSettle();
    expect((await bar()).connectors, contains('HDMI-A-1'));

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('reset-outputs')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('reset-outputs')));
    await tester.pumpAndSettle();
    expect((await bar()).connectors, isEmpty);
    expect(outputs.existsSync(), isFalse);
  });

  testWidgets('each orientation keeps its own thickness', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Displays'));
    await tester.pump();

    await tester.ensureVisible(find.byKey(const ValueKey<String>('side-left')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('side-left')));
    await tester.pumpAndSettle();
    var bar = BarSettings.decode(file.readAsStringSync()).bars.single;
    expect(bar.side, SystemBarSide.left);
    expect(bar.thickness, 72);
    expect(
      tester
          .widget<SettingsSlider>(
            find.byKey(const ValueKey<String>('thickness-slider')),
          )
          .min,
      72,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('side-bottom')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('side-bottom')));
    await tester.pumpAndSettle();
    bar = BarSettings.decode(file.readAsStringSync()).bars.single;
    expect(bar.side, SystemBarSide.bottom);
    expect(bar.thickness, 32);
  });

  testWidgets('module gears round-trip typed options', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, workspaceNames: () async => ['1', '2', 'web']);
    await tester.tap(find.bySemanticsLabel('Modules'));
    await tester.pump();

    Future<void> openOptions(String module) => _openOptions(tester, module);

    await openOptions('clock');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('clock-format-24h')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('clock-format-24h')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.clock.format, ClockFormat.hour24);

    final seconds = find.byKey(const ValueKey<String>('clock-show-seconds'));
    await tester.ensureVisible(seconds);
    await tester.pumpAndSettle();
    await tester.tap(seconds);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.clock.showSeconds, isTrue);

    final weekday = find.byKey(
      const ValueKey<String>('clock-date-style-weekday'),
    );
    await tester.ensureVisible(weekday);
    await tester.pumpAndSettle();
    await tester.tap(weekday);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.clock.dateStyle, ClockDateStyle.weekday);

    await openOptions('media');
    final compactChip = find.byKey(
      const ValueKey<String>('media-mode-compact'),
    );
    await tester.ensureVisible(compactChip);
    await tester.pumpAndSettle();
    await tester.tap(compactChip);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.mode, MediaMode.compact);
    final resetMode = find.byKey(const ValueKey<String>('reset-media-mode'));
    await tester.ensureVisible(resetMode);
    await tester.pumpAndSettle();
    await tester.tap(resetMode);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.mode, const MediaOptions().mode);

    final barsSlider = find.byKey(const ValueKey<String>('media-bars'));
    await tester.ensureVisible(barsSlider);
    await tester.pumpAndSettle();
    final sliderRect = tester.getRect(barsSlider);
    await tester.tapAt(Offset(sliderRect.right - 2, sliderRect.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.bars, MediaOptions.maxBars);
    final resetBars = find.byKey(const ValueKey<String>('reset-media-bars'));
    await tester.ensureVisible(resetBars);
    await tester.pumpAndSettle();
    await tester.tap(resetBars);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.bars, MediaOptions.defaultBars);

    final stepSlider = find.byKey(const ValueKey<String>('media-volume-step'));
    await tester.ensureVisible(stepSlider);
    await tester.pumpAndSettle();
    final stepRect = tester.getRect(stepSlider);
    await tester.tapAt(Offset(stepRect.right - 2, stepRect.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.volumeStep, MediaOptions.maxVolumeStep);
    final resetStep = find.byKey(
      const ValueKey<String>('reset-media-volume-step'),
    );
    await tester.ensureVisible(resetStep);
    await tester.pumpAndSettle();
    await tester.tap(resetStep);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.volumeStep, MediaOptions.defaultVolumeStep);

    final osdToggle = find.byKey(const ValueKey<String>('media-volume-osd'));
    await tester.ensureVisible(osdToggle);
    await tester.pumpAndSettle();
    await tester.tap(osdToggle);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.volumeOsd, isFalse);
    final resetOsd = find.byKey(
      const ValueKey<String>('reset-media-volume-osd'),
    );
    await tester.ensureVisible(resetOsd);
    await tester.pumpAndSettle();
    await tester.tap(resetOsd);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.volumeOsd, MediaOptions.defaultVolumeOsd);

    final autoHideToggle = find.byKey(
      const ValueKey<String>('media-auto-hide'),
    );
    await tester.ensureVisible(autoHideToggle);
    await tester.pumpAndSettle();
    await tester.tap(autoHideToggle);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.autoHide, isFalse);
    final resetAutoHide = find.byKey(
      const ValueKey<String>('reset-media-auto-hide'),
    );
    await tester.ensureVisible(resetAutoHide);
    await tester.pumpAndSettle();
    await tester.tap(resetAutoHide);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.media.autoHide, MediaOptions.defaultAutoHide);
    expect(
      find.text('Hide the media pill when no player is playing or paused.'),
      findsOneWidget,
    );

    await openOptions('opencode');
    final weekly = find.byKey(const ValueKey<String>('opencode-meter-weekly'));
    await tester.ensureVisible(weekly);
    await tester.pumpAndSettle();
    await tester.tap(weekly);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.opencode.meter, OpencodeMeter.weekly);
    final resetMeter = find.byKey(
      const ValueKey<String>('reset-opencode-meter'),
    );
    await tester.ensureVisible(resetMeter);
    await tester.pumpAndSettle();
    await tester.tap(resetMeter);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.opencode.meter, const OpencodeOptions().meter);

    final showCost = find.byKey(const ValueKey<String>('opencode-show-cost'));
    await tester.ensureVisible(showCost);
    await tester.pumpAndSettle();
    await tester.tap(showCost);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.opencode.showCost, isFalse);
    final resetCost = find.byKey(
      const ValueKey<String>('reset-opencode-show-cost'),
    );
    await tester.ensureVisible(resetCost);
    await tester.pumpAndSettle();
    await tester.tap(resetCost);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.opencode.showCost, isTrue);

    await openOptions('workspaces');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('workspaces-pip-dot')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('workspaces-pip-dot')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.pipStyle, PipStyle.dot);

    await tester.tap(
      find.byKey(const ValueKey<String>('workspaces-pip-image')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.pipStyle, PipStyle.image);

    // The gear's Browse button asks the host for a path and stores it.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('org.trickster.bar/layer_shell'),
      (call) async => call.method == 'pickImageFile' ? '/tmp/pip.svg' : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('org.trickster.bar/layer_shell'),
        null,
      ),
    );
    final browse = find.byKey(
      const ValueKey<String>('workspaces-image-browse'),
    );
    await tester.ensureVisible(browse);
    await tester.pumpAndSettle();
    await tester.tap(browse);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.imageSource, '/tmp/pip.svg');

    // An SVG file reveals the recolor option, which writes tint_svg.
    final tint = find.byKey(const ValueKey<String>('workspaces-tint-svg'));
    await tester.ensureVisible(tint);
    await tester.pumpAndSettle();
    await tester.tap(tint);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.tintSvg, isTrue);

    // The dropdown offers the bar's live names; picking one fills the name
    // without showing the text field.
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('workspaces-map-pick')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('workspaces-map-pick')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('workspaces-map-pick-2')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('workspaces-map-pick-2')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('workspaces-map-name')),
      findsNothing,
    );

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.imageByWorkspace, {'2': '/tmp/pip.svg'});

    final remove = find.byKey(
      const ValueKey<String>('workspaces-map-2-remove'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.imageByWorkspace, isEmpty);

    // Custom entry still allows typing a name the bar did not report.
    await tester.tap(find.byKey(const ValueKey<String>('workspaces-map-pick')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('workspaces-map-pick-custom')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('workspaces-map-name')),
      'web',
    );
    final customBrowse = find.byKey(
      const ValueKey<String>('workspaces-map-custom-browse'),
    );
    await tester.ensureVisible(customBrowse);
    await tester.pumpAndSettle();
    await tester.tap(customBrowse);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.imageByWorkspace, {'web': '/tmp/pip.svg'});

    final clear = find.byKey(const ValueKey<String>('workspaces-image-clear'));
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.workspaces.imageSource, isNull);

    await _openOptions(tester, 'clock');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('clock-show-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('clock-show-date')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.clock.showDate, isFalse);

    await openOptions('gpu');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('gpu-meter-caption-device')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('gpu-meter-caption-device')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.gpu.captionSource, MeterCaptionSource.device);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('gpu-meter-sparkline')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('gpu-meter-sparkline')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.gpu.sparkline, isFalse);

    // The custom source reveals the prefix field, which writes the document.
    final customChip = find.byKey(
      const ValueKey<String>('gpu-meter-caption-custom'),
    );
    await tester.ensureVisible(customChip);
    await tester.pumpAndSettle();
    await tester.tap(customChip);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.gpu.captionSource, MeterCaptionSource.custom);
    final prefixField = find.byKey(const ValueKey<String>('gpu-meter-prefix'));
    await tester.ensureVisible(prefixField);
    await tester.pumpAndSettle();
    await tester.enterText(prefixField, 'GPU0');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.gpu.captionPrefix, 'GPU0');

    // A wheel pick lands a threshold tint in the document, and reset drops it.
    final wheel = find.byKey(const ValueKey<String>('gpu-critical-color'));
    await tester.ensureVisible(wheel);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(wheel) + const Offset(30, 0));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(bloc.settings.gpu.criticalColor, isNotNull);
    final colorReset = find.byKey(
      const ValueKey<String>('reset-gpu-critical-color'),
    );
    await tester.ensureVisible(colorReset);
    await tester.pumpAndSettle();
    await tester.tap(colorReset);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(bloc.settings.gpu.criticalColor, isNull);

    // The CPU panel carries the same controls and writes its own options.
    await openOptions('cpu');
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('cpu-meter-caption-device')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('cpu-meter-caption-device')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.cpu.captionSource, MeterCaptionSource.device);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('cpu-meter-sparkline')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('cpu-meter-sparkline')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.cpu.sparkline, isFalse);
    // The GPU keeps its own custom source while the CPU switches.
    expect(bloc.settings.gpu.captionSource, MeterCaptionSource.custom);
  });

  testWidgets('rapid changes preview at most once per frame', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = DebouncedSaver(bloc);
    addTearDown(saver.dispose);

    var states = 0;
    final subscription = bloc.stream.listen((_) => states++);
    addTearDown(subscription.cancel);

    // Three changes before any frame: one preview carries the last one.
    saver.apply((settings) => settings.withAccent(const Color(0xff112233)));
    saver.apply((settings) => settings.withAccent(const Color(0xff445566)));
    saver.apply((settings) => settings.withAccent(const Color(0xff778899)));
    await tester.pump();
    expect(states, 1);
    expect(bloc.settings.accent, const Color(0xff778899));

    // The next frame coalesces a second batch.
    saver.apply((settings) => settings.withAccent(const Color(0xff010203)));
    saver.apply((settings) => settings.withAccent(const Color(0xff040506)));
    await tester.pump();
    expect(states, 2);
    expect(bloc.settings.accent, const Color(0xff040506));

    // This test owns only the coalescing behavior; dedicated tests cover the
    // dispose flush. Drop the pending save so it leaves no timer behind.
    saver.dispose(flush: false);
  });

  testWidgets('appearance page switches the accent source', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-source-wallpaper')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accentSource, AccentSource.wallpaper);
    expect(file.readAsStringSync(), contains('"accent_source": "wallpaper"'));

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-source-custom')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accentSource, AccentSource.custom);
  });

  testWidgets('appearance blur toggle writes and resets', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    expect(bloc.settings.appearance.blur, isTrue);

    final toggle = find.byKey(const ValueKey<String>('appearance-blur'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.blur, isFalse);
    expect(file.readAsStringSync(), contains('"blur": false'));

    final reset = find.byKey(const ValueKey<String>('reset-appearance-blur'));
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.blur, isTrue);
  });

  testWidgets('appearance popup opacity slider writes and resets', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    expect(bloc.settings.appearance.popupOpacity, 1);
    expect(find.text('Popup opacity'), findsOneWidget);
    expect(
      find.text('Opacity of the calendar and weather forecast popups.'),
      findsOneWidget,
    );

    final slider = find.byKey(
      const ValueKey<String>('appearance-popup-opacity'),
    );
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.center.dx, rect.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.popupOpacity, closeTo(0.5, 0.0001));
    expect(find.text('50%'), findsOneWidget);
    expect(
      BarSettings.decode(file.readAsStringSync()).appearance.popupOpacity,
      0.5,
    );

    final reset = find.byKey(
      const ValueKey<String>('reset-appearance-popup-opacity'),
    );
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.popupOpacity, 1);
    expect(find.text('100%'), findsOneWidget);
    expect(file.readAsStringSync(), contains('"popup_opacity"'));
    expect(
      BarSettings.decode(file.readAsStringSync()).appearance.popupOpacity,
      1,
    );
  });

  testWidgets('appearance target edits one display and resets', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    // Select a display, switch its source, and open the picker.
    await tester.tap(
      find.byKey(const ValueKey<String>('appearance-target-HDMI-A-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('accent-source-wallpaper')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(
      decoded.displayAppearance['HDMI-A-1']?.accentSource,
      AccentSource.wallpaper,
    );
    // No sample exists in the test tree, so the waiting note points at grim.
    expect(find.textContaining('grim'), findsOneWidget);
    // The global key and the other display stay untouched.
    expect(decoded.accentSource, AccentSource.custom);
    expect(decoded.accentSourceFor('eDP-1'), AccentSource.custom);

    // Resetting the display drops its overrides.
    await tester.tap(
      find.byKey(const ValueKey<String>('reset-appearance-HDMI-A-1')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      BarSettings.decode(file.readAsStringSync()).displayAppearance,
      isEmpty,
    );
  });

  testWidgets('wallpaper source swaps the wheel for the sampled list', (
    tester,
  ) async {
    final settingsFile = File('${directory.path}/wallpaper-settings.json')
      ..writeAsStringSync(
        const BarSettings(
          revision: 2,
          accentSource: AccentSource.wallpaper,
        ).encode(),
      );
    final bloc = await _bloc(settingsFile);
    addTearDown(bloc.close);

    final cache = Directory('${directory.path}/awww')..createSync();
    File('${cache.path}/HDMI-A-1').writeAsStringSync('/tmp/a.png');
    File('${cache.path}/HDMI-A-2').writeAsStringSync('/tmp/b.png');
    final accents = WallpaperAccentBloc(
      cache: WallpaperCache(root: cache),
      sampleCandidates: (path) async => path.endsWith('a.png')
          ? const [Color(0xffe01020), Color(0xff2050e0)]
          : const <Color>[],
      watch: false,
    );
    addTearDown(accents.close);
    accents.add(const WallpaperAccentEnabled(enabled: true));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    await tester.pumpWidget(
      BlocProvider.value(
        value: bloc,
        child: BlocProvider.value(
          value: accents,
          child: TricksterLocalizationScope(
            child: MediaQuery(
              data: const MediaQueryData(size: Size(980, 720)),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SettingsHome(
                  onClose: () {},
                  availabilityProbe: () => const <ModuleAvailability>[],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(HsvColorWheel), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('accent-preset-#D0BCFF')),
      findsNothing,
    );
    expect(find.text('Sampled accents'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('wallpaper-accent-#E01020')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('wallpaper-accent-#2050E0')),
      findsOneWidget,
    );

    expect(find.text('#E01020'), findsOneWidget);
    expect(find.text('#2050E0'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('wallpaper-accent-#2050E0')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accentWallpaperPick, '#2050E0');
    expect(settingsFile.readAsStringSync(), contains('#2050E0'));

    await tester.tap(find.text('#E01020'));
    await tester.pump();
    expect(find.text('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('#E01020'), findsOneWidget);
  });

  testWidgets('appearance accent image picks a GIF and clears back', (
    tester,
  ) async {
    final settingsFile = File('${directory.path}/accent-image-settings.json')
      ..writeAsStringSync(
        const BarSettings(
          revision: 2,
          accentSource: AccentSource.wallpaper,
        ).encode(),
      );
    final bloc = await _bloc(settingsFile);
    addTearDown(bloc.close);
    await _pump(tester, bloc);

    expect(find.text('Using wallpaper/screenshot'), findsOneWidget);
    expect(find.textContaining('GIF images are supported'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('accent-image-row')),
      findsOneWidget,
    );

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('org.trickster.bar/layer_shell'),
      (call) async =>
          call.method == 'pickImageFile' ? '/tmp/night accent.gif' : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('org.trickster.bar/layer_shell'),
        null,
      ),
    );

    final choose = find.byKey(const ValueKey<String>('accent-image-choose'));
    await tester.ensureVisible(choose);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(bloc.settings.appearance.accentImage, '/tmp/night accent.gif');
    expect(find.text('/tmp/night accent.gif'), findsOneWidget);
    expect(
      settingsFile.readAsStringSync(),
      contains('"accent_image": "/tmp/night accent.gif"'),
    );

    // The blur control keeps the chosen image when it writes appearance.
    final blur = find.byKey(const ValueKey<String>('appearance-blur'));
    await tester.ensureVisible(blur);
    await tester.pumpAndSettle();
    await tester.tap(blur);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.blur, isFalse);
    expect(bloc.settings.appearance.accentImage, '/tmp/night accent.gif');

    final clear = find.byKey(const ValueKey<String>('accent-image-clear'));
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.appearance.accentImage, isNull);
    expect(bloc.settings.appearance.blur, isFalse);
    expect(find.text('Using wallpaper/screenshot'), findsOneWidget);
    expect(settingsFile.readAsStringSync(), isNot(contains('accent_image')));

    // The image control belongs to the wallpaper source, not the configured
    // accent presets.
    await tester.tap(
      find.byKey(const ValueKey<String>('accent-source-custom')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('accent-image-row')),
      findsNothing,
    );
  });

  test('the blur key gates the settings window glass', () {
    expect(settingsGlassEnabled(hostBlur: true, documentBlur: true), isTrue);
    expect(settingsGlassEnabled(hostBlur: true, documentBlur: false), isFalse);
    expect(settingsGlassEnabled(hostBlur: false, documentBlur: true), isFalse);
    expect(settingsGlassEnabled(hostBlur: false, documentBlur: false), isFalse);
  });

  test('settings app state round-trips output geometry', () {
    const state = SettingsAppState(
      availableOutputs: [
        LayerOutput(
          name: 'HDMI-A-1',
          viewId: 7,
          x: 1920,
          y: 0,
          width: 2560,
          height: 1440,
          scale: 2,
        ),
      ],
      usingSocket: true,
      loaded: true,
    );
    final json = jsonDecode(jsonEncode(state.toJson())) as Map<String, dynamic>;
    final decoded = SettingsAppState.fromJson(json);
    final output = decoded.availableOutputs.single;
    expect(output.name, 'HDMI-A-1');
    expect(output.viewId, 7);
    expect(output.x, 1920);
    expect(output.y, 0);
    expect(output.width, 2560);
    expect(output.height, 1440);
    expect(output.scale, 2);
    expect(decoded.usingSocket, isTrue);
  });

  test('settings app state round-trips its error fields', () {
    const state = SettingsAppState(
      error: 'settings failed',
      outputsError: 'outputs failed',
      loaded: true,
      usingSocket: true,
    );
    final json = jsonDecode(jsonEncode(state.toJson())) as Map<String, dynamic>;
    final decoded = SettingsAppState.fromJson(json);

    expect(decoded.error, 'settings failed');
    expect(decoded.outputsError, 'outputs failed');
    expect(decoded.settings, state.settings);
    expect(decoded.outputs, state.outputs);
    expect(decoded.loaded, isTrue);
    expect(decoded.usingSocket, isTrue);

    // An absent field stays absent instead of becoming a diagnostic.
    expect(SettingsAppState.fromJson(<String, dynamic>{}).error, isNull);
    expect(SettingsAppState.fromJson(<String, dynamic>{}).outputsError, isNull);
  });

  test('settings app state decodes malformed scalars without throwing', () {
    final decoded = SettingsAppState.fromJson(<String, dynamic>{
      'error': 42,
      'outputs_error': <String>['not', 'a', 'string'],
      'outputs': 'system_bar=nonsense\n',
      'available_outputs': [
        {
          'name': 'eDP-1',
          'view_id': 'seven',
          'x': null,
          'y': '0',
          'width': double.infinity,
          'height': 1080.0,
          'scale': 99,
        },
      ],
      'busy': true,
      'loaded': true,
      'using_socket': true,
    });

    expect(decoded.error, contains('error is not a string'));
    expect(decoded.outputsError, contains('outputs_error is not a string'));
    expect(decoded.outputsError, contains('malformed outputs document'));
    expect(decoded.outputs, const OutputsConfig());

    final output = decoded.availableOutputs.single;
    expect(output.name, 'eDP-1');
    expect(output.viewId, -1);
    expect(output.x, 0);
    expect(output.y, 0);
    expect(output.width, 0);
    expect(output.height, 1080);
    expect(output.scale, 8);
    expect(decoded.busy, isTrue);
    expect(decoded.loaded, isTrue);
    expect(decoded.usingSocket, isTrue);
  });

  test('settings app state keeps a non-document outputs value visible', () {
    final decoded = SettingsAppState.fromJson(<String, dynamic>{
      'outputs': <String, dynamic>{'side': 'top'},
    });

    expect(decoded.outputs, const OutputsConfig());
    expect(decoded.outputsError, contains('outputs is not a document'));
  });

  test('an external document change reloads the settings', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    expect(bloc.settings.media.mode, MediaMode.semi);

    // The bar writes a new revision underneath the open window.
    final next = bloc.settings
        .copyWith(media: bloc.settings.media.copyWith(mode: MediaMode.compact))
        .copyWith(revision: bloc.settings.revision + 1);
    final writer = FileSettingsTransport(file, asyncLock: false);
    await writer.read();
    await writer.write(
      expectedRevision: bloc.settings.revision,
      document: next.encode(),
    );

    bloc.add(const SettingsAppDocumentChanged());
    final reloaded = await bloc.stream.firstWhere(
      (state) => state.settings.media.mode == MediaMode.compact,
    );
    expect(reloaded.settings.revision, next.revision);
  });

  test(
    'an external write before a pending settings save is not clobbered',
    () async {
      final bloc = await _bloc(file);
      addTearDown(bloc.close);
      final committed = bloc.settings;
      final draft = committed.copyWith(
        disk: committed.disk.copyWith(path: '/data'),
      );
      bloc.add(SettingsAppPreviewed(draft));
      await bloc.stream.firstWhere(
        (state) => state.settings.disk.path == '/data',
      );

      final external = committed
          .copyWith(media: committed.media.copyWith(mode: MediaMode.compact))
          .copyWith(revision: committed.revision + 1);
      final writer = FileSettingsTransport(file, asyncLock: false);
      await writer.read();
      await writer.write(
        expectedRevision: committed.revision,
        document: external.encode(),
      );

      bloc.add(SettingsAppSaveRequested(draft));
      final conflicted = await bloc.stream.firstWhere(
        (state) =>
            !state.busy &&
            state.error != null &&
            state.settings.media.mode == MediaMode.compact,
      );
      expect(conflicted.error, contains('changed elsewhere'));
      expect(conflicted.settings.disk.path, '/');
      final disk = BarSettings.decode(file.readAsStringSync());
      expect(disk.revision, external.revision);
      expect(disk.media.mode, MediaMode.compact);
      expect(disk.disk.path, '/');
    },
  );

  test('an external reload keeps a pending settings draft', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final committed = bloc.settings;
    final draft = committed.copyWith(
      disk: committed.disk.copyWith(path: '/data'),
    );
    bloc.add(SettingsAppPreviewed(draft));
    await bloc.stream.firstWhere(
      (state) => state.settings.disk.path == '/data',
    );

    final external = committed
        .copyWith(media: committed.media.copyWith(mode: MediaMode.compact))
        .copyWith(revision: committed.revision + 1);
    final writer = FileSettingsTransport(file, asyncLock: false);
    await writer.read();
    await writer.write(
      expectedRevision: committed.revision,
      document: external.encode(),
    );

    bloc.add(const SettingsAppDocumentChanged());
    final guarded = await bloc.stream.firstWhere(
      (state) => state.error != null,
    );
    expect(guarded.settings.disk.path, '/data');
    expect(guarded.settings.media.mode, isNot(MediaMode.compact));
    expect(guarded.error, contains('unsaved edit'));
    expect(
      BarSettings.decode(file.readAsStringSync()).media.mode,
      MediaMode.compact,
    );
  });

  test('a successful external reload clears a prior conflict error', () async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final committed = bloc.settings;
    final draft = committed.copyWith(accent: const Color(0xff112233));
    bloc.add(SettingsAppPreviewed(draft));
    await bloc.stream.firstWhere(
      (state) => state.settings.accent == const Color(0xff112233),
    );

    final external = committed
        .copyWith(media: committed.media.copyWith(mode: MediaMode.compact))
        .copyWith(revision: committed.revision + 1);
    final writer = FileSettingsTransport(file, asyncLock: false);
    await writer.read();
    await writer.write(
      expectedRevision: committed.revision,
      document: external.encode(),
    );

    bloc.add(SettingsAppSaveRequested(draft));
    await bloc.stream.firstWhere((state) => !state.busy && state.error != null);

    bloc.add(const SettingsAppDocumentChanged());
    final reloaded = await bloc.stream.firstWhere(
      (state) =>
          state.error == null && state.settings.media.mode == MediaMode.compact,
    );
    expect(reloaded.settings.media.mode, MediaMode.compact);
  });

  testWidgets('same-frame independent settings edits compose', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = DebouncedSaver(bloc);

    saver.apply(
      (settings) =>
          settings.copyWith(disk: settings.disk.copyWith(path: '/data')),
    );
    saver.apply((settings) => settings.withAccent(const Color(0xff112233)));
    await tester.pump();
    expect(bloc.settings.disk.path, '/data');
    expect(bloc.settings.accent, const Color(0xff112233));

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final decoded = BarSettings.decode(file.readAsStringSync());
    expect(decoded.disk.path, '/data');
    expect(decoded.accent, const Color(0xff112233));
    saver.dispose(flush: false);
  });

  testWidgets('a native close request uses the flush-then-close path', (
    tester,
  ) async {
    LayerShell();
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    var closed = 0;
    await _pump(tester, bloc, onClose: () => closed++);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'org.trickster.bar/layer_shell',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('settingsCloseRequested'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(closed, 1);
  });

  testWidgets('close flushes an edit made while the first save is gated', (
    tester,
  ) async {
    final transport = _GatedFileTransport(file);
    final bloc = await _bloc(file, settingsFile: transport);
    addTearDown(bloc.close);
    var closed = 0;
    await _pump(tester, bloc, onClose: () => closed++);

    await tester.tap(
      find.byKey(const ValueKey<String>('accent-preset-#8AB4FF')),
    );
    await tester.pump();
    await tester.tap(find.byType(SettingsCloseButton));
    await tester.pump();
    await transport.writeStarted.future;

    // The settings window is still interactive while the first write waits.
    await tester.tap(
      find.byKey(const ValueKey<String>('accent-preset-#FF6B6B')),
    );
    await tester.pump();

    transport.gate.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(closed, 1);
    expect(transport.writes, greaterThanOrEqualTo(2));
    expect(
      BarSettings.decode(file.readAsStringSync()).accent,
      const Color(0xffff6b6b),
    );
  });

  test(
    'a failed initial load cannot save defaults over the real document',
    () async {
      file.writeAsStringSync(
        const BarSettings(
          revision: 7,
          locale: 'zh',
          accent: Color(0xff112233),
        ).encode(),
      );
      var reads = 0;
      final flaky = FileSettingsTransport(
        file,
        readFile: (candidate) {
          reads += 1;
          if (reads <= 2) {
            throw const FileSystemException('temporarily unavailable');
          }
          return candidate.readAsStringSync();
        },
      );
      final bloc = await _bloc(file, settingsFile: flaky);
      addTearDown(bloc.close);
      expect(bloc.error, isNotNull);
      expect(bloc.settings.revision, 1);

      final draft = bloc.settings.copyWith(accent: const Color(0xff445566));
      bloc.add(SettingsAppPreviewed(draft));
      await bloc.stream.firstWhere(
        (state) => state.settings.accent == const Color(0xff445566),
      );
      bloc.add(SettingsAppSaveRequested(draft));
      final conflicted = await bloc.stream.firstWhere(
        (state) =>
            !state.busy && state.error != null && state.settings.revision == 7,
      );
      expect(conflicted.error, contains('changed elsewhere'));
      expect(conflicted.settings.locale, 'zh');
      expect(conflicted.settings.accent, const Color(0xff112233));
      final disk = BarSettings.decode(file.readAsStringSync());
      expect(disk.revision, 7);
      expect(disk.locale, 'zh');
      expect(disk.accent, const Color(0xff112233));
    },
  );

  testWidgets('language page writes the locale', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc);
    await tester.tap(find.bySemanticsLabel('Language'));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('language-zh')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(bloc.settings.locale, 'zh');
    expect(file.readAsStringSync(), contains('"locale": "zh"'));

    await tester.tap(find.byKey(const ValueKey<String>('language-system')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.locale, isNull);
  });

  testWidgets('about page shows versions and degrades without a bar', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);

    Future<void> pumpAbout(Future<Map<String, Object?>> Function() loader) {
      return tester.pumpWidget(
        BlocProvider.value(
          value: bloc,
          child: TricksterLocalizationScope(
            child: MediaQuery(
              data: const MediaQueryData(size: Size(980, 720)),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: AboutPage(versionLoader: loader),
              ),
            ),
          ),
        ),
      );
    }

    await pumpAbout(
      () async => const <String, Object?>{
        'ok': true,
        'version': Cli.appVersion,
        'protocol': 1,
      },
    );
    await tester.pumpAndSettle();
    expect(find.text(Cli.appVersion), findsNWidgets(2));
    expect(find.text('1'), findsOneWidget);

    await pumpAbout(() async => const <String, Object?>{'ok': false});
    await tester.pumpAndSettle();
    expect(find.text('Not running'), findsOneWidget);
  });

  testWidgets('the close control announces and fires', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    var closed = 0;
    await _pump(tester, bloc, onClose: () => closed++);

    expect(find.bySemanticsLabel('Close settings'), findsOneWidget);
    await tester.tap(find.byType(SettingsCloseButton));
    await tester.pump();
    expect(closed, 1);
  });

  testWidgets('close, nav, chips, and resets activate from the keyboard', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    var closed = 0;
    final semantics = tester.ensureSemantics();
    _useKeyboardHighlight();
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      textScale: 2,
      onClose: () => closed++,
    );
    await tester.pumpAndSettle();

    // The close control is reachable, paints a focus ring, and fires on both
    // activation keys.
    final close = find.byType(SettingsCloseButton);
    _controlFocus(tester, close).requestFocus();
    await tester.pumpAndSettle();
    final closeBox = tester.widget<AnimatedContainer>(
      find.descendant(of: close, matching: find.byType(AnimatedContainer)),
    );
    expect(
      (closeBox.decoration! as BoxDecoration).border!.top.color,
      ShellBrandColors.defaultAccent,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(closed, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(closed, 2);

    // Nav entries focus, ring, and switch pages with Enter and Space.
    Finder navEntry(String label) => find
        .ancestor(
          of: find.descendant(
            of: find.byType(SettingsNav),
            matching: find.text(label),
          ),
          matching: find.byType(FocusableActionDetector),
        )
        .first;

    final modulesEntry = navEntry('Modules');
    tester
        .widget<FocusableActionDetector>(modulesEntry)
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();
    final modulesBox = tester.widget<AnimatedContainer>(
      find.descendant(
        of: modulesEntry,
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(modulesBox.foregroundDecoration, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(ModulesPage), findsOneWidget);

    final displaysEntry = navEntry('Displays');
    tester
        .widget<FocusableActionDetector>(displaysEntry)
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byType(DisplaysPage), findsOneWidget);

    final appearanceEntry = navEntry('Appearance');
    tester
        .widget<FocusableActionDetector>(appearanceEntry)
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // Choice chips keep their selected semantics and activate from the
    // keyboard with a ring.
    final wallpaperChip = find.byKey(
      const ValueKey<String>('accent-source-wallpaper'),
    );
    await tester.ensureVisible(wallpaperChip);
    await tester.pumpAndSettle();
    _controlFocus(tester, wallpaperChip).requestFocus();
    await tester.pumpAndSettle();
    final chipBox = tester.widget<AnimatedContainer>(
      find.descendant(
        of: wallpaperChip,
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (chipBox.decoration! as BoxDecoration).border!.top.color,
      ShellBrandColors.defaultAccent,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(bloc.settings.accentSource, AccentSource.wallpaper);

    final customChip = find.byKey(
      const ValueKey<String>('accent-source-custom'),
    );
    _controlFocus(tester, customChip).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(bloc.settings.accentSource, AccentSource.custom);
    expect(
      tester.getSemantics(customChip).flagsCollection.isSelected,
      ui.Tristate.isTrue,
    );

    // Reset buttons ring and fire from the keyboard. Give the accent a value
    // first so the reset is enabled.
    final preset = find.byKey(const ValueKey<String>('accent-preset-#8AB4FF'));
    await tester.ensureVisible(preset);
    await tester.pumpAndSettle();
    await tester.tap(preset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accent, const Color(0xff8ab4ff));

    final reset = find.byKey(const ValueKey<String>('reset-accent'));
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    _controlFocus(tester, reset).requestFocus();
    await tester.pumpAndSettle();
    final resetBox = tester.widget<DecoratedBox>(
      find.descendant(of: reset, matching: find.byType(DecoratedBox)).first,
    );
    expect(
      (resetBox.decoration as BoxDecoration).border!.top.color,
      ShellBrandColors.defaultAccent,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(bloc.settings.accent, isNull);
    semantics.dispose();
  });

  testWidgets('an open inspector traps focus off the header and nav', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');

    bool focusesInside(Finder finder) {
      final target = tester.element(finder);
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) {
        return false;
      }
      if (identical(focusContext, target)) {
        return true;
      }
      var inside = false;
      focusContext.visitAncestorElements((element) {
        if (identical(element, target)) {
          inside = true;
          return false;
        }
        return true;
      });
      return inside;
    }

    final inspector = _optionsInspector();
    final close = find.byType(SettingsCloseButton);
    final nav = find.byType(SettingsNav);
    expect(focusesInside(inspector), isTrue);

    for (var i = 0; i < 24; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusesInside(inspector), isTrue, reason: 'tab $i escaped');
      expect(focusesInside(close), isFalse, reason: 'tab $i hit close');
      expect(focusesInside(nav), isFalse, reason: 'tab $i hit nav');
    }
    for (var i = 0; i < 24; i++) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(focusesInside(inspector), isTrue, reason: 'shift+tab $i escaped');
      expect(focusesInside(close), isFalse, reason: 'shift+tab $i hit close');
      expect(focusesInside(nav), isFalse, reason: 'shift+tab $i hit nav');
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_optionsInspector(), findsNothing);
  });

  testWidgets('about page asks the bar once across rebuilds and locales', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    var loads = 0;
    Future<Map<String, Object?>> loader() async {
      loads++;
      return const <String, Object?>{
        'ok': true,
        'version': '9.9.9',
        'protocol': 3,
      };
    }

    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> pumpAbout(Locale locale) {
      return tester.pumpWidget(
        BlocProvider.value(
          value: bloc,
          child: TricksterLocalizationScope(
            locale: locale,
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(900, 600),
                textScaler: TextScaler.linear(2),
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: AboutPage(versionLoader: loader),
              ),
            ),
          ),
        ),
      );
    }

    await pumpAbout(const Locale('en'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('9.9.9'), findsOneWidget);

    await pumpAbout(const Locale('en'));
    await tester.pumpAndSettle();
    expect(loads, 1);

    await pumpAbout(const Locale('zh'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('9.9.9'), findsOneWidget);
  });

  testWidgets('about page degrades when the version loader fails', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      BlocProvider.value(
        value: bloc,
        child: TricksterLocalizationScope(
          locale: const Locale('en'),
          child: const MediaQuery(
            data: MediaQueryData(
              size: Size(900, 600),
              textScaler: TextScaler.linear(2),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: AboutPage(versionLoader: _failingVersionLoader),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not running'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a vanished appearance target falls back to all displays', (
    tester,
  ) async {
    final reported = <LayerOutput>[
      const LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
      const LayerOutput(name: 'HDMI-A-1', width: 2560, height: 1440),
    ];
    final bloc = await _bloc(
      file,
      layerShell: _FakeLayerShell(reported: reported),
    );
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await tester.pumpAndSettle();

    final target = find.byKey(
      const ValueKey<String>('appearance-target-HDMI-A-1'),
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pump();
    expect(tester.widget<SettingsChoiceChip>(target).selected, isTrue);

    reported.removeWhere((output) => output.name == 'HDMI-A-1');
    bloc.add(const SettingsAppLoadRequested());
    await bloc.stream.firstWhere(
      (state) => state.loaded && state.availableOutputs.length == 1,
    );
    await tester.pumpAndSettle();

    expect(target, findsNothing);
    final all = find.byKey(const ValueKey<String>('appearance-target-all'));
    expect(tester.widget<SettingsChoiceChip>(all).selected, isTrue);

    // The next edit is global, not an invisible connector override.
    final preset = find.byKey(const ValueKey<String>('accent-preset-#8AB4FF'));
    await tester.ensureVisible(preset);
    await tester.pumpAndSettle();
    await tester.tap(preset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accent, const Color(0xff8ab4ff));
    expect(bloc.settings.displayAppearance, isEmpty);
  });

  testWidgets('an unplugged override keeps its connector chip selected', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        displayAppearance: {
          'HDMI-A-1': DisplayAppearance(accent: Color(0xff8ab4ff)),
        },
      ).encode(),
    );
    final reported = <LayerOutput>[
      const LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
      const LayerOutput(name: 'HDMI-A-1', width: 2560, height: 1440),
    ];
    final bloc = await _bloc(
      file,
      layerShell: _FakeLayerShell(reported: reported),
    );
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await tester.pumpAndSettle();

    final target = find.byKey(
      const ValueKey<String>('appearance-target-HDMI-A-1'),
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pump();

    reported.removeWhere((output) => output.name == 'HDMI-A-1');
    bloc.add(const SettingsAppLoadRequested());
    await bloc.stream.firstWhere(
      (state) => state.loaded && state.availableOutputs.length == 1,
    );
    await tester.pumpAndSettle();

    final orph = find.byKey(
      const ValueKey<String>('appearance-target-HDMI-A-1'),
    );
    expect(orph, findsOneWidget);
    final chip = tester.widget<SettingsChoiceChip>(orph);
    expect(chip.selected, isTrue);
    expect(chip.label, 'HDMI-A-1');

    // Edits still belong to the unplugged connector's override.
    final preset = find.byKey(const ValueKey<String>('accent-preset-#FF6B6B'));
    await tester.ensureVisible(preset);
    await tester.pumpAndSettle();
    await tester.tap(preset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accent, isNull);
    expect(
      bloc.settings.displayAppearance['HDMI-A-1']?.accent,
      const Color(0xffff6b6b),
    );

    // Clearing the override drops the orphan chip and falls back to all.
    final reset = find.byKey(
      const ValueKey<String>('reset-appearance-HDMI-A-1'),
    );
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.displayAppearance, isEmpty);
    expect(orph, findsNothing);
    expect(
      tester
          .widget<SettingsChoiceChip>(
            find.byKey(const ValueKey<String>('appearance-target-all')),
          )
          .selected,
      isTrue,
    );
  });

  testWidgets('switching sections resets the page scroll', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();

    _pageScroll(tester).position.jumpTo(200);
    await tester.pump();
    expect(_pageScroll(tester).position.pixels, 200);

    await tester.tap(find.bySemanticsLabel('Appearance'));
    await tester.pumpAndSettle();
    expect(find.byType(AppearancePage), findsOneWidget);
    expect(_pageScroll(tester).position.pixels, 0);
  });

  testWidgets('a busy save does not rebuild modules or the inspector', (
    tester,
  ) async {
    final transport = _GatedSettingsTransport(
      FileSettingsTransport(file, asyncLock: false),
    );
    addTearDown(transport.release);
    final bloc = await _bloc(file, settingsTransport: transport);
    addTearDown(bloc.close);
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();
    expect(_dirtyTreeCount(tester, find.byType(ModulesPage)), 0);

    // Hold the write open so busy is observable without a revision change.
    final document = bloc.settings;
    final busy = bloc.stream.firstWhere((state) => state.busy);
    bloc.add(SettingsAppSaveRequested(document));
    await busy;
    expect(bloc.settings, document);
    expect(tester.element(find.byType(ModulesPage)).dirty, isFalse);
    expect(_dirtyTreeCount(tester, find.byType(ModulesPage)), 0);
    expect(
      await _countRebuildsUnder(
        tester,
        tester.element(find.byType(ModulesPage)),
      ),
      0,
    );
    transport.release();
    await bloc.stream.firstWhere((state) => !state.busy);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('module-row-clock@default')),
      findsOneWidget,
    );

    // The open inspector paints only the document too.
    await _openOptions(tester, 'clock');
    await tester.pumpAndSettle();
    expect(_dirtyTreeCount(tester, find.byType(ModulesPage)), 0);

    final busyAgain = bloc.stream.firstWhere((state) => state.busy);
    bloc.add(SettingsAppSaveRequested(bloc.settings));
    await busyAgain;
    expect(tester.element(find.byType(ModuleOptionsPanel)).dirty, isFalse);
    expect(_dirtyTreeCount(tester, find.byType(ModuleOptionsPanel)), 0);
    expect(
      await _countRebuildsUnder(
        tester,
        tester.element(find.byType(ModuleOptionsPanel)),
      ),
      0,
    );
    transport.release();
    await bloc.stream.firstWhere((state) => !state.busy);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('module-options-panel-clock')),
      findsOneWidget,
    );
    _expectNoException(tester);
  });

  testWidgets('wallpaper swatches activate from the keyboard', (tester) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        accentSource: AccentSource.wallpaper,
      ).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    _useKeyboardHighlight();
    await _pump(
      tester,
      bloc,
      size: const Size(900, 600),
      textScale: 2,
      wallpaper: const WallpaperAccentState(
        enabled: true,
        color: Color(0xff2050e0),
        accents: {'eDP-1': Color(0xff2050e0)},
        candidates: {
          'eDP-1': [Color(0xff2050e0), Color(0xff00aa88)],
        },
      ),
    );
    await tester.pumpAndSettle();

    final first = find.byKey(
      const ValueKey<String>('wallpaper-accent-#2050E0'),
    );
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    _controlFocus(tester, first).requestFocus();
    await tester.pumpAndSettle();
    final cares = tester.widgetList<AnimatedContainer>(
      find.descendant(of: first, matching: find.byType(AnimatedContainer)),
    );
    expect(
      cares.any(
        (box) =>
            (box.decoration as BoxDecoration?)?.border?.top.color ==
            ShellBrandColors.defaultAccent,
      ),
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accentWallpaperPick, '#2050E0');

    final second = find.byKey(
      const ValueKey<String>('wallpaper-accent-#00AA88'),
    );
    _controlFocus(tester, second).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(bloc.settings.accentWallpaperPick, '#00AA88');
    _expectNoException(tester);
  });

  testWidgets('the inspector blocks shell semantics while it is open', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final semantics = tester.ensureSemantics();
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(
      tester.element(find.byType(ModuleOptionsPanel)),
    );
    final labels = _rootSemanticsLabels(tester);
    for (final label in const [
      'Close settings',
      'Appearance',
      'Modules',
      'Displays',
      'Language',
      'About',
    ]) {
      expect(labels, isNot(contains(label)), reason: label);
    }
    expect(
      labels.where((label) => label == l10n.settingsModuleOptions('Clock')),
      hasLength(1),
      reason: 'the route names the inspector exactly once',
    );

    await _closeOptions(tester);
    final restored = _rootSemanticsLabels(tester);
    for (final label in const [
      'Close settings',
      'Appearance',
      'Modules',
      'Displays',
      'Language',
      'About',
    ]) {
      expect(restored, contains(label), reason: label);
    }
    semantics.dispose();
  });

  testWidgets('about rows fit at 200 percent in both locales', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    Future<Map<String, Object?>> loader() async => const <String, Object?>{
      'ok': false,
    };

    Future<void> pumpAbout(Size window, Locale locale) {
      // The settings shell leaves this much for the page column.
      final width = window.width - 262;
      tester.view.physicalSize = window;
      tester.view.devicePixelRatio = 1.0;
      return tester.pumpWidget(
        BlocProvider.value(
          value: bloc,
          child: TricksterLocalizationScope(
            locale: locale,
            child: MediaQuery(
              data: MediaQueryData(
                size: window,
                textScaler: const TextScaler.linear(2),
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: SingleChildScrollView(
                      child: AboutPage(versionLoader: loader),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final (window, locale) in const [
      (Size(980, 720), Locale('en')),
      (Size(980, 720), Locale('zh')),
      (Size(900, 600), Locale('en')),
      (Size(900, 600), Locale('zh')),
    ]) {
      await pumpAbout(window, locale);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$window $locale');

      final l10n = AppLocalizations.of(tester.element(find.byType(AboutPage)));
      final card = find.descendant(
        of: find.byType(AboutPage),
        matching: find.byType(SettingsCard),
      );
      final bounds = tester.getRect(card);
      expect(bounds.width, greaterThan(0));

      void expectVisibleText(String text, {required bool label}) {
        final finder = find.text(text);
        expect(finder, findsOneWidget, reason: '$text at $window $locale');
        final rect = tester.getRect(finder);
        expect(rect.isEmpty, isFalse, reason: '$text has no extent');
        expect(
          rect.left,
          greaterThanOrEqualTo(bounds.left),
          reason: '$text escaped left at $window $locale',
        );
        expect(
          rect.right,
          lessThanOrEqualTo(bounds.right),
          reason: '$text escaped right at $window $locale',
        );
        if (label) {
          expect(
            rect.width,
            greaterThan(0),
            reason: '$text collapsed at $window $locale',
          );
        }
      }

      expectVisibleText(l10n.settingsAboutVersion, label: true);
      expectVisibleText(l10n.settingsAboutBar, label: true);
      expectVisibleText(l10n.settingsAboutProtocol, label: true);
      expectVisibleText(l10n.settingsAboutRepository, label: true);
      expectVisibleText(l10n.settingsAboutNotRunning, label: false);
      expectVisibleText('github.com/dazemc/trickster', label: false);
      expect(find.text(Cli.appVersion), findsWidgets);
    }
  });

  testWidgets('toggles expose one label and a generic hint', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final semantics = tester.ensureSemantics();
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(SettingsNav)));

    void expectToggle(Finder toggle, String label) {
      final node = tester.getSemantics(toggle);
      expect(node.label, label);
      expect(node.hint, l10n.settingsToggleHint);
      expect(
        _rootSemanticsLabels(tester).where((value) => value == label),
        hasLength(1),
        reason: '$label is announced once',
      );
    }

    expectToggle(
      find.byKey(const ValueKey<String>('appearance-blur')),
      l10n.settingsAppearanceBlur,
    );

    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');
    await tester.pumpAndSettle();
    expectToggle(
      find.byKey(const ValueKey<String>('clock-show-seconds')),
      l10n.settingsClockShowSeconds,
    );

    await _openOptions(tester, 'network');
    await tester.pumpAndSettle();
    expectToggle(
      find.byKey(const ValueKey<String>('network-show-rates')),
      l10n.settingsNetworkShowRates,
    );
    semantics.dispose();
  });

  testWidgets('clock date and seconds are disabled on vertical bars', (
    tester,
  ) async {
    File('${directory.path}/outputs.conf')
        .writeAsStringSync('system_bar=left,72\n');
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final semantics = tester.ensureSemantics();
    await _pump(tester, bloc, size: const Size(900, 600), textScale: 2);
    await _openModules(tester);
    await tester.pumpAndSettle();
    await _openOptions(tester, 'clock');
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(
      tester.element(find.byType(ModuleOptionsPanel)),
    );
    expect(find.text(l10n.settingsClockVerticalNote), findsNWidgets(2));

    for (final (toggleKey, resetKey) in const [
      ('clock-show-seconds', 'reset-clock-show-seconds'),
      ('clock-show-date', 'reset-clock-show-date'),
    ]) {
      final toggle = tester.widget<SettingsToggle>(
        find.byKey(ValueKey<String>(toggleKey)),
      );
      expect(toggle.onChanged, isNull, reason: toggleKey);
      expect(
        tester
            .widget<SettingsResetButton>(find.byKey(ValueKey<String>(resetKey)))
            .enabled,
        isFalse,
        reason: resetKey,
      );
      expect(
        tester
            .getSemantics(find.byKey(ValueKey<String>(toggleKey)))
            .flagsCollection
            .isEnabled,
        ui.Tristate.isFalse,
        reason: toggleKey,
      );
    }

    await tester.tap(find.byKey(const ValueKey<String>('clock-show-seconds')));
    await tester.pump();
    expect(bloc.settings.clock.showSeconds, isFalse);
    semantics.dispose();
  });
}

Future<Map<String, Object?>> _failingVersionLoader() async {
  throw StateError('no bar');
}

FocusNode _controlFocus(WidgetTester tester, Finder control) {
  return tester
      .widget<FocusableActionDetector>(
        find.descendant(
          of: control,
          matching: find.byType(FocusableActionDetector),
        ),
      )
      .focusNode!;
}

/// Every label the active semantics tree exposes to assistive tech.
List<String> _rootSemanticsLabels(WidgetTester tester) {
  final view = tester.binding.renderViews.first;
  final root = view.owner!.semanticsOwner!.rootSemanticsNode!;
  final labels = <String>[];
  void visit(SemanticsNode node) {
    if (node.label.isNotEmpty) {
      labels.add(node.label);
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return labels;
}

/// Counting all dirty elements includes the provider scope that the bloc
/// event wakes; the page and its rows are what must stay quiet.
int _dirtyTreeCount(WidgetTester tester, Finder root) {
  var count = 0;
  void visit(Element element) {
    if (element.dirty) {
      count += 1;
    }
    element.visitChildren(visit);
  }

  visit(tester.element(root));
  return count;
}

bool _isElementUnder(Element element, Element root) {
  if (identical(element, root)) {
    return true;
  }
  var inside = false;
  element.visitAncestorElements((ancestor) {
    if (identical(ancestor, root)) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

/// Counts real rebuilds in [root]'s subtree for one frame. The provider
/// scope itself may rebuild on every bloc event; the page below it must not.
Future<int> _countRebuildsUnder(WidgetTester tester, Element root) async {
  var count = 0;
  final saved = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtBefore) {
    if (_isElementUnder(element, root)) {
      count += 1;
    }
  };
  try {
    await tester.pump();
  } finally {
    debugOnRebuildDirtyWidget = saved;
  }
  return count;
}

void _useKeyboardHighlight() {
  final previous = FocusManager.instance.highlightStrategy;
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() => FocusManager.instance.highlightStrategy = previous);
}
