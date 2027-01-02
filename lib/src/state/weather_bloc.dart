import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import 'package:trickster/src/services/weather.dart';

sealed class WeatherEvent extends Equatable {
  const WeatherEvent();

  @override
  List<Object?> get props => [];
}

class WeatherStarted extends WeatherEvent {
  const WeatherStarted({this.paused = false});

  /// True when the module is created while the seat is already idle.
  final bool paused;

  @override
  List<Object?> get props => [paused];
}

class WeatherPaused extends WeatherEvent {
  const WeatherPaused();
}

class WeatherResumed extends WeatherEvent {
  const WeatherResumed();
}

/// Terminal for this bloc: the service is disposed, later lifecycle, sample,
/// and refresh events are ignored, and `close()` remains safe without
/// disposing twice.
class WeatherStopped extends WeatherEvent {
  const WeatherStopped();
}

class WeatherSampled extends WeatherEvent {
  const WeatherSampled(this.sample);

  final WeatherSample sample;

  @override
  List<Object?> get props => [sample];
}

class WeatherRefreshRequested extends WeatherEvent {
  const WeatherRefreshRequested();
}

class WeatherBloc extends Bloc<WeatherEvent, WeatherSample> {
  WeatherBloc({
    WeatherService? service,
    WeatherSample initial = const WeatherSample.unavailable(),
  }) : _service = service ?? WeatherService(),
       super(initial) {
    on<WeatherStarted>(_onStarted);
    on<WeatherPaused>(_onPaused);
    on<WeatherResumed>(_onResumed);
    on<WeatherStopped>(_onStopped);
    on<WeatherSampled>((event, emit) {
      if (!_stopped) {
        emit(event.sample);
      }
    });
    on<WeatherRefreshRequested>((event, emit) {
      if (!_stopped) {
        unawaited(_service.refresh());
      }
    });
  }

  final WeatherService _service;
  StreamSubscription<WeatherSample>? _subscription;
  var _stopped = false;

  void _onStarted(WeatherStarted event, Emitter<WeatherSample> emit) {
    if (_stopped) {
      return;
    }
    _subscription ??= _service.snapshots.listen(
      (sample) => add(WeatherSampled(sample)),
    );
    _service.start(paused: event.paused);
  }

  void _onPaused(WeatherPaused event, Emitter<WeatherSample> emit) {
    if (_stopped) {
      return;
    }
    _service.pause();
  }

  void _onResumed(WeatherResumed event, Emitter<WeatherSample> emit) {
    if (_stopped) {
      return;
    }
    _service.resume();
  }

  Future<void> _onStopped(
    WeatherStopped event,
    Emitter<WeatherSample> emit,
  ) async {
    if (_stopped) {
      return;
    }
    _stopped = true;
    await _subscription?.cancel();
    _subscription = null;
    _service.dispose();
  }

  @override
  Future<void> close() async {
    final wasStopped = _stopped;
    _stopped = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!wasStopped) {
      _service.dispose();
    }
    return super.close();
  }
}
