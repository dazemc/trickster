import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/weather.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/weather_bloc.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

class _RecordingWeatherService extends WeatherService {
  _RecordingWeatherService() : super(location: null);

  var starts = 0;
  var pauses = 0;
  var resumes = 0;
  bool? startedPaused;

  @override
  void start({bool paused = false}) {
    starts += 1;
    startedPaused = paused;
  }

  @override
  void pause() {
    pauses += 1;
  }

  @override
  void resume() {
    resumes += 1;
  }
}

const _sample = WeatherSample(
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
  condition: 'Partly cloudy',
  location: 'Tokyo',
);

Future<void> _pump(
  WidgetTester tester,
  WeatherSample sample, {
  WeatherUnits units = WeatherUnits.celsius,
  bool vertical = false,
  VoidCallback? onPressed,
}) {
  return tester.pumpWidget(
    withOverlayBlocs(
      TricksterLocalizationScope(
        locale: const Locale('en', 'US'),
        child: Center(
          child: WeatherPill(
            accent: _accent,
            sample: sample,
            units: units,
            vertical: vertical,
            onPressed: onPressed,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the pill shows the condition glyph and compact temperature', (
    tester,
  ) async {
    await _pump(tester, _sample);
    expect(find.byIcon(LucideIcons.cloudSun), findsOneWidget);
    expect(find.byKey(WeatherPill.conditionIconKey), findsOneWidget);
    expect(find.text('12°'), findsOneWidget);
  });

  testWidgets('fahrenheit switches the reading and the tooltip units', (
    tester,
  ) async {
    await _pump(tester, _sample, units: WeatherUnits.fahrenheit);
    expect(find.text('54°'), findsOneWidget);
    final label = tester.widget<PillTooltip>(find.byType(PillTooltip)).label;
    expect(label, startsWith('Tokyo · Partly cloudy · 54°F'));
    expect(label, contains('feels like 50°F'));
    expect(label, contains('humidity 64%'));
    expect(label, contains('wind 9 mph NW'));
  });

  testWidgets(
    'the hover label carries place, condition, feels, humidity, wind',
    (tester) async {
      await _pump(tester, _sample);
      final label = tester.widget<PillTooltip>(find.byType(PillTooltip)).label;
      expect(
        label,
        'Tokyo · Partly cloudy · 12°C · feels like 10°C · '
        'humidity 64% · wind 15 km/h NW',
      );
    },
  );

  testWidgets('missing fields are omitted from the tooltip', (tester) async {
    const partial = WeatherSample(
      available: true,
      celsius: 3,
      fahrenheit: 37.4,
    );
    await _pump(tester, partial);
    expect(find.text('3°'), findsOneWidget);
    final label = tester.widget<PillTooltip>(find.byType(PillTooltip)).label;
    expect(label, '3°C');
  });

  testWidgets('unavailable and missing temperatures render nothing', (
    tester,
  ) async {
    await _pump(tester, const WeatherSample.unavailable());
    expect(find.byKey(WeatherPill.conditionIconKey), findsNothing);
    expect(find.textContaining('°'), findsNothing);

    await _pump(
      tester,
      const WeatherSample(available: true, fahrenheit: 53.6),
      units: WeatherUnits.celsius,
    );
    expect(find.byKey(WeatherPill.conditionIconKey), findsNothing);
    expect(find.textContaining('°'), findsNothing);
  });

  testWidgets('vertical strips stack the glyph over the temperature', (
    tester,
  ) async {
    await _pump(tester, _sample, vertical: true);
    expect(find.byKey(WeatherPill.conditionIconKey), findsOneWidget);
    expect(find.text('12°'), findsOneWidget);
    final iconTop = tester
        .getTopLeft(find.byKey(WeatherPill.conditionIconKey))
        .dy;
    final textTop = tester.getTopLeft(find.text('12°')).dy;
    expect(textTop, greaterThan(iconTop));
  });

  testWidgets('the pill width stays stable across readings', (tester) async {
    Future<double> widthFor(WeatherSample sample) async {
      await _pump(tester, sample);
      return tester.getSize(find.byType(SystemBarCard)).width;
    }

    final normal = await widthFor(_sample);
    final negative = await widthFor(
      const WeatherSample(available: true, celsius: -9, fahrenheit: 15.8),
    );
    final hot = await widthFor(
      const WeatherSample(available: true, celsius: 100, fahrenheit: 212),
    );
    expect(negative, normal);
    expect(hot, normal);
  });

  testWidgets('tapping the pill invokes the supplied action', (tester) async {
    var presses = 0;
    await _pump(tester, _sample, onPressed: () => presses += 1);
    expect(find.bySemanticsLabel('Weather, 12°'), findsOneWidget);
    await tester.tap(find.byType(WeatherPill));
    await tester.pump();
    expect(presses, 1);
  });

  testWidgets('the pill hint announces the forecast panel', (tester) async {
    await _pump(tester, _sample, onPressed: () {});
    final card = tester.widget<TricksterActionCard>(
      find.byType(TricksterActionCard),
    );
    expect(card.hint, 'Opens the forecast');
  });

  testWidgets('tapping the strip weather pill opens the forecast overlay', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'weather']),
      side: SystemBarSide.bottom,
      thickness: 34,
      settle: const Duration(milliseconds: 500),
    );
    final pillRect = tester.getRect(find.byType(WeatherPill));
    final forecast = tester
        .element(find.byType(TricksterBarStrip))
        .read<WeatherForecastBloc>();

    await tester.tap(find.byType(WeatherPill));
    await tester.pumpAndSettle();

    final session = forecast.state.session;
    expect(session, isNotNull);
    expect(session!.side, SystemBarSide.bottom);
    expect(session.thickness, 34);
    expect(session.click.dx, moreOrLessEquals(pillRect.center.dx));
    expect(session.click.dy, moreOrLessEquals(pillRect.center.dy));
    expect(
      tester.widget<TricksterActionCard>(find.byType(TricksterActionCard)).hint,
      'Opens the forecast',
    );
  });

  testWidgets('tapping a grouped weather pill opens the forecast overlay', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'weather'],
        moduleGroups: [
          ['clock', 'weather'],
        ],
      ),
      settle: const Duration(milliseconds: 500),
    );
    final forecast = tester
        .element(find.byType(TricksterBarStrip))
        .read<WeatherForecastBloc>();

    await tester.tap(find.byType(WeatherPill));
    await tester.pumpAndSettle();

    expect(forecast.state.isOpen, isTrue);
    expect(forecast.state.session!.side, SystemBarSide.top);
    expect(forecast.state.session!.thickness, 32);
    expect(
      tester.widget<TricksterActionCard>(find.byType(TricksterActionCard)).hint,
      'Opens the forecast',
    );
  });

  test('no weather source launches an external page', () {
    expect(File('lib/src/platform/weather_url.dart').existsSync(), isFalse);
    for (final path in <String>[
      'lib/src/bar/weather.dart',
      'lib/src/bar/weather_forecast.dart',
      'lib/src/bar/bar.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('launchWeatherPage')), reason: path);
      expect(source, isNot(contains('weather_url')), reason: path);
    }
  });

  testWidgets('the strip shows the pill and hides it when unavailable', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'weather']),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsOneWidget);
    expect(find.text('12°'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'weather']),
      weatherBuilder: () =>
          WeatherBloc(initial: const WeatherSample.unavailable()),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsNothing);
    expect(find.textContaining('°'), findsNothing);
  });

  testWidgets('the strip honors the selected unit and hides missing units', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'weather'],
        weather: WeatherOptions(units: WeatherUnits.fahrenheit),
      ),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.text('54°'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'weather'],
        weather: WeatherOptions(units: WeatherUnits.fahrenheit),
      ),
      weatherBuilder: () => WeatherBloc(
        initial: const WeatherSample(available: true, celsius: 12),
      ),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsNothing);
  });

  testWidgets('a grouped weather member disappears when unavailable', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'weather'],
        moduleGroups: [
          ['clock', 'weather'],
        ],
      ),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'weather'],
        moduleGroups: [
          ['clock', 'weather'],
        ],
      ),
      weatherBuilder: () =>
          WeatherBloc(initial: const WeatherSample.unavailable()),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsNothing);
  });

  testWidgets('a disabled weather module renders no pill and no bloc', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock']),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(WeatherPill), findsNothing);
  });

  testWidgets('seat idle pauses weather once per transition', (tester) async {
    final changes = StreamController<bool>.broadcast();
    addTearDown(changes.close);
    final services = <_RecordingWeatherService>[];
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'weather']),
      seatIdleChanges: changes.stream,
      weatherSamplerBuilder: () {
        final service = _RecordingWeatherService();
        services.add(service);
        return service;
      },
      settle: const Duration(milliseconds: 100),
    );

    expect(services, hasLength(1));
    expect(services.single.starts, 1);
    expect(services.single.startedPaused, isFalse);

    changes.add(true);
    await tester.pump();
    expect(services.single.pauses, 1);
    changes.add(true);
    await tester.pump();
    expect(services.single.pauses, 1);
    changes.add(false);
    await tester.pump();
    expect(services.single.resumes, 1);

    final settingsBloc = tester
        .element(find.byType(TricksterBarStrip))
        .read<SettingsBloc>();
    settingsBloc.add(
      const SettingsLoaded(
        BarSettings(
          modules: ['clock', 'weather'],
          weather: WeatherOptions(location: 'Tokyo'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(services, hasLength(2));
    expect(services.last.starts, 1);
  });

  testWidgets('an initial idle seat starts weather paused', (tester) async {
    final services = <_RecordingWeatherService>[];
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'weather']),
      initialSeatIdle: const SeatIdleState(idle: true),
      weatherSamplerBuilder: () {
        final service = _RecordingWeatherService();
        services.add(service);
        return service;
      },
      settle: const Duration(milliseconds: 100),
    );

    expect(services, hasLength(1));
    expect(services.single.starts, 1);
    expect(services.single.startedPaused, isTrue);
    expect(services.single.pauses, 0);
  });
}
