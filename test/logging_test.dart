import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:trickster/src/logging.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('trickster-log-');
  });

  tearDown(() {
    RuntimeLog.resetForTesting();
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  group('path resolution', () {
    test('prefers TRICKSTER_LOG_FILE, then XDG_STATE_HOME, then HOME', () {
      final state = '${temp.path}/state';
      final home = '${temp.path}/home';
      expect(
        resolveRuntimeLogPath(
          environment: {
            'TRICKSTER_LOG_FILE': '${temp.path}/custom.log',
            'XDG_STATE_HOME': state,
            'HOME': home,
          },
        ),
        '${temp.path}/custom.log',
      );
      expect(
        resolveRuntimeLogPath(
          environment: {'XDG_STATE_HOME': state, 'HOME': home},
        ),
        '$state/trickster/trickster.log',
      );
      expect(
        resolveRuntimeLogPath(environment: {'HOME': home}),
        '$home/.local/state/trickster/trickster.log',
      );
    });

    test('makes a relative override absolute', () {
      final resolved = resolveRuntimeLogPath(
        environment: {'TRICKSTER_LOG_FILE': 'relative-trickster.log'},
      );
      expect(File(resolved).isAbsolute, isTrue);
      expect(resolved, endsWith('relative-trickster.log'));
    });
  });

  group('format', () {
    test('writes a UTC timestamp, process tag, level, message, and stack', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, tag: 'settings', stderrSink: (_) {});

      log.error(
        'trickster: boom',
        stack: StackTrace.fromString('#0 synthetic'),
      );

      final text = File(path).readAsStringSync();
      expect(
        text,
        matches(
          RegExp(
            r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3,6}Z '
            r'\[settings\] ERROR trickster: boom\n#0 synthetic\n$',
          ),
        ),
      );
    });

    test('records WARN and INFO levels', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, stderrSink: (_) {});

      log.warn('trickster: caution');
      log.info('trickster: state change');

      final text = File(path).readAsStringSync();
      expect(text, contains('[bar] WARN trickster: caution'));
      expect(text, contains('[bar] INFO trickster: state change'));
    });

    test('announce records the chosen path once', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, stderrSink: (_) {});

      log.announce();

      final text = File(path).readAsStringSync();
      expect(text, contains('INFO trickster: logging to $path'));
      expect(text, contains('INFO trickster: logging to'));
    });
  });

  group('stderr mirroring', () {
    test('preserves the exact stderr text while appending a record', () {
      final path = '${temp.path}/runtime.log';
      final stderrLines = <String>[];
      final log = RuntimeLog(path: path, stderrSink: stderrLines.add);

      log.error('trickster: could not focus workspace 2');

      expect(stderrLines, ['trickster: could not focus workspace 2']);
      expect(
        File(path).readAsStringSync(),
        contains('ERROR trickster: could not focus workspace 2'),
      );
    });

    test('mirrors stack traces to stderr', () {
      final stderrLines = <String>[];
      final log = RuntimeLog(
        path: '${temp.path}/runtime.log',
        stderrSink: stderrLines.add,
      );

      log.error('trickster: uncaught', stack: StackTrace.fromString('#0 boom'));

      expect(stderrLines, ['trickster: uncaught\n#0 boom']);
    });
  });

  group('rotation', () {
    test('caps at the size limit with one replaced .1 backup', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, maxBytes: 220, stderrSink: (_) {});
      final first = 'first ${'x' * 80}';
      final second = 'second ${'y' * 80}';
      final third = 'third ${'z' * 80}';

      log.error(first);
      log.error(second);
      expect(File('$path.1').readAsStringSync(), contains('first'));
      log.error(third);

      final backup = File('$path.1').readAsStringSync();
      expect(backup, contains('second'));
      expect(backup, isNot(contains('first')));
      final backups = temp
          .listSync()
          .where((entity) => entity.path.endsWith('.1'))
          .toList();
      expect(backups, hasLength(1));
    });
  });

  group('fallback', () {
    test('uses XDG_RUNTIME_DIR when the primary is unwritable', () {
      final block = File('${temp.path}/block')..writeAsStringSync('file');
      final runtime = Directory('${temp.path}/run')..createSync();
      final stderrLines = <String>[];
      final log = RuntimeLog(
        path: '${block.path}/runtime.log',
        environment: {
          'XDG_RUNTIME_DIR': runtime.path,
          'TMPDIR': '${block.path}/tmp',
        },
        stderrSink: stderrLines.add,
      );

      log.error('trickster: fallback');

      expect(log.activePath, '${runtime.path}/trickster.log');
      expect(
        File('${runtime.path}/trickster.log').readAsStringSync(),
        contains('ERROR trickster: fallback'),
      );
      expect(stderrLines, ['trickster: fallback']);
    });

    test('never throws when every candidate is unwritable', () {
      final block = File('${temp.path}/block')..writeAsStringSync('file');
      final stderrLines = <String>[];
      final log = RuntimeLog(
        path: '${block.path}/runtime.log',
        environment: {
          'XDG_RUNTIME_DIR': '${block.path}/run',
          'TMPDIR': '${block.path}/tmp',
        },
        stderrSink: stderrLines.add,
      );

      expect(() => log.error('trickster: no file'), returnsNormally);
      expect(log.activePath, isNull);
      expect(stderrLines, ['trickster: no file']);
    });
  });

  group('process tag and startup', () {
    test('derives the tag from the raw CLI before parsing', () {
      expect(runtimeLogTag(['--settings']), 'settings');
      expect(runtimeLogTag(const []), 'bar');
      expect(runtimeLogTag(['--check']), 'bar');
      expect(runtimeLogTag(['--config', 'x']), 'bar');
    });

    test('logs an early failure before the binding is initialized', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog.install(
        tag: 'bar',
        path: path,
        stderrSink: (_) {},
      );

      log.error('trickster: startup failure');

      expect(
        File(path).readAsStringSync(),
        contains('ERROR trickster: startup failure'),
      );
    });
  });

  group('uncaught error hooks', () {
    test('the platform handler writes a synthetic uncaught error', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, stderrSink: (_) {});
      final dispatcher = PlatformDispatcher.instance;
      final previous = dispatcher.onError;
      addTearDown(() => dispatcher.onError = previous);

      installRuntimeErrorHandlers(log, dispatcher: dispatcher);

      final handled = dispatcher.onError!(
        StateError('synthetic platform failure'),
        StackTrace.fromString('#0 platform'),
      );

      expect(handled, isFalse);
      final text = File(path).readAsStringSync();
      expect(text, contains('ERROR Bad state: synthetic platform failure'));
      expect(text, contains('#0 platform'));
    });

    test('the framework handler writes and chains the previous handler', () {
      final path = '${temp.path}/runtime.log';
      final log = RuntimeLog(path: path, stderrSink: (_) {});
      final previous = FlutterError.onError;
      final dispatcher = PlatformDispatcher.instance;
      final previousDispatcher = dispatcher.onError;
      var chained = 0;
      FlutterError.onError = (_) => chained += 1;
      addTearDown(() {
        FlutterError.onError = previous;
        dispatcher.onError = previousDispatcher;
      });

      installRuntimeErrorHandlers(log, dispatcher: dispatcher);

      FlutterError.onError!(
        FlutterErrorDetails(
          exception: StateError('synthetic framework failure'),
          stack: StackTrace.fromString('#0 framework'),
        ),
      );

      expect(chained, 1);
      final text = File(path).readAsStringSync();
      expect(text, contains('ERROR Bad state: synthetic framework failure'));
      expect(text, contains('#0 framework'));
    });
  });
}
