import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/workspaces.dart';

Future<Directory> _temporaryDir() async {
  final dir = await Directory.systemTemp.createTemp('niri-focus');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

Future<ServerSocket> _bindActionServer(
  String path,
  String reply,
  List<String> requests,
) async {
  final server = await ServerSocket.bind(
    InternetAddress(path, type: InternetAddressType.unix),
    0,
  );
  server.listen((socket) async {
    final request = utf8.decode(await socket.first).trim();
    requests.add(request);
    socket.add(utf8.encode('$reply\n'));
    await socket.flush();
    await socket.close();
  });
  return server;
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Serves the niri event stream: every `EventStream` request gets the
/// current workspace snapshot replayed, matching niri's behavior on connect.
class _FakeNiriServer {
  _FakeNiriServer._(this._server);

  final ServerSocket _server;
  final requests = <String>[];
  final _streams = <Socket>[];
  var workspaces = const [
    {
      'id': 1,
      'idx': 1,
      'output': 'eDP-1',
      'is_focused': true,
      'is_active': true,
      'active_window_id': 10,
    },
    {'id': 2, 'idx': 2, 'output': 'HDMI-A-1', 'is_active': true},
  ];

  var windows = const [
    {
      'id': 10,
      'title': 'Docs',
      'app_id': 'firefox',
      'pid': 101,
      'workspace_id': 1,
      'is_focused': true,
      'is_urgent': false,
    },
    {
      'id': 11,
      'title': 'Shell',
      'app_id': 'kitty',
      'pid': 102,
      'workspace_id': 2,
      'is_focused': false,
      'is_urgent': true,
    },
  ];

  static Future<_FakeNiriServer> bind(String path) async {
    final server = await ServerSocket.bind(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    final fake = _FakeNiriServer._(server);
    server.listen(fake._onConnection);
    return fake;
  }

  void _onConnection(Socket socket) {
    socket.listen((data) {
      final line = utf8.decode(data).trim();
      requests.add(line);
      if (line.contains('EventStream')) {
        _streams.add(socket);
        _sendSnapshot(socket);
      }
    }, onError: (_) {});
    socket.done.then((_) => _streams.remove(socket));
  }

  void _sendSnapshot(Socket socket) {
    socket.add(
      utf8.encode(
        '${jsonEncode({
          'WorkspacesChanged': {'workspaces': workspaces},
        })}\n'
        '${jsonEncode({
          'WindowsChanged': {'windows': windows},
        })}\n',
      ),
    );
  }

  /// Sends one event line to every connected stream.
  Future<void> sendEvent(Map<String, Object?> event) async {
    for (final socket in _streams) {
      socket.add(utf8.encode('${jsonEncode(event)}\n'));
      await socket.flush();
    }
  }

  /// Sends the current snapshot [copies] times in one write.
  Future<void> sendSnapshot({int copies = 1}) async {
    final line =
        '${jsonEncode({
          'WorkspacesChanged': {'workspaces': workspaces},
        })}\n';
    for (final socket in _streams) {
      socket.add(utf8.encode(line * copies));
      await socket.flush();
    }
  }

  /// Sends the snapshot as two socket writes, with the split inside a UTF-8
  /// rune. A client decoding each chunk independently loses the rune.
  Future<void> sendSplitSnapshot() async {
    final line =
        '${jsonEncode({
          'WorkspacesChanged': {'workspaces': workspaces},
        })}\n';
    final bytes = utf8.encode(line);
    var split = bytes.indexWhere((byte) => byte >= 0x80);
    if (split == -1) {
      fail('test snapshot must contain a multibyte rune');
    }
    split += 1; // after the lead byte, still inside the rune
    for (final socket in _streams) {
      socket.add(bytes.sublist(0, split));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      socket.add(bytes.sublist(split));
      await socket.flush();
    }
  }

  Future<void> dropStreams() async {
    for (final socket in _streams.toList()) {
      await socket.close();
    }
  }

  Future<void> dispose() async {
    for (final socket in _streams.toList()) {
      await socket.close();
    }
    await _server.close();
  }
}

void main() {
  test('focus sends the niri action with an id reference', () async {
    final dir = await _temporaryDir();
    final requests = <String>[];
    final server = await _bindActionServer(
      '${dir.path}/ipc',
      '{"Ok":"Handled"}',
      requests,
    );
    addTearDown(server.close);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final focused = await backend.focusWorkspace(
      const Workspace(id: '5', name: 'web'),
    );
    expect(focused, isTrue);
    expect(jsonDecode(requests.single), {
      'Action': {
        'FocusWorkspace': {
          'reference': {'Id': 5},
        },
      },
    });
  });

  test('named workspaces fall back to a name reference', () async {
    final dir = await _temporaryDir();
    final requests = <String>[];
    final server = await _bindActionServer(
      '${dir.path}/ipc',
      '{"Ok":"Handled"}',
      requests,
    );
    addTearDown(server.close);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final focused = await backend.focusWorkspace(
      const Workspace(id: 'web', name: 'web'),
    );
    expect(focused, isTrue);
    expect(jsonDecode(requests.single), {
      'Action': {
        'FocusWorkspace': {
          'reference': {'Name': 'web'},
        },
      },
    });
  });

  test('niri error reply reports failure', () async {
    final dir = await _temporaryDir();
    final server = await _bindActionServer(
      '${dir.path}/ipc',
      '{"Err":"Workspace not found"}',
      <String>[],
    );
    addTearDown(server.close);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    expect(
      await backend.focusWorkspace(const Workspace(id: '5', name: 'web')),
      isFalse,
    );
  });

  test('missing niri socket reports failure instead of hanging', () async {
    final backend = NiriWorkspaces(socketPath: '/nonexistent/niri-ipc');
    expect(
      await backend.focusWorkspace(const Workspace(id: '5', name: 'web')),
      isFalse,
    );
  });

  test('a multibyte workspace name split across chunks decodes once', () async {
    final dir = await _temporaryDir();
    final server = await _FakeNiriServer.bind('${dir.path}/ipc');
    addTearDown(server.dispose);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final snapshots = <List<Workspace>>[];
    final sub = backend.snapshots.listen(snapshots.add);
    await backend.start();
    await _waitFor(() => snapshots.isNotEmpty);

    server.workspaces = const [
      {
        'id': 1,
        'idx': 1,
        'name': '日本語',
        'output': 'eDP-1',
        'is_active': true,
        'active_window_id': 10,
      },
    ];
    await server.sendSplitSnapshot();
    await _waitFor(() => snapshots.length == 2);
    expect(snapshots[1].single.name, '日本語');
    expect(snapshots[1].single.name, isNot(contains('\uFFFD')));

    await sub.cancel();
    await backend.dispose();
  });

  test('duplicate event lines emit once and a real change emits', () async {
    final dir = await _temporaryDir();
    final server = await _FakeNiriServer.bind('${dir.path}/ipc');
    addTearDown(server.dispose);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final snapshots = <List<Workspace>>[];
    final sub = backend.snapshots.listen(snapshots.add);
    await backend.start();
    await _waitFor(() => snapshots.length == 1);

    await server.sendSnapshot(copies: 2);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(snapshots, hasLength(1));

    server.workspaces = const [
      {
        'id': 1,
        'idx': 1,
        'output': 'eDP-1',
        'is_active': false,
        'active_window_id': 10,
      },
      {'id': 2, 'idx': 2, 'output': 'HDMI-A-1', 'is_active': true},
    ];
    await server.sendSnapshot();
    await _waitFor(() => snapshots.length == 2);

    expect(snapshots[1][0].focused, isFalse);
    expect(snapshots[1][0].occupied, isTrue);
    expect(snapshots[1][1].focused, isTrue);
    expect(snapshots[1][0].output, 'eDP-1');
    expect(snapshots[1][1].output, 'HDMI-A-1');

    await sub.cancel();
    await backend.dispose();
  });

  test('WindowsChanged joins workspace names, outputs, and pids', () async {
    final dir = await _temporaryDir();
    final server = await _FakeNiriServer.bind('${dir.path}/ipc');
    addTearDown(server.dispose);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final windows = <List<WindowInfo>>[];
    final sub = backend.windows.listen(windows.add);
    await backend.start();
    await _waitFor(() => windows.isNotEmpty);

    expect(windows.single, hasLength(2));
    expect(windows.single[0].id, '10');
    expect(windows.single[0].title, 'Docs');
    expect(windows.single[0].appId, 'firefox');
    expect(windows.single[0].workspaceId, '1');
    expect(windows.single[0].workspaceName, '1');
    expect(windows.single[0].output, 'eDP-1');
    expect(windows.single[0].pid, 101);
    expect(windows.single[0].focused, isTrue);
    expect(windows.single[0].urgent, isFalse);
    expect(windows.single[1].workspaceId, '2');
    expect(windows.single[1].output, 'HDMI-A-1');
    expect(windows.single[1].urgent, isTrue);

    await sub.cancel();
    await backend.dispose();
  });

  test('window open, focus, and close events update the list', () async {
    final dir = await _temporaryDir();
    final server = await _FakeNiriServer.bind('${dir.path}/ipc');
    addTearDown(server.dispose);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final windows = <List<WindowInfo>>[];
    final sub = backend.windows.listen(windows.add);
    await backend.start();
    await _waitFor(() => windows.length == 1);

    await server.sendEvent({
      'WindowOpenedOrChanged': {
        'window': {
          'id': 12,
          'title': 'Editor',
          'app_id': 'code',
          'pid': 103,
          'workspace_id': 2,
          'is_focused': false,
          'is_urgent': true,
        },
      },
    });
    await _waitFor(() => windows.length == 2);
    expect(windows[1], hasLength(3));
    expect(windows[1][2].id, '12');
    expect(windows[1][2].workspaceName, '2');
    expect(windows[1][2].urgent, isTrue);

    await server.sendEvent({
      'WindowFocusChanged': {'id': 12},
    });
    await _waitFor(() => windows.length == 3);
    expect(windows[2].where((window) => window.focused).single.id, '12');

    await server.sendEvent({
      'WindowClosed': {'id': 10},
    });
    await _waitFor(() => windows.length == 4);
    expect(windows[3], hasLength(2));
    expect(windows[3].map((window) => window.id), ['11', '12']);

    await sub.cancel();
    await backend.dispose();
  });

  test('window actions send the niri action payloads', () async {
    final dir = await _temporaryDir();
    final requests = <String>[];
    final server = await _bindActionServer(
      '${dir.path}/ipc',
      '{"Ok":"Handled"}',
      requests,
    );
    addTearDown(server.close);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    expect(
      await backend.focusWindowWorkspace(const WindowInfo(id: '10')),
      isTrue,
    );
    expect(await backend.closeWindow(const WindowInfo(id: '10')), isTrue);
    expect(
      await backend.moveWindowToWorkspace(
        const WindowInfo(id: '10'),
        const Workspace(id: '2', name: '2'),
      ),
      isTrue,
    );
    expect(
      await backend.moveWindowToWorkspace(
        const WindowInfo(id: '10'),
        const Workspace(id: 'web', name: 'web'),
      ),
      isTrue,
    );

    expect(jsonDecode(requests[0]), {
      'Action': {
        'FocusWindow': {'id': 10},
      },
    });
    expect(jsonDecode(requests[1]), {
      'Action': {
        'CloseWindow': {'id': 10},
      },
    });
    expect(jsonDecode(requests[2]), {
      'Action': {
        'MoveWindowToWorkspace': {
          'window_id': 10,
          'reference': {'Id': 2},
          'focus': false,
        },
      },
    });
    expect(jsonDecode(requests[3]), {
      'Action': {
        'MoveWindowToWorkspace': {
          'window_id': 10,
          'reference': {'Name': 'web'},
          'focus': false,
        },
      },
    });
  });

  test('a failed window action reports failure', () async {
    final dir = await _temporaryDir();
    final requests = <String>[];
    final server = await _bindActionServer(
      '${dir.path}/ipc',
      '{"Err":"Window not found"}',
      requests,
    );
    addTearDown(server.close);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    expect(await backend.closeWindow(const WindowInfo(id: '999')), isFalse);
  });

  test('reconnects the event stream and replays workspace state', () async {
    final dir = await _temporaryDir();
    final server = await _FakeNiriServer.bind('${dir.path}/ipc');
    addTearDown(server.dispose);

    final backend = NiriWorkspaces(socketPath: '${dir.path}/ipc');
    final snapshots = <List<Workspace>>[];
    final sub = backend.snapshots.listen(snapshots.add);
    await backend.start();
    await _waitFor(() => snapshots.length == 1);
    expect(snapshots.single[0].focused, isTrue);
    expect(snapshots.single[0].occupied, isTrue);
    expect(snapshots.single[0].output, 'eDP-1');
    expect(snapshots.single[1].output, 'HDMI-A-1');
    expect(snapshots.single[1].focused, isTrue);

    server.workspaces = const [
      {
        'id': 1,
        'idx': 1,
        'output': 'eDP-1',
        'is_active': false,
        'active_window_id': 10,
      },
      {'id': 2, 'idx': 2, 'output': 'HDMI-A-1', 'is_active': true},
    ];
    await server.dropStreams();
    await _waitFor(() => snapshots.length == 2);
    expect(snapshots[1][1].focused, isTrue);
    expect(
      server.requests.where((request) => request.contains('EventStream')),
      hasLength(2),
      reason: 'the stream request is replayed after a drop',
    );

    await sub.cancel();
    await backend.dispose();
  });
}
