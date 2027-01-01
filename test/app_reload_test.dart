import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/app.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/paths.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/watcher.dart';
import 'package:trickster/src/control/control_server.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';

/// Records strip teardown and configure calls and can hold a configure open
/// so the test can prove a second reload does not overlap the first.
class _ReloadLayerShell extends LayerShell {
  _ReloadLayerShell() : super(channel: const MethodChannel('test/reload'));

  final List<(String, SystemBarSide, double)> configured =
      <(String, SystemBarSide, double)>[];
  final List<int> destroyed = <int>[];
  final List<(String, String)> created = <(String, String)>[];
  final Map<(String, String), int> surfaces = <(String, String), int>{
    ('default', 'eDP-1'): 1,
  };
  var nextViewId = 2;
  Completer<void>? holdConfigure;
  var active = 0;
  var maxActive = 0;

  void _enter() {
    active += 1;
    if (active > maxActive) {
      maxActive = active;
    }
  }

  void _leave() => active -= 1;

  int get _viewId => surfaces.isEmpty ? -1 : surfaces.values.first;

  @override
  Future<List<LayerOutput>> outputs() async => <LayerOutput>[
    LayerOutput(name: 'eDP-1', viewId: _viewId, width: 1920, height: 1080),
  ];

  @override
  Future<List<StripSurface>> stripSurfaces() async => <StripSurface>[
    for (final entry in surfaces.entries)
      StripSurface(
        barId: entry.key.$1,
        connector: entry.key.$2,
        viewId: entry.value,
      ),
  ];

  @override
  Future<int> createSurface({
    required String barId,
    required String connector,
  }) async {
    final id = nextViewId++;
    surfaces[(barId, connector)] = id;
    created.add((barId, connector));
    return id;
  }

  @override
  Future<void> destroySurface({required int viewId}) async {
    _enter();
    destroyed.add(viewId);
    surfaces.removeWhere((_, id) => id == viewId);
    _leave();
  }

  @override
  Future<void> configureBar({
    required String barId,
    required SystemBarSide side,
    required double thickness,
    required String layer,
    required String namespace,
    required String keyboard,
  }) async {
    _enter();
    configured.add((barId, side, thickness));
    final hold = holdConfigure;
    if (hold != null) {
      await hold.future;
    }
    _leave();
  }
}

class _NoopWatcher extends ConfigWatcher {
  _NoopWatcher({required super.directory, required super.onChanged});

  @override
  void start() {}

  @override
  Future<void> dispose() async {}
}

class _NoopControlServer extends ControlServer {
  _NoopControlServer({required super.handler});

  @override
  Future<bool> start() async => false;

  @override
  Future<void> dispose() async {}
}

void main() {
  const defaults = OutputsConfig();

  test('first apply reconciles even when the document is the default', () {
    expect(
      shouldReconcileOutputs(
        firstApply: true,
        previous: defaults,
        next: defaults,
      ),
      isTrue,
    );
  });

  test('identical outputs after the first apply skip reconciliation', () {
    expect(
      shouldReconcileOutputs(
        firstApply: false,
        previous: defaults,
        next: const OutputsConfig(),
      ),
      isFalse,
    );
  });

  test('a connector change reconciles', () {
    expect(
      shouldReconcileOutputs(
        firstApply: false,
        previous: defaults,
        next: const OutputsConfig(connectors: <String>['HDMI-A-1']),
      ),
      isTrue,
    );
  });

  test('side and thickness changes need the reconcile path', () {
    expect(
      shouldReconcileOutputs(
        firstApply: false,
        previous: defaults,
        next: const OutputsConfig(side: SystemBarSide.bottom),
      ),
      isTrue,
    );
    expect(
      shouldReconcileOutputs(
        firstApply: false,
        previous: defaults,
        next: const OutputsConfig(thickness: 40),
      ),
      isTrue,
    );
  });

  test('the bar accent listener follows source and accent image changes', () {
    const base = BarSettings(accentSource: AccentSource.wallpaper);
    const withImage = BarSettings(
      accentSource: AccentSource.wallpaper,
      appearance: AppearanceOptions(accentImage: '/tmp/accent.gif'),
    );
    expect(wallpaperAccentSettingsChanged(base, withImage), isTrue);
    expect(wallpaperAccentSettingsChanged(withImage, base), isTrue);
    expect(
      wallpaperAccentSettingsChanged(
        const BarSettings(accentSource: AccentSource.custom),
        const BarSettings(
          accentSource: AccentSource.custom,
          appearance: AppearanceOptions(accentImage: '/tmp/accent.gif'),
        ),
      ),
      isTrue,
    );
    expect(
      wallpaperAccentSettingsChanged(
        base,
        base.copyWith(accent: const Color(0xffff0000)),
      ),
      isFalse,
    );

    final event = wallpaperAccentSettingsEvent(withImage);
    expect(event.enabled, isTrue);
    expect(event.accentImage, '/tmp/accent.gif');
    expect(wallpaperAccentSettingsEvent(base).accentImage, isNull);
    expect(
      wallpaperAccentSettingsEvent(
        const BarSettings(accentSource: AccentSource.custom),
      ).enabled,
      isFalse,
    );
  });

  test('a settings-only reload keeps the native outputs untouched', () {
    const previous = OutputsConfig(
      side: SystemBarSide.top,
      thickness: 32,
      connectors: <String>['eDP-1'],
    );
    const next = OutputsConfig(
      side: SystemBarSide.top,
      thickness: 32,
      connectors: <String>['eDP-1'],
    );

    expect(
      shouldReconcileOutputs(firstApply: false, previous: previous, next: next),
      isFalse,
    );
  });

  test(
    'a recovered .prev applies on reload, fully invalid keeps last-good',
    () {
      final directory = Directory.systemTemp.createTempSync('trickster-reload');
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = ConfigPaths(configHome: directory.path);
      Directory(paths.root).createSync(recursive: true);
      const lastGood = OutputsConfig(
        side: SystemBarSide.top,
        thickness: 36,
        connectors: <String>['eDP-1'],
      );
      const lastGoodSettings = BarSettings(revision: 9);

      File(paths.outputs).writeAsStringSync('system_bar=nonsense,40\n');
      File('${paths.outputs}.prev').writeAsStringSync('system_bar=bottom,40\n');

      final recovered = Bootstrap.load(paths: paths);
      expect(recovered.outputsError, isNull);
      expect(recovered.outputsWarning, isNotNull);
      final applied = mergeReloadedConfig(
        loaded: recovered,
        lastGoodOutputs: lastGood,
        lastGoodSettings: lastGoodSettings,
      );
      expect(applied.outputs.side, SystemBarSide.bottom);
      expect(applied.outputs.thickness, 40);

      File('${paths.outputs}.prev').writeAsStringSync('not a document\n');
      final unusable = Bootstrap.load(paths: paths);
      expect(unusable.outputsError, isNotNull);
      expect(unusable.outputsWarning, isNull);
      final retained = mergeReloadedConfig(
        loaded: unusable,
        lastGoodOutputs: lastGood,
        lastGoodSettings: lastGoodSettings,
      );
      expect(retained.outputs, lastGood);
    },
  );

  testWidgets('overlapping disruptive reloads recreate one at a time and '
      'apply the latest config', (tester) async {
    final directory = Directory.systemTemp.createTempSync('trickster-recreate');
    addTearDown(() => directory.deleteSync(recursive: true));
    final paths = ConfigPaths(configHome: directory.path);
    Directory(paths.root).createSync(recursive: true);
    File(paths.outputs).writeAsStringSync('system_bar=top,32\n');

    final shell = _ReloadLayerShell();
    final reloads = <void Function()>[];
    final settings = const BarSettings(revision: 1, modules: <String>['clock']);
    final runtime = RuntimeConfig(
      paths: paths,
      session: const SessionConfig(),
      outputs: const OutputsConfig(),
      settings: settings,
    );

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>(create: (_) => SettingsBloc(settings)),
          BlocProvider<SessionBloc>(create: (_) => SessionBloc()),
          BlocProvider<OutputsBloc>(create: (_) => OutputsBloc()),
          BlocProvider<CapabilitiesBloc>(
            create: (_) => CapabilitiesBloc(
              probe: () async => false,
              changes: () => const Stream<bool>.empty(),
            ),
          ),
          BlocProvider<SeatIdleBloc>(
            create: (_) => SeatIdleBloc(
              probe: () async => false,
              changes: () => const Stream<bool>.empty(),
            ),
          ),
        ],
        child: TricksterApp(
          initial: runtime,
          layerShell: shell,
          contentBuilder: (_) => const SizedBox.shrink(),
          watcherBuilder:
              ({
                required Directory directory,
                required void Function() onChanged,
                bool Function(FileSystemEvent)? include,
              }) {
                reloads.add(onChanged);
                return _NoopWatcher(directory: directory, onChanged: onChanged);
              },
          controlServerBuilder: ({required ControlHandler handler}) =>
              _NoopControlServer(handler: handler),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(reloads, isNotEmpty);
    expect(shell.configured, <(String, SystemBarSide, double)>[
      ('default', SystemBarSide.top, 32),
    ]);

    shell.holdConfigure = Completer<void>();
    File(paths.outputs).writeAsStringSync('system_bar=bottom,40\n');
    reloads.first();
    File(paths.outputs).writeAsStringSync('system_bar=bottom,48\n');
    reloads.first();
    await tester.pump();

    // The first recreate is still open on its configure; the second reload
    // must wait instead of tearing the same strip down again.
    expect(shell.configured, <(String, SystemBarSide, double)>[
      ('default', SystemBarSide.top, 32),
      ('default', SystemBarSide.bottom, 40),
    ]);
    expect(shell.maxActive, 1);

    shell.holdConfigure!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // One queued recreate runs after the first, with the latest thickness.
    expect(shell.configured, <(String, SystemBarSide, double)>[
      ('default', SystemBarSide.top, 32),
      ('default', SystemBarSide.bottom, 40),
      ('default', SystemBarSide.bottom, 48),
    ]);
    expect(shell.maxActive, 1);
    expect(shell.destroyed, <int>[1, 2]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reconcile creates per-bar strips and only recreates the '
      'bar whose placement changed', (tester) async {
    final directory = Directory.systemTemp.createTempSync('trickster-multibar');
    addTearDown(() => directory.deleteSync(recursive: true));
    final paths = ConfigPaths(configHome: directory.path);
    Directory(paths.root).createSync(recursive: true);
    File(paths.outputs).writeAsStringSync('system_bar=top,32\n');
    final initialSettings = BarSettings(
      revision: 1,
      bars: <BarDefinition>[
        BarDefinition(
          id: 'a',
          side: SystemBarSide.top,
          thickness: 32,
          connectors: const ['eDP-1'],
          modules: const ['clock'],
        ),
        BarDefinition(
          id: 'b',
          side: SystemBarSide.bottom,
          thickness: 40,
          connectors: const ['eDP-1'],
          modules: const ['cpu'],
        ),
      ],
      barsDefined: true,
    );
    File(paths.settings).writeAsStringSync(initialSettings.encode());

    final shell = _ReloadLayerShell();
    final reloads = <void Function()>[];
    final runtime = Bootstrap.load(paths: paths);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>(
            create: (_) => SettingsBloc(runtime.settings),
          ),
          BlocProvider<SessionBloc>(create: (_) => SessionBloc()),
          BlocProvider<OutputsBloc>(create: (_) => OutputsBloc()),
          BlocProvider<CapabilitiesBloc>(
            create: (_) => CapabilitiesBloc(
              probe: () async => false,
              changes: () => const Stream<bool>.empty(),
            ),
          ),
          BlocProvider<SeatIdleBloc>(
            create: (_) => SeatIdleBloc(
              probe: () async => false,
              changes: () => const Stream<bool>.empty(),
            ),
          ),
        ],
        child: TricksterApp(
          initial: runtime,
          layerShell: shell,
          contentBuilder: (_) => const SizedBox.shrink(),
          watcherBuilder:
              ({
                required Directory directory,
                required void Function() onChanged,
                bool Function(FileSystemEvent)? include,
              }) {
                reloads.add(onChanged);
                return _NoopWatcher(directory: directory, onChanged: onChanged);
              },
          controlServerBuilder: ({required ControlHandler handler}) =>
              _NoopControlServer(handler: handler),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // The pre-existing native default strip is removed and both bars created.
    expect(shell.destroyed, <int>[1]);
    expect(shell.created, <(String, String)>[('a', 'eDP-1'), ('b', 'eDP-1')]);
    expect(
      shell.configured.map((entry) => (entry.$1, entry.$2, entry.$3)).toList(),
      <(String, SystemBarSide, double)>[
        ('a', SystemBarSide.top, 32),
        ('b', SystemBarSide.bottom, 40),
      ],
    );

    // Change only bar b's thickness.
    final nextSettings = BarSettings(
      revision: 2,
      bars: <BarDefinition>[
        initialSettings.bars.first,
        initialSettings.bars.last.copyWith(thickness: 48),
      ],
      barsDefined: true,
    );
    File(paths.settings).writeAsStringSync(nextSettings.encode());
    reloads.first();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // Only b's surface (view 3) is destroyed; a's surface (view 2) survives.
    expect(shell.destroyed, <int>[1, 3]);
    expect(shell.created, <(String, String)>[
      ('a', 'eDP-1'),
      ('b', 'eDP-1'),
      ('b', 'eDP-1'),
    ]);
    expect(shell.configured.last, ('b', SystemBarSide.bottom, 48));

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
