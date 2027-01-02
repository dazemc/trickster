import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/blur_region.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/state/settings_bloc.dart';

import 'support/strip_harness.dart';

List<Rect> _blurCardRects(WidgetTester tester) {
  final finder = find.byType(BlurRegion);
  return [
    for (var i = 0; i < finder.evaluate().length; i += 1)
      tester.getRect(finder.at(i)),
  ];
}

void _expectRegionsMatchBlurCards(WidgetTester tester, List<Rect> regions) {
  final cards = _blurCardRects(tester);
  expect(cards, isNotEmpty);
  expect(regions, isNotEmpty);
  final rows = <String>[];
  for (final row in regions) {
    expect(row.height, closeTo(1, 0.001));
    final covered = cards.any(
      (card) =>
          row.left >= card.left - 0.01 &&
          row.right <= card.right + 0.01 &&
          row.top >= card.top - 0.01 &&
          row.bottom <= card.bottom + 0.01,
    );
    expect(covered, isTrue, reason: 'stale region $row outside cards $cards');
    rows.add('${row.left},${row.top},${row.right}');
  }
  expect(rows.toSet().length, rows.length, reason: 'duplicate region rows');
  for (final card in cards) {
    final cardRows = regions
        .where(
          (row) =>
              row.left >= card.left - 0.01 &&
              row.right <= card.right + 0.01 &&
              row.top >= card.top - 0.01 &&
              row.bottom <= card.bottom + 0.01,
        )
        .toList();
    expect(
      cardRows.length,
      card.height.round(),
      reason: 'card $card rows=${cardRows.length}',
    );
    final top = cardRows.map((row) => row.top).reduce((a, b) => a < b ? a : b);
    expect(top, closeTo(card.top, 0.01));
    final right = cardRows
        .map((row) => row.right)
        .reduce((a, b) => a > b ? a : b);
    expect(right, closeTo(card.right, 0.2));
  }
}

Future<void> _applySettings(WidgetTester tester, BarSettings settings) async {
  tester
      .element(find.byType(TricksterBarStrip))
      .read<SettingsBloc>()
      .add(SettingsLoaded(settings));
  await tester.pumpAndSettle();
}

BarSettings _settingsFor(BarDefinition bar) {
  return BarSettings(
    bars: [bar],
    barsDefined: true,
    modules: bar.modules,
    modulePlacement: bar.modulePlacement,
    moduleGroups: bar.moduleGroups,
  );
}

void _useWideStrip(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 120);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('reports pill rects and clears them on unmount', (tester) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);

    Widget tree({required int cards, Alignment alignment = Alignment.topLeft}) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: alignment,
          child: BlurRegionScope(
            controller: controller,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < cards; i++)
                  BlurRegion(
                    key: ValueKey<int>(i),
                    child: const SizedBox(width: 40, height: 10),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(tree(cards: 2));
    await tester.pump();
    expect(sent, isNotEmpty);
    // Each 40x10 card becomes ten one-pixel strips; the rounded ends are
    // narrower than the straight middle.
    expect(sent.last, hasLength(20));
    expect(sent.last.every((rect) => rect.height == 1), isTrue);
    final widths = sent.last.map((rect) => rect.width).toList();
    expect(widths.reduce((a, b) => a > b ? a : b), closeTo(40, 0.1));
    expect(widths.any((width) => width < 35), isTrue);

    await tester.pumpWidget(tree(cards: 2, alignment: Alignment.center));
    await tester.pump();
    expect(sent.last, hasLength(20));
    expect(sent.last.first.left, greaterThan(0));

    await tester.pumpWidget(tree(cards: 1, alignment: Alignment.center));
    await tester.pump();
    expect(sent.last, hasLength(10));

    await tester.pumpWidget(tree(cards: 0));
    await tester.pump();
    expect(sent.last, isEmpty);
  });

  testWidgets('unchanged bounds reuse cached scanlines and send once', (
    tester,
  ) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: BlurRegionScope(
          controller: controller,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              BlurRegion(child: SizedBox(width: 40, height: 10)),
              BlurRegion(child: SizedBox(width: 40, height: 10)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(sent, hasLength(1));
    final builds = controller.debugRegionBuilds;
    expect(builds, 2);

    for (var i = 0; i < 30; i++) {
      if (i.isEven) {
        controller.refresh();
      } else {
        controller.resend();
      }
      await tester.pump();
    }
    expect(sent, hasLength(1));
    expect(controller.debugRegionBuilds, builds);
  });

  testWidgets('moving one pill rebuilds one provider and sends one list', (
    tester,
  ) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);

    Widget tree({required double secondLeft}) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: BlurRegionScope(
          controller: controller,
          child: Stack(
            children: [
              const Positioned(
                left: 0,
                top: 0,
                child: BlurRegion(child: SizedBox(width: 40, height: 10)),
              ),
              Positioned(
                left: secondLeft,
                top: 20,
                child: const BlurRegion(child: SizedBox(width: 40, height: 10)),
              ),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(tree(secondLeft: 0));
    await tester.pump();
    expect(sent, hasLength(1));
    final builds = controller.debugRegionBuilds;
    expect(builds, 2);

    await tester.pumpWidget(tree(secondLeft: 20));
    await tester.pump();
    expect(sent, hasLength(2));
    expect(controller.debugRegionBuilds, builds + 1);
    expect(sent.last, hasLength(20));
  });

  testWidgets('dispose before the scheduled flush is safe', (tester) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    controller.register('card', () => const Rect.fromLTWH(0, 0, 40, 10));
    controller.dispose();
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(sent, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('degenerate bounds produce one rect or none', (tester) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);

    controller.register('tiny', () => const Rect.fromLTWH(0, 0, 1, 1));
    controller.register('flat', () => const Rect.fromLTWH(0, 20, 40, 1));
    controller.register('missing', () => null);
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(sent, hasLength(1));
    expect(sent.last, hasLength(2));
    expect(sent.last.every((rect) => rect.height == 1), isTrue);

    controller.unregister('missing');
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(sent, hasLength(1));
  });

  testWidgets('disabled or degenerate bounds are skipped safely', (
    tester,
  ) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);
    var providerBounds = const Rect.fromLTWH(0, 0, 40, 10);

    controller.register('valid', () => const Rect.fromLTWH(0, 0, 40, 10));
    controller.register(
      'infinite',
      () => const Rect.fromLTWH(0, 0, double.infinity, 10),
    );
    controller.register(
      'infiniteY',
      () => const Rect.fromLTWH(0, 0, 40, double.infinity),
    );
    controller.register('nan', () => const Rect.fromLTWH(0, 0, double.nan, 10));
    controller.register('zero', () => const Rect.fromLTWH(0, 0, 0, 10));
    controller.register('empty', () => const Rect.fromLTWH(0, 0, 10, 0));
    controller.register('changing', () => providerBounds);
    controller.register('throwing', () => throw StateError('layout gone'));

    tester.binding.scheduleFrame();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(sent, hasLength(1));
    expect(sent.last, hasLength(20));
    expect(sent.last.every((rect) => rect.height == 1), isTrue);

    // A previously valid provider turning non-finite drops its cached rows
    // without aborting the others or throwing.
    providerBounds = const Rect.fromLTWH(0, 0, double.nan, double.infinity);
    controller.refresh();
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(sent.last, hasLength(10));
  });

  testWidgets('without a scope pills keep rendering', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: BlurRegion(child: SizedBox(width: 10, height: 10)),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('entrance motion keeps blur regions on the moving pill', (
    tester,
  ) async {
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: BlurRegionScope(
            controller: controller,
            child: const SystemBarEntrance(
              index: 0,
              horizontal: true,
              child: BlurRegion(child: SizedBox(width: 40, height: 10)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectRegionsMatchBlurCards(tester, sent.last);
  });

  testWidgets('strip re-sends new pill rects when group membership changes', (
    tester,
  ) async {
    _useWideStrip(tester);
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);
    final initial = BarDefinition(
      id: 'default',
      modules: const ['cpu', 'ram', 'disk', 'network', 'opencode'],
      moduleGroups: const [
        ['cpu', 'ram'],
        ['disk', 'network'],
      ],
    );
    final settings = _settingsFor(initial);
    await pumpBarHarness(
      tester,
      settings: settings,
      definition: initial,
      blurRegions: controller,
      disableAnimations: true,
    );
    await tester.pumpAndSettle();
    final sentBefore = sent.length;
    final buildsBefore = controller.debugRegionBuilds;
    _expectRegionsMatchBlurCards(tester, sent.last);
    final groupLeftBefore = _blurCardRects(tester).first.left;

    final regrouped = BarDefinition(
      id: 'default',
      modules: const ['cpu', 'ram', 'disk', 'network', 'opencode'],
      moduleGroups: const [
        ['cpu', 'ram'],
        ['disk', 'network', 'opencode'],
      ],
    );
    await _applySettings(
      tester,
      settings.copyWith(
        revision: 2,
        bars: [regrouped],
        modules: regrouped.modules,
        moduleGroups: regrouped.moduleGroups,
      ),
    );
    expect(sent.length, greaterThan(sentBefore));
    expect(controller.debugRegionBuilds, greaterThan(buildsBefore));
    _expectRegionsMatchBlurCards(tester, sent.last);
    expect(_blurCardRects(tester).first.left, isNot(groupLeftBefore));
  });

  testWidgets('unchanged strip rebuild keeps cached regions and sends once', (
    tester,
  ) async {
    _useWideStrip(tester);
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);
    final bar = BarDefinition(id: 'default', modules: const ['cpu', 'ram']);
    final settings = _settingsFor(bar);
    await pumpBarHarness(
      tester,
      settings: settings,
      definition: bar,
      blurRegions: controller,
      disableAnimations: true,
    );
    await tester.pumpAndSettle();
    final sentBefore = sent.length;
    final buildsBefore = controller.debugRegionBuilds;
    _expectRegionsMatchBlurCards(tester, sent.last);

    await _applySettings(tester, settings.copyWith(revision: 2));
    expect(sent.length, sentBefore);
    expect(controller.debugRegionBuilds, buildsBefore);
    _expectRegionsMatchBlurCards(tester, sent.last);
  });

  testWidgets('reorder-only strip change updates moved pill rects', (
    tester,
  ) async {
    _useWideStrip(tester);
    final sent = <List<Rect>>[];
    final controller = BlurRegionController(onRegions: sent.add);
    addTearDown(controller.dispose);
    final initial = BarDefinition(
      id: 'default',
      modules: const ['disk', 'network'],
    );
    final settings = _settingsFor(initial);
    await pumpBarHarness(
      tester,
      settings: settings,
      definition: initial,
      blurRegions: controller,
      disableAnimations: true,
    );
    await tester.pumpAndSettle();
    final sentBefore = sent.length;
    final buildsBefore = controller.debugRegionBuilds;
    _expectRegionsMatchBlurCards(tester, sent.last);
    final leftsBefore = [for (final rect in _blurCardRects(tester)) rect.left];

    final reordered = BarDefinition(
      id: 'default',
      modules: const ['network', 'disk'],
    );
    await _applySettings(
      tester,
      settings.copyWith(
        revision: 2,
        bars: [reordered],
        modules: reordered.modules,
      ),
    );
    expect(sent.length, greaterThan(sentBefore));
    expect(controller.debugRegionBuilds, greaterThan(buildsBefore));
    _expectRegionsMatchBlurCards(tester, sent.last);
    final leftsAfter = [for (final rect in _blurCardRects(tester)) rect.left];
    expect(leftsAfter, isNot(leftsBefore));
  });
}
