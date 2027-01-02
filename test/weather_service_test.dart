import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/platform/weather_url.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/state/weather_bloc.dart';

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
