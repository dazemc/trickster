import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color, Rect;

import 'package:flutter/foundation.dart';

import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/theme/wallpaper_accent.dart';

/// Captures one output's strip band with `grim` and extracts accent
/// candidates: the fallback when an output has no awww/swww image (a solid
/// or compositor-painted background). A missing grim binary degrades to no
/// candidates, silently.
class GrimSampler {
  GrimSampler({
    Future<Uint8List?> Function(List<String> args)? run,
    Future<List<Color>> Function(Uint8List encoded)? extract,
    this._available,
    Duration timeout = const Duration(seconds: 5),
  }) : _timeout = timeout,
       _run = run ?? ((args) => _runGrim(args, timeout)),
       _extract = extract ?? extractWallpaperAccents;

  final Duration _timeout;
  final Future<Uint8List?> Function(List<String> args) _run;
  final Future<List<Color>> Function(Uint8List encoded) _extract;
  bool? _available;

  /// Whether the grim binary exists; probed once per process.
  Future<bool> available() async {
    final cached = _available;
    if (cached != null) {
      return cached;
    }
    try {
      // `-h` prints usage. An argument-less grim captures the whole screen to
      // a timestamped file in the working directory, so it is not a probe.
      await _startGrim('grim', const <String>['-h'], _timeout);
      _available = true;
    } on Object {
      _available = false;
    }
    return _available!;
  }

  /// The accent candidates of [output]'s strip band, or none when grim is
  /// missing, the band is empty, or the capture fails.
  Future<List<Color>> sample({
    required LayerOutput output,
    required SystemBarSide side,
    required double thickness,
  }) async {
    final region = stripBand(output, side, thickness);
    if (region == null || !await available()) {
      return const <Color>[];
    }
    Uint8List? bytes;
    try {
      bytes = await _run([
        // grim rejects -o together with -g. The band is expressed in the
        // compositor's global layout instead, which also handles an output
        // placed at a non-zero x/y.
        '-g',
        '${output.x + region.left.round()},'
            '${output.y + region.top.round()} '
            '${region.width.round()}x${region.height.round()}',
        '-t',
        'png',
        '-',
      ]).timeout(_timeout);
    } on Object {
      return const <Color>[];
    }
    if (bytes == null || bytes.isEmpty) {
      return const <Color>[];
    }
    try {
      return await _extract(bytes);
    } on Object {
      return const <Color>[];
    }
  }
}

/// The band next to the strip on [side], in output-local logical pixels: the
/// desktop the bar sits on. The strip itself is never captured, or our own
/// pills would feed the sampler. Null when the band would be empty.
@visibleForTesting
Rect? stripBand(LayerOutput output, SystemBarSide side, double thickness) {
  final width = output.width.toDouble();
  final height = output.height.toDouble();
  final band = thickness.clamp(1.0, 400.0);
  final region = switch (side) {
    SystemBarSide.top => Rect.fromLTWH(0, band, width, band),
    SystemBarSide.bottom => Rect.fromLTWH(0, height - 2 * band, width, band),
    SystemBarSide.left => Rect.fromLTWH(band, 0, band, height),
    SystemBarSide.right => Rect.fromLTWH(width - 2 * band, 0, band, height),
    SystemBarSide.hidden => null,
  };
  if (region == null) {
    return null;
  }
  final clipped = region.intersect(Rect.fromLTWH(0, 0, width, height));
  if (clipped.width < 1 || clipped.height < 1) {
    return null;
  }
  return clipped;
}

Future<Uint8List?> _runGrim(List<String> args, Duration timeout) async {
  try {
    final result = await _startGrim('grim', args, timeout);
    return result.exitCode == 0 ? result.stdout : null;
  } on Object {
    return null;
  }
}

/// Runs [executable] with [args] under a hard [timeout]. On timeout the child
/// is killed so a hung capture can never outlive the deadline, and the pipes
/// are drained to keep the child from blocking on a full buffer.
Future<({int exitCode, Uint8List stdout})> _startGrim(
  String executable,
  List<String> args,
  Duration timeout,
) async {
  final process = await Process.start(executable, args);
  final bytes = <int>[];
  final stdoutDone = process.stdout.forEach(bytes.addAll);
  final stderrDone = process.stderr.drain<void>();
  try {
    final exitCode = await process.exitCode.timeout(timeout);
    await stdoutDone.timeout(timeout);
    await stderrDone.timeout(timeout);
    return (exitCode: exitCode, stdout: Uint8List.fromList(bytes));
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    unawaited(stdoutDone.catchError((Object _) {}));
    unawaited(stderrDone.catchError((Object _) {}));
    rethrow;
  }
}
