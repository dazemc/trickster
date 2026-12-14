import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/overlay_coordinator.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/theme/accent.dart';

/// What the apps menu acts on: a pinned launcher or one running window.
sealed class AppsMenuTarget extends Equatable {
  const AppsMenuTarget();
}

class AppsMenuPinTarget extends AppsMenuTarget {
  const AppsMenuPinTarget(this.pin);

  final AppPin pin;

  @override
  List<Object?> get props => [pin];
}

class AppsMenuWindowTarget extends AppsMenuTarget {
  const AppsMenuWindowTarget(this.window);

  final WindowInfo window;

  @override
  List<Object?> get props => [window];
}

/// One open apps menu: the target, where the strip was clicked, and the
/// overlay surface hosting the panel.
@immutable
class AppsMenuSession {
  const AppsMenuSession({
    required this.viewId,
    required this.target,
    required this.accent,
    required this.click,
    required this.side,
    required this.thickness,
  });

  /// The Flutter view of the overlay surface hosting this menu.
  final int viewId;
  final AppsMenuTarget target;
  final WallpaperAccent accent;

  /// Click position in the bar surface's coordinate space.
  final Offset click;
  final SystemBarSide side;
  final double thickness;
}

sealed class AppsMenuEvent extends Equatable {
  const AppsMenuEvent();

  @override
  List<Object?> get props => [];
}

/// Opens the menu for [target] on the bar surface [barViewId]. A request that
/// arrives while a menu is already open is ignored: a fullscreen overlay
/// already owns the pointer.
class AppsMenuRequested extends AppsMenuEvent {
  const AppsMenuRequested({
    required this.barViewId,
    required this.target,
    required this.accent,
    required this.click,
    required this.side,
    required this.thickness,
  });

  final int barViewId;
  final AppsMenuTarget target;
  final WallpaperAccent accent;
  final Offset click;
  final SystemBarSide side;
  final double thickness;

  @override
  List<Object?> get props => [
    barViewId,
    target,
    accent,
    click,
    side,
    thickness,
  ];
}

class AppsMenuDismissed extends AppsMenuEvent {
  const AppsMenuDismissed({this.done});

  /// Completed after the native surface is closed when the coordinator asks
  /// for a dismissal; a short timeout bounds a dead surface.
  final Completer<void>? done;
}

/// Drops remembered surfaces that no longer exist on the engine.
class AppsMenuViewsRetained extends AppsMenuEvent {
  const AppsMenuViewsRetained(this.viewIds);

  final Set<int> viewIds;

  @override
  List<Object?> get props => [...viewIds];
}

/// The apps menu overlay: the open session and the views it owns.
class AppsMenuState extends Equatable {
  const AppsMenuState({this.session, this.menuViewIds = const <int>{}});

  final AppsMenuSession? session;

  /// Menu surfaces this process owns, open or closing; kept until the view is
  /// gone so the surface never renders a bar strip mid-teardown.
  final Set<int> menuViewIds;

  bool get isOpen => session != null;

  bool isAppsMenuView(int viewId) => menuViewIds.contains(viewId);

  AppsMenuState copyWith({Object? session = _unset, Set<int>? menuViewIds}) {
    return AppsMenuState(
      session: identical(session, _unset)
          ? this.session
          : session as AppsMenuSession?,
      menuViewIds: menuViewIds ?? this.menuViewIds,
    );
  }

  @override
  List<Object?> get props => [session, ...menuViewIds];

  Map<String, Object?> toJson() {
    final open = session;
    return {
      'apps_menu_views': menuViewIds.toList()..sort(),
      if (open != null)
        'open': {
          'view_id': open.viewId,
          'target': switch (open.target) {
            AppsMenuPinTarget(:final pin) => {
              'kind': 'pin',
              'desktop_id': pin.desktopId,
            },
            AppsMenuWindowTarget(:final window) => {
              'kind': 'window',
              'id': window.id,
            },
          },
          'click': {'dx': open.click.dx, 'dy': open.click.dy},
          'side': open.side.name,
          'thickness': open.thickness,
        },
    };
  }

  /// A session names a live engine view and a runtime target, so only the
  /// view bookkeeping is rebuilt; the open menu itself is runtime-only.
  static AppsMenuState fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('apps menu state must be an object');
    }
    final views = json['apps_menu_views'];
    return AppsMenuState(
      menuViewIds: views is List
          ? {
              for (final view in views)
                if (view is num) view.toInt(),
            }
          : const <int>{},
    );
  }
}

const _unset = Object();

/// Owns the apps menu lifecycle: it opens (or reuses) a fullscreen overlay
/// surface on the bar's output, hands the session to the menu view, and hides
/// the surface on dismissal so its view id can be reused. The bar's own surface
/// never changes size.
class AppsMenuBloc extends Bloc<AppsMenuEvent, AppsMenuState> {
  AppsMenuBloc({required this._layerShell, this._coordinator})
    : super(const AppsMenuState()) {
    on<AppsMenuRequested>(_onRequested);
    on<AppsMenuDismissed>(_onDismissed);
    on<AppsMenuViewsRetained>((event, emit) {
      final session = state.session;
      final retained =
          session != null && event.viewIds.contains(session.viewId);
      if (session != null && !retained) {
        _coordinator?.release(OverlayKind.appsMenu);
      }
      emit(
        state.copyWith(
          session: retained ? session : null,
          menuViewIds: state.menuViewIds
              .where((viewId) => event.viewIds.contains(viewId))
              .toSet(),
        ),
      );
    });
    _coordinator?.register(OverlayKind.appsMenu, _dismissFromCoordinator);
  }

  final LayerShell _layerShell;
  final OverlayCoordinator? _coordinator;

  var _generation = 0;

  Future<void> _onRequested(
    AppsMenuRequested event,
    Emitter<AppsMenuState> emit,
  ) async {
    // One surface per open menu: a repeated right-click must not create a
    // second overlay or leak its native view.
    if (state.session != null) {
      return;
    }
    final coordinator = _coordinator;
    if (coordinator != null &&
        !await coordinator.request(OverlayKind.appsMenu)) {
      return;
    }
    final generation = ++_generation;
    int? viewId;
    try {
      viewId = await _layerShell.openMenuSurface(
        barViewId: event.barViewId,
        side: event.side.name,
        kind: MenuSurfaceKind.appsMenu,
      );
    } on Object {
      // A missing native surface is a dismissal, never a crash.
      viewId = null;
    }
    if (viewId == null || generation != _generation) {
      if (viewId != null) {
        await _layerShell.closeMenuSurface(viewId: viewId);
      }
      if (generation == _generation) {
        coordinator?.release(OverlayKind.appsMenu);
      }
      return;
    }
    emit(
      state.copyWith(
        session: AppsMenuSession(
          viewId: viewId,
          target: event.target,
          accent: event.accent,
          click: event.click,
          side: event.side,
          thickness: event.thickness,
        ),
        menuViewIds: {...state.menuViewIds, viewId},
      ),
    );
    await _layerShell.showMenuSurface(viewId: viewId);
  }

  Future<void> _onDismissed(
    AppsMenuDismissed event,
    Emitter<AppsMenuState> emit,
  ) async {
    final session = state.session;
    emit(state.copyWith(session: null));
    _generation += 1;
    _coordinator?.release(OverlayKind.appsMenu);
    try {
      if (session != null) {
        await _layerShell.closeMenuSurface(viewId: session.viewId);
      }
    } on Object {
      // A surface already destroyed by output removal must not surface an
      // error from a user dismissal.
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
      add(AppsMenuDismissed(done: done));
    } on StateError {
      return;
    }
    await done.future;
  }

  @override
  Future<void> close() async {
    _generation += 1;
    _coordinator?.release(OverlayKind.appsMenu);
    _coordinator?.unregister(OverlayKind.appsMenu);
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
