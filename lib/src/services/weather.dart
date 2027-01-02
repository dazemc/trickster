import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:trickster/src/cli.dart';
import 'package:trickster/src/services/sample_clock.dart';

/// One day of the wttr.in three-day forecast (`weather` array).
///
/// Both scales are kept, so changing units relabels the forecast without
/// refetching. Absent sections leave the corresponding fields null; the panel
/// omits missing fields rather than inventing values.
class WeatherForecastDay extends Equatable {
  const WeatherForecastDay({
    required this.date,
    this.minCelsius,
    this.maxCelsius,
    this.minFahrenheit,
    this.maxFahrenheit,
    this.code,
    this.condition,
    this.chanceOfRain,
    this.sunrise,
    this.sunset,
  });

  /// Local civil date of the forecast day (midnight).
  final DateTime date;
  final double? minCelsius;
  final double? maxCelsius;
  final double? minFahrenheit;
  final double? maxFahrenheit;

  /// wttr.in WWO condition code for the day's noon slot.
  final int? code;
  final String? condition;

  /// Highest hourly `chanceofrain` percentage across the day.
  final int? chanceOfRain;
  final String? sunrise;
  final String? sunset;

  @override
  List<Object?> get props => [
    date,
    minCelsius,
    maxCelsius,
    minFahrenheit,
    maxFahrenheit,
    code,
    condition,
    chanceOfRain,
    sunrise,
    sunset,
  ];

  Map<String, Object?> toJson() => {
    'date': date.toIso8601String(),
    if (minCelsius != null) 'min_celsius': minCelsius,
    if (maxCelsius != null) 'max_celsius': maxCelsius,
    if (minFahrenheit != null) 'min_fahrenheit': minFahrenheit,
    if (maxFahrenheit != null) 'max_fahrenheit': maxFahrenheit,
    if (code != null) 'weather_code': code,
    if (condition != null) 'condition': condition,
    if (chanceOfRain != null) 'chance_of_rain': chanceOfRain,
    if (sunrise != null) 'sunrise': sunrise,
    if (sunset != null) 'sunset': sunset,
  };

  static WeatherForecastDay? fromJson(Object? json) {
    final map = _map(json);
    if (map == null) {
      return null;
    }
    final date = _forecastDate(map['date']);
    if (date == null) {
      return null;
    }
    final code = _number(map['weather_code']);
    final rain = _number(map['chance_of_rain']);
    return WeatherForecastDay(
      date: date,
      minCelsius: _number(map['min_celsius']),
      maxCelsius: _number(map['max_celsius']),
      minFahrenheit: _number(map['min_fahrenheit']),
      maxFahrenheit: _number(map['max_fahrenheit']),
      code: code?.round(),
      condition: _trimmedText(map['condition']),
      chanceOfRain: rain?.round(),
      sunrise: _trimmedText(map['sunrise']),
      sunset: _trimmedText(map['sunset']),
    );
  }
}

/// One wttr.in reading. Both temperature scales and both wind speeds are kept
/// so the pill can switch units from settings without refetching. The
/// three-day forecast rides the same response.
///
/// Unavailable means the fetch failed, timed out, returned a non-200 status,
/// or carried no usable current condition. The pill hides in that state; the
/// service never keeps a stale reading alive across a failure.
class WeatherSample extends Equatable {
  const WeatherSample({
    this.available = false,
    this.celsius,
    this.fahrenheit,
    this.feelsLikeCelsius,
    this.feelsLikeFahrenheit,
    this.humidity,
    this.windKmph,
    this.windMph,
    this.windDirection,
    this.code,
    this.condition,
    this.location,
    this.updatedAt,
    this.forecast = const <WeatherForecastDay>[],
  });

  const WeatherSample.unavailable() : this();

  final bool available;
  final double? celsius;
  final double? fahrenheit;
  final double? feelsLikeCelsius;
  final double? feelsLikeFahrenheit;
  final int? humidity;
  final double? windKmph;
  final double? windMph;
  final String? windDirection;

  /// wttr.in WWO weather condition code.
  final int? code;
  final String? condition;

  /// Resolved place from `nearest_area`; for auto location this is the place
  /// wttr.in associated with the caller's address.
  final String? location;
  final DateTime? updatedAt;

  /// Ordered day forecasts from wttr.in's `weather` array (normally three).
  final List<WeatherForecastDay> forecast;

  @override
  List<Object?> get props => [
    available,
    celsius,
    fahrenheit,
    feelsLikeCelsius,
    feelsLikeFahrenheit,
    humidity,
    windKmph,
    windMph,
    windDirection,
    code,
    condition,
    location,
    updatedAt,
    ...forecast,
  ];

  Map<String, Object?> toJson() => {
    'available': available,
    if (celsius != null) 'celsius': celsius,
    if (fahrenheit != null) 'fahrenheit': fahrenheit,
    if (feelsLikeCelsius != null) 'feels_like_celsius': feelsLikeCelsius,
    if (feelsLikeFahrenheit != null)
      'feels_like_fahrenheit': feelsLikeFahrenheit,
    if (humidity != null) 'humidity': humidity,
    if (windKmph != null) 'wind_kmph': windKmph,
    if (windMph != null) 'wind_mph': windMph,
    if (windDirection != null) 'wind_direction': windDirection,
    if (code != null) 'weather_code': code,
    if (condition != null) 'condition': condition,
    if (location != null) 'location': location,
    if (updatedAt != null) 'updated_at': updatedAt!.millisecondsSinceEpoch,
    if (forecast.isNotEmpty)
      'forecast': [for (final day in forecast) day.toJson()],
  };

  static WeatherSample fromJson(Map<String, dynamic> json) {
    final updatedAt = json['updated_at'];
    final humidity = _number(json['humidity']);
    final code = _number(json['weather_code']);
    String? text(Object? value) {
      if (value is! String) {
        return null;
      }
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final rawForecast = json['forecast'];
    final forecast = <WeatherForecastDay>[
      if (rawForecast is List)
        for (final entry in rawForecast) ?WeatherForecastDay.fromJson(entry),
    ];
    return WeatherSample(
      available: json['available'] == true,
      celsius: _number(json['celsius']),
      fahrenheit: _number(json['fahrenheit']),
      feelsLikeCelsius: _number(json['feels_like_celsius']),
      feelsLikeFahrenheit: _number(json['feels_like_fahrenheit']),
      humidity: humidity?.round(),
      windKmph: _number(json['wind_kmph']),
      windMph: _number(json['wind_mph']),
      windDirection: text(json['wind_direction']),
      code: code?.round(),
      condition: text(json['condition']),
      location: text(json['location']),
      updatedAt: updatedAt is num
          ? DateTime.fromMillisecondsSinceEpoch(updatedAt.toInt())
          : null,
      forecast: List<WeatherForecastDay>.unmodifiable(forecast),
    );
  }
}

double? _number(Object? value) {
  final parsed = switch (value) {
    num() => value.toDouble(),
    String() => double.tryParse(value.trim()),
    _ => null,
  };
  if (parsed == null || !parsed.isFinite) {
    return null;
  }
  return parsed;
}

Map<String, dynamic>? _map(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return null;
}

Object? _first(Object? value) {
  if (value is List) {
    return value.isEmpty ? null : value.first;
  }
  return value;
}

String? _trimmedText(Object? value) {
  if (value is! String) {
    return null;
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _forecastDate(Object? value) {
  final text = _trimmedText(value);
  if (text == null) {
    return null;
  }
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    return null;
  }
  return DateTime(parsed.year, parsed.month, parsed.day);
}

/// Decodes the three-day `weather` array. Each day's condition comes from its
/// noon (`hourly[4]`) entry, falling back to the first hourly entry when the
/// noon slot is absent; the rain chance is the maximum hourly percentage.
List<WeatherForecastDay> _parseForecast(Object? value) {
  if (value is! List) {
    return const <WeatherForecastDay>[];
  }
  final days = <WeatherForecastDay>[];
  for (final entry in value) {
    final day = _map(entry);
    if (day == null) {
      continue;
    }
    final date = _forecastDate(day['date']);
    if (date == null) {
      continue;
    }
    final hourly = day['hourly'];
    Map<String, dynamic>? noon;
    if (hourly is List && hourly.isNotEmpty) {
      noon = _map(hourly.length > 4 ? hourly[4] : hourly.first);
    }
    final description = _map(_first(noon?['weatherDesc']));
    final code = _number(noon?['weatherCode']);
    int? chanceOfRain;
    if (hourly is List) {
      var highest = -1;
      for (final slot in hourly) {
        final chance = _number(_map(slot)?['chanceofrain']);
        if (chance != null) {
          final rounded = chance.round();
          if (rounded > highest) {
            highest = rounded;
          }
        }
      }
      if (highest >= 0) {
        chanceOfRain = highest;
      }
    }
    final astronomy = _map(_first(day['astronomy']));
    days.add(
      WeatherForecastDay(
        date: date,
        minCelsius: _number(day['mintempC']),
        maxCelsius: _number(day['maxtempC']),
        minFahrenheit: _number(day['mintempF']),
        maxFahrenheit: _number(day['maxtempF']),
        code: code?.round(),
        condition: _trimmedText(description?['value']),
        chanceOfRain: chanceOfRain,
        sunrise: _trimmedText(astronomy?['sunrise']),
        sunset: _trimmedText(astronomy?['sunset']),
      ),
    );
  }
  return List<WeatherForecastDay>.unmodifiable(days);
}

/// The wttr.in JSON endpoint for [location]; an empty location asks wttr.in to
/// resolve the caller's address automatically.
Uri weatherEndpoint(String? location) {
  final trimmed = location?.trim() ?? '';
  final query = trimmed.isEmpty ? '' : Uri.encodeComponent(trimmed);
  return Uri.parse('https://wttr.in/$query?format=j1');
}

/// Decodes the `current_condition`, `nearest_area`, and `weather` slices of a
/// wttr.in `format=j1` document. Malformed input yields an unavailable sample,
/// never an exception and never a partially invented reading.
@visibleForTesting
WeatherSample parseWeatherResponse(Object? json, {DateTime? updatedAt}) {
  final root = _map(json);
  final current = _map(_first(root?['current_condition']));
  if (current == null) {
    return const WeatherSample.unavailable();
  }
  final celsius = _number(current['temp_C']);
  final fahrenheit = _number(current['temp_F']);
  if (celsius == null && fahrenheit == null) {
    return const WeatherSample.unavailable();
  }
  final description = _map(_first(current['weatherDesc']));
  final nearest = _map(_first(root?['nearest_area']));
  final area = _map(_first(nearest?['areaName']));
  final condition = _trimmedText(description?['value']);
  final humidity = _number(current['humidity']);
  final code = _number(current['weatherCode']);
  return WeatherSample(
    available: true,
    celsius: celsius,
    fahrenheit: fahrenheit,
    feelsLikeCelsius: _number(current['FeelsLikeC']),
    feelsLikeFahrenheit: _number(current['FeelsLikeF']),
    humidity: humidity?.round(),
    windKmph: _number(current['windspeedKmph']),
    windMph: _number(current['windspeedMiles']),
    windDirection: _trimmedText(current['winddir16Point']),
    code: code?.round(),
    condition: condition,
    location: _trimmedText(area?['value']),
    updatedAt: updatedAt,
    forecast: _parseForecast(root?['weather']),
  );
}

/// Fetches and decodes one wttr.in response. Injected in unit tests.
typedef WeatherFetcher = Future<Object?> Function(Uri uri);

/// One plain GET against wttr.in with a curl-like User-Agent. Non-200 status,
/// oversized bodies, timeouts, and malformed JSON throw; the service turns
/// any of them into an unavailable sample.
@visibleForTesting
Future<Object?> fetchWeatherJson(
  Uri uri, {
  required HttpClient client,
  required Duration timeout,
}) async {
  final request = await client.getUrl(uri).timeout(timeout);
  request.headers.set(
    HttpHeaders.userAgentHeader,
    'trickster/${Cli.appVersion}',
  );
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close().timeout(timeout);
  if (response.statusCode != HttpStatus.ok) {
    await response.drain<void>().timeout(timeout);
    throw HttpException('wttr.in returned ${response.statusCode}', uri: uri);
  }
  final body = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(timeout)) {
    if (body.length + chunk.length > 1 << 20) {
      throw const FormatException('weather response exceeds 1 MiB');
    }
    body.add(chunk);
  }
  return jsonDecode(utf8.decode(body.takeBytes(), allowMalformed: true));
}

/// Samples wttr.in every 15 minutes for the configured city or, when
/// [location] is null/empty, for the automatic IP-resolved location. The
/// service owns the one timer: no timer runs while the module is disabled or
/// while the seat is idle. The first periodic tick aligns to the wall-clock
/// interval boundary through [nextSampleDelay]; start and resume sample
/// immediately. A failed sample blanks the pill rather than showing stale
/// weather, and nothing is cached to disk.
class WeatherService {
  WeatherService({
    this.location,
    this.interval = const Duration(minutes: 15),
    this.timeout = const Duration(seconds: 10),
    this._fetcher,
    HttpClient Function()? clientFactory,
    DateTime Function()? wallClock,
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _wallClock = wallClock ?? DateTime.now;

  /// Optional city/place override; null or empty uses wttr.in's auto IP
  /// location.
  final String? location;

  /// How often the condition is re-fetched while active.
  final Duration interval;

  /// Deadline for each fetch.
  final Duration timeout;
  final WeatherFetcher? _fetcher;
  final HttpClient Function() _clientFactory;
  final DateTime Function() _wallClock;
  final _controller = StreamController<WeatherSample>.broadcast();
  HttpClient? _client;
  WeatherSample _latest = const WeatherSample.unavailable();
  Timer? _timer;
  var _sampling = false;
  var _resample = false;
  var _running = false;
  var _paused = false;
  var _generation = 0;
  var _disposed = false;

  Stream<WeatherSample> get snapshots => _controller.stream;

  WeatherSample get current => _latest;

  @visibleForTesting
  bool get isRunning => _timer?.isActive ?? false;

  /// Starts sampling. A paused start leaves the timer stopped so a module
  /// created while the seat is already idle does no periodic work.
  void start({bool paused = false}) {
    if (_disposed) {
      return;
    }
    if (_running) {
      if (paused) {
        pause();
      } else {
        resume();
      }
      return;
    }
    _running = true;
    _paused = paused;
    if (!_paused) {
      unawaited(_sample());
      _schedule();
    }
  }

  void pause() {
    if (!_running || _paused) {
      return;
    }
    _paused = true;
    _generation += 1;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (!_running || !_paused || _disposed) {
      return;
    }
    _paused = false;
    _generation += 1;
    unawaited(_sample());
    _schedule();
  }

  /// Waits for the next wall-clock [interval] boundary, then samples and
  /// continues at [interval].
  void _schedule() {
    _timer ??= Timer(nextSampleDelay(interval, now: _wallClock()), () {
      _timer = null;
      if (!_running || _paused || _disposed) {
        return;
      }
      unawaited(_sample());
      _schedulePeriodic();
    });
  }

  void _schedulePeriodic() {
    _timer ??= Timer.periodic(interval, (_) => unawaited(_sample()));
  }

  /// Samples immediately; a refresh request while a fetch is in flight runs
  /// once more after it completes.
  Future<void> refresh() => _sample();

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _running = false;
    _paused = true;
    _generation += 1;
    _timer?.cancel();
    _timer = null;
    _client?.close(force: true);
    _client = null;
    unawaited(_controller.close());
  }

  Future<void> _sample() async {
    if (_paused || _disposed || _controller.isClosed) {
      return;
    }
    if (_sampling) {
      _resample = true;
      return;
    }
    _sampling = true;
    final generation = _generation;
    try {
      final json = await _fetch().timeout(timeout);
      final sample = parseWeatherResponse(json, updatedAt: _wallClock());
      _emit(sample, generation);
    } on Object {
      // A failed fetch hides the pill; the timer keeps trying and the pill
      // returns on the next successful sample.
      _emit(const WeatherSample.unavailable(), generation);
    } finally {
      _sampling = false;
      if (_resample) {
        _resample = false;
        if (!_paused && !_disposed && !_controller.isClosed) {
          unawaited(_sample());
        }
      }
    }
  }

  Future<Object?> _fetch() {
    final uri = weatherEndpoint(location);
    final fetcher = _fetcher;
    if (fetcher != null) {
      return fetcher(uri);
    }
    final client = _client ??= _clientFactory()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 30);
    return fetchWeatherJson(uri, client: client, timeout: timeout);
  }

  void _emit(WeatherSample sample, int generation) {
    if (generation != _generation || _controller.isClosed) {
      return;
    }
    _latest = sample;
    _controller.add(sample);
  }
}
