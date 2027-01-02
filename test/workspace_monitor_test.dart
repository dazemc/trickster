import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/workspaces.dart';

class _FakeBackend extends WorkspaceBackend {
  final snapshotsController = StreamController<List<Workspace>>.broadcast();
  final windowsController = StreamController<List<WindowInfo>>.broadcast();
  List<Workspace>? _latestWorkspaces;
  List<WindowInfo>? _latestWindows;
  var starts = 0;
  var disposes = 0;

  @override
  Stream<List<Workspace>> get snapshots => snapshotsController.stream;

  @override
  Stream<List<WindowInfo>> get windows => windowsController.stream;

  @override
  List<Workspace>? get latestWorkspaces => _latestWorkspaces;

  @override
  List<WindowInfo>? get latestWindows => _latestWindows;

  @override
  Future<void> start() async {
    starts += 1;
  }

  @override
  Future<void> dispose() async {
    disposes += 1;
    await snapshotsController.close();
    await windowsController.close();
  }

  void emitWorkspaces(List<Workspace> workspaces) {
    _latestWorkspaces = workspaces;
    snapshotsController.add(workspaces);
  }

  void emitWindows(List<WindowInfo> windows) {
    _latestWindows = windows;
    windowsController.add(windows);
  }
}

Future<void> _pumpEventQueue() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  group('WorkspaceMonitor replay', () {
    test('a late subscriber receives the latest workspace snapshot', () async {
      final backend = _FakeBackend();
      final monitor = WorkspaceMonitor(backend: backend);
      addTearDown(monitor.dispose);
      await monitor.start();
      const first = [Workspace(id: '2', name: '2', output: 'HDMI-A-2')];
      backend.emitWorkspaces(first);
      await _pumpEventQueue();

      final seen = <List<Workspace>>[];
      final sub = monitor.snapshots.listen(seen.add);
      await _pumpEventQueue();
      expect(seen, [first]);

      const next = [
        Workspace(id: '2', name: '2', output: 'HDMI-A-2', focused: true),
      ];
      backend.emitWorkspaces(next);
      await _pumpEventQueue();
      expect(seen, [first, next]);
      await sub.cancel();
    });

    test('a late subscriber receives the latest window snapshot', () async {
      final backend = _FakeBackend();
      final monitor = WorkspaceMonitor(backend: backend);
      addTearDown(monitor.dispose);
      await monitor.start();
      const first = [WindowInfo(id: '0x1', title: 'Docs', workspaceId: '2')];
      backend.emitWindows(first);
      await _pumpEventQueue();

      final seen = <List<WindowInfo>>[];
      final sub = monitor.windows.listen(seen.add);
      await _pumpEventQueue();
      expect(seen, [first]);
      await sub.cancel();
    });

    test(
      'a second subscriber does not duplicate the replay for the first',
      () async {
        final backend = _FakeBackend();
        final monitor = WorkspaceMonitor(backend: backend);
        addTearDown(monitor.dispose);
        await monitor.start();

        final first = <List<Workspace>>[];
        final sub1 = monitor.snapshots.listen(first.add);
        await _pumpEventQueue();
        const a = [Workspace(id: '1', name: '1')];
        backend.emitWorkspaces(a);
        await _pumpEventQueue();
        expect(first, [a]);

        final second = <List<Workspace>>[];
        final sub2 = monitor.snapshots.listen(second.add);
        await _pumpEventQueue();
        expect(first, [a], reason: 'existing listener must not see a replay');
        expect(second, [a]);

        const b = [Workspace(id: '1', name: '1', focused: true)];
        backend.emitWorkspaces(b);
        await _pumpEventQueue();
        expect(first, [a, b]);
        expect(second, [a, b]);

        await sub2.cancel();
        await sub1.cancel();
      },
    );

    test(
      'cancelling the last subscriber releases the backend listener',
      () async {
        final backend = _FakeBackend();
        final monitor = WorkspaceMonitor(backend: backend);
        addTearDown(monitor.dispose);
        await monitor.start();
        final sub = monitor.snapshots.listen((_) {});
        await _pumpEventQueue();
        expect(backend.snapshotsController.hasListener, isTrue);
        await sub.cancel();
        await _pumpEventQueue();
        expect(backend.snapshotsController.hasListener, isFalse);
      },
    );
  });
}
