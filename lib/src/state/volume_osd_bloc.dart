import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';

import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/theme/accent.dart';

/// One visible automatic volume OSD: the overlay surface hosting it and the
/// bar view whose output it belongs to.
@immutable
class VolumeOsdSession extends Equatable {
  const VolumeOsdSession({
    required this.viewId,
    required this.barViewId,
    required this.accent,
    required this.side,
    required this.thickness,
  });

  /// The Flutter view of the click-through overlay surface hosting this OSD.
  final int viewId;

  /// The strip view that triggered and owns this session.
  final int barViewId;
  final WallpaperAccent accent;
  final SystemBarSide side;
  final double thickness;

  @override
  List<Object?> get props => [viewId, barViewId, accent, side, thickness];
}

sealed class VolumeOsdEvent extends Equatable {
  const VolumeOsdEvent();

  @override
  List<Object?> get props => [];
}

/// Shows or refreshes the OSD on [barViewId]'s output, replacing any session
/// already open there and restarting its auto-hide timer.
class VolumeOsdRequested extends VolumeOsdEvent {
  const VolumeOsdRequested({
    required this.barViewId,
    required this.accent,
    required this.side,
    required this.thickness,
  });

  final int barViewId;
  final WallpaperAccent accent;
  final SystemBarSide side;
  final double thickness;

  @override
  List<Object?> get props => [barViewId, accent, side, thickness];
}

/// Hides one bar view's OSD, or every open OSD when [barViewId] is null.
class VolumeOsdDismissed extends VolumeOsdEvent {
  const VolumeOsdDismissed({this.barViewId, this.done});

  final int? barViewId;

  /// Completed after the native surface is hidden.
  final Completer<void>? done;

  @override
  List<Object?> get props => [barViewId];
}

/// Drops remembered surfaces that no longer exist on the engine.
class VolumeOsdViewsRetained extends VolumeOsdEvent {
  const VolumeOsdViewsRetained(this.viewIds);

  final Set<int> viewIds;

  @override
  List<Object?> get props => [...viewIds];
}

/// The automatic volume OSD: sessions keyed by bar view and the overlay views
/// this process owns.
class VolumeOsdState extends Equatable {
  const VolumeOsdState({
    this.sessions = const <int, VolumeOsdSession>{},
    this.osdViewIds = const <int>{},
  });

  final Map<int, VolumeOsdSession> sessions;

  /// OSD surfaces this process owns, open or hidden; kept until the view is
  /// gone so the surface never renders a bar strip.
  final Set<int> osdViewIds;

  bool get isOpen => sessions.isNotEmpty;

  bool isOsdView(int viewId) => osdViewIds.contains(viewId);

  VolumeOsdSession? sessionForBar(int barViewId) => sessions[barViewId];

  VolumeOsdSession? sessionForView(int viewId) {
    for (final session in sessions.values) {
      if (session.viewId == viewId) {
        return session;
      }
    }
    return null;
  }

  VolumeOsdState copyWith({
    Map<int, VolumeOsdSession>? sessions,
    Set<int>? osdViewIds,
  }) {
    return VolumeOsdState(
      sessions: sessions ?? this.sessions,
      osdViewIds: osdViewIds ?? this.osdViewIds,
    );
  }

  @override
  List<Object?> get props => [
    ...sessions.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ...osdViewIds,
  ];

  Map<String, Object?> toJson() {
    return {
      'osd_views': osdViewIds.toList()..sort(),
      'open': [
        for (final session in sessions.values)
          {
            'view_id': session.viewId,
            'bar_view_id': session.barViewId,
            'side': session.side.name,
            'thickness': session.thickness,
          },
      ],
    };
  }

  /// Sessions name live engine views, so only the view bookkeeping is rebuilt;
  /// the visible OSD itself is runtime-only.
  static VolumeOsdState fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('volume osd state must be an object');
    }
    final views = json['osd_views'];
    return VolumeOsdState(
      osdViewIds: views is List
          ? {
              for (final view in views)
                if (view is num) view.toInt(),
            }
          : const <int>{},
    );
  }
}

/// Owns the automatic volume OSD lifecycle: one click-through overlay surface
/// per bar output, refreshed on every volume or mute change, hidden on a short
/// idle timer, and hidden (never destroyed) so its view id is reused.
class VolumeOsdBloc extends Bloc<VolumeOsdEvent, VolumeOsdState> {
  VolumeOsdBloc({
    required this._layerShell,
    this.autoHide = const Duration(milliseconds: 1500),
  }) : super(const VolumeOsdState()) {
    on<VolumeOsdRequested>(_onRequested);
    on<VolumeOsdDismissed>(_onDismissed);
    on<VolumeOsdViewsRetained>(_onViewsRetained);
  }

  final LayerShell _layerShell;

  /// How long the OSD stays visible after the last change.
  final Duration autoHide;

  final Map<int, Timer> _timers = <int, Timer>{};
  final Map<int, int> _generations = <int, int>{};

  int _nextGeneration(int barViewId) =>
      _generations[barViewId] = (_generations[barViewId] ?? 0) + 1;

  void _armTimer(int barViewId) {
    _timers.remove(barViewId)?.cancel();
    _timers[barViewId] = Timer(autoHide, () {
      _timers.remove(barViewId);
      if (!isClosed) {
        add(VolumeOsdDismissed(barViewId: barViewId));
      }
    });
  }

  Future<void> _onRequested(
    VolumeOsdRequested event,
    Emitter<VolumeOsdState> emit,
  ) async {
    final generation = _nextGeneration(event.barViewId);
    final existing = state.sessions[event.barViewId];
    if (existing != null && existing.side == event.side) {
      final updated = VolumeOsdSession(
        viewId: existing.viewId,
        barViewId: event.barViewId,
        accent: event.accent,
        side: event.side,
        thickness: event.thickness,
      );
      if (updated != existing) {
        emit(
          state.copyWith(
            sessions: {...state.sessions, event.barViewId: updated},
          ),
        );
      }
      _armTimer(event.barViewId);
      return;
    }
    if (existing != null) {
      emit(
        state.copyWith(sessions: {...state.sessions}..remove(event.barViewId)),
      );
      await _layerShell.closeVolumeOsdSurface(viewId: existing.viewId);
    }
    final viewId = await _layerShell.openVolumeOsdSurface(
      barViewId: event.barViewId,
      side: event.side.name,
    );
    if (viewId == null || generation != (_generations[event.barViewId] ?? 0)) {
      if (viewId != null) {
        await _layerShell.closeVolumeOsdSurface(viewId: viewId);
      }
      return;
    }
    emit(
      state.copyWith(
        sessions: {
          ...state.sessions,
          event.barViewId: VolumeOsdSession(
            viewId: viewId,
            barViewId: event.barViewId,
            accent: event.accent,
            side: event.side,
            thickness: event.thickness,
          ),
        },
        osdViewIds: {...state.osdViewIds, viewId},
      ),
    );
    await _layerShell.showVolumeOsdSurface(viewId: viewId);
    if (generation == (_generations[event.barViewId] ?? 0) && !isClosed) {
      _armTimer(event.barViewId);
    }
  }

  Future<void> _onDismissed(
    VolumeOsdDismissed event,
    Emitter<VolumeOsdState> emit,
  ) async {
    final target = event.barViewId;
    if (target == null) {
      for (final key in _timers.keys.toList(growable: false)) {
        _timers.remove(key)?.cancel();
      }
      for (final key in _generations.keys.toList(growable: false)) {
        _nextGeneration(key);
      }
    } else {
      _timers.remove(target)?.cancel();
      _nextGeneration(target);
    }
    final sessions = Map<int, VolumeOsdSession>.of(state.sessions);
    final closing = <VolumeOsdSession>[];
    if (target == null) {
      closing.addAll(sessions.values);
      sessions.clear();
    } else {
      final session = sessions.remove(target);
      if (session != null) {
        closing.add(session);
      }
    }
    if (closing.isNotEmpty || sessions.length != state.sessions.length) {
      emit(state.copyWith(sessions: sessions));
    }
    try {
      for (final session in closing) {
        await _layerShell.closeVolumeOsdSurface(viewId: session.viewId);
      }
    } finally {
      event.done?.complete();
    }
  }

  void _onViewsRetained(
    VolumeOsdViewsRetained event,
    Emitter<VolumeOsdState> emit,
  ) {
    final sessions = <int, VolumeOsdSession>{};
    for (final entry in state.sessions.entries) {
      if (event.viewIds.contains(entry.value.viewId)) {
        sessions[entry.key] = entry.value;
      } else {
        _timers.remove(entry.key)?.cancel();
        _nextGeneration(entry.key);
      }
    }
    emit(
      state.copyWith(
        sessions: sessions,
        osdViewIds: state.osdViewIds
            .where((viewId) => event.viewIds.contains(viewId))
            .toSet(),
      ),
    );
  }

  @override
  Future<void> close() async {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    for (final key in _generations.keys.toList(growable: false)) {
      _nextGeneration(key);
    }
    final viewIds = state.sessions.values
        .map((session) => session.viewId)
        .toSet();
    for (final viewId in viewIds) {
      try {
        await _layerShell.closeVolumeOsdSurface(viewId: viewId);
      } on Object {
        // The native surface can already be gone after output removal or
        // engine shutdown; teardown must still finish.
      }
    }
    return super.close();
  }
}
