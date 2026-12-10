import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import 'package:trickster/src/logging.dart';
import 'package:trickster/src/services/workspaces.dart';

sealed class WindowsEvent extends Equatable {
  const WindowsEvent();

  @override
  List<Object?> get props => [];
}

class WindowsStarted extends WindowsEvent {
  const WindowsStarted();
}

/// Terminal for this bloc: the monitor/backend is disposed when this bloc owns
/// it, later lifecycle, sample, and action events are ignored, and `close()`
/// remains safe without disposing twice.
class WindowsStopped extends WindowsEvent {
  const WindowsStopped();
}

class WindowsSampled extends WindowsEvent {
  const WindowsSampled(this.windows);

  final List<WindowInfo> windows;

  @override
  List<Object?> get props => [...windows];
}

class WindowsFocusRequested extends WindowsEvent {
  const WindowsFocusRequested(this.window);

  final WindowInfo window;

  @override
  List<Object?> get props => [window];
}

class WindowsCloseRequested extends WindowsEvent {
  const WindowsCloseRequested(this.window);

  final WindowInfo window;

  @override
  List<Object?> get props => [window];
}

class WindowsMoveRequested extends WindowsEvent {
  const WindowsMoveRequested(this.window, this.workspace);

  final WindowInfo window;
  final Workspace workspace;

  @override
  List<Object?> get props => [window, workspace];
}

/// Running windows plus the three compositor actions the Apps section needs.
///
/// The monitor is detected/injected, never polled: [WorkspaceMonitor] owns the
/// compositor's single event connection and [WindowsStarted] only subscribes
/// to it. When a monitor is injected the caller keeps ownership — pass the
/// monitor already used by the workspace rail so both blocs share one
/// compositor event stream.
class WindowsBloc extends Bloc<WindowsEvent, WindowsState> {
  WindowsBloc({
    WorkspaceMonitor? monitor,
    WindowsState initial = const WindowsState(),
    void Function(String message)? log,
  }) : _monitor = monitor ?? WorkspaceMonitor(),
       _ownsMonitor = monitor == null,
       _log = log ?? _stderrLog,
       super(initial) {
    on<WindowsStarted>(_onStarted);
    on<WindowsStopped>(_onStopped);
    on<WindowsSampled>((event, emit) {
      if (!_stopped) {
        emit(WindowsState(sortedWindows(event.windows)));
      }
    });
    on<WindowsFocusRequested>(_onFocusRequested);
    on<WindowsCloseRequested>(_onCloseRequested);
    on<WindowsMoveRequested>(_onMoveRequested);
  }

  final WorkspaceMonitor _monitor;
  final bool _ownsMonitor;
  final void Function(String message) _log;
  StreamSubscription<List<WindowInfo>>? _subscription;
  var _stopped = false;

  Future<void> _onStarted(
    WindowsStarted event,
    Emitter<WindowsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    _subscription ??= _monitor.windows.listen(
      (windows) => add(WindowsSampled(windows)),
    );
    await _monitor.start();
  }

  Future<void> _onStopped(
    WindowsStopped event,
    Emitter<WindowsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    _stopped = true;
    await _subscription?.cancel();
    _subscription = null;
    if (_ownsMonitor) {
      await _monitor.dispose();
    }
  }

  Future<void> _onFocusRequested(
    WindowsFocusRequested event,
    Emitter<WindowsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    final focused = await _monitor.focusWindowWorkspace(event.window);
    if (!focused) {
      _log('trickster: could not focus window ${event.window.title}');
    }
  }

  Future<void> _onCloseRequested(
    WindowsCloseRequested event,
    Emitter<WindowsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    final closed = await _monitor.closeWindow(event.window);
    if (!closed) {
      _log('trickster: could not close window ${event.window.title}');
    }
  }

  Future<void> _onMoveRequested(
    WindowsMoveRequested event,
    Emitter<WindowsState> emit,
  ) async {
    if (_stopped) {
      return;
    }
    final moved = await _monitor.moveWindowToWorkspace(
      event.window,
      event.workspace,
    );
    if (!moved) {
      _log(
        'trickster: could not move window ${event.window.title} to '
        'workspace ${event.workspace.name}',
      );
    }
  }

  @override
  Future<void> close() async {
    final wasStopped = _stopped;
    _stopped = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!wasStopped && _ownsMonitor) {
      await _monitor.dispose();
    }
    return super.close();
  }
}

void _stderrLog(String message) => logError(message);
