import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/weather.dart';

Map<String, Object?> _payload() {
  return <String, Object?>{
    'current_condition': <Object?>[
      <String, Object?>{
        'temp_C': '12',
        'temp_F': '53.6',
        'FeelsLikeC': '10',
        'FeelsLikeF': '50',
        'humidity': '64',
        'weatherCode': '116',
        'weatherDesc': <Object?>[
          <String, Object?>{'value': 'Partly cloudy'},
        ],
        'windspeedKmph': '15',
        'windspeedMiles': '9',
        'winddir16Point': 'NW',
      },
    ],
    'nearest_area': <Object?>[
      <String, Object?>{
        'areaName': <Object?>[
          <String, Object?>{'value': 'Tokyo'},
        ],
      },
    ],
  };
}

void main() {
  test('fetchWeatherJson sends headers and decodes a real response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? path;
    String? userAgent;
    String? accept;
    server.listen((request) async {
      path = request.uri.toString();
      userAgent = request.headers.value(HttpHeaders.userAgentHeader);
      accept = request.headers.value(HttpHeaders.acceptHeader);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(_payload()));
      await request.response.close();
    });
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final decoded = await fetchWeatherJson(
      Uri.parse('http://127.0.0.1:${server.port}/Tokyo?format=j1'),
      client: client,
      timeout: const Duration(seconds: 2),
    );
    expect(path, '/Tokyo?format=j1');
    expect(userAgent, 'trickster/0.2.2');
    expect(accept, 'application/json');
    expect(parseWeatherResponse(decoded).location, 'Tokyo');
  });

  test(
    'fetchWeatherJson rejects non-200, malformed JSON, and timeouts',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/status') {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          await request.response.close();
          return;
        }
        if (request.uri.path == '/slow') {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write('not json');
        await request.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      await expectLater(
        fetchWeatherJson(
          Uri.parse('http://127.0.0.1:${server.port}/status'),
          client: client,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        fetchWeatherJson(
          Uri.parse('http://127.0.0.1:${server.port}/bad'),
          client: client,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        fetchWeatherJson(
          Uri.parse('http://127.0.0.1:${server.port}/slow'),
          client: client,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
    },
  );
}
