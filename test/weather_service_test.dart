import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/platform/weather_url.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/state/weather_bloc.dart';

Map<String, Object?> _forecastDay({
  required String date,
  String minC = '4',
  String maxC = '12',
  String minF = '39.2',
  String maxF = '53.6',
  String code = '113',
  String description = 'Sunny',
  List<String> rain = const ['10', '20', '40', '15', '35', '5', '0', '0'],
  String? sunrise = '07:00',
  String? sunset = '16:30',
}) {
  return <String, Object?>{
    'date': date,
    'mintempC': minC,
    'maxtempC': maxC,
    'mintempF': minF,
    'maxtempF': maxF,
    // Only the noon slot (index 4) carries the day condition; the other
    // slots prove the parser picks the noon entry and the maximum rain.
    'hourly': <Object?>[
      for (var index = 0; index < rain.length; index++)
        <String, Object?>{
          'time': '${index * 300}',
          'chanceofrain': rain[index],
          'weatherCode': index == 4 ? code : '999',
          'weatherDesc': <Object?>[
            <String, Object?>{'value': index == 4 ? description : 'Wrong'},
          ],
        },
    ],
    if (sunrise != null || sunset != null)
      'astronomy': <Object?>[
        <String, Object?>{
          'sunrise': ?sunrise,
          'sunset': ?sunset,
        },
      ],
  };
}

Map<String, Object?> _payload({
  String tempC = '12',
  String tempF = '53.6',
  String feelsC = '10',
  String feelsF = '50',
  String humidity = '64',
  String kmph = '15',
  String mph = '9',
  String direction = 'NW',
  String code = '116',
  String description = 'Partly cloudy',
  String area = 'Tokyo',
}) {
  return <String, Object?>{
    'current_condition': <Object?>[
      <String, Object?>{
        'temp_C': tempC,
        'temp_F': tempF,
        'FeelsLikeC': feelsC,
        'FeelsLikeF': feelsF,
        'humidity': humidity,
        'weatherCode': code,
        'weatherDesc': <Object?>[
          <String, Object?>{'value': description},
        ],
        'windspeedKmph': kmph,
        'windspeedMiles': mph,
        'winddir16Point': direction,
      },
    ],
    'nearest_area': <Object?>[
      <String, Object?>{
        'areaName': <Object?>[
          <String, Object?>{'value': area},
        ],
      },
    ],
    'weather': <Object?>[
      _forecastDay(date: '2027-01-01'),
      _forecastDay(
        date: '2027-01-02',
        minC: '6',
        maxC: '14',
        minF: '42.8',
        maxF: '57.2',
        code: '116',
        description: 'Partly cloudy',
        rain: const ['5', '10', '20', '15', '25', '5', '0', '0'],
        sunrise: '07:01',
        sunset: '16:31',
      ),
      _forecastDay(
        date: '2027-01-03',
        minC: '5',
        maxC: '11',
        minF: '41',
        maxF: '51.8',
        code: '296',
        description: 'Light rain',
        rain: const ['30', '60', '80', '70', '60', '40', '20', '10'],
        sunrise: '07:02',
        sunset: '16:32',
      ),
    ],
  };
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('parses the wttr.in current condition and nearest area', () {
    final sample = parseWeatherResponse(_payload());
    expect(sample.available, isTrue);
    expect(sample.celsius, 12);
    expect(sample.fahrenheit, 53.6);
    expect(sample.feelsLikeCelsius, 10);
    expect(sample.feelsLikeFahrenheit, 50);
    expect(sample.humidity, 64);
    expect(sample.windKmph, 15);
    expect(sample.windMph, 9);
    expect(sample.windDirection, 'NW');
    expect(sample.code, 116);
    expect(sample.condition, 'Partly cloudy');
    expect(sample.location, 'Tokyo');
  });

  test('parses the three-day forecast with units, rain, and astronomy', () {
    final sample = parseWeatherResponse(_payload());
    expect(sample.forecast, hasLength(3));

    final first = sample.forecast[0];
    expect(first.date, DateTime(2027, 1, 1));
    expect(first.minCelsius, 4);
    expect(first.maxCelsius, 12);
    expect(first.minFahrenheit, 39.2);
    expect(first.maxFahrenheit, 53.6);
    expect(first.code, 113);
    expect(first.condition, 'Sunny');
    expect(first.chanceOfRain, 40);
    expect(first.sunrise, '07:00');
    expect(first.sunset, '16:30');

    final second = sample.forecast[1];
    expect(second.date, DateTime(2027, 1, 2));
    expect(second.maxCelsius, 14);
    expect(second.maxFahrenheit, 57.2);
    expect(second.code, 116);
    expect(second.condition, 'Partly cloudy');
    expect(second.chanceOfRain, 25);

    final third = sample.forecast[2];
    expect(third.date, DateTime(2027, 1, 3));
    expect(third.code, 296);
    expect(third.condition, 'Light rain');
    expect(third.chanceOfRain, 80);
    expect(third.sunrise, '07:02');
    expect(third.sunset, '16:32');
  });

  test('missing forecast sections yield an empty or partial forecast', () {
    final withoutWeather = _payload()..remove('weather');
    expect(parseWeatherResponse(withoutWeather).forecast, isEmpty);

    final malformed = _payload()..['weather'] = 'nope';
    expect(parseWeatherResponse(malformed).forecast, isEmpty);

    final partial = _payload()
      ..['weather'] = <Object?>[
        <String, Object?>{'date': '2027-01-02'},
        <String, Object?>{'date': 'not-a-date'},
        'nope',
        <String, Object?>{
          'date': '2027-01-03',
          // A shorter hourly list falls back to its first entry.
          'hourly': <Object?>[
            <String, Object?>{
              'weatherCode': '119',
              'weatherDesc': <Object?>[
                <String, Object?>{'value': 'Cloudy'},
              ],
              'chanceofrain': '25',
            },
          ],
        },
      ];
    final sample = parseWeatherResponse(partial);
    expect(sample.available, isTrue);
    expect(sample.forecast, hasLength(2));
    expect(sample.forecast[0].date, DateTime(2027, 1, 2));
    expect(sample.forecast[0].minCelsius, isNull);
    expect(sample.forecast[0].condition, isNull);
    expect(sample.forecast[0].chanceOfRain, isNull);
    expect(sample.forecast[0].sunrise, isNull);
    expect(sample.forecast[1].date, DateTime(2027, 1, 3));
    expect(sample.forecast[1].condition, 'Cloudy');
    expect(sample.forecast[1].code, 119);
    expect(sample.forecast[1].chanceOfRain, 25);
  });

  test('malformed wttr.in responses yield unavailable', () {
    for (final json in <Object?>[
      null,
      'not json',
      <String, Object?>{},
      <String, Object?>{'current_condition': <Object?>[]},
      <String, Object?>{'current_condition': 'nope'},
      <String, Object?>{
        'current_condition': <Object?>[
          <String, Object?>{'temp_C': 'hot', 'temp_F': null},
        ],
      },
    ]) {
      final sample = parseWeatherResponse(json);
      expect(sample.available, isFalse, reason: '$json');
      expect(sample.celsius, isNull);
      expect(sample.fahrenheit, isNull);
    }
  });

  test('sample round-trips through JSON including unavailable', () {
    final sample = parseWeatherResponse(
      _payload(),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(1794121576000),
    );
    expect(WeatherSample.fromJson(sample.toJson()), sample);
    expect((sample.toJson()['forecast']! as List), hasLength(3));
    expect(
      WeatherSample.fromJson(<String, dynamic>{
        'available': true,
        'celsius': 1,
        'forecast': 'not a list',
      }).forecast,
      isEmpty,
    );
    expect(WeatherForecastDay.fromJson('not a day'), isNull);
    expect(WeatherForecastDay.fromJson(<String, Object?>{}), isNull);
    const unavailable = WeatherSample.unavailable();
    expect(WeatherSample.fromJson(const <String, dynamic>{}), unavailable);
    expect(unavailable.toJson(), {'available': false});
  });

  test('the endpoint encodes the city or asks for automatic location', () {
    expect(weatherEndpoint(null), Uri.parse('https://wttr.in/?format=j1'));
    expect(weatherEndpoint('   '), Uri.parse('https://wttr.in/?format=j1'));
    expect(
      weatherEndpoint('Tokyo'),
      Uri.parse('https://wttr.in/Tokyo?format=j1'),
    );
    expect(
      weatherEndpoint('  New York  '),
      Uri.parse('https://wttr.in/New%20York?format=j1'),
    );
    expect(
      weatherEndpoint('New York,US'),
      Uri.parse('https://wttr.in/New%20York%2CUS?format=j1'),
    );
  });

  test('the page uri and launcher target wttr.in through xdg-open', () async {
    expect(weatherPageUri(null).toString(), 'https://wttr.in/');
    expect(weatherPageUri('   ').toString(), 'https://wttr.in/');
    expect(weatherPageUri('New York').toString(), 'https://wttr.in/New%20York');

    final calls = <List<String>>[];
    final opened = await launchWeatherPage(
      location: 'New York',
      start: (executable, arguments) async {
        calls.add(<String>[executable, ...arguments]);
        return true;
      },
    );
    expect(opened, isTrue);
    expect(calls.single, <String>['xdg-open', 'https://wttr.in/New%20York']);

    final failed = await launchWeatherPage(
      start: (executable, arguments) async => false,
    );
    expect(failed, isFalse);
  });

  testWidgets(
    'the service fetches auto and city endpoints with injected data',
    (tester) async {
      final autoUris = <Uri>[];
      final auto = WeatherService(
        fetcher: (uri) async {
          autoUris.add(uri);
          return _payload();
        },
        wallClock: () => DateTime(2027, 1, 1, 12, 3),
      );
      final autoSamples = <WeatherSample>[];
      final autoSub = auto.snapshots.listen(autoSamples.add);
      addTearDown(() async {
        await autoSub.cancel();
        auto.dispose();
      });
      auto.start();
      await tester.pump();
      expect(autoUris, <Uri>[Uri.parse('https://wttr.in/?format=j1')]);
      expect(autoSamples.single.available, isTrue);
      expect(autoSamples.single.celsius, 12);
      expect(autoSamples.single.location, 'Tokyo');
      expect(autoSamples.single.updatedAt, DateTime(2027, 1, 1, 12, 3));
      // One fetch carries both the current condition and the forecast.
      expect(autoUris, hasLength(1));
      expect(autoSamples.single.forecast, hasLength(3));

      final cityUris = <Uri>[];
      final city = WeatherService(
        location: 'New York',
        fetcher: (uri) async {
          cityUris.add(uri);
          return _payload(area: 'New York');
        },
        wallClock: () => DateTime(2027, 1, 1, 12, 3),
      );
      final citySamples = <WeatherSample>[];
      final citySub = city.snapshots.listen(citySamples.add);
      addTearDown(() async {
        await citySub.cancel();
        city.dispose();
      });
      city.start();
      await tester.pump();
      expect(cityUris, <Uri>[
        Uri.parse('https://wttr.in/New%20York?format=j1'),
      ]);
      expect(citySamples.single.location, 'New York');
    },
  );

  testWidgets('a failed fetch clears the pill to unavailable', (tester) async {
    var calls = 0;
    final service = WeatherService(
      fetcher: (uri) async {
        calls += 1;
        if (calls == 1) {
          return _payload();
        }
        throw const HttpException('503');
      },
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final samples = <WeatherSample>[];
    final sub = service.snapshots.listen(samples.add);
    addTearDown(() async {
      await sub.cancel();
      service.dispose();
    });

    service.start();
    await tester.pump();
    expect(samples.last.available, isTrue);

    unawaited(service.refresh());
    await tester.pump();
    expect(samples.last.available, isFalse);
    expect(samples.last.celsius, isNull);

    // Malformed JSON is also unavailable, never an exception.
    final malformed = WeatherService(
      fetcher: (uri) async => <String, Object?>{'current_condition': []},
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final malformedSamples = <WeatherSample>[];
    final malformedSub = malformed.snapshots.listen(malformedSamples.add);
    addTearDown(() async {
      await malformedSub.cancel();
      malformed.dispose();
    });
    malformed.start();
    await tester.pump();
    expect(malformedSamples.single.available, isFalse);
  });

  testWidgets('a timed-out fetch yields unavailable', (tester) async {
    final service = WeatherService(
      timeout: const Duration(milliseconds: 50),
      fetcher: (uri) => Completer<Object?>().future,
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final samples = <WeatherSample>[];
    final sub = service.snapshots.listen(samples.add);
    addTearDown(() async {
      await sub.cancel();
      service.dispose();
    });

    service.start();
    await tester.pump();
    expect(samples, isEmpty);
    await tester.pump(const Duration(milliseconds: 60));
    expect(samples.single.available, isFalse);
  });

  testWidgets('a paused service does no work until resumed', (tester) async {
    var calls = 0;
    final service = WeatherService(
      fetcher: (uri) async {
        calls += 1;
        return _payload();
      },
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final samples = <WeatherSample>[];
    final sub = service.snapshots.listen(samples.add);
    addTearDown(() async {
      await sub.cancel();
      service.dispose();
    });

    service.start(paused: true);
    await tester.pump(const Duration(hours: 1));
    expect(service.isRunning, isFalse);
    expect(calls, 0);
    expect(samples, isEmpty);

    service.resume();
    await tester.pump();
    expect(service.isRunning, isTrue);
    expect(calls, 1);
    expect(samples, hasLength(1));

    service.pause();
    service.pause();
    expect(service.isRunning, isFalse);
    await tester.pump(const Duration(hours: 1));
    expect(calls, 1);
  });

  testWidgets('pause drops an in-flight response', (tester) async {
    final release = Completer<Object?>();
    final service = WeatherService(
      fetcher: (uri) => release.future,
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final samples = <WeatherSample>[];
    final sub = service.snapshots.listen(samples.add);
    addTearDown(() async {
      if (!release.isCompleted) {
        release.complete(_payload());
      }
      await sub.cancel();
      service.dispose();
    });

    service.start();
    await tester.pump();
    service.pause();
    release.complete(_payload());
    await tester.pump();
    expect(samples, isEmpty);
    expect(service.isRunning, isFalse);
  });

  testWidgets('the first periodic tick aligns to the wall-clock interval', (
    tester,
  ) async {
    var calls = 0;
    final service = WeatherService(
      interval: const Duration(minutes: 15),
      fetcher: (uri) async {
        calls += 1;
        return _payload();
      },
      // Three minutes past the quarter-hour: 12 minutes to the 15-minute
      // boundary.
      wallClock: () => DateTime(2027, 1, 1, 12, 3),
    );
    final sub = service.snapshots.listen((_) {});
    addTearDown(() async {
      await sub.cancel();
      service.dispose();
    });

    service.start();
    await tester.pump();
    expect(calls, 1);

    await tester.pump(const Duration(minutes: 11, seconds: 59));
    expect(calls, 1);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(calls, 2);

    await tester.pump(const Duration(minutes: 15));
    await tester.pump();
    expect(calls, 3);
  });

  test(
    'the bloc starts, refreshes, pauses, resumes, and stops its service',
    () async {
      var calls = 0;
      final service = WeatherService(
        interval: const Duration(hours: 1),
        fetcher: (uri) async {
          calls += 1;
          return _payload();
        },
      );
      final bloc = WeatherBloc(service: service);
      try {
        final available = bloc.stream.firstWhere((sample) => sample.available);
        bloc.add(const WeatherStarted());
        final first = await available;
        expect(first.celsius, 12);
        expect(calls, 1);

        bloc.add(const WeatherRefreshRequested());
        await _waitFor(() => calls == 2);

        bloc.add(const WeatherPaused());
        bloc.add(const WeatherRefreshRequested());
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(calls, 2);

        bloc.add(const WeatherResumed());
        await _waitFor(() => calls == 3);

        bloc.add(const WeatherStopped());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(service.isRunning, isFalse);
        bloc.add(const WeatherRefreshRequested());
        bloc.add(const WeatherStarted());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(calls, 3);
      } finally {
        await bloc.close();
      }
    },
  );
}
