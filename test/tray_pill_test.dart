import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/running_crescent.dart';
import 'package:trickster/src/bar/tray.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/theme/accent.dart';

import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

SystemTrayItem _item(
  String id, {
  String title = 'Item',
  SystemTrayStatus status = SystemTrayStatus.active,
}) {
  return SystemTrayItem(
    id: id,
    title: title,
    status: status,
    iconName: 'icon',
    iconThemePath: '',
    iconPixmap: null,
    menuAvailable: false,
    primaryOpensMenu: false,
  );
}

Future<void> _pump(
  WidgetTester tester,
  List<SystemTrayItem> items,
  void Function(SystemTrayItem item, Offset position) onActivate, {
  bool disableAnimations = false,
}) {
  return tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          child: Center(
            child: TrayPill(
              accent: _accent,
              items: items,
              onActivate: onActivate,
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _attentionTransform(Finder indicator) =>
    find.ancestor(of: indicator, matching: find.byType(Transform));

double _rotationOf(WidgetTester tester, Finder indicator) {
  final transform = tester.widget<Transform>(
    _attentionTransform(indicator).first,
  );
  final m = transform.transform.storage;
  return math.atan2(m[1], m[0]);
}

void main() {
  testWidgets('renders one button per item and activates the tapped one', (
    tester,
  ) async {
    final pressed = <(SystemTrayItem, Offset)>[];
    await _pump(tester, [
      _item('a', title: 'Alpha'),
      _item('b', title: 'Beta'),
    ], (item, position) => pressed.add((item, position)));

    expect(find.byKey(const ValueKey<String>('tray-item-a')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tray-item-b')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('tray-item-b')));
    await tester.pump();
    expect(pressed.single.$1.id, 'b');
    expect(pressed.single.$2, isA<Offset>());
  });

  testWidgets('semantics announce the title and status', (tester) async {
    await _pump(tester, [
      _item('a', title: 'Alpha'),
      _item('b', title: 'Beta', status: SystemTrayStatus.needsAttention),
    ], (item, position) {});

    expect(find.bySemanticsLabel('Alpha'), findsOneWidget);
    expect(find.bySemanticsLabel('Beta'), findsOneWidget);
    final semantics = tester.getSemantics(find.bySemanticsLabel('Beta'));
    expect(semantics.value, 'Needs attention');
  });

  testWidgets('untitled passive items fall back to a tray label', (
    tester,
  ) async {
    await _pump(tester, [
      _item('c', title: '', status: SystemTrayStatus.passive),
    ], (item, position) {});

    expect(find.bySemanticsLabel('icon'), findsOneWidget);
    final semantics = tester.getSemantics(find.bySemanticsLabel('icon'));
    expect(semantics.value, 'Passive');
  });

  testWidgets('every tray item paints a top crescent with accent and gap', (
    tester,
  ) async {
    await _pump(tester, [
      _item('a', title: 'Alpha'),
      _item('b', title: 'Beta', status: SystemTrayStatus.needsAttention),
    ], (item, position) {});

    for (final id in ['a', 'b']) {
      final indicator = find.byKey(ValueKey<String>('tray-running-$id'));
      expect(indicator, findsOneWidget);
      final crescent = tester.widget<RunningCrescent>(indicator);
      expect(crescent.color, _accent.color);
      expect(crescent.side, RunningCrescentSide.top);
      expect(tester.getSize(indicator), const Size(22, 22));
      final paint = tester.widget<CustomPaint>(
        find.descendant(of: indicator, matching: find.byType(CustomPaint)),
      );
      final painter = paint.painter! as RunningCrescentPainter;
      expect(painter.color, _accent.color);
      expect(painter.side, RunningCrescentSide.top);
      final path = painter.buildPath(const Size(22, 22));
      // Top crescent: thick across the top center, open at the bottom center.
      expect(path.contains(const Offset(11, 1)), isTrue);
      expect(path.contains(const Offset(11, 21)), isFalse);
      expect(path.contains(const Offset(11, 11)), isFalse);
      expect(
        RunningCrescentPainter.thicknessAt(
          -math.pi / 2,
          side: RunningCrescentSide.top,
        ),
        closeTo(2.0, 0.01),
      );
      expect(
        RunningCrescentPainter.thicknessAt(
          math.pi / 2,
          side: RunningCrescentSide.top,
        ),
        lessThan(0.05),
      );
      for (final metric in path.computeMetrics()) {
        for (var d = 0.0; d <= metric.length; d += 0.25) {
          final point = metric.getTangentForOffset(d)!.position;
          expect(point.dx, inInclusiveRange(0, 22));
          expect(point.dy, inInclusiveRange(0, 22));
        }
      }
    }

    // The 10 px tray icon keeps ~2 logical px clearance from the inner hole
    // even at its closest top corner.
    expect(TrayItemButton.iconExtent, 10);
    expect(RunningCrescentPainter.innerRadius, greaterThan(5 + 2));
    final innerCenter = Offset(11, 11 + RunningCrescentPainter.innerOffset);
    final cornerGap =
        RunningCrescentPainter.innerRadius -
        (const Offset(16, 6) - innerCenter).distance;
    expect(cornerGap, closeTo(2.03, 0.1));
    expect(cornerGap, greaterThanOrEqualTo(1.9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('attention swings the top crescent as a looping pendulum', (
    tester,
  ) async {
    final pressed = <SystemTrayItem>[];
    await _pump(tester, [
      _item('b', title: 'Beta', status: SystemTrayStatus.needsAttention),
    ], (item, position) => pressed.add(item));

    final indicator = find.byKey(const ValueKey<String>('tray-running-b'));
    expect(indicator, findsOneWidget);
    final attention = find.byKey(const ValueKey<String>('tray-attention-b'));
    expect(attention, findsOneWidget);
    final crescent = tester.widget<RunningCrescent>(indicator);
    expect(crescent.color, _accent.color);
    expect(crescent.side, RunningCrescentSide.top);
    expect(_attentionTransform(indicator), findsOneWidget);
    final startAngle = _rotationOf(tester, indicator);
    expect(startAngle, closeTo(RunningCrescentPendulum.rotationAt(0), 0.15));

    await tester.pump(const Duration(milliseconds: 400));
    final opposite = _rotationOf(tester, indicator);
    expect(opposite, closeTo(RunningCrescentPendulum.rotationAt(1 / 6), 0.15));
    expect(opposite, lessThan(0));
    expect(opposite.abs(), greaterThan(startAngle.abs()));

    // Clicking still activates immediately while the pendulum loops.
    await tester.tap(find.byKey(const ValueKey<String>('tray-item-b')));
    expect(pressed.single.id, 'b');
    await tester.pump(
      RunningCrescentPendulum.period - const Duration(milliseconds: 400),
    );
    expect(_attentionTransform(indicator), findsOneWidget);
    expect(_rotationOf(tester, indicator), closeTo(startAngle, 0.2));
  });

  testWidgets('disableAnimations shows a static attention dot instead', (
    tester,
  ) async {
    final pressed = <SystemTrayItem>[];
    await _pump(
      tester,
      [_item('b', title: 'Beta', status: SystemTrayStatus.needsAttention)],
      (item, position) => pressed.add(item),
      disableAnimations: true,
    );

    final indicator = find.byKey(const ValueKey<String>('tray-running-b'));
    expect(indicator, findsOneWidget);
    expect(_attentionTransform(indicator), findsNothing);
    final dot = find.byKey(const ValueKey<String>('tray-attention-b'));
    expect(dot, findsOneWidget);
    expect(tester.getSize(dot), const Size(4, 4));
    final cellRect = tester.getRect(indicator);
    final localCenter = tester.getRect(dot).center - cellRect.topLeft;
    expect(localCenter.dx, closeTo(11, 0.1));
    expect(localCenter.dy, closeTo(20, 0.1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_attentionTransform(indicator), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('tray-item-b')));
    expect(pressed.single.id, 'b');
  });

  testWidgets('hovered tray icon pops out at 2x above the card unclipped', (
    tester,
  ) async {
    await _pump(tester, [_item('a', title: 'Alpha')], (item, position) {});

    final button = find.byKey(const ValueKey<String>('tray-item-a'));
    final card = find.byType(SystemBarCard);
    final overlay = find.byKey(const ValueKey<String>('tray-hover-a'));
    final beforeRect = tester.getRect(button);
    final beforeCardRect = tester.getRect(card);
    expect(overlay, findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(button));
    await tester.pump();
    await tester.pump();
    expect(overlay, findsOneWidget);
    final scaleTransition = find.ancestor(
      of: overlay,
      matching: find.byType(ScaleTransition),
    );
    double scale() =>
        tester.widget<ScaleTransition>(scaleTransition.first).scale.value;
    expect(scale(), closeTo(1.0, 0.05));
    await tester.pump(const Duration(milliseconds: 75));
    expect(scale(), greaterThan(1.0));
    expect(scale(), lessThan(2.0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(scale(), closeTo(2.0, 0.01));
    final cardRender = tester.renderObject(card);
    RenderObject? ancestor = tester.renderObject(overlay).parent;
    var underCard = false;
    while (ancestor != null) {
      if (ancestor == cardRender) {
        underCard = true;
        break;
      }
      ancestor = ancestor.parent;
    }
    expect(underCard, isFalse);
    expect(
      find.ancestor(of: overlay, matching: find.byType(ClipRRect)),
      findsNothing,
    );
    final overlayRect = tester.getRect(overlay);
    expect(overlayRect.width, closeTo(20, 0.5));
    expect(overlayRect.center.dx, closeTo(beforeRect.center.dx, 0.5));
    expect(tester.getRect(button), beforeRect);
    expect(tester.getRect(card), beforeCardRect);
    expect(tester.getSize(button), const Size(22, 22));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('tray-running-a'))),
      const Size(22, 22),
    );
    expect(tester.takeException(), isNull);

    await gesture.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(scale(), greaterThan(1.0));
    expect(scale(), lessThan(2.0));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(overlay, findsNothing);
    expect(tester.getRect(button), beforeRect);
    expect(tester.getRect(card), beforeCardRect);
  });
}
