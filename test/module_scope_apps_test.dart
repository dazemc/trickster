import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/module_scope.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';

class _CountingMonitor extends WorkspaceMonitor {
  _CountingMonitor();

  final snapshotsController = StreamController<List<Workspace>>.broadcast();
  final windowsController = StreamController<List<WindowInfo>>.broadcast();
  var starts = 0;
  var disposes = 0;

  @override
  Stream<List<Workspace>> get snapshots => snapshotsController.stream;

  @override
  Stream<List<WindowInfo>> get windows => windowsController.stream;

  @override
  Future<void> start() async {
    starts += 1;
  }

  @override
  Future<void> dispose() async {
    disposes += 1;
    // The fake never connected; do not wait on listener cancellation here.
    unawaited(snapshotsController.close());
    unawaited(windowsController.close());
  }
}

class _CountingBackend extends WorkspaceBackend {
  var starts = 0;
  var disposes = 0;

  @override
  Stream<List<Workspace>> get snapshots =>
      const Stream<List<Workspace>>.empty();

  @override
  Stream<List<WindowInfo>> get windows =>
      const Stream<List<WindowInfo>>.empty();

  @override
  Future<void> start() async {
    starts += 1;
  }

  @override
  Future<void> dispose() async {
    disposes += 1;
  }
}

class _FakeCatalog extends AppCatalog {
  _FakeCatalog(this.apps);

  final List<DesktopApp> apps;

  @override
  Future<List<DesktopApp>> load() async => apps;

  @override
  Future<String?> resolveIcon(DesktopApp app) async => null;
}

class _RecordingAppsBloc extends AppsBloc {
  _RecordingAppsBloc({required super.initial})
    : super(catalog: _FakeCatalog(const <DesktopApp>[]));

  final List<AppsEvent> events = <AppsEvent>[];

  @override
  void add(AppsEvent event) {
    events.add(event);
    // The listener test only checks the dispatched event; processing it would
    // leave a catalog future pending across the test teardown.
    if (event is! AppsConfigured) {
      super.add(event);
    }
  }
}

class _SnapshotBackend extends WorkspaceBackend {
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

class _Captured {
  AppsBloc? apps;
  WindowsBloc? windows;
  WorkspacesBloc? workspaces;
  WorkspaceMonitor? monitor;
}

T? _maybe<T extends Object>(BuildContext context) {
  try {
    return context.read<T>();
  } on Object {
    return null;
  }
}

Future<void> _pumpScope(
  WidgetTester tester, {
  required SettingsBloc settingsBloc,
  required _Captured captured,
  WorkspaceMonitor Function()? workspaceMonitorBuilder,
  AppsBloc Function()? appsBuilder,
  WindowsBloc Function(WorkspaceMonitor monitor)? windowsBuilder,
  WorkspacesBloc Function()? workspacesBuilder,
  ClockBloc Function()? clockBuilder,
  TrayBloc Function()? trayBuilder,
}) async {
  await tester.pumpWidget(
    BlocProvider<SettingsBloc>.value(
      value: settingsBloc,
      child: ModuleScope(
        workspaceMonitorBuilder: workspaceMonitorBuilder,
        appsBuilder: appsBuilder,
        windowsBuilder: windowsBuilder,
        workspacesBuilder: workspacesBuilder,
        clockBuilder: clockBuilder,
        trayBuilder: trayBuilder,
        child: Builder(
          builder: (context) {
            captured
              ..apps = _maybe<AppsBloc>(context)
              ..windows = _maybe<WindowsBloc>(context)
              ..workspaces = _maybe<WorkspacesBloc>(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('ModuleScope apps providers', () {
    testWidgets('apps creates apps, windows, and a workspace state', (
      tester,
    ) async {
      final settingsBloc = SettingsBloc(const BarSettings(modules: ['apps']));
      addTearDown(settingsBloc.close);
      final monitor = _CountingMonitor();
      final captured = _Captured();
      var monitorBuilds = 0;

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () {
          monitorBuilds += 1;
          return monitor;
        },
        appsBuilder: () => _RecordingAppsBloc(initial: const AppsState()),
        windowsBuilder: (shared) {
          captured.monitor = shared;
          return WindowsBloc(initial: const WindowsState());
        },
      );

      expect(monitorBuilds, 1);
      expect(captured.apps, isNotNull);
      expect(captured.windows, isNotNull);
      expect(captured.workspaces, isNotNull);
      expect(captured.monitor, same(monitor));
    });

    testWidgets('workspaces alone creates no apps or windows bloc', (
      tester,
    ) async {
      final settingsBloc = SettingsBloc(
        const BarSettings(modules: ['workspaces']),
      );
      addTearDown(settingsBloc.close);
      final monitor = _CountingMonitor();
      final captured = _Captured();

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () => monitor,
        workspacesBuilder: () =>
            WorkspacesBloc(initial: const WorkspacesState()),
      );

      expect(captured.workspaces, isNotNull);
      expect(captured.apps, isNull);
      expect(captured.windows, isNull);
    });

    testWidgets('a disabled pair creates no monitor', (tester) async {
      final settingsBloc = SettingsBloc(const BarSettings(modules: ['clock']));
      addTearDown(settingsBloc.close);
      final captured = _Captured();
      var monitorBuilds = 0;

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () {
          monitorBuilds += 1;
          return _CountingMonitor();
        },
      );

      expect(monitorBuilds, 0);
      expect(captured.apps, isNull);
      expect(captured.windows, isNull);
      expect(captured.workspaces, isNull);
    });

    testWidgets('both modules share one monitor and dispose it once', (
      tester,
    ) async {
      final settingsBloc = SettingsBloc(
        const BarSettings(modules: ['workspaces', 'apps']),
      );
      addTearDown(settingsBloc.close);
      final monitor = _CountingMonitor();
      final captured = _Captured();

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () => monitor,
        appsBuilder: () => _RecordingAppsBloc(initial: const AppsState()),
      );
      await tester.pump();

      expect(monitor.starts, 2);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(monitor.disposes, 1);
    });

    testWidgets('removing a module before workspaces replays the snapshot', (
      tester,
    ) async {
      const workspace = Workspace(
        id: '2',
        name: '2',
        output: 'HDMI-A-2',
        focused: true,
      );
      final settingsBloc = SettingsBloc(
        const BarSettings(modules: ['clock', 'workspaces']),
      );
      addTearDown(settingsBloc.close);
      final backend = _SnapshotBackend();
      final monitor = WorkspaceMonitor(backend: backend);
      final captured = _Captured();

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () => monitor,
        clockBuilder: () => ClockBloc(tick: const Duration(hours: 1)),
      );
      await tester.pump();
      backend.emitWorkspaces(const [workspace]);
      await tester.pump();
      await tester.pump();
      final first = captured.workspaces;
      expect(first, isNotNull);
      expect(first!.state.workspaces, const [workspace]);

      // Removing clock shifts the provider chain positionally: the
      // WorkspacesBloc provider moves from index 1 to index 0, so Flutter
      // creates a fresh WorkspacesBloc. The new bloc must receive the latest
      // snapshot from the shared monitor without waiting for a compositor
      // event.
      settingsBloc.add(const SettingsModulesChanged(['workspaces']));
      await tester.pump();
      await tester.pump();
      final second = captured.workspaces;
      expect(second, isNotNull);
      expect(second, isNot(same(first)));
      expect(second!.state.workspaces, const [workspace]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('removing a module before apps replays the windows snapshot', (
      tester,
    ) async {
      const window = WindowInfo(
        id: '0x1',
        title: 'Docs',
        appId: 'firefox',
        workspaceId: '2',
        workspaceName: '2',
        output: 'HDMI-A-2',
        pid: 101,
      );
      final settingsBloc = SettingsBloc(
        const BarSettings(modules: ['clock', 'apps']),
      );
      addTearDown(settingsBloc.close);
      final backend = _SnapshotBackend();
      final monitor = WorkspaceMonitor(backend: backend);
      final captured = _Captured();

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: () => monitor,
        clockBuilder: () => ClockBloc(tick: const Duration(hours: 1)),
        appsBuilder: () => _RecordingAppsBloc(initial: const AppsState()),
        trayBuilder: () => TrayBloc(initial: const TrayState()),
      );
      await tester.pump();
      backend.emitWindows(const [window]);
      await tester.pump();
      await tester.pump();
      final first = captured.windows;
      expect(first, isNotNull);
      expect(first!.state.windows, const [window]);

      settingsBloc.add(const SettingsModulesChanged(['apps']));
      await tester.pump();
      await tester.pump();
      final second = captured.windows;
      expect(second, isNotNull);
      expect(second, isNot(same(first)));
      expect(second!.state.windows, const [window]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('a pin-list change reaches AppsBloc once', (tester) async {
      const pinA = AppPin(
        desktopId: 'a.desktop',
        name: 'A',
        icon: 'a',
        wmClass: '',
      );
      const pinB = AppPin(
        desktopId: 'b.desktop',
        name: 'B',
        icon: 'b',
        wmClass: '',
      );
      final settingsBloc = SettingsBloc(
        const BarSettings(
          modules: ['apps'],
          apps: AppsOptions(pins: [pinA]),
        ),
      );
      addTearDown(settingsBloc.close);
      // The ModuleScope provider owns this bloc, so it closes it with the tree.
      final appsBloc = _RecordingAppsBloc(
        initial: const AppsState(pins: [pinA]),
      );
      final captured = _Captured();

      await _pumpScope(
        tester,
        settingsBloc: settingsBloc,
        captured: captured,
        workspaceMonitorBuilder: _CountingMonitor.new,
        appsBuilder: () => appsBloc,
      );

      settingsBloc.add(const SettingsModulesChanged(['apps']));
      await tester.pump();
      expect(appsBloc.events.whereType<AppsConfigured>(), isEmpty);

      settingsBloc.add(const SettingsAppsPinsChanged([pinA, pinB]));
      await tester.pump();
      await tester.pump();

      final configured = appsBloc.events.whereType<AppsConfigured>().toList();
      expect(configured, hasLength(1));
      expect(configured.single.pins, [pinA, pinB]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('WorkspaceMonitor', () {
    test('start is idempotent and dispose resets the guard', () async {
      final backend = _CountingBackend();
      final monitor = WorkspaceMonitor(backend: backend);

      await monitor.start();
      await monitor.start();

      expect(backend.starts, 1);

      await monitor.dispose();
      expect(backend.disposes, 1);

      // A disposed monitor has no backend left, but start must stay safe.
      await monitor.start();
      expect(backend.starts, 1);
    });
  });
}
