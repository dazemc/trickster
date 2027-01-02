import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';

import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/overlay_coordinator.dart';
import 'package:trickster/src/theme/accent.dart';

/// One open weather forecast: where the pill was clicked and the overlay
/// surface hosting the panel.
@immutable
class WeatherForecastSession {
  const WeatherForecastSession({
    required this.viewId,
    required this.accent,
    required this.click,
    required this.side,
    required this.thickness,
  });

  /// The Flutter view of the overlay surface hosting this forecast.
  final int viewId;
  final WallpaperAccent accent;

  /// Click position in the bar surface's coordinate space.
  final Offset click;
  final SystemBarSide side;
  final double thickness;
}

sealed class WeatherForecastEvent extends Equatable {
  const WeatherForecastEvent();

  @override
  List<Object?> get props => [];
}

/// Opens the forecast on the bar surface [barViewId], replacing any forecast
/// already open.
class WeatherForecastRequested extends WeatherForecastEvent {
  const WeatherForecastRequested({
    required this.barViewId,
    required this.accent,
    required this.click,
    required this.side,
    required this.thickness,
  });

  final int barViewId;
  final WallpaperAccent accent;
  final Offset click;
  final SystemBarSide side;
  final double thickness;

  @override
  List<Object?> get props => [barViewId, accent, click, side, thickness];
}

class WeatherForecastDismissed extends WeatherForecastEvent {
  const WeatherForecastDismissed({this.done});

  /// Completed after the native surface is closed when the coordinator asks
  /// for a dismissal; a short timeout bounds a dead surface.
  final Completer<void>? done;
}

/// Drops remembered surfaces that no longer exist on the engine.
class WeatherForecastViewsRetained extends WeatherForecastEvent {
  const WeatherForecastViewsRetained(this.viewIds);

  final Set<int> viewIds;

  @override
  List<Object?> get props => [...viewIds];
}

/// The weather forecast overlay: the open session and the views it owns.
class WeatherForecastState extends Equatable {
  const WeatherForecastState({
    this.session,
    this.forecastViewIds = const <int>{},
  });

  final WeatherForecastSession? session;

  /// Forecast surfaces this process owns, open or closing; kept until the view
  /// is gone so the surface never renders a bar strip mid-teardown.
  final Set<int> forecastViewIds;

  bool get isOpen => session != null;

  bool isForecastView(int viewId) => forecastViewIds.contains(viewId);

  WeatherForecastState copyWith({
    Object? session = _unset,
    Set<int>? forecastViewIds,
  }) {
    return WeatherForecastState(
      session: identical(session, _unset)
          ? this.session
          : session as WeatherForecastSession?,
      forecastViewIds: forecastViewIds ?? this.forecastViewIds,
    );
  }

  @override
  List<Object?> get props => [session, ...forecastViewIds];

  Map<String, Object?> toJson() {
    final open = session;
    return {
      'forecast_views': forecastViewIds.toList()..sort(),
      if (open != null)
        'open': {
          'view_id': open.viewId,
          'click': {'dx': open.click.dx, 'dy': open.click.dy},
          'side': open.side.name,
          'thickness': open.thickness,
        },
    };
  }

  /// A session names a live engine view, so only the view bookkeeping is
  /// rebuilt; the open forecast itself is runtime-only.
  static WeatherForecastState fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('weather forecast state must be an object');
    }
    final views = json['forecast_views'];
    return WeatherForecastState(
      forecastViewIds: views is List
          ? {
              for (final view in views)
                if (view is num) view.toInt(),
            }
          : const <int>{},
    );
  }
}

const _unset = Object();

/// Owns the weather forecast lifecycle: it opens (or reuses) a fullscreen
/// overlay surface on the bar's output, hands the session to the forecast
/// view, and hides the surface on dismissal so its view id can be reused. The
/// bar's own surface never changes size.
class WeatherForecastBloc
    extends Bloc<WeatherForecastEvent, WeatherForecastState> {
  WeatherForecastBloc({required this._layerShell, this._coordinator})
    : super(const WeatherForecastState()) {
    on<WeatherForecastRequested>(_onRequested);
    on<WeatherForecastDismissed>(_onDismissed);
    on<WeatherForecastViewsRetained>((event, emit) {
      final session = state.session;
      final retained =
          session != null && event.viewIds.contains(session.viewId);
      if (session != null && !retained) {
        _coordinator?.release(OverlayKind.weatherForecast);
      }
      emit(
        state.copyWith(
          session: retained ? session : null,
          forecastViewIds: state.forecastViewIds
              .where((viewId) => event.viewIds.contains(viewId))
              .toSet(),
        ),
      );
    });
    _coordinator?.register(
      OverlayKind.weatherForecast,
      _dismissFromCoordinator,
    );
  }

  final LayerShell _layerShell;
  final OverlayCoordinator? _coordinator;
  var _generation = 0;

  Future<void> _onRequested(
    WeatherForecastRequested event,
    Emitter<WeatherForecastState> emit,
  ) async {
    final coordinator = _coordinator;
    if (coordinator != null &&
        !await coordinator.request(OverlayKind.weatherForecast)) {
      return;
    }
    final generation = ++_generation;
    final previous = state.session;
    if (previous != null) {
      emit(state.copyWith(session: null));
      await _layerShell.closeMenuSurface(viewId: previous.viewId);
    }
    final viewId = await _layerShell.openMenuSurface(
      barViewId: event.barViewId,
      side: event.side.name,
      kind: MenuSurfaceKind.weatherForecast,
    );
    if (viewId == null || generation != _generation) {
      if (viewId != null) {
        await _layerShell.closeMenuSurface(viewId: viewId);
      }
      if (generation == _generation) {
        coordinator?.release(OverlayKind.weatherForecast);
      }
      return;
    }
    emit(
      state.copyWith(
        session: WeatherForecastSession(
          viewId: viewId,
          accent: event.accent,
          click: event.click,
          side: event.side,
          thickness: event.thickness,
        ),
        forecastViewIds: {...state.forecastViewIds, viewId},
      ),
    );
    await _layerShell.showMenuSurface(viewId: viewId);
  }

  Future<void> _onDismissed(
    WeatherForecastDismissed event,
    Emitter<WeatherForecastState> emit,
  ) async {
    final session = state.session;
    emit(state.copyWith(session: null));
    _generation += 1;
    _coordinator?.release(OverlayKind.weatherForecast);
    try {
      if (session != null) {
        await _layerShell.closeMenuSurface(viewId: session.viewId);
      }
    } finally {
      event.done?.complete();
    }
  }

  /// The coordinator's generation-safe dismissal: invalidate any in-flight
  /// open, then close the live surface through the normal event path.
  Future<void> _dismissFromCoordinator() async {
    if (isClosed) {
      return;
    }
    _generation += 1;
    final done = Completer<void>();
    try {
      add(WeatherForecastDismissed(done: done));
    } on StateError {
      return;
    }
    await done.future;
  }

  @override
  Future<void> close() async {
    _generation += 1;
    _coordinator?.release(OverlayKind.weatherForecast);
    _coordinator?.unregister(OverlayKind.weatherForecast);
    final viewId = state.session?.viewId;
    if (viewId != null) {
      try {
        await _layerShell.closeMenuSurface(viewId: viewId);
      } on Object {
        // The native surface can already be gone after output removal or
        // engine shutdown; teardown must still finish.
      }
    }
    return super.close();
  }
}
