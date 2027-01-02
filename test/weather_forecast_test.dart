import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/weather_forecast.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/overlay_coordinator.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/state/calendar_bloc.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/weather_bloc.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

class _RecordingLayerShell extends LayerShell {
  _RecordingLayerShell()
    : super(channel: const MethodChannel('test/trickster/weather-forecast'));

  final events = <String>[];
  final openedBarViewIds = <int>[];
  final openedSides = <String>[];
  final openedKinds = <MenuSurfaceKind>[];
  final shown = <int>[];
  final closed = <int>[];
  final Map<MenuSurfaceKind, int> _views = <MenuSurfaceKind, int>{};
  var nextViewId = 100;
  var failOpen = false;

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async {
    if (failOpen) {
      return null;
    }
    openedBarViewIds.add(barViewId);
    openedSides.add(side);
    openedKinds.add(kind);
    final viewId = _views.putIfAbsent(kind, () => nextViewId++);
    events.add('open-$viewId');
    return viewId;
  }

  @override
  Future<void> showMenuSurface({required int viewId}) async {
    shown.add(viewId);
    events.add('show-$viewId');
  }

  @override
  Future<void> closeMenuSurface({required int viewId}) async {
    closed.add(viewId);
    events.add('close-$viewId');
  }
}

WeatherForecastRequested _request({
  Offset click = const Offset(120, 10),
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
}) {
  return WeatherForecastRequested(
    barViewId: 0,
    accent: _accent,
    click: click,
    side: side,
    thickness: thickness,
  );
}

WeatherSample _sample({
  String location = 'Tokyo',
  String condition = 'Partly cloudy',
}) {
  return WeatherSample(
    available: true,
    celsius: 12,
    fahrenheit: 53.6,
    feelsLikeCelsius: 10,
    feelsLikeFahrenheit: 50,
    humidity: 64,
    windKmph: 15,
    windMph: 9,
    windDirection: 'NW',
    code: 116,
    condition: condition,
    location: location,
    forecast: [
      WeatherForecastDay(
        date: DateTime(2027, 1, 1),
        minCelsius: 4,
        maxCelsius: 15,
        minFahrenheit: 39.2,
        maxFahrenheit: 59,
        code: 113,
        condition: 'Sunny',
        chanceOfRain: 10,
        sunrise: '07:00',
        sunset: '16:30',
      ),
      WeatherForecastDay(
        date: DateTime(2027, 1, 2),
        minCelsius: 6,
        maxCelsius: 14,
        minFahrenheit: 42.8,
        maxFahrenheit: 57.2,
        code: 116,
        condition: 'Partly cloudy',
        chanceOfRain: 20,
        sunrise: '07:01',
        sunset: '16:31',
      ),
      WeatherForecastDay(
        date: DateTime(2027, 1, 3),
        minCelsius: 5,
        maxCelsius: 13,
        minFahrenheit: 41,
        maxFahrenheit: 55.4,
        code: 296,
        condition: 'Light rain',
        chanceOfRain: 80,
        sunrise: '07:02',
        sunset: '16:42',
      ),
    ],
  );
}

/// Pumps the surface the way the app's overlay entry does: driven by the
/// bloc state, so dismissal flows through the same path.
Future<(WeatherBloc, SettingsBloc)> _pumpSurface(
  WidgetTester tester,
  WeatherForecastBloc forecast, {
  WeatherBloc? weather,
  SettingsBloc? settings,
  Offset click = const Offset(120, 10),
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
  Size size = const Size(800, 600),
  bool hostedBlur = true,
  bool hostBlur = true,
  double popupOpacity = 1,
  Locale locale = const Locale('en', 'US'),
}) async {
  final weatherBloc = weather ?? WeatherBloc(initial: _sample());
  if (weather == null) {
    addTearDown(weatherBloc.close);
  }
  final settingsBloc =
      settings ??
      SettingsBloc(
        BarSettings(
          appearance: AppearanceOptions(
            blur: hostedBlur,
            popupOpacity: popupOpacity,
          ),
        ),
      );
  if (settings == null) {
    addTearDown(settingsBloc.close);
  }
  forecast.add(_request(click: click, side: side, thickness: thickness));
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<WeatherBloc>.value(value: weatherBloc),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
        BlocProvider(
          create: (_) =>
              CapabilitiesBloc(initial: Capabilities(blur: hostBlur)),
        ),
        BlocProvider<WeatherForecastBloc>.value(value: forecast),
      ],
      child: TricksterLocalizationScope(
        locale: locale,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: BlocBuilder<WeatherForecastBloc, WeatherForecastState>(
            builder: (context, state) {
              final session = state.session;
              if (session == null) {
                return const SizedBox.shrink();
              }
              return WeatherForecastSurface(session: session);
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (weatherBloc, settingsBloc);
}

Rect _panelRect(WidgetTester tester) {
  return tester.getRect(
    find.byKey(const ValueKey<String>('weather-forecast-panel')),
  );
}

BoxDecoration _panelDecoration(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byKey(const ValueKey<String>('weather-forecast-panel')),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return box.decoration as BoxDecoration;
}

Future<void> _settle() => pumpEventQueue();

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('zh');
  });

  test('opening creates a weatherForecast overlay surface', () async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);

    forecast.add(_request(click: const Offset(200, 16), thickness: 34));
    final open = await forecast.stream.firstWhere((state) => state.isOpen);

    expect(shell.openedBarViewIds, [0]);
    expect(shell.openedSides, ['top']);
    expect(shell.openedKinds, [MenuSurfaceKind.weatherForecast]);
    expect(shell.shown, [100]);
    final session = open.session!;
    expect(session.viewId, 100);
    expect(session.accent, _accent);
    expect(session.click, const Offset(200, 16));
    expect(session.side, SystemBarSide.top);
    expect(session.thickness, 34);
    expect(open.isForecastView(100), isTrue);
    expect(open.isForecastView(101), isFalse);
  });

  test('dismissing hides the surface and reopening reuses its view', () async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);
    forecast.add(_request());
    await forecast.stream.firstWhere((state) => state.isOpen);

    forecast.add(const WeatherForecastDismissed());
    final dismissed = await forecast.stream.firstWhere(
      (state) => !state.isOpen,
    );
    expect(shell.closed, [100]);
    expect(dismissed.session, isNull);
    expect(dismissed.isForecastView(100), isTrue);

    forecast.add(_request());
    final reopened = await forecast.stream.firstWhere((state) => state.isOpen);
    expect(reopened.session!.viewId, 100);
    expect(shell.openedKinds, [
      MenuSurfaceKind.weatherForecast,
      MenuSurfaceKind.weatherForecast,
    ]);
    expect(shell.shown, [100, 100]);
  });

  test('retaining views drops missing ids but keeps a live session', () async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);
    forecast.add(_request());
    await forecast.stream.firstWhere((state) => state.isOpen);

    forecast.add(const WeatherForecastViewsRetained(<int>{100, 7}));
    await _settle();
    expect(forecast.state.isOpen, isTrue);
    expect(forecast.state.forecastViewIds, {100});

    forecast.add(const WeatherForecastViewsRetained(<int>{999}));
    await _settle();
    expect(forecast.state.isOpen, isFalse);
    expect(forecast.state.forecastViewIds, isEmpty);
  });

  test(
    'views-retained drops a missing live session and releases the claim',
    () async {
      final shell = _RecordingLayerShell();
      final coordinator = OverlayCoordinator();
      final forecast = WeatherForecastBloc(
        layerShell: shell,
        coordinator: coordinator,
      );
      addTearDown(coordinator.dispose);
      addTearDown(forecast.close);
      forecast.add(_request());
      await forecast.stream.firstWhere((state) => state.isOpen);
      expect(coordinator.hasModal, isTrue);

      forecast.add(const WeatherForecastViewsRetained(<int>{999}));
      final retained = await forecast.stream.firstWhere(
        (state) => !state.isOpen,
      );
      expect(retained.session, isNull);
      expect(retained.forecastViewIds, isEmpty);
      expect(coordinator.hasModal, isFalse);
    },
  );

  test('state round-trips its view bookkeeping through JSON', () {
    const state = WeatherForecastState(forecastViewIds: {100, 7});
    expect(state.toJson(), {
      'forecast_views': [7, 100],
    });
    final decoded = WeatherForecastState.fromJson(<String, dynamic>{
      'forecast_views': [7, 100],
    });
    expect(decoded.forecastViewIds, {7, 100});
    expect(decoded.session, isNull);
    expect(
      () => WeatherForecastState.fromJson('nope'),
      throwsA(isA<FormatException>()),
    );
  });

  test('closing the forecast bloc closes its native overlay', () async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    forecast.add(_request());
    await forecast.stream.firstWhere((state) => state.isOpen);
    final viewId = forecast.state.session!.viewId;

    await forecast.close();

    expect(shell.closed, [viewId]);
  });

  test(
    'coordinator dismisses an open calendar before opening forecast',
    () async {
      final shell = _RecordingLayerShell();
      final coordinator = OverlayCoordinator(
        dismissTimeout: const Duration(milliseconds: 50),
      );
      final calendar = CalendarBloc(
        layerShell: shell,
        coordinator: coordinator,
      );
      final forecast = WeatherForecastBloc(
        layerShell: shell,
        coordinator: coordinator,
      );
      addTearDown(coordinator.dispose);
      addTearDown(calendar.close);
      addTearDown(forecast.close);

      calendar.add(
        CalendarRequested(
          barViewId: 0,
          month: DateTime(2027, 1, 1),
          accent: _accent,
          click: const Offset(120, 10),
          side: SystemBarSide.top,
          thickness: 32,
        ),
      );
      await _settle();
      final calendarView = calendar.state.session!.viewId;

      forecast.add(_request());
      await _settle();

      expect(calendar.state.session, isNull);
      expect(forecast.state.isOpen, isTrue);
      final forecastView = forecast.state.session!.viewId;
      expect(shell.closed, contains(calendarView));
      expect(
        shell.events.indexOf('close-$calendarView'),
        lessThan(shell.events.indexOf('open-$forecastView')),
      );

      forecast.add(const WeatherForecastDismissed());
      await _settle();
      expect(coordinator.hasModal, isFalse);
    },
  );

  test('a failed forecast open releases the coordinator claim', () async {
    final shell = _RecordingLayerShell()..failOpen = true;
    final coordinator = OverlayCoordinator();
    final calendar = CalendarBloc(layerShell: shell, coordinator: coordinator);
    final forecast = WeatherForecastBloc(
      layerShell: shell,
      coordinator: coordinator,
    );
    addTearDown(coordinator.dispose);
    addTearDown(calendar.close);
    addTearDown(forecast.close);

    forecast.add(_request());
    await _settle();
    expect(forecast.state.isOpen, isFalse);
    expect(coordinator.hasModal, isFalse);

    shell.failOpen = false;
    calendar.add(
      CalendarRequested(
        barViewId: 0,
        month: DateTime(2027, 1, 1),
        accent: _accent,
        click: const Offset(120, 10),
        side: SystemBarSide.top,
        thickness: 32,
      ),
    );
    await _settle();
    expect(calendar.state.isOpen, isTrue);
  });

  testWidgets('renders place, current conditions, and three forecast days', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast);

    expect(find.text('Tokyo'), findsOneWidget);
    // Current conditions and the second forecast day share the condition.
    expect(find.text('Partly cloudy'), findsNWidgets(2));
    expect(find.text('12°C'), findsOneWidget);

    for (final date in ['2027-01-01', '2027-01-02', '2027-01-03']) {
      expect(
        find.byKey(ValueKey<String>('weather-forecast-day-$date')),
        findsOneWidget,
      );
    }
    final day1 = tester.getRect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-01')),
    );
    final day2 = tester.getRect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-02')),
    );
    final day3 = tester.getRect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-03')),
    );
    expect(day1.left, lessThan(day2.left));
    expect(day2.left, lessThan(day3.left));
    expect(day1.right, lessThanOrEqualTo(day2.left));
    expect(day2.right, lessThanOrEqualTo(day3.left));
    expect(day1.top, moreOrLessEquals(day2.top));
    expect(day2.top, moreOrLessEquals(day3.top));
    expect(day1.height, moreOrLessEquals(day3.height));
    expect(tester.getRect(find.text('Tokyo')).bottom, lessThan(day1.top));
    final high1 = tester.getRect(
      find.byKey(const ValueKey<String>('weather-forecast-high-2027-01-01')),
    );
    final low1 = tester.getRect(
      find.byKey(const ValueKey<String>('weather-forecast-low-2027-01-01')),
    );
    final date1 = tester.getRect(find.text('Fri, Jan 1'));
    final rain1 = tester.getRect(find.textContaining('Rain 10%'));
    final sunrise1 = tester.getRect(find.textContaining('Sunrise 07:00'));
    final sunset1 = tester.getRect(find.textContaining('Sunset 16:30'));
    expect(date1.bottom, lessThan(high1.top));
    expect(high1.center.dy, moreOrLessEquals(low1.center.dy));
    expect(high1.top, lessThan(rain1.top));
    expect(rain1.bottom, lessThanOrEqualTo(sunrise1.top));
    expect(sunrise1.bottom, lessThanOrEqualTo(sunset1.top));
    expect(tester.widget<Text>(find.text('Sunny')).maxLines, 2);
    expect(find.text('Fri, Jan 1'), findsOneWidget);
    expect(find.text('Sat, Jan 2'), findsOneWidget);
    expect(find.text('Sun, Jan 3'), findsOneWidget);
    expect(find.text('Sunny'), findsOneWidget);
    expect(find.text('Light rain'), findsOneWidget);
    expect(find.byIcon(LucideIcons.sun), findsOneWidget);
    expect(find.byIcon(LucideIcons.cloudRain), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('weather-forecast-high-2027-01-01'),
            ),
          )
          .data,
      '15°',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('weather-forecast-low-2027-01-01'),
            ),
          )
          .data,
      '4°',
    );
    expect(find.textContaining('Rain 10%'), findsOneWidget);
    expect(find.textContaining('Rain 20%'), findsOneWidget);
    expect(find.textContaining('Rain 80%'), findsOneWidget);
    expect(find.textContaining('Sunrise 07:00'), findsOneWidget);
    expect(find.textContaining('Sunset 16:30'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('weather-forecast-open-wttr')),
      findsNothing,
    );
    expect(find.text('Open wttr.in'), findsNothing);
  });

  testWidgets('fahrenheit switches the current and forecast temperatures', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    final settings = SettingsBloc(
      const BarSettings(
        weather: WeatherOptions(units: WeatherUnits.fahrenheit),
        appearance: AppearanceOptions(blur: true),
      ),
    );
    addTearDown(settings.close);
    await _pumpSurface(tester, forecast, settings: settings);

    expect(find.text('54°F'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('weather-forecast-high-2027-01-01'),
            ),
          )
          .data,
      '59°',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('weather-forecast-low-2027-01-01'),
            ),
          )
          .data,
      '39°',
    );
    expect(find.text('15°'), findsNothing);
    expect(find.text('4°'), findsNothing);
  });

  testWidgets('the open panel updates live from weather and settings', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    final weather = WeatherBloc(initial: _sample());
    addTearDown(weather.close);
    final settings = SettingsBloc(
      const BarSettings(appearance: AppearanceOptions(blur: true)),
    );
    addTearDown(settings.close);
    await _pumpSurface(tester, forecast, weather: weather, settings: settings);
    expect(find.text('Tokyo'), findsOneWidget);
    expect(find.text('12°C'), findsOneWidget);

    weather.add(WeatherSampled(_sample(location: 'Osaka', condition: 'Clear')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Osaka'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(find.text('Tokyo'), findsNothing);

    settings.add(
      const SettingsLoaded(
        BarSettings(
          weather: WeatherOptions(units: WeatherUnits.fahrenheit),
          appearance: AppearanceOptions(blur: true),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('54°F'), findsOneWidget);
  });

  testWidgets('missing forecast fields are omitted, not invented', (
    tester,
  ) async {
    final weather = WeatherBloc(
      initial: WeatherSample(
        available: true,
        celsius: 12,
        fahrenheit: 53.6,
        location: 'Tokyo',
        forecast: [WeatherForecastDay(date: DateTime(2027, 1, 1))],
      ),
    );
    addTearDown(weather.close);
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast, weather: weather);

    expect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-01')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('weather-forecast-high-2027-01-01')),
      findsNothing,
    );
    expect(find.textContaining('Rain '), findsNothing);
    expect(find.textContaining('Sunrise '), findsNothing);
  });

  testWidgets('renders at most three forecast day columns', (tester) async {
    final base = _sample();
    final weather = WeatherBloc(
      initial: WeatherSample(
        available: true,
        celsius: 12,
        fahrenheit: 53.6,
        code: 116,
        condition: 'Partly cloudy',
        location: 'Tokyo',
        forecast: [
          ...base.forecast,
          WeatherForecastDay(
            date: DateTime(2027, 1, 4),
            minCelsius: 3,
            maxCelsius: 12,
            code: 113,
            condition: 'Sunny',
            chanceOfRain: 5,
          ),
        ],
      ),
    );
    addTearDown(weather.close);
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast, weather: weather);

    for (final date in ['2027-01-01', '2027-01-02', '2027-01-03']) {
      expect(
        find.byKey(ValueKey<String>('weather-forecast-day-$date')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-04')),
      findsNothing,
    );
  });

  testWidgets('an unavailable sample keeps the panel with a message', (
    tester,
  ) async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);
    final weather = WeatherBloc(initial: const WeatherSample.unavailable());
    addTearDown(weather.close);
    await _pumpSurface(tester, forecast, weather: weather);

    expect(
      find.byKey(const ValueKey<String>('weather-forecast-unavailable')),
      findsOneWidget,
    );
    expect(find.text('Weather unavailable'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('weather-forecast-day-2027-01-01')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('weather-forecast-open-wttr')),
      findsNothing,
    );
    expect(find.text('Open wttr.in'), findsNothing);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(forecast.state.session, isNull);
    expect(shell.closed, [100]);
  });

  testWidgets('escape dismisses the forecast and focus returns on reopen', (
    tester,
  ) async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'weather-forecast');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(WeatherForecastSurface), findsNothing);
    expect(forecast.state.session, isNull);
    expect(shell.closed, [100]);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('weather-forecast'),
    );

    forecast.add(_request());
    await tester.pumpAndSettle();
    expect(find.byType(WeatherForecastSurface), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'weather-forecast');
  });

  testWidgets('tapping outside dismisses and tapping the panel does not', (
    tester,
  ) async {
    final shell = _RecordingLayerShell();
    final forecast = WeatherForecastBloc(layerShell: shell);
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast, click: const Offset(400, 16));

    await tester.tapAt(const Offset(400, 120));
    await tester.pumpAndSettle();
    expect(find.byType(WeatherForecastSurface), findsOneWidget);
    expect(shell.closed, isEmpty);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(WeatherForecastSurface), findsNothing);
    expect(shell.closed, [100]);
  });

  testWidgets('the panel sits offset from a 34 px top strip', (tester) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(
      tester,
      forecast,
      click: const Offset(400, 17),
      thickness: 34,
    );

    final rect = _panelRect(tester);
    expect(rect.top, 34 + 34);
    expect(rect.top, isNot(34));
    expect(rect.top, isNot(34 + 8));
    expect(rect.center.dx, moreOrLessEquals(400));
  });

  testWidgets('the panel sits offset from a 32 px bottom strip', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(
      tester,
      forecast,
      click: const Offset(400, 588),
      side: SystemBarSide.bottom,
      thickness: 32,
    );

    final rect = _panelRect(tester);
    expect(rect.bottom, 600 - 32 - 32);
    expect(rect.bottom, isNot(600 - 32));
    expect(rect.bottom, isNot(600 - 32 - 8));
    expect(rect.center.dx, moreOrLessEquals(400));
  });

  testWidgets('the panel sits offset from a vertical strip', (tester) async {
    final left = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(left.close);
    await _pumpSurface(
      tester,
      left,
      click: const Offset(16, 300),
      side: SystemBarSide.left,
      thickness: 30,
    );

    final leftRect = _panelRect(tester);
    expect(leftRect.left, 30 + 30);
    expect(leftRect.left, isNot(30));

    final right = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(right.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(
      tester,
      right,
      click: const Offset(784, 300),
      side: SystemBarSide.right,
      thickness: 32,
    );

    final rightRect = _panelRect(tester);
    expect(rightRect.right, 800 - 32 - 32);
    expect(rightRect.right, isNot(800 - 32));
  });

  testWidgets('the panel clamps inside the output near strip edges', (
    tester,
  ) async {
    final right = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(right.close);
    await _pumpSurface(tester, right, click: const Offset(790, 16));
    final rightRect = _panelRect(tester);
    expect(rightRect.right, 800);
    expect(rightRect.top, 32 + 32);

    final left = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(left.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, left, click: const Offset(5, 16));
    final leftRect = _panelRect(tester);
    expect(leftRect.left, 0);
    expect(leftRect.top, 32 + 32);
  });

  testWidgets('the panel is fully opaque at default popup opacity', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast);
    final filled = _panelDecoration(tester);
    expect(filled.color, _accent.cardFill());
    expect(filled.color!.a, 1);
    expect(filled.gradient, isNull);

    final noBlur = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(noBlur.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, noBlur, hostedBlur: false);
    final unscaled = _panelDecoration(tester);
    expect(unscaled.color, _accent.cardFill());
    expect(unscaled.gradient, isNull);
  });

  testWidgets('the panel uses the configured popup opacity fill', (
    tester,
  ) async {
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast, popupOpacity: 0.5);
    final half = _panelDecoration(tester);
    expect(half.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(half.gradient, isNull);

    final noBlur = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(noBlur.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, noBlur, hostedBlur: false, popupOpacity: 0.5);
    final filled = _panelDecoration(tester);
    expect(filled.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(filled.gradient, isNull);

    final transparent = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(transparent.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, transparent, popupOpacity: 0);
    final hidden = _panelDecoration(tester);
    expect(hidden.color!.a, 0);
    expect(hidden.gradient, isNull);

    final opaque = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(opaque.close);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSurface(tester, opaque, popupOpacity: 1);
    final full = _panelDecoration(tester);
    expect(full.color, _accent.cardFill());
    expect(full.color!.a, 1);
    expect(full.gradient, isNull);
  });

  testWidgets('screen readers get summary and per-day labels', (tester) async {
    final handle = tester.ensureSemantics();
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast);

    expect(find.bySemanticsLabel('Weather forecast'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Tokyo · Partly cloudy · 12°C'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Friday, January 1, 2027 · Sunny · High 15°C · Low 4°C · '
        'Rain 10% · Sunrise 07:00 · Sunset 16:30',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Open wttr.in'), findsNothing);
    handle.dispose();
  });

  testWidgets('Chinese locale localizes the forecast panel', (tester) async {
    final handle = tester.ensureSemantics();
    final forecast = WeatherForecastBloc(layerShell: _RecordingLayerShell());
    addTearDown(forecast.close);
    await _pumpSurface(tester, forecast, locale: const Locale('zh'));

    expect(find.bySemanticsLabel('天气预报'), findsOneWidget);
    expect(find.textContaining('降水概率 10%'), findsOneWidget);
    expect(find.textContaining('日出 07:00'), findsOneWidget);
    expect(find.text('打开 wttr.in'), findsNothing);
    expect(find.bySemanticsLabel('打开 wttr.in'), findsNothing);
    handle.dispose();
  });

  test('no weather code opens a browser', () {
    expect(File('lib/src/platform/weather_url.dart').existsSync(), isFalse);
    for (final path in <String>[
      'lib/src/bar/weather.dart',
      'lib/src/bar/weather_forecast.dart',
      'lib/src/bar/bar.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('launchWeatherPage')), reason: path);
      expect(source, isNot(contains('weatherPageUri')), reason: path);
      expect(source, isNot(contains('weather_url')), reason: path);
    }
    final forecastSource = File('lib/src/bar/weather_forecast.dart')
        .readAsStringSync();
    expect(forecastSource, isNot(contains('weather-forecast-open-wttr')));
    expect(forecastSource, isNot(contains('weatherForecastOpenWttr')));
    expect(forecastSource, isNot(contains('Process.start')));
    expect(forecastSource, isNot(contains('xdg-open')));
    final weatherSource = File('lib/src/bar/weather.dart').readAsStringSync();
    expect(weatherSource, isNot(contains('Process.start')));
    expect(weatherSource, isNot(contains('xdg-open')));
  });
}
