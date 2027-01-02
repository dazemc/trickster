import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/grim_sampler.dart';
import 'package:trickster/src/services/wallpaper.dart';
import 'package:trickster/src/services/wallpaper_thumbnailer.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/theme/wallpaper_accent.dart';

const _redPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAEAQMAAACTPww9AAAAIGNIUk0AAHomAACAhAAA'
    '+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAADUExUReAwQKcCmhkAAAAHdElNRQfq'
    'CQ4CJSavvgZyAAAAJXRFWHRkYXRlOmNyZWF0ZQAyMDI2LTA5LTE0VDAyOjM3OjM4KzAw'
    'OjAwVbun3AAAACV0RVh0ZGF0ZTptb2RpZnkAMjAyNi0wOS0xNFQwMjozNzozOCswMDow'
    'MCTmH2AAAAAodEVYdGRhdGU6dGltZXN0YW1wADIwMjYtMDktMTRUMDI6Mzc6MzgrMDA6'
    'MDBz8z6/AAAAC0lEQVQI12NggAAAAAgAAS8g3TEAAAAASUVORK5CYII=';

const _redGif = 'R0lGODlhBAAEAPAAAOAwQAAAACH5BAAAAAAALAAAAAAEAAQAAAIEhI8JBQA7';

/// Two frames: #e03040 first, #2030e0 second.
const _redBlueGif =
    'R0lGODlhBAAEAPAAAOAwQAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQAAAAAACwAAAAA'
    'BAAEAAACBISPCQUAIfkEAAAAAAAsAAAAAAQABACAIDDgAAAAAgSEjwkFADs=';

const _grayPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAAAAACMmsGiAAAAIGNIUk0AAHomAACAhAAA'
    '+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAACYktHRAD/h4/MvwAAAAd0SU1FB+oJ'
    'DgIoDi+l0MUAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMDktMTRUMDI6NDA6MTQrMDA6'
    'MDAb2cQvAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTA5LTE0VDAyOjQwOjE0KzAwOjAw'
    'aoR8kwAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNi0wOS0xNFQwMjo0MDoxNCswMDow'
    'MD2RXUwAAAAQSURBVAjXY2xgYGBgYkAhAAnkAIiZfyDFAAAAAElFTkSuQmCC';

WallpaperDaemon _noDaemon() =>
    WallpaperDaemon(run: (executable, args) async => (exitCode: 1, stdout: ''));

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

ByteData _solid(int r, int g, int b, {int pixels = 100}) {
  final bytes = Uint8List(pixels * 4);
  for (var i = 0; i < pixels; i += 1) {
    bytes[i * 4] = r;
    bytes[i * 4 + 1] = g;
    bytes[i * 4 + 2] = b;
    bytes[i * 4 + 3] = 255;
  }
  return ByteData.sublistView(bytes);
}

ByteData _hsvClusters(
  List<({int count, double hue, double saturation, double value})> clusters, {
  int gray = 0,
}) {
  final total =
      gray + clusters.fold<int>(0, (sum, cluster) => sum + cluster.count);
  final bytes = Uint8List(total * 4);
  var pixel = 0;
  void put(int r, int g, int b) {
    final offset = pixel * 4;
    bytes[offset] = r;
    bytes[offset + 1] = g;
    bytes[offset + 2] = b;
    bytes[offset + 3] = 255;
    pixel += 1;
  }

  for (final cluster in clusters) {
    final argb = HSVColor.fromAHSV(
      1.0,
      cluster.hue,
      cluster.saturation,
      cluster.value,
    ).toColor().toARGB32();
    final r = (argb >> 16) & 0xff;
    final g = (argb >> 8) & 0xff;
    final b = argb & 0xff;
    for (var i = 0; i < cluster.count; i += 1) {
      put(r, g, b);
    }
  }
  for (var i = 0; i < gray; i += 1) {
    put(128, 128, 128);
  }
  return ByteData.sublistView(bytes);
}

class _FakeThumbnailer implements WallpaperThumbnailer {
  _FakeThumbnailer(this.bytes);

  final Uint8List? bytes;
  var calls = 0;

  @override
  Future<Uint8List?> thumbnail(String path) async {
    calls += 1;
    return bytes;
  }
}

double _weightedRgbDistance(Color a, Color b) {
  final left = a.toARGB32();
  final right = b.toARGB32();
  final dr = ((left >> 16) & 0xff) - ((right >> 16) & 0xff);
  final dg = ((left >> 8) & 0xff) - ((right >> 8) & 0xff);
  final db = (left & 0xff) - (right & 0xff);
  return math.sqrt(2.0 * dr * dr + 4.0 * dg * dg + 3.0 * db * db);
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const Color(0xffff0000),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

void main() {
  group('dominantVibrantColor', () {
    test('votes a vivid color into a canonical seed', () {
      final color = dominantVibrantColor(_solid(224, 48, 64));
      expect(color, isNotNull);
      final hsv = HSVColor.fromColor(color!);
      expect(hsv.hue, anyOf(closeTo(354, 6), closeTo(0, 6)));
      expect(hsv.saturation, inInclusiveRange(0.35, 0.75));
      expect(hsv.value, closeTo(0.65, 0.01));
      // A genuine one-bucket color honestly yields one candidate.
      expect(vibrantCandidates(_solid(224, 48, 64)), hasLength(1));
    });

    test('returns null for monochrome images', () {
      expect(dominantVibrantColor(_solid(128, 128, 128)), isNull);
      expect(dominantVibrantColor(_solid(8, 8, 8)), isNull);
    });

    test('ignores a handful of stray colored pixels', () {
      final bytes = Uint8List(1000 * 4);
      for (var i = 0; i < 1000; i += 1) {
        bytes[i * 4] = 128;
        bytes[i * 4 + 1] = 128;
        bytes[i * 4 + 2] = 128;
        bytes[i * 4 + 3] = 255;
      }
      bytes[0] = 255;
      bytes[1] = 0;
      bytes[2] = 0;
      expect(dominantVibrantColor(ByteData.sublistView(bytes)), isNull);
    });
  });

  test('extracts from GIF wallpapers', () async {
    final color = await extractWallpaperAccent(base64Decode(_redGif));
    expect(color, isNotNull);
    final hsv = HSVColor.fromColor(color!);
    expect(hsv.hue, anyOf(closeTo(354, 8), closeTo(0, 8)));
  });

  test('distinct hues become separate candidates', () async {
    // Half red, half blue: two hue buckets, both above the vote threshold.
    final bytes = Uint8List(400 * 4);
    for (var i = 0; i < 400; i += 1) {
      final red = i < 200;
      bytes[i * 4] = red ? 224 : 32;
      bytes[i * 4 + 1] = 32;
      bytes[i * 4 + 2] = red ? 32 : 224;
      bytes[i * 4 + 3] = 255;
    }
    final candidates = vibrantCandidates(ByteData.sublistView(bytes));
    expect(candidates, hasLength(2));
    final hues = [
      for (final candidate in candidates) HSVColor.fromColor(candidate).hue,
    ];
    expect(hues.any((hue) => hue < 30 || hue > 330), isTrue);
    expect(hues.any((hue) => hue > 200 && hue < 260), isTrue);
  });

  test('night-city-like palette yields distinct minority accents', () {
    // Dominant dull blue background plus minority bright blue, violet, and
    // coral highlights like the real night_city thumbnail.
    final candidates = vibrantCandidates(
      _hsvClusters(const [
        (count: 1700, hue: 228, saturation: 0.38, value: 0.34),
        (count: 20, hue: 214, saturation: 0.44, value: 0.48),
        (count: 150, hue: 254, saturation: 0.26, value: 0.41),
        (count: 8, hue: 3, saturation: 0.38, value: 0.60),
      ], gray: 426),
    );
    expect(candidates.length, greaterThanOrEqualTo(3));
    expect(candidates.length, lessThanOrEqualTo(5));
    final hues = [
      for (final candidate in candidates) HSVColor.fromColor(candidate).hue,
    ];
    // The strongest accent is the vivid minority coral, not the dominant blue.
    expect(hues.first, anyOf(lessThan(30), greaterThan(330)));
    expect(hues.any((hue) => hue >= 200 && hue <= 230), isTrue);
    expect(hues.any((hue) => hue >= 240 && hue <= 275), isTrue);
    // Returned swatches are visibly distinct under weighted RGB distance.
    for (var i = 0; i < candidates.length; i += 1) {
      for (var j = i + 1; j < candidates.length; j += 1) {
        expect(
          _weightedRgbDistance(candidates[i], candidates[j]),
          greaterThanOrEqualTo(40.0),
        );
      }
    }
  });

  test('one blue hue family does not become several near-identical seeds', () {
    final candidates = vibrantCandidates(
      _hsvClusters(const [
        (count: 900, hue: 228, saturation: 0.38, value: 0.34),
        (count: 500, hue: 221, saturation: 0.44, value: 0.35),
        (count: 350, hue: 245, saturation: 0.35, value: 0.35),
      ], gray: 554),
    );
    expect(candidates, hasLength(1));
  });

  test('noisy grayscale pixels still yield no candidates', () {
    final bytes = Uint8List(2304 * 4);
    for (var i = 0; i < 2304; i += 1) {
      final base = 100 + (i % 61);
      final r = base + ((i * 7) % 15);
      final g = base + ((i * 13) % 10);
      final b = base + (i % 3);
      final offset = i * 4;
      bytes[offset] = r;
      bytes[offset + 1] = g;
      bytes[offset + 2] = b;
      bytes[offset + 3] = 255;
    }
    expect(vibrantCandidates(ByteData.sublistView(bytes)), isEmpty);
  });

  test('candidate extraction keeps max and strongest-first ordering', () {
    final bytes = _hsvClusters(const [
      (count: 700, hue: 10, saturation: 0.60, value: 0.40),
      (count: 600, hue: 61, saturation: 0.60, value: 0.40),
      (count: 500, hue: 112, saturation: 0.60, value: 0.40),
      (count: 400, hue: 163, saturation: 0.60, value: 0.40),
      (count: 300, hue: 214, saturation: 0.60, value: 0.40),
      (count: 200, hue: 265, saturation: 0.60, value: 0.40),
      (count: 100, hue: 316, saturation: 0.60, value: 0.40),
    ]);
    final all = vibrantCandidates(bytes, max: 10);
    expect(all, hasLength(7));
    final candidates = vibrantCandidates(bytes);
    expect(candidates, hasLength(5));
    expect(candidates, all.take(5).toList());
    final limited = vibrantCandidates(bytes, max: 2);
    expect(limited, hasLength(2));
    expect(limited, all.take(2).toList());
    expect(dominantVibrantColor(bytes), candidates.first);
    expect(vibrantCandidates(bytes, max: 0), isEmpty);
  });

  group('parseWallpaperPath', () {
    test('reads the last path token from the daemon arguments', () {
      expect(
        parseWallpaperPath('\u0000crop\u0000Lanczos3\u0000/tmp/wall.png'),
        '/tmp/wall.png',
      );
      expect(
        parseWallpaperPath('crop\u0000file:///tmp/wall.png'),
        '/tmp/wall.png',
      );
      expect(parseWallpaperPath('\u0000color\u0000000000'), isNull);
      expect(parseWallpaperPath(''), isNull);
    });
  });

  group('parseWallpaperQuery', () {
    test('maps multiple output lines and preserves spaces in paths', () {
      final entries = parseWallpaperQuery(
        ': HDMI-A-2: 1920x1080, scale: 2, currently displaying: '
        'image: /home/daze/Personal/Pictures/night city.gif\n'
        ': eDP-1: 2560x1600, scale: 1, currently displaying: '
        'image: /tmp/wall paper.png\r\n',
      );
      expect(entries, hasLength(2));
      expect(entries[0].output, 'HDMI-A-2');
      expect(entries[0].path, '/home/daze/Personal/Pictures/night city.gif');
      expect(entries[1].output, 'eDP-1');
      expect(entries[1].path, '/tmp/wall paper.png');
    });

    test('ignores color-only, malformed, and duplicate lines', () {
      final entries = parseWallpaperQuery(
        'noise line\n'
        ': HDMI-A-1: 1920x1080, scale: 1, currently displaying: '
        'color: 101010\n'
        ': : 1920x1080, scale: 1, currently displaying: image: /tmp/no.png\n'
        ': DP-1 no marker\n'
        ': DP-2: 1280x720, scale: 1, currently displaying: image: \n'
        ': DP-3: 1280x720, scale: 1, currently displaying: '
        'image: /tmp/one.png\n'
        ': DP-3: 1280x720, scale: 1, currently displaying: '
        'image: /tmp/two.png\n',
      );
      expect(entries, hasLength(1));
      expect(entries.single.output, 'DP-3');
      expect(entries.single.path, '/tmp/one.png');
      expect(parseWallpaperQuery(''), isEmpty);
    });
  });

  group('WallpaperDaemon', () {
    test('tries awww first and falls back to swww', () async {
      final calls = <String>[];
      final daemon = WallpaperDaemon(
        run: (executable, args) async {
          calls.add('$executable ${args.join(' ')}');
          if (executable == 'awww') {
            return (exitCode: 1, stdout: '');
          }
          return (
            exitCode: 0,
            stdout:
                ': HDMI-A-2: 1920x1080, scale: 2, currently displaying: '
                'image: /tmp/wall one.png',
          );
        },
      );
      final entries = await daemon.entries();
      expect(calls, <String>['awww query', 'swww query']);
      expect(entries.single.output, 'HDMI-A-2');
      expect(entries.single.path, '/tmp/wall one.png');
    });

    test('a successful awww query does not invoke swww', () async {
      final calls = <String>[];
      final daemon = WallpaperDaemon(
        run: (executable, args) async {
          calls.add(executable);
          return (
            exitCode: 0,
            stdout:
                ': HDMI-A-1: 1920x1080, scale: 1, currently displaying: '
                'image: /tmp/wall.png',
          );
        },
      );
      final entries = await daemon.entries();
      expect(calls, <String>['awww']);
      expect(entries.single.output, 'HDMI-A-1');
    });

    test(
      'missing binaries, non-zero exits, and timeouts yield no entries',
      () async {
        final missing = WallpaperDaemon(
          run: (executable, args) async =>
              throw ProcessException(executable, args),
        );
        expect(await missing.entries(), isEmpty);

        final failing = WallpaperDaemon(
          run: (executable, args) async => (
            exitCode: 2,
            stdout:
                ': HDMI-A-1: 1920x1080, scale: 1, currently displaying: '
                'image: /tmp/wall.png',
          ),
        );
        expect(await failing.entries(), isEmpty);

        final hanging = WallpaperDaemon(
          timeout: const Duration(milliseconds: 20),
          run: (executable, args) =>
              Completer<({int exitCode, String stdout})>().future,
        );
        expect(await hanging.entries(), isEmpty);
      },
    );
  });

  test('samples the cache and follows wallpaper changes', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final red = File('${directory.path}/red.png')
      ..writeAsBytesSync(base64Decode(_redPng));
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${red.path}');

    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.color != null);

    final gray = File('${directory.path}/gray.png')
      ..writeAsBytesSync(base64Decode(_grayPng));
    // Writing the cache file is the daemon's change signal.
    cacheFile.writeAsStringSync('\u0000crop\u0000${gray.path}');
    await _waitFor(() => controller.state.color == null);

    controller.add(const WallpaperAccentEnabled(enabled: false));
    await controller.stream.firstWhere((state) => !state.enabled);
    expect(controller.state.color, isNull);
    expect(controller.state.enabled, isFalse);
  });

  test('watcher retry backoff starts at 500 ms and caps at 30 s', () {
    expect(
      WallpaperAccentBloc.watchRetryDelayFor(0),
      const Duration(milliseconds: 500),
    );
    expect(
      WallpaperAccentBloc.watchRetryDelayFor(2),
      const Duration(seconds: 2),
    );
    expect(
      WallpaperAccentBloc.watchRetryDelayFor(99),
      const Duration(seconds: 30),
    );
  });

  test('a dead cache watcher resubscribes and receives events', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-watch');
    addTearDown(() => directory.delete(recursive: true));
    final streams = <StreamController<FileSystemEvent>>[];
    var subscriptions = 0;
    var grimRuns = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: directory),
      daemon: _noDaemon(),
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      strip: () => (side: SystemBarSide.top, thickness: 32),
      grim: GrimSampler(
        available: true,
        run: (_) async {
          grimRuns += 1;
          return base64Decode(_redPng);
        },
        extract: (_) async => const <Color>[Color(0xffe03040)],
      ),
      watchFactory: (_) {
        subscriptions += 1;
        final stream = StreamController<FileSystemEvent>();
        streams.add(stream);
        addTearDown(stream.close);
        return stream.stream;
      },
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates && subscriptions == 1);

    streams.first.addError(StateError('watch died'));
    await _waitFor(() => subscriptions == 2);

    final before = grimRuns;
    streams.last.add(
      FileSystemCreateEvent('${directory.path}/HDMI-A-1', false),
    );
    await _waitFor(() => grimRuns > before);
  });

  test('a closed cache watcher resubscribes', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-watch');
    addTearDown(() => directory.delete(recursive: true));
    final streams = <StreamController<FileSystemEvent>>[];
    var subscriptions = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: directory),
      daemon: _noDaemon(),
      watchFactory: (_) {
        subscriptions += 1;
        final stream = StreamController<FileSystemEvent>();
        streams.add(stream);
        addTearDown(stream.close);
        return stream.stream;
      },
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => subscriptions == 1);

    await streams.first.close();
    await _waitFor(() => subscriptions == 2);
  });

  test(
    'an output with no daemon file falls back to a screencopy sample',
    () async {
      final directory = await Directory.systemTemp.createTemp('trickster-wall');
      addTearDown(() => directory.delete(recursive: true));
      final red = File('${directory.path}/red.png')
        ..writeAsBytesSync(base64Decode(_redPng));
      final cacheFile = File('${directory.path}/awww/HDMI-A-1');
      cacheFile.parent.createSync(recursive: true);
      cacheFile.writeAsStringSync('\u0000crop\u0000${red.path}');

      final captures = <List<String>>[];
      var secondOutputWidth = 2560;
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: cacheFile.parent),
        daemon: _noDaemon(),
        outputs: () => [
          const LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
          LayerOutput(name: 'HDMI-A-2', width: secondOutputWidth, height: 1440),
        ],
        strip: () => (side: SystemBarSide.top, thickness: 32),
        grim: GrimSampler(
          available: true,
          run: (args) async {
            captures.add(args);
            return base64Decode(_redPng);
          },
        ),
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-2').isNotEmpty,
      );
      // Only the output without a daemon image was captured.
      expect(captures.single, <String>['-g', '0,32 2560x32', '-t', 'png', '-']);
      expect(controller.state.candidatesFor('HDMI-A-1'), isNotEmpty);

      // A later sample reuses the capture; only the display geometry
      // re-captures.
      controller.add(const WallpaperAccentSampleRequested());
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-2').isNotEmpty,
      );
      expect(captures, hasLength(1));

      // Geometry-only display change: the key changes and grim runs again.
      secondOutputWidth = 1920;
      controller.add(const WallpaperAccentSampleRequested());
      await _waitFor(() => captures.length == 2);
      expect(captures.last, <String>['-g', '0,32 1920x32', '-t', 'png', '-']);
    },
  );

  test(
    'a wallpaper change recaptures grim even when geometry is unchanged',
    () async {
      final directory = await Directory.systemTemp.createTemp('trickster-wall');
      addTearDown(() => directory.delete(recursive: true));
      final root = Directory('${directory.path}/awww')..createSync();
      final cacheFile = File('${root.path}/OTHER')
        ..writeAsStringSync('${directory.path}/wall.png');
      var captureColor = const Color(0xffe03040);
      var grimRuns = 0;
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: root),
        daemon: _noDaemon(),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
        ],
        strip: () => (side: SystemBarSide.top, thickness: 32),
        grim: GrimSampler(
          available: true,
          run: (_) async {
            grimRuns += 1;
            return base64Decode(_redPng);
          },
          extract: (_) async => <Color>[captureColor],
        ),
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-1').isNotEmpty,
      );
      expect(
        controller.state.candidatesFor('HDMI-A-1').first,
        const Color(0xffe03040),
      );
      expect(grimRuns, 1);

      // The daemon writes the cache file; the wallpaper behind the strip is
      // now blue. The capture key is unchanged, so only a wallpaper-aware
      // invalidation recaptures it.
      captureColor = const Color(0xff2050e0);
      cacheFile.writeAsStringSync('${directory.path}/wall2.png');
      await _waitFor(
        () =>
            controller.state.candidatesFor('HDMI-A-1').isNotEmpty &&
            controller.state.candidatesFor('HDMI-A-1').first ==
                const Color(0xff2050e0),
      );

      expect(grimRuns, 2);
    },
  );

  test(
    'an output without a cache file falls back to the sampled one',
    () async {
      final directory = await Directory.systemTemp.createTemp('trickster-wall');
      addTearDown(() => directory.delete(recursive: true));
      final red = File('${directory.path}/red.png')
        ..writeAsBytesSync(base64Decode(_redPng));
      final cacheFile = File('${directory.path}/awww/HDMI-A-1');
      cacheFile.parent.createSync(recursive: true);
      cacheFile.writeAsStringSync('\u0000crop\u0000${red.path}');

      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: cacheFile.parent),
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() => controller.state.color != null);

      expect(controller.state.accentFor('HDMI-A-1'), controller.state.color);
      expect(controller.state.accentFor('HDMI-A-2'), controller.state.color);
      expect(controller.state.candidatesFor('HDMI-A-1'), isNotEmpty);
      expect(
        controller.state.candidatesFor('HDMI-A-2'),
        controller.state.candidatesFor('HDMI-A-1'),
      );
    },
  );

  test('a usable bar state replaces local sampling entirely', () async {
    const red = Color(0xffe03040);
    const remote = WallpaperAccentState(
      enabled: true,
      color: red,
      accents: <String, Color?>{'HDMI-A-1': red},
      candidates: <String, List<Color>>{
        'HDMI-A-1': <Color>[red],
      },
    );
    var localSamples = 0;
    var grimRuns = 0;
    final thumbnailer = _FakeThumbnailer(null);
    final controller = WallpaperAccentBloc(
      remote: () async => remote,
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[red];
      },
      thumbnailer: thumbnailer,
      grim: GrimSampler(
        available: true,
        run: (_) async {
          grimRuns += 1;
          return base64Decode(_redPng);
        },
      ),
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates);

    expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[red]);
    expect(localSamples, 0);
    expect(thumbnailer.calls, 0);
    expect(grimRuns, 0);
  });

  test('an unavailable remote falls back to local sampling', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final red = File('${directory.path}/red.png')
      ..writeAsBytesSync(base64Decode(_redPng));
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${red.path}');

    var localSamples = 0;
    final controller = WallpaperAccentBloc(
      remote: () async => null,
      cache: WallpaperCache(root: cacheFile.parent),
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[Color(0xffe03040)];
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates);

    expect(localSamples, 1);
    expect(controller.state.enabled, isTrue);
  });

  test('an empty remote state falls back to local sampling', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final red = File('${directory.path}/red.png')
      ..writeAsBytesSync(base64Decode(_redPng));
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${red.path}');

    var localSamples = 0;
    final controller = WallpaperAccentBloc(
      remote: () async => const WallpaperAccentState(enabled: true),
      cache: WallpaperCache(root: cacheFile.parent),
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[Color(0xffe03040)];
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates);

    expect(localSamples, 1);
  });

  test('repeated enable events single-flight the remote request', () async {
    const red = Color(0xffe03040);
    var calls = 0;
    final controller = WallpaperAccentBloc(
      remote: () async {
        calls += 1;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return const WallpaperAccentState(
          enabled: true,
          color: red,
          candidates: <String, List<Color>>{
            'HDMI-A-1': <Color>[red],
          },
        );
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller
      ..add(const WallpaperAccentEnabled(enabled: true))
      ..add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates);
    expect(calls, 1);
  });

  test(
    'a reachable empty bar is retried until its sampler is usable',
    () async {
      var remoteCalls = 0;
      var localSamples = 0;
      final controller = WallpaperAccentBloc(
        remoteProbe: () async {
          remoteCalls += 1;
          // The bar has received the saved source but has not enabled its
          // sampler yet on the first request.
          if (remoteCalls == 1) {
            return const WallpaperAccentRemoteResult.unusable();
          }
          return const WallpaperAccentRemoteResult.usable(
            WallpaperAccentState(
              enabled: true,
              color: Color(0xffe03040),
              candidates: <String, List<Color>>{
                'HDMI-A-1': <Color>[Color(0xffe03040)],
              },
            ),
          );
        },
        remoteSettleDelays: const <Duration>[
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
        sampleCandidates: (_) async {
          localSamples += 1;
          return const <Color>[Color(0xffe03040)];
        },
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() => controller.state.hasCandidates);

      expect(remoteCalls, 2);
      expect(localSamples, 0);
      expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
        Color(0xffe03040),
      ]);
    },
  );

  test('an unreachable bar falls back to local sampling immediately', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final root = Directory('${directory.path}/awww')..createSync();
    File('${root.path}/HDMI-A-1')
        .writeAsStringSync('${directory.path}/wall.png');
    var remoteCalls = 0;
    var localSamples = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: root),
      remoteProbe: () async {
        remoteCalls += 1;
        return const WallpaperAccentRemoteResult.unreachable();
      },
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[Color(0xffe03040)];
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => localSamples == 1 && controller.state.hasCandidates);

    expect(remoteCalls, 1);
    expect(controller.state.enabled, isTrue);
  });

  test(
    'a focus or save refresh replaces remote candidates without local work',
    () async {
      var remoteCalls = 0;
      var localSamples = 0;
      final controller = WallpaperAccentBloc(
        remoteProbe: () async {
          remoteCalls += 1;
          return WallpaperAccentRemoteResult.usable(
            WallpaperAccentState(
              enabled: true,
              color: Color(remoteCalls == 1 ? 0xffe03040 : 0xff2050e0),
              candidates: <String, List<Color>>{
                'HDMI-A-1': <Color>[
                  Color(remoteCalls == 1 ? 0xffe03040 : 0xff2050e0),
                ],
              },
            ),
          );
        },
        sampleCandidates: (_) async {
          localSamples += 1;
          return const <Color>[Color(0xffe03040)];
        },
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() {
        final values = controller.state.candidatesFor('HDMI-A-1');
        return values.isNotEmpty && values.first == const Color(0xffe03040);
      });
      controller.add(const WallpaperAccentRefreshRequested());
      await _waitFor(() {
        final values = controller.state.candidatesFor('HDMI-A-1');
        return values.isNotEmpty && values.first == const Color(0xff2050e0);
      });

      expect(remoteCalls, 2);
      expect(localSamples, 0);
    },
  );

  test('a wallpaper cache event refreshes remote candidates', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final root = Directory('${directory.path}/awww')..createSync();
    final cacheFile = File('${root.path}/HDMI-A-1')
      ..writeAsStringSync('/tmp/red.png');
    var remoteCalls = 0;
    var localSamples = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: root),
      remoteProbe: () async {
        remoteCalls += 1;
        return WallpaperAccentRemoteResult.usable(
          WallpaperAccentState(
            enabled: true,
            color: Color(remoteCalls == 1 ? 0xffe03040 : 0xff2050e0),
            candidates: <String, List<Color>>{
              'HDMI-A-1': <Color>[
                Color(remoteCalls == 1 ? 0xffe03040 : 0xff2050e0),
              ],
            },
          ),
        );
      },
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[Color(0xffe03040)];
      },
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() {
      final values = controller.state.candidatesFor('HDMI-A-1');
      return values.isNotEmpty && values.first == const Color(0xffe03040);
    });

    // The daemon writing the cache file is the only signal; no interval poll.
    cacheFile.writeAsStringSync('/tmp/blue.png');
    await _waitFor(() {
      final values = controller.state.candidatesFor('HDMI-A-1');
      return values.isNotEmpty && values.first == const Color(0xff2050e0);
    });

    expect(remoteCalls, 2);
    expect(localSamples, 0);
  });

  test('overlapping local sample requests never decode concurrently', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final root = Directory('${directory.path}/awww')..createSync();
    File('${root.path}/HDMI-A-1')
        .writeAsStringSync('${directory.path}/wall.png');
    var calls = 0;
    var active = 0;
    var maxActive = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: root),
      remoteProbe: () async => const WallpaperAccentRemoteResult.unreachable(),
      sampleCandidates: (_) async {
        calls += 1;
        active += 1;
        if (active > maxActive) {
          maxActive = active;
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
        active -= 1;
        return const <Color>[Color(0xffe03040)];
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => active == 1);
    controller
      ..add(const WallpaperAccentSampleRequested())
      ..add(const WallpaperAccentSampleRequested());
    await _waitFor(() => calls == 2 && active == 0);

    expect(maxActive, 1);
    expect(calls, 2);
  });

  test('a hung grim capture releases the local sampling slot', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final hung = Completer<Uint8List?>();
    var grimRuns = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: directory),
      daemon: _noDaemon(),
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      strip: () => (side: SystemBarSide.top, thickness: 32),
      grim: GrimSampler(
        available: true,
        timeout: const Duration(milliseconds: 20),
        run: (_) {
          grimRuns += 1;
          return grimRuns == 1
              ? hung.future
              : Future<Uint8List?>.value(base64Decode(_redPng));
        },
        extract: (_) async => const <Color>[Color(0xffe03040)],
      ),
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    // The first pass times out and still publishes a state, which means the
    // finally block cleared the slot.
    await _waitFor(() => controller.state.candidates.containsKey('HDMI-A-1'));

    controller.add(
      const WallpaperAccentSampleRequested(wallpaperChanged: true),
    );
    await _waitFor(() => controller.state.candidatesFor('HDMI-A-1').isNotEmpty);
    expect(grimRuns, 2);
    expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
      Color(0xffe03040),
    ]);
  });

  test('disabling stops an in-flight multi-entry local sample', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final root = Directory('${directory.path}/awww')..createSync();
    for (var index = 0; index < 3; index += 1) {
      File('${root.path}/OUT-$index')
          .writeAsStringSync('${directory.path}/wall.png');
    }
    File('${directory.path}/wall.png').writeAsBytesSync(<int>[1]);
    var samples = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: root),
      remoteProbe: () async => const WallpaperAccentRemoteResult.unreachable(),
      sampleCandidates: (_) async {
        samples += 1;
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return const <Color>[Color(0xffe03040)];
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => samples == 1);
    controller.add(const WallpaperAccentEnabled(enabled: false));
    await _waitFor(() => !controller.state.enabled);
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(samples, 1);
    expect(controller.state.enabled, isFalse);
  });

  test('remote status requests single-flight during a refresh', () async {
    var remoteCalls = 0;
    final controller = WallpaperAccentBloc(
      remoteProbe: () async {
        remoteCalls += 1;
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return const WallpaperAccentRemoteResult.usable(
          WallpaperAccentState(
            enabled: true,
            color: Color(0xffe03040),
            candidates: <String, List<Color>>{
              'HDMI-A-1': <Color>[Color(0xffe03040)],
            },
          ),
        );
      },
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    controller
      ..add(const WallpaperAccentRefreshRequested())
      ..add(const WallpaperAccentRefreshRequested());
    await _waitFor(() => controller.state.hasCandidates);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(remoteCalls, 1);
  });

  test('a usable remote state never starts local decode or grim', () async {
    var localSamples = 0;
    var grimRuns = 0;
    final thumbnailer = _FakeThumbnailer(null);
    final controller = WallpaperAccentBloc(
      remoteProbe: () async => const WallpaperAccentRemoteResult.usable(
        WallpaperAccentState(
          enabled: true,
          color: Color(0xffe03040),
          candidates: <String, List<Color>>{
            'HDMI-A-1': <Color>[Color(0xffe03040)],
          },
        ),
      ),
      sampleCandidates: (_) async {
        localSamples += 1;
        return const <Color>[Color(0xffe03040)];
      },
      thumbnailer: thumbnailer,
      grim: GrimSampler(
        available: true,
        run: (_) async {
          grimRuns += 1;
          return base64Decode(_redPng);
        },
      ),
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      strip: () => (side: SystemBarSide.top, thickness: 32),
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.hasCandidates);
    controller
      ..add(const WallpaperAccentRefreshRequested())
      ..add(const WallpaperAccentSampleRequested());
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(localSamples, 0);
    expect(thumbnailer.calls, 0);
    expect(grimRuns, 0);
  });

  test('source limits accept 8K and reject extreme sizes', () {
    const limits = WallpaperSourceLimits();
    expect(limits.allowsSource(7680, 4320), isTrue);
    expect(limits.allowsSource(8192, 8192), isFalse);
    expect(limits.allowsSource(20000, 1), isFalse);
    expect(limits.allowsSource(16385, 1), isFalse);
    expect(limits.allowsSource(16384, 1), isTrue);
  });

  test('rejects an extreme-aspect source before decode', () async {
    final bytes = await _png(20000, 1);
    expect(await extractWallpaperAccents(bytes), isEmpty);
  });

  test('decodes only the first frame of an animated source', () async {
    final color = await extractWallpaperAccent(base64Decode(_redBlueGif));
    expect(color, isNotNull);
    final hsv = HSVColor.fromColor(color!);
    expect(hsv.hue, anyOf(closeTo(354, 8), closeTo(0, 8)));
  });

  test(
    'an oversized source is rejected before read and falls back to grim',
    () async {
      final directory = await Directory.systemTemp.createTemp('trickster-wall');
      addTearDown(() => directory.delete(recursive: true));
      final huge = File('${directory.path}/huge.gif');
      final handle = await huge.open(mode: FileMode.write);
      await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
      await handle.writeByte(0);
      await handle.close();

      final cacheFile = File('${directory.path}/awww/HDMI-A-1');
      cacheFile.parent.createSync(recursive: true);
      cacheFile.writeAsStringSync('\u0000crop\u0000${huge.path}');

      final commands = <List<String>>[];
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: cacheFile.parent),
        thumbnailer: _FakeThumbnailer(null),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
        ],
        strip: () => (side: SystemBarSide.top, thickness: 32),
        grim: GrimSampler(
          available: true,
          run: (args) async {
            commands.add(args);
            return base64Decode(_redPng);
          },
        ),
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-1').isNotEmpty,
      );

      expect(commands.single, <String>['-g', '0,32 1920x32', '-t', 'png', '-']);
      expect(commands.single, isNot(contains('-o')));
      expect(await readWallpaperSource(huge.path), isNull);
      expect(
        await huge.length(),
        greaterThan(const WallpaperSourceLimits().maxBytes),
      );
    },
  );

  test('an oversized source samples through the thumbnailer', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final huge = File('${directory.path}/huge.gif');
    final handle = await huge.open(mode: FileMode.write);
    await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
    await handle.writeByte(0);
    await handle.close();
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${huge.path}');

    final thumbnailer = _FakeThumbnailer(base64Decode(_redPng));
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
      thumbnailer: thumbnailer,
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.color != null);

    expect(thumbnailer.calls, 1);
    expect(controller.state.color, isNotNull);
    expect(await readWallpaperSource(huge.path), isNull);
  });

  test('invalid thumbnail bytes fall through to grim', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final huge = File('${directory.path}/huge.gif');
    final handle = await huge.open(mode: FileMode.write);
    await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
    await handle.writeByte(0);
    await handle.close();
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${huge.path}');

    final thumbnailer = _FakeThumbnailer(Uint8List.fromList(<int>[1, 2, 3]));
    var captures = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
      thumbnailer: thumbnailer,
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      strip: () => (side: SystemBarSide.top, thickness: 32),
      grim: GrimSampler(
        available: true,
        run: (_) async {
          captures += 1;
          return base64Decode(_redPng);
        },
      ),
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.candidatesFor('HDMI-A-1').isNotEmpty);

    expect(thumbnailer.calls, 1);
    expect(captures, 1);
  });

  test('oversized thumbnail bytes fall through to grim', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final huge = File('${directory.path}/huge.gif');
    final handle = await huge.open(mode: FileMode.write);
    await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
    await handle.writeByte(0);
    await handle.close();
    final cacheFile = File('${directory.path}/awww/HDMI-A-1');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('\u0000crop\u0000${huge.path}');

    final thumbnailer = _FakeThumbnailer(Uint8List(8 * 1024 * 1024 + 1));
    var captures = 0;
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
      thumbnailer: thumbnailer,
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      strip: () => (side: SystemBarSide.top, thickness: 32),
      grim: GrimSampler(
        available: true,
        run: (_) async {
          captures += 1;
          return base64Decode(_redPng);
        },
      ),
    );
    addTearDown(controller.close);

    controller.add(const WallpaperAccentEnabled(enabled: true));
    await _waitFor(() => controller.state.candidatesFor('HDMI-A-1').isNotEmpty);

    expect(thumbnailer.calls, 1);
    expect(captures, 1);
  });

  test(
    'an accent image overrides wallpaper, grim, and the cache watcher',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'trickster-image',
      );
      addTearDown(() => directory.delete(recursive: true));
      final root = Directory('${directory.path}/awww')..createSync();
      final wallpaper = File('${directory.path}/wall.png')
        ..writeAsBytesSync(base64Decode(_redPng));
      File('${root.path}/HDMI-A-1')
          .writeAsStringSync('\u0000crop\u0000${wallpaper.path}');
      final image = File('${directory.path}/one.gif')
        ..writeAsBytesSync(base64Decode(_redGif));
      final other = File('${directory.path}/two.gif')
        ..writeAsBytesSync(base64Decode(_redBlueGif));

      final sampled = <String>[];
      var grimRuns = 0;
      var subscriptions = 0;
      final streams = <StreamController<FileSystemEvent>>[];
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: root),
        daemon: _noDaemon(),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
          LayerOutput(name: 'HDMI-A-2', width: 2560, height: 1440),
        ],
        strip: () => (side: SystemBarSide.top, thickness: 32),
        sampleCandidates: (path) async {
          sampled.add(path);
          if (path == image.path) {
            return const <Color>[Color(0xffe03040), Color(0xff2050e0)];
          }
          if (path == other.path) {
            return const <Color>[Color(0xff20c060)];
          }
          return const <Color>[Color(0xff808080)];
        },
        grim: GrimSampler(
          available: true,
          run: (_) async {
            grimRuns += 1;
            return base64Decode(_redPng);
          },
          extract: (_) async => const <Color>[Color(0xff00aa88)],
        ),
        watchFactory: (_) {
          subscriptions += 1;
          final stream = StreamController<FileSystemEvent>();
          streams.add(stream);
          addTearDown(stream.close);
          return stream.stream;
        },
      );
      addTearDown(controller.close);

      controller.add(
        WallpaperAccentEnabled(enabled: true, accentImage: image.path),
      );
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-1').isNotEmpty,
      );
      expect(sampled, <String>[image.path]);
      expect(grimRuns, 0);
      expect(subscriptions, 0);
      expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
        Color(0xffe03040),
        Color(0xff2050e0),
      ]);
      expect(
        controller.state.candidatesFor('HDMI-A-2'),
        controller.state.candidatesFor('HDMI-A-1'),
      );
      expect(controller.state.color, const Color(0xffe03040));

      // A path change resamples the new image without touching the watcher.
      controller.add(
        WallpaperAccentEnabled(enabled: true, accentImage: other.path),
      );
      await _waitFor(() => controller.state.color == const Color(0xff20c060));
      expect(sampled, <String>[image.path, other.path]);
      expect(grimRuns, 0);
      expect(subscriptions, 0);

      // Clearing returns to the wallpaper, restarts the cache watcher, and
      // leaves the output without a daemon image to the grim capture again.
      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() => controller.state.color == const Color(0xff808080));
      expect(sampled.last, wallpaper.path);
      expect(subscriptions, 1);
      expect(grimRuns, 1);
      expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
        Color(0xff808080),
      ]);
      expect(controller.state.candidatesFor('HDMI-A-2'), const <Color>[
        Color(0xff00aa88),
      ]);
    },
  );

  test(
    'an accent image GIF is decoded through the bounded source path',
    () async {
      final directory = await Directory.systemTemp.createTemp('trickster-gif');
      addTearDown(() => directory.delete(recursive: true));
      final gif = File('${directory.path}/accent.gif')
        ..writeAsBytesSync(base64Decode(_redGif));
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: Directory('${directory.path}/awww')),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
          LayerOutput(name: 'HDMI-A-2', width: 2560, height: 1440),
        ],
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(
        WallpaperAccentEnabled(enabled: true, accentImage: gif.path),
      );
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-1').isNotEmpty,
      );
      final red = controller.state.candidatesFor('HDMI-A-1');
      expect(red, isNotEmpty);
      final hue = HSVColor.fromColor(red.first).hue;
      expect(hue, anyOf(closeTo(354, 8), closeTo(0, 8)));
      expect(controller.state.candidatesFor('HDMI-A-2'), red);
      expect(controller.state.color, red.first);
    },
  );

  test('an oversized accent image samples through the thumbnailer', () async {
    final directory = await Directory.systemTemp.createTemp('trickster-bigimg');
    addTearDown(() => directory.delete(recursive: true));
    final huge = File('${directory.path}/huge.gif');
    final handle = await huge.open(mode: FileMode.write);
    await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
    await handle.writeByte(0);
    await handle.close();
    final thumbnailer = _FakeThumbnailer(base64Decode(_redGif));
    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: Directory('${directory.path}/awww')),
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      thumbnailer: thumbnailer,
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(
      WallpaperAccentEnabled(enabled: true, accentImage: huge.path),
    );
    await _waitFor(() => controller.state.candidatesFor('HDMI-A-1').isNotEmpty);
    expect(thumbnailer.calls, 1);
    expect(controller.state.color, isNotNull);
  });

  test(
    'an accent image local fallback runs when the bar is unreachable',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'trickster-fallback',
      );
      addTearDown(() => directory.delete(recursive: true));
      final gif = File('${directory.path}/accent.gif')
        ..writeAsBytesSync(base64Decode(_redGif));
      var remoteCalls = 0;
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: Directory('${directory.path}/awww')),
        remoteProbe: () async {
          remoteCalls += 1;
          return const WallpaperAccentRemoteResult.unreachable();
        },
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
          LayerOutput(name: 'HDMI-A-2', width: 2560, height: 1440),
        ],
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(
        WallpaperAccentEnabled(enabled: true, accentImage: gif.path),
      );
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-1').isNotEmpty,
      );
      expect(remoteCalls, 1);
      expect(
        controller.state.candidatesFor('HDMI-A-2'),
        controller.state.candidatesFor('HDMI-A-1'),
      );
      expect(controller.state.color, isNotNull);
    },
  );

  test('a usable bar state stays remote-first for an accent image', () async {
    const blue = Color(0xff2050e0);
    final controller = WallpaperAccentBloc(
      remoteProbe: () async => const WallpaperAccentRemoteResult.usable(
        WallpaperAccentState(
          enabled: true,
          color: blue,
          accents: <String, Color?>{'HDMI-A-1': blue},
          candidates: <String, List<Color>>{
            'HDMI-A-1': <Color>[blue],
          },
        ),
      ),
      sampleCandidates: (_) async {
        fail('the local decoder must not run when the bar is usable');
      },
      outputs: () => const [
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ],
      watch: false,
    );
    addTearDown(controller.close);

    controller.add(
      const WallpaperAccentEnabled(
        enabled: true,
        accentImage: '/tmp/unused.gif',
      ),
    );
    await _waitFor(() => controller.state.hasCandidates);
    expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[blue]);
    expect(controller.state.color, blue);
  });

  group('daemon query fallback', () {
    test('maps queried paths to outputs and dedupes shared images', () async {
      final directory = await Directory.systemTemp.createTemp(
        'trickster-query',
      );
      addTearDown(() => directory.delete(recursive: true));
      final missingCache = Directory('${directory.path}/missing');
      const shared = '/tmp/night city.gif';
      var queries = 0;
      var watchers = 0;
      final sampled = <String>[];
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: missingCache),
        daemon: WallpaperDaemon(
          run: (executable, args) async {
            queries += 1;
            if (executable != 'awww') {
              return (exitCode: 1, stdout: '');
            }
            return (
              exitCode: 0,
              stdout:
                  ': HDMI-A-2: 1920x1080, scale: 2, currently displaying: '
                  'image: $shared\n'
                  ': HDMI-A-1: 1920x1080, scale: 2, currently displaying: '
                  'image: $shared\n',
            );
          },
        ),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-2', width: 1920, height: 1080),
          LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
        ],
        sampleCandidates: (path) async {
          sampled.add(path);
          return const <Color>[Color(0xff3868a8), Color(0xffa66f6c)];
        },
        watchFactory: (_) {
          watchers += 1;
          return const Stream<FileSystemEvent>.empty();
        },
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() => controller.state.hasCandidates);

      expect(sampled, <String>[shared]);
      expect(queries, 1);
      expect(watchers, 0);
      expect(controller.state.candidatesFor('HDMI-A-2'), const <Color>[
        Color(0xff3868a8),
        Color(0xffa66f6c),
      ]);
      expect(
        controller.state.candidatesFor('HDMI-A-1'),
        controller.state.candidatesFor('HDMI-A-2'),
      );
      expect(controller.state.color, const Color(0xff3868a8));
      expect(controller.state.accentFor('HDMI-A-2'), const Color(0xff3868a8));

      // No periodic polling or watcher appears after the sample.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(queries, 1);
      expect(watchers, 0);
    });

    test(
      'cache entries win per output and the daemon fills missing ones',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'trickster-query',
        );
        addTearDown(() => directory.delete(recursive: true));
        final root = Directory('${directory.path}/awww')..createSync();
        File('${root.path}/HDMI-A-1').writeAsStringSync('/tmp/cache one.png');
        final sampled = <String>[];
        final controller = WallpaperAccentBloc(
          cache: WallpaperCache(root: root),
          daemon: WallpaperDaemon(
            run: (executable, args) async => (
              exitCode: 0,
              stdout:
                  ': HDMI-A-1: 1920x1080, scale: 1, currently displaying: '
                  'image: /tmp/daemon one.png\n'
                  ': HDMI-A-2: 2560x1440, scale: 1, currently displaying: '
                  'image: /tmp/daemon two.png\n',
            ),
          ),
          outputs: () => const [
            LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
            LayerOutput(name: 'HDMI-A-2', width: 2560, height: 1440),
          ],
          sampleCandidates: (path) async {
            sampled.add(path);
            if (path == '/tmp/cache one.png') {
              return const <Color>[Color(0xffe03040)];
            }
            if (path == '/tmp/daemon two.png') {
              return const <Color>[Color(0xff2050e0)];
            }
            return const <Color>[Color(0xff00aa88)];
          },
          watch: false,
        );
        addTearDown(controller.close);

        controller.add(const WallpaperAccentEnabled(enabled: true));
        await _waitFor(() => controller.state.hasCandidates);

        expect(sampled, <String>['/tmp/cache one.png', '/tmp/daemon two.png']);
        expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
          Color(0xffe03040),
        ]);
        expect(controller.state.candidatesFor('HDMI-A-2'), const <Color>[
          Color(0xff2050e0),
        ]);
        expect(controller.state.color, const Color(0xffe03040));
      },
    );

    test('daemon image samples through the bounded thumbnail path', () async {
      final directory = await Directory.systemTemp.createTemp(
        'trickster-query',
      );
      addTearDown(() => directory.delete(recursive: true));
      final huge = File('${directory.path}/night city gif');
      final handle = await huge.open(mode: FileMode.write);
      await handle.setPosition(const WallpaperSourceLimits().maxBytes + 1);
      await handle.writeByte(0);
      await handle.close();
      final thumbnailer = _FakeThumbnailer(base64Decode(_redGif));
      var grimRuns = 0;
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: Directory('${directory.path}/missing')),
        daemon: WallpaperDaemon(
          run: (executable, args) async => (
            exitCode: 0,
            stdout:
                ': HDMI-A-2: 1920x1080, scale: 2, currently displaying: '
                'image: ${huge.path}\n',
          ),
        ),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-2', width: 1920, height: 1080),
        ],
        strip: () => (side: SystemBarSide.top, thickness: 32),
        thumbnailer: thumbnailer,
        grim: GrimSampler(
          available: true,
          run: (_) async {
            grimRuns += 1;
            return base64Decode(_redPng);
          },
        ),
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(
        () => controller.state.candidatesFor('HDMI-A-2').isNotEmpty,
      );

      expect(thumbnailer.calls, 1);
      expect(grimRuns, 0);
      final candidates = controller.state.candidatesFor('HDMI-A-2');
      expect(candidates, isNotEmpty);
      final hue = HSVColor.fromColor(candidates.first).hue;
      expect(hue, anyOf(closeTo(354, 8), closeTo(0, 8)));
      expect(controller.state.color, candidates.first);
    });

    test(
      'grim samples only outputs missing from both cache and daemon',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'trickster-query',
        );
        addTearDown(() => directory.delete(recursive: true));
        final captures = <List<String>>[];
        final controller = WallpaperAccentBloc(
          cache: WallpaperCache(root: Directory('${directory.path}/missing')),
          daemon: WallpaperDaemon(
            run: (executable, args) async => (
              exitCode: 0,
              stdout:
                  ': HDMI-A-1: 1920x1080, scale: 1, currently displaying: '
                  'image: /tmp/daemon one.png\n',
            ),
          ),
          outputs: () => const [
            LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
            LayerOutput(name: 'HDMI-A-2', width: 2560, height: 1440),
          ],
          strip: () => (side: SystemBarSide.top, thickness: 32),
          sampleCandidates: (_) async => const <Color>[Color(0xffe03040)],
          grim: GrimSampler(
            available: true,
            run: (args) async {
              captures.add(args);
              return base64Decode(_redPng);
            },
            extract: (_) async => const <Color>[Color(0xff00aa88)],
          ),
          watch: false,
        );
        addTearDown(controller.close);

        controller.add(const WallpaperAccentEnabled(enabled: true));
        await _waitFor(
          () => controller.state.candidatesFor('HDMI-A-2').isNotEmpty,
        );

        expect(captures.single, <String>[
          '-g',
          '0,32 2560x32',
          '-t',
          'png',
          '-',
        ]);
        expect(controller.state.candidatesFor('HDMI-A-1'), const <Color>[
          Color(0xffe03040),
        ]);
        expect(controller.state.candidatesFor('HDMI-A-2'), const <Color>[
          Color(0xff00aa88),
        ]);
      },
    );

    test(
      'a grayscale grim capture stays empty without daemon entries',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'trickster-query',
        );
        addTearDown(() => directory.delete(recursive: true));
        final controller = WallpaperAccentBloc(
          cache: WallpaperCache(root: Directory('${directory.path}/missing')),
          daemon: _noDaemon(),
          outputs: () => const [
            LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
          ],
          strip: () => (side: SystemBarSide.top, thickness: 32),
          grim: GrimSampler(
            available: true,
            run: (_) async => base64Decode(_grayPng),
          ),
          watch: false,
        );
        addTearDown(controller.close);

        controller.add(const WallpaperAccentEnabled(enabled: true));
        await _waitFor(
          () => controller.state.candidates.containsKey('HDMI-A-1'),
        );

        expect(controller.state.candidatesFor('HDMI-A-1'), isEmpty);
        expect(controller.state.hasCandidates, isFalse);
        expect(controller.state.accentFor('HDMI-A-1'), isNull);
        expect(controller.state.color, isNull);
      },
    );

    test('a refresh event re-queries the daemon without a timer', () async {
      final directory = await Directory.systemTemp.createTemp(
        'trickster-query',
      );
      addTearDown(() => directory.delete(recursive: true));
      var queries = 0;
      final controller = WallpaperAccentBloc(
        cache: WallpaperCache(root: Directory('${directory.path}/missing')),
        daemon: WallpaperDaemon(
          run: (executable, args) async {
            queries += 1;
            final path = queries == 1 ? '/tmp/one.png' : '/tmp/two.png';
            return (
              exitCode: 0,
              stdout:
                  ': HDMI-A-2: 1920x1080, scale: 2, currently displaying: '
                  'image: $path\n',
            );
          },
        ),
        outputs: () => const [
          LayerOutput(name: 'HDMI-A-2', width: 1920, height: 1080),
        ],
        sampleCandidates: (path) async => path == '/tmp/one.png'
            ? const <Color>[Color(0xffe03040)]
            : const <Color>[Color(0xff2050e0)],
        watch: false,
      );
      addTearDown(controller.close);

      controller.add(const WallpaperAccentEnabled(enabled: true));
      await _waitFor(() => controller.state.color == const Color(0xffe03040));
      controller.add(const WallpaperAccentRefreshRequested());
      await _waitFor(() => controller.state.color == const Color(0xff2050e0));
      expect(queries, 2);
    });
  });
}
