import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show FlutterError;

/// Hard ceiling for one runtime log file (and one rotated backup).
const int runtimeLogMaxBytes = 1024 * 1024;

/// File levels. Debug/profile transcripts stay on stderr through
/// `TricksterObserver`; this logger only receives real events.
enum RuntimeLogLevel {
  error('ERROR'),
  warn('WARN'),
  info('INFO');

  const RuntimeLogLevel(this.label);

  final String label;
}

/// Resolves the primary log file the same way the native runner does:
/// `TRICKSTER_LOG_FILE`, else `$XDG_STATE_HOME/trickster/trickster.log`,
/// else `$HOME/.local/state/trickster/trickster.log`.
String resolveRuntimeLogPath({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final override = env['TRICKSTER_LOG_FILE'];
  if (override != null && override.isNotEmpty) {
    return File(override).absolute.path;
  }
  final stateHome = env['XDG_STATE_HOME'];
  if (stateHome != null && stateHome.isNotEmpty) {
    return File('$stateHome/trickster/trickster.log').absolute.path;
  }
  final home = env['HOME'] != null && env['HOME']!.isNotEmpty
      ? env['HOME']!
      : Directory.current.path;
  return File('$home/.local/state/trickster/trickster.log').absolute.path;
}

/// Process tag derived from the raw CLI, before the parser can fail.
String runtimeLogTag(List<String> args) =>
    args.contains('--settings') ? 'settings' : 'bar';

/// Append-only, bounded runtime log shared by the bar and the settings
/// process.
///
/// One instance is installed per process. The file is opened with
/// FileMode.append for every record, so the two processes never truncate
/// each other and each line is one O_APPEND write. A failed path, rotation, or
/// write is swallowed: stderr still receives the line.
class RuntimeLog {
  RuntimeLog({
    String? path,
    this.tag = 'bar',
    this.maxBytes = runtimeLogMaxBytes,
    this._sink,
    void Function(String line)? stderrSink,
    Map<String, String>? environment,
    this._fallbackPaths,
  }) : _primaryPath = path,
       _stderrSink = stderrSink ?? _writeStderr,
       _environment = environment ?? Platform.environment;

  /// Mutable so the process entry point can correct it after CLI parsing.
  String tag;
  final int maxBytes;
  final String? _primaryPath;
  final void Function(String line)? _sink;
  final void Function(String line) _stderrSink;
  final Map<String, String> _environment;
  final List<String>? _fallbackPaths;

  late final List<String> _candidates = _resolveCandidates();
  bool _selected = false;
  String? _activePath;

  static RuntimeLog? _instance;

  /// The process-wide logger, or null when nothing installed one (unit tests).
  static RuntimeLog? get instance => _instance;

  /// Installs [RuntimeLog.instance]. Never writes: the file is created on the
  /// first actual log record, so `--help`/`--version` stay silent.
  static RuntimeLog install({
    String tag = 'bar',
    String? path,
    int maxBytes = runtimeLogMaxBytes,
    void Function(String line)? sink,
    void Function(String line)? stderrSink,
    Map<String, String>? environment,
    List<String>? fallbackPaths,
  }) {
    final log = RuntimeLog(
      path: path,
      tag: tag,
      maxBytes: maxBytes,
      sink: sink,
      stderrSink: stderrSink,
      environment: environment,
      fallbackPaths: fallbackPaths,
    );
    _instance = log;
    return log;
  }

  /// Drops the process-wide instance so tests do not leak one another.
  static void resetForTesting() {
    _instance = null;
  }

  /// The path actually chosen, after `TRICKSTER_LOG_FILE`/XDG resolution and
  /// the unwritable-path fallbacks. Null when only stderr is available.
  String? get activePath {
    if (_sink != null) {
      return null;
    }
    _ensureSelected();
    return _activePath;
  }

  /// Writes one INFO line naming the chosen path. Called at real startup so a
  /// human can find the file without guessing.
  void announce() {
    final target = _sink != null
        ? 'custom sink'
        : (activePath ?? 'stderr only');
    _emit(RuntimeLogLevel.info, 'trickster: logging to $target');
  }

  void error(Object message, {StackTrace? stack}) =>
      _emit(RuntimeLogLevel.error, message, stack: stack);

  void warn(Object message, {StackTrace? stack}) =>
      _emit(RuntimeLogLevel.warn, message, stack: stack);

  void info(Object message) => _emit(RuntimeLogLevel.info, message);

  void _emit(RuntimeLogLevel level, Object message, {StackTrace? stack}) {
    final text = '$message';
    final stderrText = stack == null ? text : '$text\n$stack';
    try {
      _stderrSink(stderrText);
    } on Object {
      // A broken stderr sink must not take the process down.
    }
    _append(_format(level, text, stack));
  }

  String _format(RuntimeLogLevel level, String message, StackTrace? stack) {
    final stamp = DateTime.now().toUtc().toIso8601String();
    final buffer = StringBuffer()
      ..write(stamp)
      ..write(' [')
      ..write(tag)
      ..write('] ')
      ..write(level.label)
      ..write(' ')
      ..write(message);
    if (stack != null) {
      final frames = stack.toString().trimRight();
      if (frames.isNotEmpty) {
        buffer
          ..write('\n')
          ..write(frames);
      }
    }
    buffer.write('\n');
    return buffer.toString();
  }

  void _append(String record) {
    final sink = _sink;
    if (sink != null) {
      try {
        sink(record);
      } on Object {
        // Swallow; the injection seam never changes app behavior.
      }
      return;
    }
    try {
      _ensureSelected();
      final path = _activePath;
      if (path == null) {
        return;
      }
      final file = File(path);
      final incoming = utf8.encode(record).length;
      _rotateIfNeeded(file, incoming);
      final handle = file.openSync(mode: FileMode.append);
      try {
        handle.writeStringSync(record);
      } finally {
        handle.closeSync();
      }
    } on Object {
      // A failed write never crashes or blocks the app; stderr already has it.
    }
  }

  void _ensureSelected() {
    if (_selected) {
      return;
    }
    _selected = true;
    for (final candidate in _candidates) {
      try {
        final file = File(candidate);
        file.parent.createSync(recursive: true);
        final handle = file.openSync(mode: FileMode.append);
        handle.closeSync();
        _activePath = file.path;
        return;
      } on Object {
        continue;
      }
    }
  }

  List<String> _resolveCandidates() {
    final primary = _primaryPath != null
        ? File(_primaryPath).absolute.path
        : resolveRuntimeLogPath(environment: _environment);
    final fallbacks =
        _fallbackPaths ??
        <String>[
          if ((_environment['XDG_RUNTIME_DIR'] ?? '').isNotEmpty)
            File(
              '${_environment['XDG_RUNTIME_DIR']}/trickster.log',
            ).absolute.path,
          File(
            '${_environment['TMPDIR'] ?? '/tmp'}/trickster.log',
          ).absolute.path,
        ];
    return <String>[primary, ...fallbacks];
  }

  void _rotateIfNeeded(File file, int incomingBytes) {
    if (!file.existsSync()) {
      return;
    }
    final size = file.lengthSync();
    if (size == 0 || size + incomingBytes <= maxBytes) {
      return;
    }
    final backup = File('${file.path}.1');
    try {
      if (backup.existsSync()) {
        backup.deleteSync();
      }
    } on Object {
      // rename() still overwrites a leftover backup on POSIX.
    }
    file.renameSync(backup.path);
  }
}

void _writeStderr(String line) {
  stderr.writeln(line);
}

/// Mirrors one error line to stderr and the installed log (or stderr only when
/// no logger is installed, e.g. in focused unit tests).
void logError(Object message, {StackTrace? stack}) {
  final log = RuntimeLog.instance;
  if (log != null) {
    log.error(message, stack: stack);
    return;
  }
  stderr.writeln(stack == null ? '$message' : '$message\n$stack');
}

void logWarn(Object message, {StackTrace? stack}) {
  final log = RuntimeLog.instance;
  if (log != null) {
    log.warn(message, stack: stack);
    return;
  }
  stderr.writeln(stack == null ? '$message' : '$message\n$stack');
}

void logInfo(Object message) {
  final log = RuntimeLog.instance;
  if (log != null) {
    log.info(message);
    return;
  }
  stderr.writeln('$message');
}

/// Installs the framework, platform, and (by the zone in `main`) synchronous
/// uncaught-error sinks. The previous framework handler is chained so release
/// stderr behavior is unchanged.
void installRuntimeErrorHandlers(
  RuntimeLog log, {
  PlatformDispatcher? dispatcher,
}) {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    log.error(details.exceptionAsString(), stack: details.stack);
    if (previous != null) {
      previous(details);
    }
  };
  final target = dispatcher ?? PlatformDispatcher.instance;
  target.onError = (error, stack) {
    log.error(error, stack: stack);
    return false;
  };
}
