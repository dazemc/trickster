import 'dart:async';

import 'package:flutter/services.dart';
import 'package:trickster/src/logging.dart';

/// One default-sink reading: the average channel volume (0..1) and the mute
/// flag.
class SinkVolume {
  const SinkVolume({required this.volume, required this.muted});

  final double volume;
  final bool muted;
}

/// The runner's default-sink volume watcher. [start] connects to PipeWire and
/// follows WirePlumber's default sink, [levels] carries each reading, and
/// [set] writes every channel of that sink.
///
/// Production handles ([PipeWireVolume] with no explicit channel) share one
/// process-wide connection to the runner. Starting a handle takes one
/// reference and stopping releases it: the native watcher starts on the first
/// reference and stops on the last. Overlapping old and new media blocs
/// therefore cannot have the closing old handle stop the shared watcher or
/// clear its MethodChannel handler. An explicit `channel` keeps an isolated
/// connection per instance for injected seams and tests.
class PipeWireVolume {
  PipeWireVolume({MethodChannel? channel})
    : _core = channel == null ? _sharedCore : _PipeWireVolumeCore(channel),
      _ownsCore = channel != null;

  static final _PipeWireVolumeCore _sharedCore = _PipeWireVolumeCore(
    const MethodChannel('org.trickster.bar/volume'),
  );

  final _PipeWireVolumeCore _core;
  final bool _ownsCore;
  StreamController<SinkVolume>? _levels;
  StreamSubscription<SinkVolume>? _coreSubscription;
  Future<bool>? _starting;
  var _started = false;
  var _disposed = false;

  Stream<SinkVolume> get levels {
    if (_disposed) {
      return const Stream<SinkVolume>.empty();
    }
    _levels ??= StreamController<SinkVolume>.broadcast(
      // The runner pushes the first reading as soon as it connects, often
      // before the bloc attaches; replay the shared watcher's latest reading
      // to a new listener.
      onListen: () {
        _listenToCore();
        final last = _core.last;
        if (last != null) {
          _levels?.add(last);
        }
      },
      onCancel: _cancelCoreSubscription,
    );
    return _levels!.stream;
  }

  void _listenToCore() {
    if (_coreSubscription != null) {
      return;
    }
    _coreSubscription = _core.levels.listen(_levels!.add);
  }

  void _cancelCoreSubscription() {
    unawaited(_coreSubscription?.cancel());
    _coreSubscription = null;
  }

  bool get isRunning => _started;

  Future<bool> start() {
    if (_disposed) {
      return Future<bool>.value(false);
    }
    if (_started) {
      return Future<bool>.value(true);
    }
    final pending = _starting;
    if (pending != null) {
      return pending;
    }
    final future = _acquire();
    _starting = future;
    return future.whenComplete(() {
      if (identical(_starting, future)) {
        _starting = null;
      }
    });
  }

  Future<bool> _acquire() async {
    final started = await _core.acquire();
    if (!started) {
      return false;
    }
    if (_disposed) {
      await _core.release();
      return false;
    }
    _started = true;
    return true;
  }

  Future<void> stop() async {
    if (!_started) {
      return;
    }
    _started = false;
    await _core.release();
  }

  Future<void> set(double volume) => _core.set(volume);

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final wasStarted = _started;
    _started = false;
    _cancelCoreSubscription();
    final levels = _levels;
    _levels = null;
    if (levels != null && !levels.isClosed) {
      unawaited(levels.close());
    }
    if (_ownsCore) {
      _core.dispose();
      return;
    }
    if (wasStarted) {
      logWarn('trickster: sink volume watcher released while running');
      unawaited(_core.release());
    }
  }
}

/// One native connection shared by the handles that name it. The reference
/// count drives the single native start/stop pair, and the broadcast stream
/// plus last reading outlive any one handle's listener.
class _PipeWireVolumeCore {
  _PipeWireVolumeCore(this._channel) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  final StreamController<SinkVolume> _levels =
      StreamController<SinkVolume>.broadcast();
  SinkVolume? _last;
  var _refs = 0;
  var _running = false;
  var _disposed = false;
  Future<void> _tail = Future<void>.value();

  Stream<SinkVolume> get levels => _levels.stream;
  SinkVolume? get last => _last;

  Future<void> set(double volume) => _channel.invokeMethod<void>('volumeSet', {
    'volume': volume.clamp(0.0, 1.0),
  });

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<bool> acquire() => _serialized(() async {
    if (_disposed) {
      return false;
    }
    if (_running) {
      _refs += 1;
      return true;
    }
    final started = await _channel.invokeMethod<bool>('volumeStart') ?? false;
    if (!started) {
      return false;
    }
    if (_disposed) {
      await _channel.invokeMethod<void>('volumeStop');
      return false;
    }
    _running = true;
    _refs = 1;
    final last = _last;
    if (last != null) {
      _levels.add(last);
    }
    return true;
  });

  Future<void> release() => _serialized(() async {
    if (_refs == 0) {
      logWarn('trickster: sink volume watcher stop ignored: not running');
      return;
    }
    _refs -= 1;
    if (_refs > 0) {
      return;
    }
    if (!_running) {
      return;
    }
    _running = false;
    _last = null;
    if (_disposed) {
      return;
    }
    await _channel.invokeMethod<void>('volumeStop');
  });

  Future<void> _onCall(MethodCall call) async {
    if (_disposed || call.method != 'volume') {
      return;
    }
    final args = call.arguments;
    if (args is! Map) {
      return;
    }
    final volume = args['volume'];
    final muted = args['muted'];
    if (volume is! num || muted is! bool) {
      return;
    }
    final reading = SinkVolume(
      volume: volume.toDouble().clamp(0.0, 1.0),
      muted: muted,
    );
    _last = reading;
    // A reading that beats the start handshake is buffered, not emitted.
    if (_running) {
      _levels.add(reading);
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _refs = 0;
    _running = false;
    _last = null;
    _channel.setMethodCallHandler(null);
    unawaited(_levels.close());
  }
}
