import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/windows_bloc.dart';

class _FakeBackend extends WorkspaceBackend {
  final _snapshots = StreamController<List<Workspace>>.broadcast();
  final _windows = StreamController<List<WindowInfo>>.broadcast();

  var starts = 0;
  var disposed = false;
  var focusResult = true;
  var closeResult = true;
  var moveResult = true;
  WindowInfo? focusRequest;
  WindowInfo? closeRequest;
  (WindowInfo, Workspace)? moveRequest;

  @override
  Stream<List<Workspace>> get snapshots => _snapshots.stream;

  @override
  Stream<List<WindowInfo>> get windows => _windows.stream;

  @override
  Future<void> start() async {
    starts += 1;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _snapshots.close();
    await _windows.close();
  }

  @override
  Future<bool> focusWindowWorkspace(WindowInfo window) async {
    focusRequest = window;
    return focusResult;
  }

  @override
  Future<bool> closeWindow(WindowInfo window) async {
    closeRequest = window;
    return closeResult;
  }

  @override
  Future<bool> moveWindowToWorkspace(
    WindowInfo window,
    Workspace workspace,
  ) async {
    moveRequest = (window, workspace);
    return moveResult;
  }

  void emit(List<WindowInfo> windows) => _windows.add(windows);
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test(
    'started subscribes before starting and sorts deterministically',
    () async {
      final backend = _FakeBackend();
      final bloc = WindowsBloc(monitor: WorkspaceMonitor(backend: backend));
      addTearDown(bloc.close);
      addTearDown(backend.dispose);

      bloc.add(const WindowsStarted());
      await _settle();
      expect(backend.starts, 1);

      backend.emit(const [
        WindowInfo(id: '3', appId: 'zeta', workspaceId: '2', title: 'two'),
        WindowInfo(id: '2', appId: 'beta', workspaceId: '1', title: 'b'),
        WindowInfo(id: '1', appId: 'alpha', workspaceId: '1', title: 'a'),
        WindowInfo(id: '4', appId: 'alpha', workspaceId: 'web', title: 'named'),
      ]);
      await _settle();

      expect(bloc.state.windows.map((window) => window.id), [
        '1',
        '2',
        '3',
        '4',
      ]);
    },
  );

  test('WindowsState round-trips through JSON', () {
    const state = WindowsState([
      WindowInfo(
        id: '0x1',
        title: 'Docs',
        appId: 'firefox',
        workspaceId: '2',
        workspaceName: 'web',
        output: 'eDP-1',
        pid: 101,
        focused: true,
        urgent: true,
      ),
    ]);
    final decoded = WindowsState.fromJson(state.toJson());
    expect(decoded, state);
    expect(decoded.windows.single.pid, 101);
    expect(decoded.windows.single.focused, isTrue);
    expect(decoded.windows.single.urgent, isTrue);
    expect(state.toJson()['windows'], [containsPair('urgent', true)]);
  });

  test('action events reach the backend with their arguments', () async {
    final backend = _FakeBackend();
    final bloc = WindowsBloc(monitor: WorkspaceMonitor(backend: backend));
    addTearDown(bloc.close);
    addTearDown(backend.dispose);
    bloc.add(const WindowsStarted());
    await _settle();

    const window = WindowInfo(id: '10', title: 'Docs');
    const workspace = Workspace(id: '2', name: 'web');

    bloc.add(const WindowsFocusRequested(window));
    await _settle();
    expect(backend.focusRequest, window);

    bloc.add(const WindowsCloseRequested(window));
    await _settle();
    expect(backend.closeRequest, window);

    bloc.add(const WindowsMoveRequested(window, workspace));
    await _settle();
    expect(backend.moveRequest, (window, workspace));
  });

  test('a failed action logs one line and never throws', () async {
    final backend = _FakeBackend()
      ..focusResult = false
      ..closeResult = false
      ..moveResult = false;
    final lines = <String>[];
    final bloc = WindowsBloc(
      monitor: WorkspaceMonitor(backend: backend),
      log: lines.add,
    );
    addTearDown(bloc.close);
    addTearDown(backend.dispose);
    bloc.add(const WindowsStarted());
    await _settle();

    const window = WindowInfo(id: '10', title: 'Docs');
    const workspace = Workspace(id: '2', name: 'web');
    bloc.add(const WindowsFocusRequested(window));
    bloc.add(const WindowsCloseRequested(window));
    bloc.add(const WindowsMoveRequested(window, workspace));
    await _settle();

    expect(lines, [
      'trickster: could not focus window Docs',
      'trickster: could not close window Docs',
      'trickster: could not move window Docs to workspace web',
    ]);
  });

  test(
    'stopped cancels sampling and leaves an injected monitor alone',
    () async {
      final backend = _FakeBackend();
      final bloc = WindowsBloc(monitor: WorkspaceMonitor(backend: backend));
      addTearDown(backend.dispose);
      bloc.add(const WindowsStarted());
      await _settle();

      backend.emit(const [WindowInfo(id: '1', workspaceId: '1')]);
      await _settle();

      bloc.add(const WindowsStopped());
      await _settle();
      backend.emit(const [WindowInfo(id: '2', workspaceId: '1')]);
      await _settle();

      expect(bloc.state.windows.map((window) => window.id), ['1']);
      expect(
        backend.disposed,
        isFalse,
        reason: 'the caller owns a shared monitor',
      );
      await bloc.close();
      await bloc.close();
    },
  );

  test('closing without starting is safe', () async {
    final backend = _FakeBackend();
    final bloc = WindowsBloc(monitor: WorkspaceMonitor(backend: backend));
    addTearDown(backend.dispose);
    await bloc.close();
    expect(bloc.isClosed, isTrue);
  });
}
