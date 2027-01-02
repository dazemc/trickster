import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show listEquals;

class Workspace extends Equatable {
  const Workspace({
    required this.id,
    required this.name,
    this.output = '',
    this.focused = false,
    this.urgent = false,
    this.occupied = false,
  });

  final String id;
  final String name;

  /// The connector the workspace lives on, or empty when the backend has no
  /// per-output view.
  final String output;

  /// Active on its own output (the rail's lens state), not globally focused.
  final bool focused;
  final bool urgent;
  final bool occupied;

  @override
  List<Object?> get props => [id, name, output, focused, urgent, occupied];

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'output': output,
    'focused': focused,
    'urgent': urgent,
    'occupied': occupied,
  };

  static Workspace fromJson(Map<String, dynamic> json) => Workspace(
    id: '${json['id']}',
    name: '${json['name']}',
    output: '${json['output'] ?? ''}',
    focused: (json['focused'] as bool?) ?? false,
    urgent: (json['urgent'] as bool?) ?? false,
    occupied: (json['occupied'] as bool?) ?? false,
  );
}

List<Map<String, Object?>> workspacesToJson(List<Workspace> workspaces) =>
    workspaces.map((workspace) => workspace.toJson()).toList(growable: false);

List<Workspace> workspacesFromJson(List<dynamic> json) => json
    .whereType<Map<String, dynamic>>()
    .map(Workspace.fromJson)
    .toList(growable: false);

/// Bloc state for the workspace list. A bare `List` compares by identity,
/// so the wrapper exists to give the bloc value semantics — and a JSON
/// shape for the future `tricksterctl status` dump.
class WorkspacesState extends Equatable {
  const WorkspacesState([this.workspaces = const []]);

  final List<Workspace> workspaces;

  // Spread: Equatable compares props element-wise, so spreading gives deep
  // equality over the list (each Workspace is itself Equatable).
  @override
  List<Object?> get props => [...workspaces];

  Map<String, Object?> toJson() => {'workspaces': workspacesToJson(workspaces)};

  static WorkspacesState fromJson(Map<String, dynamic> json) => WorkspacesState(
    workspacesFromJson((json['workspaces'] as List?) ?? const []),
  );
}

/// One open toplevel window, normalised across compositors.
///
/// [id] is the compositor-stable handle used by the actions: the Hyprland
/// client address, the Sway container id, or the niri window id.
class WindowInfo extends Equatable {
  const WindowInfo({
    required this.id,
    this.title = '',
    this.appId = '',
    this.workspaceId = '',
    this.workspaceName = '',
    this.output = '',
    this.pid,
    this.focused = false,
    this.urgent = false,
  });

  final String id;
  final String title;

  /// Wayland `app_id`, X11 class, or niri `app_id`; empty when unknown.
  final String appId;

  /// Numeric workspace id as a string, or the workspace name when the
  /// compositor has no number for it.
  final String workspaceId;
  final String workspaceName;

  /// The connector the window lives on, or empty when unknown.
  final String output;
  final int? pid;
  final bool focused;

  /// Whether the compositor marks this window as demanding attention.
  final bool urgent;

  @override
  List<Object?> get props => [
    id,
    title,
    appId,
    workspaceId,
    workspaceName,
    output,
    pid,
    focused,
    urgent,
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'appId': appId,
    'workspaceId': workspaceId,
    'workspaceName': workspaceName,
    'output': output,
    'pid': pid,
    'focused': focused,
    'urgent': urgent,
  };

  static WindowInfo fromJson(Map<String, dynamic> json) {
    final pid = json['pid'];
    return WindowInfo(
      id: '${json['id']}',
      title: '${json['title'] ?? ''}',
      appId: '${json['appId'] ?? ''}',
      workspaceId: '${json['workspaceId'] ?? ''}',
      workspaceName: '${json['workspaceName'] ?? ''}',
      output: '${json['output'] ?? ''}',
      pid: pid is num ? pid.toInt() : null,
      focused: (json['focused'] as bool?) ?? false,
      urgent: (json['urgent'] as bool?) ?? false,
    );
  }
}

List<Map<String, Object?>> windowsToJson(List<WindowInfo> windows) =>
    windows.map((window) => window.toJson()).toList(growable: false);

List<WindowInfo> windowsFromJson(List<dynamic> json) => json
    .whereType<Map<String, dynamic>>()
    .map(WindowInfo.fromJson)
    .toList(growable: false);

/// Bloc state for the window list, mirroring [WorkspacesState]: deep equality
/// over the list and a JSON shape for `tricksterctl status`.
class WindowsState extends Equatable {
  const WindowsState([this.windows = const []]);

  final List<WindowInfo> windows;

  @override
  List<Object?> get props => [...windows];

  Map<String, Object?> toJson() => {'windows': windowsToJson(windows)};

  static WindowsState fromJson(Map<String, dynamic> json) =>
      WindowsState(windowsFromJson((json['windows'] as List?) ?? const []));
}

/// Orders windows deterministically: numeric workspace ids first in numeric
/// order, then named workspaces lexicographically, then app id, then title.
/// The compositor's own order is not stable across refreshes.
int compareWindows(WindowInfo left, WindowInfo right) {
  final leftNumber = int.tryParse(left.workspaceId);
  final rightNumber = int.tryParse(right.workspaceId);
  if (leftNumber != null && rightNumber != null) {
    final byWorkspace = leftNumber.compareTo(rightNumber);
    if (byWorkspace != 0) {
      return byWorkspace;
    }
  } else if (leftNumber != null) {
    return -1;
  } else if (rightNumber != null) {
    return 1;
  } else {
    final byWorkspace = left.workspaceId.compareTo(right.workspaceId);
    if (byWorkspace != 0) {
      return byWorkspace;
    }
  }
  final byApp = left.appId.compareTo(right.appId);
  if (byApp != 0) {
    return byApp;
  }
  final byTitle = left.title.compareTo(right.title);
  if (byTitle != 0) {
    return byTitle;
  }
  return left.id.compareTo(right.id);
}

List<WindowInfo> sortedWindows(List<WindowInfo> windows) =>
    [...windows]..sort(compareWindows);

/// Orders workspaces for the rail: numeric ids first in numeric order, then
/// named ids lexicographically. Compositor replies are not ordered — Hyprland
/// iterates an unordered workspace map — so the rail must not trust them.
int compareWorkspaces(Workspace left, Workspace right) {
  final leftNumber = int.tryParse(left.id);
  final rightNumber = int.tryParse(right.id);
  if (leftNumber != null && rightNumber != null) {
    return leftNumber.compareTo(rightNumber);
  }
  if (leftNumber != null) {
    return -1;
  }
  if (rightNumber != null) {
    return 1;
  }
  return left.id.compareTo(right.id);
}

List<Workspace> sortedWorkspaces(List<Workspace> workspaces) =>
    [...workspaces]..sort(compareWorkspaces);

abstract class WorkspaceBackend {
  Stream<List<Workspace>> get snapshots;
  Future<void> start();
  Future<void> dispose();

  /// Focuses [workspace] through the compositor. Backends override this when
  /// their compositor can switch workspaces; the default cannot.
  Future<bool> focusWorkspace(Workspace workspace) async => false;

  /// Open windows, refreshed by the same event connection as [snapshots].
  /// Backends without a window model leave this empty.
  Stream<List<WindowInfo>> get windows => const Stream.empty();

  /// Latest workspace snapshot emitted on [snapshots], or null before the
  /// first one. [WorkspaceMonitor] replays it to late subscribers.
  List<Workspace>? get latestWorkspaces => null;

  /// Latest window snapshot emitted on [windows], or null before the first
  /// one. [WorkspaceMonitor] replays it to late subscribers.
  List<WindowInfo>? get latestWindows => null;

  /// Switches to the workspace that hosts [window], or focuses the window
  /// itself when the compositor exposes a window selector.
  Future<bool> focusWindowWorkspace(WindowInfo window) async => false;

  Future<bool> closeWindow(WindowInfo window) async => false;

  Future<bool> moveWindowToWorkspace(
    WindowInfo window,
    Workspace workspace,
  ) async => false;
}

class WorkspaceMonitor {
  WorkspaceMonitor({WorkspaceBackend? backend})
    : _backend = backend ?? _detect();

  // Detected in the constructor, not in start(): WorkspacesBloc subscribes
  // to snapshots before starting the monitor, and a backend created in
  // start() would leave that subscription attached to an empty stream —
  // the initial refresh (and every later one) unheard.
  WorkspaceBackend? _backend;

  /// Guards against a second backend start when the rail and the apps module
  /// share this monitor. The first caller owns the event connection; later
  /// callers only subscribe to the already-live streams.
  var _started = false;

  /// Late subscribers (a bloc recreated when the module union changes, or a
  /// module enabled after the monitor is already running) receive the latest
  /// snapshot first, then live updates. The backend updates its latest
  /// snapshot on every refresh, so the replay never goes stale.
  Stream<List<Workspace>> get snapshots {
    final backend = _backend;
    if (backend == null) {
      return const Stream.empty();
    }
    return _replayLatest(backend.snapshots, () => backend.latestWorkspaces);
  }

  Stream<List<WindowInfo>> get windows {
    final backend = _backend;
    if (backend == null) {
      return const Stream.empty();
    }
    return _replayLatest(backend.windows, () => backend.latestWindows);
  }

  Future<void> start() async {
    if (_started) {
      return;
    }
    _started = true;
    await _backend?.start();
  }

  Future<void> dispose() async {
    _started = false;
    await _backend?.dispose();
    _backend = null;
  }

  Future<bool> focusWorkspace(Workspace workspace) async {
    return await _backend?.focusWorkspace(workspace) ?? false;
  }

  Future<bool> focusWindowWorkspace(WindowInfo window) async {
    return await _backend?.focusWindowWorkspace(window) ?? false;
  }

  Future<bool> closeWindow(WindowInfo window) async {
    return await _backend?.closeWindow(window) ?? false;
  }

  Future<bool> moveWindowToWorkspace(
    WindowInfo window,
    Workspace workspace,
  ) async {
    return await _backend?.moveWindowToWorkspace(window, workspace) ?? false;
  }

  static WorkspaceBackend? _detect() {
    if (Platform.environment.containsKey('HYPRLAND_INSTANCE_SIGNATURE')) {
      return HyprlandWorkspaces();
    }
    if (Platform.environment.containsKey('SWAYSOCK')) {
      return SwayWorkspaces();
    }
    if (Platform.environment.containsKey('NIRI_SOCKET')) {
      return NiriWorkspaces();
    }
    return null;
  }
}

/// Rebroadcasts [source], replaying `latest()` to each new listener before
/// forwarding live source values. `latest` is read at listen time and each
/// listener gets its own source subscription, cancelled when it leaves, so
/// another subscriber's replay never reaches existing listeners and a backend
/// with no listeners does no work.
Stream<T> _replayLatest<T>(Stream<T> source, T? Function() latest) {
  return Stream<T>.multi((controller) {
    final initial = latest();
    if (initial != null) {
      controller.add(initial);
    }
    final subscription = source.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
  }, isBroadcast: true);
}

/// Hyprland workspace state over its unix sockets. Transport follows the
/// Hyprland IPC contract in `.llm/performance.md`: one turn per request,
/// one-shot bounded connections, worker isolates only.
class HyprlandWorkspaces extends WorkspaceBackend {
  HyprlandWorkspaces({String? socketDir})
    : _socketDir = socketDir ?? _dirFromEnvironment;

  static String? get _dirFromEnvironment {
    final signature = Platform.environment['HYPRLAND_INSTANCE_SIGNATURE'];
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    if (signature == null || runtime == null) {
      return null;
    }
    return '$runtime/hypr/$signature';
  }

  /// Cap on a single `j/*` reply. Replies are ~1 KiB; the cap only bounds a
  /// runaway socket, never real data.
  static const _maxReplyBytes = 1 << 20;

  static const _replyTimeout = Duration(seconds: 5);

  static const _reconnectDelayBase = Duration(milliseconds: 500);

  static const _reconnectDelayMax = Duration(seconds: 5);

  /// Hyprland emits several matching lines for one workspace switch. Coalesce
  /// the burst into one refresh so the compositor is not queried once per
  /// line.
  static const _eventDebounce = Duration(milliseconds: 32);

  final String? _socketDir;
  Socket? _events;
  Timer? _reconnect;
  Timer? _refreshDebounce;
  Duration _reconnectDelay = _reconnectDelayBase;
  var _generation = 0;
  var _refreshing = false;
  var _refreshAgain = false;
  List<Workspace>? _lastEmission;
  final _controller = StreamController<List<Workspace>>.broadcast();
  List<WindowInfo>? _lastWindowEmission;
  final _windowsController = StreamController<List<WindowInfo>>.broadcast();

  @override
  Stream<List<Workspace>> get snapshots => _controller.stream;

  @override
  Stream<List<WindowInfo>> get windows => _windowsController.stream;

  @override
  List<Workspace>? get latestWorkspaces => _lastEmission;

  @override
  List<WindowInfo>? get latestWindows => _lastWindowEmission;

  /// Event names that can change the window list. `activewindow` and the
  /// title/class lines carry no workspace token, so they need their own
  /// match; the workspace/focusedmon events are already covered below.
  static const _windowEventPrefixes = [
    'openwindow',
    'closewindow',
    'movewindow',
    'activewindow',
    'windowtitle',
    'windowclass',
    'changefloatingmode',
  ];

  @override
  Future<void> start() async {
    await _refresh();
    _connectEvents();
  }

  void _connectEvents() {
    final dir = _socketDir;
    if (dir == null) {
      return;
    }
    final generation = _generation;
    unawaited(_dialEvents(dir, generation));
  }

  Future<void> _dialEvents(String dir, int generation) async {
    Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress('$dir/.socket2.sock', type: InternetAddressType.unix),
        0,
      );
    } on Object {
      _scheduleReconnect(generation);
      return;
    }
    if (generation != _generation) {
      await socket.close();
      return;
    }
    _events = socket;
    _reconnectDelay = _reconnectDelayBase;
    unawaited(_refresh());
    final buffer = StringBuffer();
    socket.listen(
      (data) {
        // socket2 sends newline-terminated `event>>payload` lines; a chunk
        // boundary can split them, so reassemble before matching.
        buffer.write(utf8.decode(data, allowMalformed: true));
        var text = buffer.toString();
        var newline = text.indexOf('\n');
        while (newline != -1) {
          _handleEvent(text.substring(0, newline));
          text = text.substring(newline + 1);
          newline = text.indexOf('\n');
        }
        buffer
          ..clear()
          ..write(text);
      },
      onError: (_) {},
      onDone: () => _scheduleReconnect(generation),
    );
  }

  /// Re-dials the event socket after a drop or a refused connection, with a
  /// capped backoff so a compositor restart recovers without hot-looping.
  void _scheduleReconnect(int generation) {
    if (_generation != generation) {
      return;
    }
    _generation += 1;
    _events = null;
    _reconnect?.cancel();
    _reconnect = Timer(_reconnectDelay, () {
      _reconnect = null;
      if (_generation == generation + 1) {
        _connectEvents();
      }
    });
    final next = _reconnectDelay * 2;
    _reconnectDelay = next > _reconnectDelayMax ? _reconnectDelayMax : next;
  }

  void _handleEvent(String line) {
    final affectsWindows = _windowEventPrefixes.any(line.startsWith);
    if (affectsWindows ||
        line.contains('workspace') ||
        line.contains('focusedmon') ||
        line.startsWith('urgent')) {
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(_eventDebounce, () {
        _refreshDebounce = null;
        unawaited(_refresh());
      });
    }
  }

  /// One refresh at a time; events arriving during a query request exactly
  /// one follow-up, not a queue of isolates and compositor round trips.
  Future<void> _refresh() async {
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        await _refreshOnce();
      } while (_refreshAgain);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _refreshOnce() async {
    final dir = _socketDir;
    if (dir == null) {
      return;
    }
    try {
      final replies = await _onWorker(const [
        'j/workspaces',
        'j/monitors',
        'j/clients',
      ], dir);
      final workspacesJson = replies[0];
      if (workspacesJson is! List) {
        return;
      }
      // `j/workspaces` carries no focused flag and `j/activeworkspace` marks
      // only the focused monitor, so each output's lens comes from its own
      // monitor's active workspace. `j/clients` supplies urgency the same
      // way: no per-workspace urgency exists in the workspace JSON.
      final monitorsJson = replies[1];
      final activeByOutput = <String, String>{};
      final monitorNames = <int, String>{};
      if (monitorsJson is List) {
        for (final monitor in monitorsJson) {
          if (monitor is! Map) {
            continue;
          }
          final name = monitor['name'];
          final id = monitor['id'];
          if (name is String && id is int) {
            monitorNames[id] = name;
          }
          final active = monitor['activeWorkspace'];
          if (name is String && active is Map && active['id'] != null) {
            activeByOutput[name] = '${active['id']}';
          }
        }
      }
      final clientsJson = replies[2];
      final urgentIds = <String>{};
      final windows = <WindowInfo>[];
      if (clientsJson is List) {
        for (final client in clientsJson) {
          if (client is! Map) {
            continue;
          }
          final workspace = client['workspace'];
          final workspaceId = workspace is Map && workspace['id'] != null
              ? '${workspace['id']}'
              : workspace is Map && workspace['name'] != null
              ? '${workspace['name']}'
              : '';
          if (client['urgent'] == true && workspaceId.isNotEmpty) {
            urgentIds.add(workspaceId);
          }
          final monitorId = client['monitor'];
          final appId = client['class'];
          final pid = client['pid'];
          windows.add(
            WindowInfo(
              id: '${client['address'] ?? ''}',
              title: '${client['title'] ?? ''}',
              appId: appId is String ? appId : '',
              workspaceId: workspaceId,
              workspaceName: workspace is Map
                  ? '${workspace['name'] ?? workspaceId}'
                  : '',
              output: monitorId is int ? monitorNames[monitorId] ?? '' : '',
              pid: pid is int ? pid : null,
              focused: client['focusHistoryID'] == 0,
              urgent: client['urgent'] == true,
            ),
          );
        }
      }
      final workspaces = <Workspace>[];
      for (final entry in workspacesJson) {
        if (entry is! Map) {
          continue;
        }
        final id = '${entry['id']}';
        final windows = entry['windows'];
        final output = '${entry['monitor'] ?? ''}';
        workspaces.add(
          Workspace(
            id: id,
            name: '${entry['name'] ?? entry['id']}',
            output: output,
            focused: activeByOutput.isNotEmpty
                ? activeByOutput[output] == id
                : entry['focused'] == true,
            urgent: urgentIds.contains(id),
            occupied: windows is num && windows > 0,
          ),
        );
      }
      final previousWindows = _lastWindowEmission;
      if (previousWindows == null || !listEquals(previousWindows, windows)) {
        _lastWindowEmission = windows;
        _windowsController.add(windows);
      }
      final previous = _lastEmission;
      if (previous != null && listEquals(previous, workspaces)) {
        return;
      }
      _lastEmission = workspaces;
      _controller.add(workspaces);
    } on Object {
      return;
    }
  }

  /// Runs the `j/*` queries on a worker isolate and returns the decoded
  /// documents in order.
  ///
  /// The compositor serves `.socket.sock` on its main loop: Hyprland accepts
  /// a connection and blocks in `poll()` for up to five seconds until the
  /// command arrives (see `hyprCtlFDTick`). On the UI isolate, connect and
  /// write do not share a turn with the engine's compositor waits — during
  /// startup the platform thread can block in a Wayland roundtrip before the
  /// queued command is flushed, so the compositor waits on the connection
  /// while the client waits on the compositor, and both give up on timeout:
  /// a five second freeze and a torn-down layer surface. A worker isolate
  /// has no other work, so its connect is followed by the write immediately
  /// and the compositor never sees a silent connection.
  static Future<List<Object?>> _onWorker(List<String> commands, String dir) {
    return Isolate.run(() => _queryAll(commands, dir));
  }

  static Future<List<Object?>> _queryAll(
    List<String> commands,
    String dir,
  ) async {
    final replies = <Object?>[];
    for (final command in commands) {
      replies.add(await _query(command, dir));
    }
    return replies;
  }

  /// One `j/*` query with a bounded read. Some Hyprland versions keep the
  /// request connection open after the reply, so reading until socket-done
  /// hangs forever — instead return as soon as the accumulated bytes parse
  /// as a complete JSON document. The byte cap and timeout bound the cases
  /// where no complete document ever arrives. Returns null when the query
  /// fails, keeping the previous snapshot.
  ///
  /// A transport failure (refused connection, reset mid-write) is retried
  /// once on a fresh connection after a short settle delay. Contract:
  /// `.llm/performance.md` → Hyprland IPC.
  static Future<Object?> _query(String command, String dir) async {
    try {
      return await _attemptQuery(command, dir);
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      try {
        return await _attemptQuery(command, dir);
      } on Object {
        return null;
      }
    } on Object {
      return null;
    }
  }

  static Future<Object?> _attemptQuery(String command, String dir) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress('$dir/.socket.sock', type: InternetAddressType.unix),
        0,
      );
      socket.add(utf8.encode(command));
      final buffer = BytesBuilder();
      await for (final chunk in socket.timeout(_replyTimeout)) {
        buffer.add(chunk);
        if (buffer.length > _maxReplyBytes) {
          return null;
        }
        try {
          return jsonDecode(utf8.decode(buffer.toBytes()));
        } on FormatException {
          continue; // Incomplete document (or split multibyte rune).
        }
      }
      return null; // EOF before a complete document.
    } finally {
      await socket?.close();
    }
  }

  @override
  Future<bool> focusWorkspace(Workspace workspace) async {
    final dir = _socketDir;
    if (dir == null) {
      return false;
    }
    final name = workspace.name;
    final number = int.tryParse(workspace.id);
    final luaSelector = number != null && number > 0
        ? '$number'
        : '"${_escapeLua(name)}"';
    try {
      return await Isolate.run(() async {
        // Hyprland 0.56 made dispatch evaluate Lua (`hl.dsp.*`); older
        // releases use the classic `workspace` dispatcher. Try the classic
        // form first and fall back when the reply reports the Lua error.
        if (await _sendCommand('dispatch workspace $name', dir) == 'ok') {
          return true;
        }
        final lua = 'dispatch hl.dsp.focus({ workspace = $luaSelector })';
        return await _sendCommand(lua, dir) == 'ok';
      });
    } on Object {
      return false;
    }
  }

  /// Switches to the window's workspace through the workspace focus path, so
  /// the classic/Lua dispatch fallback stays in one place.
  @override
  Future<bool> focusWindowWorkspace(WindowInfo window) {
    if (window.workspaceId.isEmpty && window.workspaceName.isEmpty) {
      return Future.value(false);
    }
    return focusWorkspace(
      Workspace(
        id: window.workspaceId,
        name: window.workspaceName.isEmpty
            ? window.workspaceId
            : window.workspaceName,
      ),
    );
  }

  @override
  Future<bool> closeWindow(WindowInfo window) async {
    final dir = _socketDir;
    if (dir == null || window.id.isEmpty) {
      return false;
    }
    try {
      return await Isolate.run(
        () async =>
            await _sendCommand(
              'dispatch closewindow address:${window.id}',
              dir,
            ) ==
            'ok',
      );
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> moveWindowToWorkspace(
    WindowInfo window,
    Workspace workspace,
  ) async {
    final dir = _socketDir;
    if (dir == null ||
        window.id.isEmpty ||
        (workspace.id.isEmpty && workspace.name.isEmpty)) {
      return false;
    }
    final target = workspace.name.isEmpty ? workspace.id : workspace.name;
    final number = int.tryParse(workspace.id);
    final luaSelector = number != null && number > 0
        ? '$number'
        : '"${_escapeLua(target)}"';
    try {
      return await Isolate.run(() async {
        // Same fallback shape as focusWorkspace: classic dispatcher first,
        // Lua only when Hyprland reports the classic form as an error.
        final classic =
            'dispatch movetoworkspacesilent $target,address:${window.id}';
        if (await _sendCommand(classic, dir) == 'ok') {
          return true;
        }
        final lua =
            'dispatch hl.window.move({ workspace = $luaSelector, '
            'window = "address:${window.id}", follow = false })';
        return await _sendCommand(lua, dir) == 'ok';
      });
    } on Object {
      return false;
    }
  }

  static String _escapeLua(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

  /// Sends one command on a fresh connection and waits for the compositor's
  /// reply. Contract: `.llm/performance.md` → Hyprland IPC (connect and write
  /// in one turn; worker isolate, never the frame loop).
  static Future<String?> _sendCommand(String command, String dir) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress('$dir/.socket.sock', type: InternetAddressType.unix),
        0,
      );
      socket.add(utf8.encode(command));
      final buffer = BytesBuilder();
      await for (final chunk in socket.timeout(_replyTimeout)) {
        buffer.add(chunk);
        final reply = utf8
            .decode(buffer.toBytes(), allowMalformed: true)
            .trim();
        if (reply == 'ok' || reply.startsWith('error:')) {
          return reply;
        }
        if (buffer.length > _maxReplyBytes) {
          return null;
        }
      }
      final reply = utf8.decode(buffer.toBytes(), allowMalformed: true).trim();
      return reply.isEmpty ? null : reply;
    } on Object {
      return null;
    } finally {
      await socket?.close();
    }
  }

  @override
  Future<void> dispose() async {
    _generation += 1;
    _reconnect?.cancel();
    _reconnect = null;
    _refreshDebounce?.cancel();
    _refreshDebounce = null;
    await _events?.close();
    _events = null;
    await _controller.close();
    await _windowsController.close();
  }
}

class SwayWorkspaces extends WorkspaceBackend {
  SwayWorkspaces({this._socketPath}) {
    // `get_tree` costs a full tree reply, so it is requested only while
    // something actually watches windows — a bar without the apps module
    // sends exactly the workspace requests it always did.
    _windowsController.onListen = () {
      _windowsListened = true;
      _request(4);
    };
    _windowsController.onCancel = () {
      if (!_windowsController.hasListener) {
        _windowsListened = false;
      }
    };
  }

  /// Cap on a single command reply; the cap only bounds a runaway socket,
  /// never real data.
  static const _maxReplyBytes = 1 << 20;

  static const _replyTimeout = Duration(seconds: 5);

  /// Sway sets bit 31 on event types; workspace events carry type 3 and
  /// window events type 4.
  static const _workspaceEventType = 0x80000003;
  static const _windowEventType = 0x80000004;

  static const _reconnectDelayBase = Duration(milliseconds: 500);

  static const _reconnectDelayMax = Duration(seconds: 5);

  final String? _socketPath;
  Socket? _socket;
  Timer? _reconnect;
  Duration _reconnectDelay = _reconnectDelayBase;
  var _generation = 0;
  final _buffer = <int>[];
  final _controller = StreamController<List<Workspace>>.broadcast();
  final Map<String, String> _activeByOutput = <String, String>{};
  var _workspaces = const <Workspace>[];
  List<Workspace>? _lastEmission;
  final _windowsController = StreamController<List<WindowInfo>>.broadcast();
  List<WindowInfo>? _lastWindowEmission;
  var _windowsListened = false;

  @override
  Stream<List<Workspace>> get snapshots => _controller.stream;

  @override
  Stream<List<WindowInfo>> get windows => _windowsController.stream;

  @override
  List<Workspace>? get latestWorkspaces => _lastEmission;

  @override
  List<WindowInfo>? get latestWindows => _lastWindowEmission;

  String? get _path => _socketPath ?? Platform.environment['SWAYSOCK'];

  @override
  Future<void> start() async {
    final path = _path;
    if (path == null) {
      return;
    }
    await _dial(path, _generation);
  }

  Future<void> _dial(String path, int generation) async {
    Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
    } on Object {
      _scheduleReconnect(generation);
      return;
    }
    if (generation != _generation) {
      await socket.close();
      return;
    }
    _socket = socket;
    _reconnectDelay = _reconnectDelayBase;
    _buffer.clear();
    socket.listen(
      _onData,
      onError: (_) {},
      onDone: () => _scheduleReconnect(generation),
    );
    _subscribe();
    _request(1);
    _request(3);
    if (_windowsListened) {
      _request(4);
    }
  }

  /// Re-dials after a drop or a refused connection, with a capped backoff so
  /// a compositor restart recovers without hot-looping.
  void _scheduleReconnect(int generation) {
    if (_generation != generation) {
      return;
    }
    _generation += 1;
    _socket = null;
    _reconnect?.cancel();
    _reconnect = Timer(_reconnectDelay, () {
      _reconnect = null;
      if (_generation == generation + 1) {
        final path = _path;
        if (path != null) {
          unawaited(_dial(path, _generation));
        }
      }
    });
    final next = _reconnectDelay * 2;
    _reconnectDelay = next > _reconnectDelayMax ? _reconnectDelayMax : next;
  }

  /// Focuses a workspace over a one-shot command connection — the same
  /// pattern `swaymsg` uses for single commands — keeping the event
  /// connection dedicated to its subscription.
  @override
  Future<bool> focusWorkspace(Workspace workspace) async {
    // Numbered selectors match the workspace number even when its name is
    // decorated (`1:web`), so the count rail can press numbers that exist
    // under a different display name.
    final number = int.tryParse(workspace.id);
    final selector = number != null && number >= 0
        ? 'number ${workspace.id}'
        : workspace.name;
    final command = workspace.output.isEmpty
        ? 'workspace $selector'
        : 'workspace $selector output ${workspace.output}';
    return _command(command);
  }

  /// Focusing the window itself both switches to its workspace and gives it
  /// focus, which is what a taskbar click expects.
  @override
  Future<bool> focusWindowWorkspace(WindowInfo window) =>
      _command('[con_id=${window.id}] focus');

  @override
  Future<bool> closeWindow(WindowInfo window) =>
      _command('[con_id=${window.id}] kill');

  @override
  Future<bool> moveWindowToWorkspace(WindowInfo window, Workspace workspace) {
    final number = int.tryParse(workspace.id);
    final selector = number != null && number >= 0
        ? 'number ${workspace.id}'
        : (workspace.name.isEmpty ? workspace.id : workspace.name);
    return _command(
      '[con_id=${window.id}] move container to workspace $selector',
    );
  }

  /// One i3-ipc command on a one-shot connection, the same pattern `swaymsg`
  /// uses, keeping the event connection dedicated to its subscription.
  Future<bool> _command(String command) async {
    final path = _path;
    if (path == null) {
      return false;
    }
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      socket.add(_frame(0, utf8.encode(command)));
      final buffer = BytesBuilder();
      await for (final chunk in socket.timeout(_replyTimeout)) {
        buffer.add(chunk);
        final reply = _decodeReply(buffer.toBytes());
        if (reply != null) {
          return reply['success'] == true;
        }
        if (buffer.length > _maxReplyBytes) {
          return false;
        }
      }
      return false;
    } on Object {
      return false;
    } finally {
      await socket?.close();
    }
  }

  static Map<String, dynamic>? _decodeReply(List<int> bytes) {
    if (bytes.length < 14) {
      return null;
    }
    final view = ByteData.sublistView(Uint8List.fromList(bytes));
    final length = view.getUint32(6, Endian.little);
    if (bytes.length < 14 + length) {
      return null;
    }
    final decoded = jsonDecode(utf8.decode(bytes.sublist(14, 14 + length)));
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  void _subscribe() {
    _socket?.add(_frame(2, utf8.encode('["window","workspace"]')));
  }

  void _request(int type) {
    _socket?.add(_frame(type, Uint8List(0)));
  }

  /// Reassembles `i3-ipc` frames across chunk boundaries and dispatches them:
  /// the type-1 reply carries the workspace list, workspace events request a
  /// fresh one. Nothing else re-requests, so a healthy socket is quiet
  /// between events.
  void _onData(Uint8List data) {
    _buffer.addAll(data);
    var consumed = 0;
    while (_buffer.length - consumed >= 14) {
      if (!_hasMagic(_buffer, consumed)) {
        _buffer.clear();
        return;
      }
      final length = _readUint32(_buffer, consumed + 6);
      if (_buffer.length - consumed < 14 + length) {
        break;
      }
      final type = _readUint32(_buffer, consumed + 10);
      final payload = _buffer.sublist(consumed + 14, consumed + 14 + length);
      consumed += 14 + length;
      _handleFrame(type, payload);
    }
    if (consumed > 0) {
      _buffer.removeRange(0, consumed);
    }
    if (_buffer.length > _maxReplyBytes) {
      _buffer.clear();
    }
  }

  void _handleFrame(int type, List<int> payload) {
    if (type == 1) {
      // Store only: emitting here would show a transient global-focus lens
      // until the outputs reply lands, and every refresh requests both.
      _storeWorkspaces(payload);
      return;
    }
    if (type == 3) {
      _storeOutputs(payload);
      _emitWorkspaces();
      return;
    }
    if (type == 4) {
      _storeTree(payload);
      return;
    }
    if (type == _workspaceEventType || type == _windowEventType) {
      _request(1);
      _request(3);
      if (_windowsListened) {
        _request(4);
      }
    }
  }

  void _storeWorkspaces(List<int> payload) {
    try {
      final decoded = jsonDecode(utf8.decode(payload));
      if (decoded is! List) {
        return;
      }
      final workspaces = <Workspace>[];
      for (final entry in decoded) {
        if (entry is! Map) {
          continue;
        }
        final number = entry['num'];
        final name = '${entry['name'] ?? number}';
        workspaces.add(
          Workspace(
            id: number is int && number >= 0 ? '$number' : name,
            name: name,
            output: '${entry['output'] ?? ''}',
            focused: entry['focused'] == true,
            urgent: entry['urgent'] == true,
          ),
        );
      }
      _workspaces = workspaces;
    } on Object {
      return;
    }
  }

  /// `get_outputs` carries each output's current workspace; the type-1 list
  /// only marks the global focus, which is wrong for the other outputs.
  void _storeOutputs(List<int> payload) {
    try {
      final decoded = jsonDecode(utf8.decode(payload));
      if (decoded is! List) {
        return;
      }
      final active = <String, String>{};
      for (final entry in decoded) {
        if (entry is! Map) {
          continue;
        }
        final name = entry['name'];
        final current = entry['current_workspace'];
        if (name is String && current is String && current.isNotEmpty) {
          active[name] = current;
        }
      }
      _activeByOutput
        ..clear()
        ..addAll(active);
    } on Object {
      return;
    }
  }

  void _emitWorkspaces() {
    if (_workspaces.isEmpty) {
      return;
    }
    final next = _activeByOutput.isEmpty
        ? _workspaces
        : [
            for (final workspace in _workspaces)
              Workspace(
                id: workspace.id,
                name: workspace.name,
                output: workspace.output,
                focused: _activeByOutput[workspace.output] == workspace.name,
                urgent: workspace.urgent,
                occupied: workspace.occupied,
              ),
          ];
    final previous = _lastEmission;
    if (previous != null && listEquals(previous, next)) {
      return;
    }
    _lastEmission = next;
    _controller.add(next);
  }

  /// Walks the `get_tree` document once, carrying the enclosing output and
  /// workspace down to each leaf. Only real clients (a `con` with a window or
  /// app id) become [WindowInfo]; split containers and workspace nodes are
  /// traversal state.
  void _storeTree(List<int> payload) {
    try {
      final decoded = jsonDecode(utf8.decode(payload));
      if (decoded is! Map<String, dynamic>) {
        return;
      }
      final windows = <WindowInfo>[];
      _walkTree(decoded, '', '', '', windows);
      final previous = _lastWindowEmission;
      if (previous != null && listEquals(previous, windows)) {
        return;
      }
      _lastWindowEmission = windows;
      _windowsController.add(windows);
    } on Object {
      return;
    }
  }

  void _walkTree(
    Map<String, dynamic> node,
    String output,
    String workspaceId,
    String workspaceName,
    List<WindowInfo> windows,
  ) {
    final type = node['type'];
    final name = node['name'];
    var nextOutput = output;
    if (type == 'output' && name is String && name.isNotEmpty) {
      nextOutput = name;
    }
    var nextId = workspaceId;
    var nextName = workspaceName;
    if (type == 'workspace') {
      final number = node['num'];
      nextId = number is int && number >= 0 ? '$number' : '${name ?? ''}';
      nextName = '${name ?? nextId}';
    }
    if (type == 'con' && _isWindowNode(node)) {
      final pid = node['pid'];
      windows.add(
        WindowInfo(
          id: '${node['id'] ?? ''}',
          title: '${name ?? ''}',
          appId: _swayAppId(node),
          workspaceId: nextId,
          workspaceName: nextName,
          output: nextOutput,
          pid: pid is int ? pid : null,
          focused: node['focused'] == true,
          urgent: node['urgent'] == true,
        ),
      );
    }
    for (final key in const ['nodes', 'floating_nodes']) {
      final children = node[key];
      if (children is! List) {
        continue;
      }
      for (final child in children) {
        if (child is Map<String, dynamic>) {
          _walkTree(child, nextOutput, nextId, nextName, windows);
        }
      }
    }
  }

  static bool _isWindowNode(Map<String, dynamic> node) =>
      node['window'] != null ||
      node['app_id'] is String ||
      node['window_properties'] is Map;

  static String _swayAppId(Map<String, dynamic> node) {
    final appId = node['app_id'];
    if (appId is String && appId.isNotEmpty) {
      return appId;
    }
    final properties = node['window_properties'];
    if (properties is Map) {
      final klass = properties['class'];
      if (klass is String) {
        return klass;
      }
    }
    return '';
  }

  static bool _hasMagic(List<int> bytes, int offset) {
    const magic = 'i3-ipc';
    for (var i = 0; i < magic.length; i++) {
      if (bytes[offset + i] != magic.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  static int _readUint32(List<int> bytes, int offset) =>
      bytes[offset] |
      bytes[offset + 1] << 8 |
      bytes[offset + 2] << 16 |
      bytes[offset + 3] << 24;

  Uint8List _frame(int type, List<int> payload) {
    final header = Uint8List(14);
    header.setAll(0, utf8.encode('i3-ipc'));
    final view = ByteData.sublistView(header);
    view.setUint32(6, payload.length, Endian.little);
    view.setUint32(10, type, Endian.little);
    return Uint8List.fromList([...header, ...payload]);
  }

  @override
  Future<void> dispose() async {
    _generation += 1;
    _reconnect?.cancel();
    _reconnect = null;
    await _socket?.close();
    _socket = null;
    _buffer.clear();
    await _controller.close();
    await _windowsController.close();
  }
}

class NiriWorkspaces extends WorkspaceBackend {
  NiriWorkspaces({this._socketPath});

  /// Cap on a single action reply; the cap only bounds a runaway socket,
  /// never real data.
  static const _maxReplyBytes = 1 << 20;

  static const _replyTimeout = Duration(seconds: 5);

  static const _reconnectDelayBase = Duration(milliseconds: 500);

  static const _reconnectDelayMax = Duration(seconds: 5);

  final String? _socketPath;
  Socket? _socket;
  Timer? _reconnect;
  Duration _reconnectDelay = _reconnectDelayBase;
  var _generation = 0;
  List<Workspace>? _lastEmission;
  final _controller = StreamController<List<Workspace>>.broadcast();

  /// Raw window objects keyed by id, kept so a later `WorkspacesChanged`
  /// can re-join names and outputs without asking the compositor again.
  final Map<String, Map<String, dynamic>> _windowsById =
      <String, Map<String, dynamic>>{};

  /// id -> (name, output) from the latest full workspace snapshot.
  final Map<String, ({String name, String output})> _workspaceById =
      <String, ({String name, String output})>{};
  List<WindowInfo>? _lastWindowEmission;

  /// The event stream carries no window list until `WindowsChanged` or an
  /// individual window event; a workspace event that lands first must not
  /// emit an empty list as if the desktop had no windows.
  var _windowsKnown = false;
  final _windowsController = StreamController<List<WindowInfo>>.broadcast();

  @override
  Stream<List<Workspace>> get snapshots => _controller.stream;

  @override
  Stream<List<WindowInfo>> get windows => _windowsController.stream;

  @override
  List<Workspace>? get latestWorkspaces => _lastEmission;

  @override
  List<WindowInfo>? get latestWindows => _lastWindowEmission;

  String? get _path => _socketPath ?? Platform.environment['NIRI_SOCKET'];

  @override
  Future<void> start() async {
    final path = _path;
    if (path == null) {
      return;
    }
    await _dial(path, _generation);
  }

  Future<void> _dial(String path, int generation) async {
    Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
    } on Object {
      _scheduleReconnect(generation);
      return;
    }
    if (generation != _generation) {
      await socket.close();
      return;
    }
    _socket = socket;
    _reconnectDelay = _reconnectDelayBase;
    // Niri can split a UTF-8 rune across socket chunks. Reassemble lines at
    // the byte level and decode only complete ones, so a multibyte workspace
    // name arrives as one value instead of a FormatException in the listener.
    final pending = BytesBuilder(copy: false);
    socket.listen(
      (data) {
        pending.add(data);
        var bytes = pending.takeBytes();
        var newline = bytes.indexOf(0x0A);
        while (newline != -1) {
          _handle(utf8.decode(bytes.sublist(0, newline), allowMalformed: true));
          bytes = bytes.sublist(newline + 1);
          newline = bytes.indexOf(0x0A);
        }
        pending.add(bytes);
      },
      onError: (_) {},
      onDone: () => _scheduleReconnect(generation),
    );
    socket.add(utf8.encode('${jsonEncode({'EventStream': null})}\n'));
  }

  /// Re-dials after a drop or a refused connection, with a capped backoff so
  /// a compositor restart recovers without hot-looping. The event stream
  /// replays the full workspace state on connect, so no extra refresh is
  /// needed.
  void _scheduleReconnect(int generation) {
    if (_generation != generation) {
      return;
    }
    _generation += 1;
    _socket = null;
    _reconnect?.cancel();
    _reconnect = Timer(_reconnectDelay, () {
      _reconnect = null;
      if (_generation == generation + 1) {
        final path = _path;
        if (path != null) {
          unawaited(_dial(path, _generation));
        }
      }
    });
    final next = _reconnectDelay * 2;
    _reconnectDelay = next > _reconnectDelayMax ? _reconnectDelayMax : next;
  }

  /// Focuses a workspace over a one-shot action connection — the same
  /// pattern `niri msg` uses — keeping the event stream connection dedicated
  /// to its subscription.
  @override
  Future<bool> focusWorkspace(Workspace workspace) {
    final number = int.tryParse(workspace.id);
    final reference = number != null
        ? {'Id': number}
        : {'Name': workspace.name};
    return _action({
      'FocusWorkspace': {'reference': reference},
    });
  }

  @override
  Future<bool> focusWindowWorkspace(WindowInfo window) {
    final id = int.tryParse(window.id);
    if (id == null) {
      return Future.value(false);
    }
    return _action({
      'FocusWindow': {'id': id},
    });
  }

  @override
  Future<bool> closeWindow(WindowInfo window) {
    final id = int.tryParse(window.id);
    if (id == null) {
      return Future.value(false);
    }
    return _action({
      'CloseWindow': {'id': id},
    });
  }

  @override
  Future<bool> moveWindowToWorkspace(WindowInfo window, Workspace workspace) {
    final id = int.tryParse(window.id);
    if (id == null) {
      return Future.value(false);
    }
    final number = int.tryParse(workspace.id);
    final reference = number != null
        ? {'Id': number}
        : {'Name': workspace.name.isEmpty ? workspace.id : workspace.name};
    return _action({
      'MoveWindowToWorkspace': {
        'window_id': id,
        'reference': reference,
        'focus': false,
      },
    });
  }

  /// Sends one action over a one-shot connection — the same pattern
  /// `niri msg` uses — keeping the event stream connection dedicated to its
  /// subscription.
  Future<bool> _action(Map<String, Object?> action) async {
    final path = _path;
    if (path == null) {
      return false;
    }
    final request = '${jsonEncode({'Action': action})}\n';
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      socket.add(utf8.encode(request));
      final buffer = BytesBuilder();
      await for (final chunk in socket.timeout(_replyTimeout)) {
        buffer.add(chunk);
        if (buffer.length > _maxReplyBytes) {
          return false;
        }
        try {
          final decoded = jsonDecode(utf8.decode(buffer.toBytes()).trim());
          return decoded is Map && decoded.containsKey('Ok');
        } on FormatException {
          continue; // Incomplete document (or split multibyte rune).
        }
      }
      return false;
    } on Object {
      return false;
    } finally {
      await socket?.close();
    }
  }

  void _handle(String line) {
    if (line.isEmpty) {
      return;
    }
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) {
        return;
      }
      final workspaceEvent =
          decoded['WorkspacesChanged'] ?? decoded['Workspaces'];
      if (workspaceEvent is Map<String, dynamic>) {
        _handleWorkspaces(workspaceEvent);
        _emitWindows();
        return;
      }
      final windowsChanged = decoded['WindowsChanged'];
      if (windowsChanged is Map<String, dynamic>) {
        final list = windowsChanged['windows'];
        if (list is! List) {
          return;
        }
        _windowsById.clear();
        for (final entry in list) {
          if (entry is Map<String, dynamic> && entry['id'] != null) {
            _windowsById['${entry['id']}'] = entry;
          }
        }
        _windowsKnown = true;
        _emitWindows();
        return;
      }
      final opened = decoded['WindowOpenedOrChanged'];
      if (opened is Map<String, dynamic>) {
        final window = opened['window'];
        if (window is Map<String, dynamic> && window['id'] != null) {
          _windowsById['${window['id']}'] = window;
          _windowsKnown = true;
          _emitWindows();
        }
        return;
      }
      final closed = decoded['WindowClosed'];
      if (closed is Map<String, dynamic>) {
        final id = closed['id'];
        if (id != null && _windowsById.remove('$id') != null) {
          _windowsKnown = true;
          _emitWindows();
        }
        return;
      }
      final focusChanged = decoded['WindowFocusChanged'];
      if (focusChanged is Map<String, dynamic>) {
        final focusedId = focusChanged['id'];
        for (final window in _windowsById.values) {
          window['is_focused'] =
              focusedId != null && '${window['id']}' == '$focusedId';
        }
        _windowsKnown = true;
        _emitWindows();
      }
    } on Object {
      return;
    }
  }

  void _handleWorkspaces(Map<String, dynamic> event) {
    final list = event['workspaces'];
    if (list is! List) {
      return;
    }
    final workspaces = <Workspace>[];
    _workspaceById.clear();
    for (final entry in list) {
      if (entry is! Map<String, dynamic>) {
        continue;
      }
      final id = '${entry['id'] ?? entry['idx']}';
      final name = '${entry['name'] ?? entry['idx'] ?? entry['id']}';
      final output = '${entry['output'] ?? ''}';
      _workspaceById[id] = (name: name, output: output);
      workspaces.add(
        Workspace(
          id: id,
          name: name,
          output: output,
          focused:
              entry['is_active'] == true ||
              entry['is_focused'] == true ||
              entry['focused'] == true,
          urgent: entry['is_urgent'] == true,
          occupied: entry['active_window_id'] != null,
        ),
      );
    }
    final previous = _lastEmission;
    if (previous != null && listEquals(previous, workspaces)) {
      return;
    }
    _lastEmission = workspaces;
    _controller.add(workspaces);
  }

  /// Rebuilds the joined window list from the raw window objects and the
  /// latest workspace snapshot, then dedups before emitting.
  void _emitWindows() {
    if (!_windowsKnown) {
      return;
    }
    final windows = <WindowInfo>[];
    for (final entry in _windowsById.values) {
      final workspaceId = entry['workspace_id'] != null
          ? '${entry['workspace_id']}'
          : '';
      final workspace = _workspaceById[workspaceId];
      final appId = entry['app_id'];
      final pid = entry['pid'];
      windows.add(
        WindowInfo(
          id: '${entry['id'] ?? ''}',
          title: '${entry['title'] ?? ''}',
          appId: appId is String ? appId : '',
          workspaceId: workspaceId,
          workspaceName: workspace?.name ?? '',
          output: workspace?.output ?? '',
          pid: pid is int ? pid : null,
          focused: entry['is_focused'] == true,
          urgent: entry['is_urgent'] == true || entry['urgent'] == true,
        ),
      );
    }
    final previous = _lastWindowEmission;
    if (previous != null && listEquals(previous, windows)) {
      return;
    }
    _lastWindowEmission = windows;
    _windowsController.add(windows);
  }

  @override
  Future<void> dispose() async {
    _generation += 1;
    _reconnect?.cancel();
    _reconnect = null;
    await _socket?.close();
    _socket = null;
    _windowsById.clear();
    _workspaceById.clear();
    await _controller.close();
    await _windowsController.close();
  }
}
