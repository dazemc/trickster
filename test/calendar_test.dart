import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:trickster/src/bar/calendar.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/overlay_panel.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/state/calendar_bloc.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

class _RecordingLayerShell extends LayerShell {
  _RecordingLayerShell()
    : super(channel: const MethodChannel('test/trickster'));

  final opened = <int>[];
  final shown = <int>[];
  final closed = <int>[];
  var nextViewId = 100;

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async {
    opened.add(barViewId);
    return nextViewId++;
  }

  @override
  Future<void> showMenuSurface({required int viewId}) async {
    shown.add(viewId);
  }

  @override
  Future<void> closeMenuSurface({required int viewId}) async {
    closed.add(viewId);
  }
}

CalendarRequested _request({
  DateTime? month,
  Offset click = const Offset(120, 10),
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
}) {
  return CalendarRequested(
    barViewId: 0,
    month: month ?? DateTime(2026, 1, 15),
    accent: _accent,
    click: click,
    side: side,
    thickness: thickness,
  );
}

/// Pumps the surface the way the app's overlay entry does: driven by the
/// bloc state, so month changes and dismissal flow through the same path.
Future<void> _pumpSurface(
  WidgetTester tester,
  CalendarBloc calendar, {
  Offset click = const Offset(120, 10),
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
  Size size = const Size(800, 600),
  bool hostedBlur = true,
  bool hostBlur = true,
  double popupOpacity = 1,
}) async {
  calendar.add(_request(click: click, side: side, thickness: thickness));
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => SettingsBloc(
            BarSettings(
              appearance: AppearanceOptions(
                blur: hostedBlur,
                popupOpacity: popupOpacity,
              ),
            ),
          ),
        ),
        BlocProvider(
          create: (_) =>
              CapabilitiesBloc(initial: Capabilities(blur: hostBlur)),
        ),
        BlocProvider<CalendarBloc>.value(value: calendar),
      ],
      child: TricksterLocalizationScope(
        locale: const Locale('en', 'US'),
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: BlocBuilder<CalendarBloc, CalendarState>(
            builder: (context, state) {
              final session = state.session;
              if (session == null) {
                return const SizedBox.shrink();
              }
              return CalendarSurface(session: session);
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Rect _panelRect(WidgetTester tester) {
  return tester.getRect(find.byKey(const ValueKey<String>('calendar-panel')));
}

/// The panel's own background decoration (the first box under the key).
BoxDecoration _panelDecoration(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byKey(const ValueKey<String>('calendar-panel')),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return box.decoration as BoxDecoration;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
  });

  test('opening creates and shows an overlay surface for the month', () async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);

    calendar.add(_request(month: DateTime(2026, 1, 15)));
    final open = await calendar.stream.firstWhere((state) => state.isOpen);

    expect(shell.opened, [0]);
    expect(shell.shown, [100]);
    expect(open.session!.viewId, 100);
    expect(open.session!.month, DateTime(2026, 1));
    expect(open.isCalendarView(100), isTrue);
  });

  test('dismissing closes the surface and forgets the session', () async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    calendar.add(_request());
    await calendar.stream.firstWhere((state) => state.isOpen);

    calendar.add(const CalendarDismissed());
    final closed = await calendar.stream.firstWhere((state) => !state.isOpen);

    expect(shell.closed, [100]);
    expect(closed.session, isNull);
    expect(closed.isCalendarView(100), isTrue);
  });

  test('changing the month keeps the same surface', () async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    calendar.add(_request());
    await calendar.stream.firstWhere((state) => state.isOpen);

    calendar.add(const CalendarMonthShifted(1));
    final next = await calendar.stream.firstWhere(
      (state) => state.session?.month == DateTime(2026, 2),
    );

    expect(next.session!.viewId, 100);
    expect(shell.opened, hasLength(1));
    expect(shell.closed, isEmpty);
  });

  test('other overlays keep the default 8 px gap from the strip', () {
    const delegate = OverlayPanelLayoutDelegate(
      anchor: Offset(400, 32),
      side: SystemBarSide.top,
    );

    final position = delegate.getPositionForChild(
      const Size(800, 600),
      const Size(200, 100),
    );

    expect(delegate.margin, OverlayPanelLayoutDelegate.defaultMargin);
    expect(delegate.offset, 0);
    expect(position.dx, 300);
    expect(position.dy, 32 + 8);
  });

  test('retaining views drops the ids the engine no longer owns', () async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    calendar.add(_request());
    await calendar.stream.firstWhere((state) => state.isOpen);

    calendar.add(const CalendarViewsRetained(<int>{7}));
    final retained = await calendar.stream.firstWhere(
      (state) => !state.isCalendarView(100),
    );

    expect(retained.session, isNull);
  });

  testWidgets('the surface renders the month grid and marks today', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);

    expect(find.text('January 2026'), findsOneWidget);
    // Monday-first: January 2026 starts on Thursday, so the grid opens on
    // December 29 and runs six full weeks.
    expect(
      find.byKey(const ValueKey<String>('calendar-day-2025-12-29')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('calendar-day-2026-01-15')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('calendar-day-2026-02-08')),
      findsOneWidget,
    );
  });

  testWidgets('the arrows move the month', (tester) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);

    await tester.tap(find.byKey(const ValueKey<String>('calendar-next')));
    await tester.pumpAndSettle();
    expect(find.text('February 2026'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('calendar-prev')));
    await tester.tap(find.byKey(const ValueKey<String>('calendar-prev')));
    await tester.pumpAndSettle();
    expect(find.text('December 2025'), findsOneWidget);
  });

  testWidgets('escape dismisses the calendar', (tester) async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);
    expect(find.text('January 2026'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('January 2026'), findsNothing);
    expect(calendar.state.session, isNull);
    expect(shell.closed, [100]);
  });

  testWidgets('tapping outside dismisses the calendar', (tester) async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);
    expect(find.text('January 2026'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text('January 2026'), findsNothing);
    expect(shell.closed, [100]);
  });

  testWidgets('tapping a day keeps the calendar open', (tester) async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);

    await tester.tap(
      find.byKey(const ValueKey<String>('calendar-day-2026-01-15')),
    );
    await tester.pumpAndSettle();

    expect(find.text('January 2026'), findsOneWidget);
    expect(shell.closed, isEmpty);
  });

  testWidgets(
    'the panel sits offset from a top strip and centers on click',
    (tester) async {
      final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
      addTearDown(calendar.close);
      await _pumpSurface(tester, calendar, click: const Offset(400, 16));

      final rect = _panelRect(tester);
      // 32 px strip: top edge = strip thickness + gap of the same thickness.
      expect(rect.top, 32 + 32);
      expect(rect.top, isNot(32));
      expect(rect.bottom, greaterThan(32 + 32));
      expect(rect.center.dx, moreOrLessEquals(400));
    },
  );

  testWidgets(
    'the panel sits offset from a bottom strip and centers on click',
    (tester) async {
      final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
      addTearDown(calendar.close);
      await _pumpSurface(
        tester,
        calendar,
        click: const Offset(400, 588),
        side: SystemBarSide.bottom,
      );

      final rect = _panelRect(tester);
      expect(rect.bottom, 600 - 32 - 32);
      expect(rect.bottom, isNot(600 - 32));
      expect(rect.top, lessThan(600 - 32 - 32));
      expect(rect.center.dx, moreOrLessEquals(400));
    },
  );

  testWidgets('the panel sits offset from a left strip and centers', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(
      tester,
      calendar,
      click: const Offset(16, 300),
      side: SystemBarSide.left,
    );

    final rect = _panelRect(tester);
    expect(rect.left, 32 + 32);
    expect(rect.left, isNot(32));
    expect(rect.right, greaterThan(32 + 32));
    expect(rect.center.dy, moreOrLessEquals(300));
  });

  testWidgets('the panel sits offset from a right strip and centers', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(
      tester,
      calendar,
      click: const Offset(784, 300),
      side: SystemBarSide.right,
    );

    final rect = _panelRect(tester);
    expect(rect.right, 800 - 32 - 32);
    expect(rect.right, isNot(800 - 32));
    expect(rect.left, lessThan(800 - 32 - 32));
    expect(rect.center.dy, moreOrLessEquals(300));
  });

  testWidgets('the offset follows the triggering strip thickness', (
    tester,
  ) async {
    // The live multi-bar layout has a 34 px top bar and a 32 px bottom bar;
    // the panel must honor whichever strip's clock opened it.
    final top = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(top.close);
    await _pumpSurface(
      tester,
      top,
      click: const Offset(400, 17),
      thickness: 34,
    );
    final topRect = _panelRect(tester);
    expect(topRect.top, 34 + 34);
    expect(topRect.top, isNot(34));
    expect(topRect.top, isNot(34 + 8));

    final bottom = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(bottom.close);
    await _pumpSurface(
      tester,
      bottom,
      click: const Offset(400, 588),
      side: SystemBarSide.bottom,
      thickness: 32,
    );
    final bottomRect = _panelRect(tester);
    expect(bottomRect.bottom, 600 - 32 - 32);
    expect(bottomRect.bottom, isNot(600 - 32));
    expect(bottomRect.bottom, isNot(600 - 32 - 8));

    final vertical = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(vertical.close);
    await _pumpSurface(
      tester,
      vertical,
      click: const Offset(16, 300),
      side: SystemBarSide.left,
      thickness: 30,
    );
    final verticalRect = _panelRect(tester);
    expect(verticalRect.left, 30 + 30);
    expect(verticalRect.left, isNot(30));
  });

  testWidgets('the panel clamps inside the output near either side edge', (
    tester,
  ) async {
    final right = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(right.close);
    await _pumpSurface(tester, right, click: const Offset(790, 16));
    final rightRect = _panelRect(tester);
    expect(rightRect.right, 800);
    expect(rightRect.left, 800 - rightRect.width);
    expect(rightRect.top, 32 + 32);

    final left = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(left.close);
    await _pumpSurface(tester, left, click: const Offset(5, 16));
    final leftRect = _panelRect(tester);
    expect(leftRect.left, 0);
    expect(leftRect.right, leftRect.width);
    expect(leftRect.top, 32 + 32);
  });

  testWidgets('the panel clamps inside the output for vertical strips', (
    tester,
  ) async {
    final top = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(top.close);
    await _pumpSurface(
      tester,
      top,
      click: const Offset(16, 5),
      side: SystemBarSide.left,
    );
    final topRect = _panelRect(tester);
    expect(topRect.top, 0);
    expect(topRect.left, 32 + 32);

    final bottom = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(bottom.close);
    await _pumpSurface(
      tester,
      bottom,
      click: const Offset(784, 590),
      side: SystemBarSide.right,
    );
    final bottomRect = _panelRect(tester);
    expect(bottomRect.bottom, 600);
    expect(bottomRect.right, 800 - 32 - 32);
  });

  testWidgets('a clock in a strip passes that strip geometry to the calendar', (
    tester,
  ) async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => ClockBloc()),
          BlocProvider<CalendarBloc>(create: (_) => calendar),
          BlocProvider(create: (_) => OverlayTooltipBloc(layerShell: shell)),
        ],
        child: TricksterLocalizationScope(
          locale: const Locale('en', 'US'),
          child: const StripGeometry(
            side: SystemBarSide.bottom,
            thickness: 32,
            child: Center(child: ClockPill(accent: _accent)),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(ClockPill));
    await tester.pumpAndSettle();

    final session = calendar.state.session;
    expect(session, isNotNull);
    expect(session!.side, SystemBarSide.bottom);
    expect(session.thickness, 32);
  });

  testWidgets('the panel is fully opaque at default popup opacity', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar);

    final decoration = _panelDecoration(tester);
    expect(decoration.color, _accent.cardFill());
    expect(decoration.color!.a, 1);
    expect(decoration.gradient, isNull);
  });

  testWidgets('the panel keeps the accent fill when hosted blur is off', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar, hostedBlur: false);

    final decoration = _panelDecoration(tester);
    expect(decoration.color, _accent.cardFill());
    expect(decoration.gradient, isNull);
  });

  testWidgets('the panel keeps the accent fill without host blur support', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar, hostBlur: false);

    final decoration = _panelDecoration(tester);
    expect(decoration.color, _accent.cardFill());
    expect(decoration.gradient, isNull);
  });

  testWidgets('the panel uses the configured popup opacity fill', (
    tester,
  ) async {
    final calendar = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(calendar.close);
    await _pumpSurface(tester, calendar, popupOpacity: 0.5);

    final half = _panelDecoration(tester);
    expect(half.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(half.gradient, isNull);

    final noBlur = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(noBlur.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, noBlur, hostedBlur: false, popupOpacity: 0.5);
    final filled = _panelDecoration(tester);
    expect(filled.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(filled.gradient, isNull);

    final transparent = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(transparent.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, transparent, popupOpacity: 0);
    final hidden = _panelDecoration(tester);
    expect(hidden.color!.a, 0);
    expect(hidden.gradient, isNull);

    final opaque = CalendarBloc(layerShell: _RecordingLayerShell());
    addTearDown(opaque.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, opaque, popupOpacity: 1);
    final full = _panelDecoration(tester);
    expect(full.color, _accent.cardFill());
    expect(full.color!.a, 1);
    expect(full.gradient, isNull);
  });

  testWidgets('tapping the clock opens the calendar', (tester) async {
    final shell = _RecordingLayerShell();
    final calendar = CalendarBloc(layerShell: shell);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          // Owned by the tree, so their timers die with it.
          BlocProvider(create: (_) => ClockBloc()),
          BlocProvider<CalendarBloc>(create: (_) => calendar),
          BlocProvider(create: (_) => OverlayTooltipBloc(layerShell: shell)),
        ],
        child: TricksterLocalizationScope(
          locale: const Locale('en', 'US'),
          child: const Center(child: ClockPill(accent: _accent)),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(ClockPill));
    await tester.pumpAndSettle();

    expect(shell.opened, [tester.view.viewId]);
    expect(calendar.state.isOpen, isTrue);
  });
}
