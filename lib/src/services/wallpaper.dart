import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Locates the host wallpaper from the swww/awww cache. The daemon stores a
/// NUL-separated argument vector per output whose last path token is the
/// displayed image; large files in the cache are rasterized copies, skipped.
class WallpaperCache {
  WallpaperCache({Directory? root}) : root = root ?? defaultRoot();

  final Directory? root;

  static Directory? defaultRoot() {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return null;
    }
    for (final name in const ['awww', 'swww']) {
      final directory = Directory('$home/.cache/$name');
      if (directory.existsSync()) {
        return directory;
      }
    }
    return null;
  }

  /// Every wallpaper image currently set, most recently written first.
  List<String> wallpaperPaths() {
    return [for (final entry in wallpaperEntries()) entry.path];
  }

  /// The wallpaper per output, most recently written first. The output name
  /// is the daemon's cache-file name (`HDMI-A-1`); unknown for color-only
  /// setups, which publish no file.
  List<WallpaperEntry> wallpaperEntries() {
    final directory = root;
    if (directory == null || !directory.existsSync()) {
      return const <WallpaperEntry>[];
    }
    final files = directory
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .toList(growable: true);
    files.sort((left, right) {
      try {
        return right.statSync().modified.compareTo(left.statSync().modified);
      } on FileSystemException {
        return 0;
      }
    });
    final entries = <WallpaperEntry>[];
    for (final file in files) {
      try {
        // Rasterized wallpaper caches are hundreds of megabytes; the daemon's
        // argument files are tiny.
        if (file.lengthSync() > 4096) {
          continue;
        }
        final path = parseWallpaperPath(file.readAsStringSync());
        if (path != null) {
          entries.add(
            WallpaperEntry(output: file.uri.pathSegments.last, path: path),
          );
        }
      } on FileSystemException {
        continue;
      }
    }
    return entries;
  }
}

/// Asks the running swww/awww daemon which image each output displays, for
/// setups where the daemon keeps no cache directory. Tries `awww query` and
/// falls back to `swww query`; a missing binary, non-zero exit, or timeout
/// yields no entries.
class WallpaperDaemon {
  WallpaperDaemon({
    Future<({int exitCode, String stdout})> Function(
      String executable,
      List<String> args,
    )?
    run,
    Duration timeout = const Duration(seconds: 3),
  }) : _timeout = timeout,
       _run =
           run ?? ((executable, args) => _runQuery(executable, args, timeout));

  final Duration _timeout;
  final Future<({int exitCode, String stdout})> Function(
    String executable,
    List<String> args,
  )
  _run;

  Future<List<WallpaperEntry>> entries() async {
    for (final executable in const ['awww', 'swww']) {
      ({int exitCode, String stdout})? result;
      try {
        result = await _run(executable, const <String>[
          'query',
        ]).timeout(_timeout);
      } on Object {
        continue;
      }
      if (result.exitCode == 0) {
        return parseWallpaperQuery(result.stdout);
      }
    }
    return const <WallpaperEntry>[];
  }
}

/// Parses `awww query` / `swww query` output into one entry per output.
/// Each line is `: OUTPUT: WxH, scale: S, currently displaying: image: PATH`;
/// the path runs to the end of the line, preserving spaces. Color-only lines
/// and malformed lines are ignored.
@visibleForTesting
List<WallpaperEntry> parseWallpaperQuery(String output) {
  final entries = <WallpaperEntry>[];
  final seen = <String>{};
  for (final rawLine in const LineSplitter().convert(output)) {
    final line = rawLine.trim();
    if (!line.startsWith(':')) {
      continue;
    }
    final body = line.substring(1).trimLeft();
    final separator = body.indexOf(':');
    if (separator <= 0) {
      continue;
    }
    final name = body.substring(0, separator).trim();
    if (name.isEmpty) {
      continue;
    }
    final rest = body.substring(separator + 1);
    const marker = 'currently displaying:';
    final markerIndex = rest.indexOf(marker);
    if (markerIndex < 0) {
      continue;
    }
    final display = rest.substring(markerIndex + marker.length).trimLeft();
    const imagePrefix = 'image:';
    if (!display.startsWith(imagePrefix)) {
      continue;
    }
    final path = display.substring(imagePrefix.length).trimLeft();
    if (path.isEmpty) {
      continue;
    }
    if (seen.add(name)) {
      entries.add(WallpaperEntry(output: name, path: path));
    }
  }
  return entries;
}

Future<({int exitCode, String stdout})> _runQuery(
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
    return (
      exitCode: exitCode,
      stdout: utf8.decode(bytes, allowMalformed: true),
    );
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    unawaited(stdoutDone.catchError((Object _) {}));
    unawaited(stderrDone.catchError((Object _) {}));
    rethrow;
  }
}

/// One output's current wallpaper image.
@immutable
class WallpaperEntry {
  const WallpaperEntry({required this.output, required this.path});

  /// The daemon's cache-file name, usually the connector (`HDMI-A-1`).
  final String output;
  final String path;
}

/// The image path from one daemon cache file, or null for color-only setups.
@visibleForTesting
String? parseWallpaperPath(String cacheFile) {
  for (final token in cacheFile.split('\u0000').reversed) {
    if (token.startsWith('file://')) {
      final uri = Uri.tryParse(token);
      if (uri == null || uri.scheme != 'file' || uri.host.isNotEmpty) {
        continue;
      }
      try {
        return uri.toFilePath();
      } on UnsupportedError {
        continue;
      }
    }
    if (token.startsWith('/')) {
      return token;
    }
  }
  return null;
}
