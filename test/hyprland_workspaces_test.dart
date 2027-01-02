import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';

// Canned replies shaped like the real Hyprland IPC: `j/workspaces` carries
// no `focused` flag, urgency lives per-client in `j/clients`.
const _workspacesReply = '''
[{"id":1,"name":"1","monitor":"HDMI-A-1","windows":1},
 {"id":2,"name":"2","monitor":"HDMI-A-1","windows":0}]''';

const _monitorsReply = '''
[{"id":0,"name":"HDMI-A-1","activeWorkspace":{"id":2,"name":"2"}},
 {"id":1,"name":"HDMI-A-2","activeWorkspace":{"id":1,"name":"1"}}]''';

const _clientsReply = '''
[{"address":"0x1","urgent":false,"workspace":{"id":1,"name":"1"},
  "monitor":0,"class":"firefox","title":"Docs","pid":101,"focusHistoryID":1},
 {"address":"0x2","urgent":false,"workspace":{"id":2,"name":"2"},
  "monitor":1,"class":"kitty","title":"Shell","pid":202,"focusHistoryID":0}]''';

const _clientsAfterCloseReply = '''
[{"address":"0x2","urgent":false,"workspace":{"id":2,"name":"2"},
  "monitor":1,"class":"kitty","title":"Shell","pid":202,"focusHistoryID":0}]''';

const _clientsUrgentReply = '''
[{"address":"0x1","urgent":true,"workspace":{"id":1,"name":"1"}},
 {"address":"0x2","urgent":false,"workspace":{"id":2,"name":"2"}}]''';

/// A fake Hyprland IPC endpoint: serves canned `j/*` replies on
/// `.socket.sock` and optionally accepts `.socket2.sock` event sinks.
/// Replies are split across two writes so the client must accumulate
/// chunks; with [keepOpen] the request connection stays open after the
/// reply, reproducing the Hyprland versions where reading until
/// socket-done hangs forever.
class _FakeHyprlandServer {
  _FakeHyprlandServer._(this.dir, this._ownsDir);

  final String dir;
  final bool _ownsDir;
  final replies = <String, List<int>>{};
  final commands = <String>[];
  var keepOpen = false;

  /// Artificial latency per reply, used to keep a refresh in flight while
  /// events arrive so coalescing can be observed.
  Duration replyDelay = Duration.zero;

  ServerSocket? _requests;
  ServerSocket? _events;
  final _openClients = <Socket>{};
  final _eventSinks = <Socket>{};

  static Future<_FakeHyprlandServer> bind({
    bool keepOpen = false,
    bool withEvents = false,
    String? dir,
  }) async {
    final owned = dir == null;
    final path =
        dir ?? (await Directory.systemTemp.createTemp('hyprland-test')).path;
    final server = _FakeHyprlandServer._(path, owned)
      ..keepOpen = keepOpen
      ..replies['j/workspaces'] = utf8.encode(_workspacesReply)
      ..replies['j/monitors'] = utf8.encode(_monitorsReply)
      ..replies['j/clients'] = utf8.encode(_clientsReply);
    server._requests = await ServerSocket.bind(
      InternetAddress('$path/.socket.sock', type: InternetAddressType.unix),
      0,
    );
    server._requests!.listen(server._serveRequest);
    if (withEvents) {
      server._events = await ServerSocket.bind(
        InternetAddress('$path/.socket2.sock', type: InternetAddressType.unix),
        0,
      );
      server._events!.listen((socket) {
        server._eventSinks.add(socket);
        socket.done.then((_) => server._eventSinks.remove(socket));
      });
    }
    return server;
  }

  Future<void> _serveRequest(Socket client) async {
    _openClients.add(client);
    try {
      final command = utf8.decode(await client.first);
      commands.add(command);
      final reply = replies[command];
      if (reply != null) {
        if (replyDelay > Duration.zero) {
          await Future<void>.delayed(replyDelay);
        }
        // Split write: the client must accumulate, not assume one chunk.
        final half = reply.length ~/ 2;
        client.add(reply.sublist(0, half));
        await client.flush();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        client.add(reply.sublist(half));
        await client.flush();
      }
      if (!keepOpen) {
        await client.close();
      }
    } on Object {
      try {
        await client.close();
      } on Object {
        // Teardown races are not test failures.
      }
    }
  }

  /// Writes an event line, waiting for the backend to connect first.
  Future<void> fireEvent(String line) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (_eventSinks.isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('backend never connected to .socket2.sock');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    for (final sink in _eventSinks) {
      sink.add(utf8.encode(line));
    }
  }

  /// Drops every event connection, simulating a compositor-side socket loss.
  Future<void> dropEvents() async {
    for (final sink in _eventSinks.toList()) {
      await sink.close();
    }
  }

  Future<void> dispose() async {
    for (final client in _openClients) {
      try {
        await client.close();
      } on Object {
        // Already gone.
      }
    }
    for (final sink in _eventSinks.toList()) {
      try {
        await sink.close();
      } on Object {
        // Already gone.
      }
    }
    await _requests?.close();
    await _events?.close();
    if (_ownsDir) {
      await Directory(dir).delete(recursive: true);
    }
  }
}

Future<void> _waitUntil(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Waits until the fake server stops seeing queries, so a test's baseline is
/// not taken while a second startup refresh is still in flight. [quiet] must
/// exceed the time between two queries in a single batch.
Future<int> _settleCommands(
  _FakeHyprlandServer server, {
  Duration quiet = const Duration(milliseconds: 300),
}) async {
  var last = server.commands.length;
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (true) {
    await Future<void>.delayed(quiet);
    if (server.commands.length == last) {
      return last;
    }
    last = server.commands.length;
    if (DateTime.now().isAfter(deadline)) {
      fail('queries never settled');
    }
  }
}

void main() {
  test('keep-open request connection still completes and marks the '
      'active workspace focused', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: true);
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final expectation = expectLater(
        backend.snapshots,
        emits(const [
          Workspace(id: '1', name: '1', output: 'HDMI-A-1', occupied: true),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
        ]),
      );
      await backend.start().timeout(const Duration(seconds: 5));
      await expectation.timeout(const Duration(seconds: 5));
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('close-after-reply connection maps focus the same way', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final expectation = expectLater(
        backend.snapshots,
        emits(const [
          Workspace(id: '1', name: '1', output: 'HDMI-A-1', occupied: true),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
        ]),
      );
      await backend.start().timeout(const Duration(seconds: 5));
      await expectation.timeout(const Duration(seconds: 5));
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('urgency resolves through the clients join', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['j/clients'] = utf8.encode(_clientsUrgentReply);
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final expectation = expectLater(
        backend.snapshots,
        emits(const [
          Workspace(
            id: '1',
            name: '1',
            output: 'HDMI-A-1',
            urgent: true,
            occupied: true,
          ),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
        ]),
      );
      await backend.start().timeout(const Duration(seconds: 5));
      await expectation.timeout(const Duration(seconds: 5));
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('socket2 urgent event triggers a refresh with new urgency', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen((workspaces) {
        seen.add(workspaces);
        if (seen.length == 1) {
          server.replies['j/clients'] = utf8.encode(_clientsUrgentReply);
          unawaited(server.fireEvent('urgent>>0x1\n'));
        }
      });
      await backend.start().timeout(const Duration(seconds: 5));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (seen.length < 2) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timed out waiting for the urgent refresh');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await sub.cancel();
      await backend.dispose();
      expect(seen[0][0].urgent, isFalse);
      expect(seen[1][0].urgent, isTrue);
      expect(seen[1][1].focused, isTrue);
    } finally {
      await server.dispose();
    }
  });

  test('reconnects the event socket and refreshes after a drop', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      await backend.start().timeout(const Duration(seconds: 5));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (seen.isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timed out waiting for the initial snapshot');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      // Change a reply so the reconnect refresh emits a distinct snapshot;
      // identical emissions are deduped by design.
      server.replies['j/clients'] = utf8.encode(_clientsUrgentReply);
      await server.dropEvents();
      final recovery = DateTime.now().add(const Duration(seconds: 5));
      while (seen.length < 2) {
        if (DateTime.now().isAfter(recovery)) {
          fail('timed out waiting for the reconnect refresh');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      await sub.cancel();
      await backend.dispose();
      expect(seen[1][1].focused, isTrue);
    } finally {
      await server.dispose();
    }
  });

  test('a burst of events triggers one debounced refresh', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      await backend.start().timeout(const Duration(seconds: 5));
      await _waitUntil(() => seen.isNotEmpty);
      final baseline = await _settleCommands(server);

      // One socket burst: without debouncing every line would start its own
      // three-command `j/*` batch.
      await server.fireEvent(
        'workspace>>1\nworkspace>>2\nfocusedmon>>HDMI-A-1,2\nurgent>>0x1\n',
      );
      await _waitUntil(() => server.commands.length >= baseline + 3);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(server.commands.length, baseline + 3);
      await sub.cancel();
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('events during an in-flight refresh request one follow-up', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    server.replyDelay = const Duration(milliseconds: 200);
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      await backend.start().timeout(const Duration(seconds: 5));
      await _waitUntil(() => seen.isNotEmpty);
      final baseline = await _settleCommands(
        server,
        quiet: const Duration(milliseconds: 600),
      );

      // Each event clears the 32ms debounce and fires a separate timer, all
      // while the first (slow) refresh is still running. They must coalesce
      // into exactly one follow-up batch, not one per event.
      for (var i = 0; i < 5; i++) {
        await server.fireEvent('workspace>>$i\n');
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await _waitUntil(() => server.commands.length >= baseline + 6);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(server.commands.length, baseline + 6);
      await sub.cancel();
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('an unchanged snapshot is not emitted twice', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      await backend.start().timeout(const Duration(seconds: 5));
      await _waitUntil(() => seen.isNotEmpty);
      final baseline = await _settleCommands(server);

      // Same replies produce the same snapshot; the refresh still queries
      // the compositor but the deduped emission must not reach the pill.
      await server.fireEvent('workspace>>1\n');
      await _waitUntil(() => server.commands.length >= baseline + 3);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(seen, hasLength(1));
      await sub.cancel();
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('bloc receives the initial refresh through the monitor', () async {
    // Guards the subscribe-before-start ordering: the bloc subscribes to
    // monitor snapshots before starting it, so a backend created lazily
    // in start() would leave it listening to an empty stream forever.
    final server = await _FakeHyprlandServer.bind(keepOpen: true);
    try {
      final monitor = WorkspaceMonitor(
        backend: HyprlandWorkspaces(socketDir: server.dir),
      );
      final bloc = WorkspacesBloc(monitor: monitor);
      final expectation = expectLater(
        bloc.stream,
        emits(
          const WorkspacesState([
            Workspace(id: '1', name: '1', output: 'HDMI-A-1', occupied: true),
            Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
          ]),
        ),
      );
      bloc.add(const WorkspacesStarted());
      await expectation.timeout(const Duration(seconds: 5));
      await bloc.close();
    } finally {
      await server.dispose();
    }
  });

  test('late WorkspacesBloc subscriber receives the latest snapshot', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: true);
    try {
      final monitor = WorkspaceMonitor(
        backend: HyprlandWorkspaces(socketDir: server.dir),
      );
      await monitor.start().timeout(const Duration(seconds: 5));
      await _settleCommands(server);
      final bloc = WorkspacesBloc(monitor: monitor);
      final seen = <WorkspacesState>[];
      final subscription = bloc.stream.listen(seen.add);
      bloc.add(const WorkspacesStarted());
      final deadline = DateTime.now().add(const Duration(milliseconds: 500));
      while (seen.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(seen, isNotEmpty, reason: 'late bloc got no replayed snapshot');
      expect(seen.last.workspaces.map((workspace) => workspace.id), ['1', '2']);
      await subscription.cancel();
      await bloc.close();
      await monitor.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('late WindowsBloc subscriber receives the latest snapshot', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: true);
    try {
      final monitor = WorkspaceMonitor(
        backend: HyprlandWorkspaces(socketDir: server.dir),
      );
      await monitor.start().timeout(const Duration(seconds: 5));
      await _settleCommands(server);
      final bloc = WindowsBloc(monitor: monitor);
      final seen = <WindowsState>[];
      final subscription = bloc.stream.listen(seen.add);
      bloc.add(const WindowsStarted());
      final deadline = DateTime.now().add(const Duration(milliseconds: 500));
      while (seen.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(seen, isNotEmpty, reason: 'late bloc got no replayed snapshot');
      expect(seen.last.windows.map((window) => window.id), ['0x1', '0x2']);
      await subscription.cancel();
      await bloc.close();
      await monitor.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('late subscriber sees the refreshed snapshot after reconnect', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final monitor = WorkspaceMonitor(
        backend: HyprlandWorkspaces(socketDir: server.dir),
      );
      final seen = <List<Workspace>>[];
      final sub = monitor.snapshots.listen(seen.add);
      await monitor.start().timeout(const Duration(seconds: 5));
      await _waitUntil(() => seen.isNotEmpty);

      server.replies['j/clients'] = utf8.encode(_clientsUrgentReply);
      await server.dropEvents();
      await _waitUntil(() => seen.length >= 2);
      expect(seen[1][1].focused, isTrue);
      expect(seen[1][0].urgent, isTrue);

      final late = <List<Workspace>>[];
      final lateSub = monitor.snapshots.listen(late.add);
      await _waitUntil(() => late.isNotEmpty);
      expect(late, hasLength(1));
      expect(late.single[0].urgent, isTrue);
      expect(late.single[1].focused, isTrue);

      await lateSub.cancel();
      await sub.cancel();
      await monitor.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('malformed reply keeps the previous snapshot and completes', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['j/workspaces'] = utf8.encode('not json{');
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      await backend.start().timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await sub.cancel();
      await backend.dispose();
      expect(seen, isEmpty);
    } finally {
      await server.dispose();
    }
  });

  test('refused first attempt retries on a fresh connection', () async {
    // The compositor serves IPC on its main loop; a query opened while it
    // is still tearing down the previous connection can be refused. The
    // backend retries once after a short settle delay.
    final dir = await Directory.systemTemp.createTemp('hyprland-retry');
    try {
      final backend = HyprlandWorkspaces(socketDir: dir.path);
      final expectation = expectLater(
        backend.snapshots,
        emits(const [
          Workspace(id: '1', name: '1', output: 'HDMI-A-1', occupied: true),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
        ]),
      );
      final started = backend.start();
      // Bind inside the retry's settle window: the first attempt is
      // refused, the retry finds a listener and completes the refresh.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final server = await _FakeHyprlandServer.bind(dir: dir.path);
      try {
        await started.timeout(const Duration(seconds: 5));
        await expectation.timeout(const Duration(seconds: 5));
      } finally {
        await server.dispose();
      }
      await backend.dispose();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('unreachable socket completes silently with no snapshot', () async {
    final dir = await Directory.systemTemp.createTemp('hyprland-retry');
    try {
      final backend = HyprlandWorkspaces(socketDir: dir.path);
      final seen = <List<Workspace>>[];
      final sub = backend.snapshots.listen(seen.add);
      // No listener ever appears: both attempts are refused, the refresh
      // keeps the previous (empty) snapshot instead of hanging.
      await backend.start().timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await sub.cancel();
      await backend.dispose();
      expect(seen, isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('focus dispatches the workspace over the command socket', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch workspace web'] = utf8.encode('ok');
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final focused = await backend.focusWorkspace(
        const Workspace(id: '2', name: 'web'),
      );
      expect(focused, isTrue);
      expect(server.commands, contains('dispatch workspace web'));
    } finally {
      await server.dispose();
    }
  });

  test('refused dispatch reply reports failure', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch workspace web'] = utf8.encode(
      'error: no such workspace',
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final focused = await backend.focusWorkspace(
        const Workspace(id: '2', name: 'web'),
      );
      expect(focused, isFalse);
    } finally {
      await server.dispose();
    }
  });

  test('lua dispatch fallback focuses on Hyprland 0.56', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch workspace web'] = utf8.encode(
      'error: [string "return hl.dispatch(workspace web)"]:1',
    );
    server.replies['dispatch hl.dsp.focus({ workspace = 2 })'] = utf8.encode(
      'ok',
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final focused = await backend.focusWorkspace(
        const Workspace(id: '2', name: 'web'),
      );
      expect(focused, isTrue);
      expect(server.commands, [
        'dispatch workspace web',
        'dispatch hl.dsp.focus({ workspace = 2 })',
      ]);
    } finally {
      await server.dispose();
    }
  });

  test('missing command socket reports failure', () async {
    final dir = await Directory.systemTemp.createTemp('hyprland-missing');
    try {
      final backend = HyprlandWorkspaces(socketDir: dir.path);
      final focused = await backend.focusWorkspace(
        const Workspace(id: '2', name: 'web'),
      );
      expect(focused, isFalse);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('j/clients maps into windows with monitor and focus', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final expectation = expectLater(
        backend.windows,
        emits(const [
          WindowInfo(
            id: '0x1',
            title: 'Docs',
            appId: 'firefox',
            workspaceId: '1',
            workspaceName: '1',
            output: 'HDMI-A-1',
            pid: 101,
          ),
          WindowInfo(
            id: '0x2',
            title: 'Shell',
            appId: 'kitty',
            workspaceId: '2',
            workspaceName: '2',
            output: 'HDMI-A-2',
            pid: 202,
            focused: true,
          ),
        ]),
      );
      await backend.start().timeout(const Duration(seconds: 5));
      await expectation.timeout(const Duration(seconds: 5));
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('j/clients carries per-window urgency', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['j/clients'] = utf8.encode(
      '[{"address":"0x1","urgent":true,"workspace":{"id":1,"name":"1"},'
      '"monitor":0,"class":"firefox","title":"Urgent","pid":101,'
      '"focusHistoryID":1},'
      '{"address":"0x2","urgent":false,"workspace":{"id":2,"name":"2"},'
      '"monitor":1,"class":"kitty","title":"Shell","pid":202,'
      '"focusHistoryID":0}]',
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final expectation = expectLater(
        backend.windows,
        emits(
          predicate<List<WindowInfo>>(
            (windows) =>
                windows.length == 2 && windows[0].urgent && !windows[1].urgent,
          ),
        ),
      );
      await backend.start().timeout(const Duration(seconds: 5));
      await expectation.timeout(const Duration(seconds: 5));
      await backend.dispose();
    } finally {
      await server.dispose();
    }
  });

  test('a window event refreshes the window list', () async {
    final server = await _FakeHyprlandServer.bind(
      keepOpen: false,
      withEvents: true,
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final seen = <List<WindowInfo>>[];
      final sub = backend.windows.listen((windows) {
        seen.add(windows);
        if (seen.length == 1) {
          server.replies['j/clients'] = utf8.encode(_clientsAfterCloseReply);
          unawaited(server.fireEvent('closewindow>>0x1\n'));
        }
      });
      await backend.start().timeout(const Duration(seconds: 5));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (seen.length < 2) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timed out waiting for the window refresh');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await sub.cancel();
      await backend.dispose();
      expect(seen[1], hasLength(1));
      expect(seen[1].single.id, '0x2');
    } finally {
      await server.dispose();
    }
  });

  test('closeWindow dispatches closewindow by address', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch closewindow address:0x1'] = utf8.encode('ok');
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final closed = await backend.closeWindow(
        const WindowInfo(id: '0x1', title: 'Docs'),
      );
      expect(closed, isTrue);
      expect(server.commands, ['dispatch closewindow address:0x1']);
    } finally {
      await server.dispose();
    }
  });

  test('moveWindowToWorkspace dispatches the silent move', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch movetoworkspacesilent 2,address:0x1'] = utf8
        .encode('ok');
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final moved = await backend.moveWindowToWorkspace(
        const WindowInfo(id: '0x1', title: 'Docs'),
        const Workspace(id: '2', name: '2'),
      );
      expect(moved, isTrue);
      expect(server.commands, ['dispatch movetoworkspacesilent 2,address:0x1']);
    } finally {
      await server.dispose();
    }
  });

  test('moveWindowToWorkspace falls back to the Lua dispatcher', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch movetoworkspacesilent web,address:0x1'] = utf8
        .encode('error: [string "return hl.dispatch()"]:1');
    server.replies['dispatch hl.window.move({ workspace = 2, '
        'window = "address:0x1", follow = false })'] = utf8.encode(
      'ok',
    );
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final moved = await backend.moveWindowToWorkspace(
        const WindowInfo(id: '0x1', title: 'Docs'),
        const Workspace(id: '2', name: 'web'),
      );
      expect(moved, isTrue);
      expect(server.commands, [
        'dispatch movetoworkspacesilent web,address:0x1',
        'dispatch hl.window.move({ workspace = 2, '
            'window = "address:0x1", follow = false })',
      ]);
    } finally {
      await server.dispose();
    }
  });

  test('focusWindowWorkspace reuses the workspace focus dispatch', () async {
    final server = await _FakeHyprlandServer.bind(keepOpen: false);
    server.replies['dispatch workspace web'] = utf8.encode('ok');
    try {
      final backend = HyprlandWorkspaces(socketDir: server.dir);
      final focused = await backend.focusWindowWorkspace(
        const WindowInfo(
          id: '0x1',
          title: 'Docs',
          workspaceId: '2',
          workspaceName: 'web',
        ),
      );
      expect(focused, isTrue);
      expect(server.commands, ['dispatch workspace web']);
    } finally {
      await server.dispose();
    }
  });
}
