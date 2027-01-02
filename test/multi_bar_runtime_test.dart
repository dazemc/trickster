import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/app.dart';
import 'package:trickster/src/bar/brightness.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/cpu.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/paths.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/control/control_handler.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/cpu.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/cpu_bloc.dart';
import 'package:trickster/src/state/module_scope.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';

import 'support/strip_harness.dart';

BarDefinition _bar(
  String id, {
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
  List<String> connectors = const <String>[],
  List<String> modules = const <String>['clock'],
}) {
  return BarDefinition(
    id: id,
    side: side,
    thickness: thickness,
    connectors: connectors,
    modules: modules,
  );
}

void main() {
  group('planStripReconcile', () {
    test('keeps unchanged, creates missing, destroys stale and duplicates', () {
      final bars = <BarDefinition>[
        _bar('a', connectors: const ['eDP-1']),
        _bar('b', side: SystemBarSide.bottom, connectors: const []),
        _bar('hidden', side: SystemBarSide.hidden, connectors: const []),
      ];
      const outputs = <LayerOutput>[
        LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
        LayerOutput(name: 'HDMI-A-1', width: 1920, height: 1080),
      ];
      const surfaces = <StripSurface>[
        StripSurface(barId: 'a', connector: 'eDP-1', viewId: 1),
        StripSurface(barId: 'b', connector: 'eDP-1', viewId: 2),
        // a does not host HDMI-A-1.
        StripSurface(barId: 'a', connector: 'HDMI-A-1', viewId: 3),
        // hidden bars never host a surface.
        StripSurface(barId: 'hidden', connector: 'eDP-1', viewId: 4),
        // detached retained strip for a returning monitor stays.
        StripSurface(barId: 'b', connector: 'DP-1', viewId: 5),
        // duplicate of an existing key is stale.
        StripSurface(barId: 'a', connector: 'eDP-1', viewId: 6),
      ];

      final plan = planStripReconcile(
        bars: bars,
        outputs: outputs,
        surfaces: surfaces,
      );

      expect(plan.keep.map((surface) => surface.viewId).toList(), <int>[
        1,
        2,
        5,
      ]);
      expect(plan.destroy.map((surface) => surface.viewId).toList(), <int>[
        3,
        4,
        6,
      ]);
      expect(plan.create, <({String barId, String connector})>[
        (barId: 'b', connector: 'HDMI-A-1'),
      ]);
    });

    test('bars: [] desires no strips and destroys every surface', () {
      final plan = planStripReconcile(
        bars: const <BarDefinition>[],
        outputs: const <LayerOutput>[
          LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
        ],
        surfaces: const <StripSurface>[
          StripSurface(barId: 'default', connector: 'eDP-1', viewId: 1),
        ],
      );
      expect(plan.keep, isEmpty);
      expect(plan.create, isEmpty);
      expect(plan.destroy.map((surface) => surface.viewId), <int>[1]);
    });
  });

  group('disruptiveBarIds', () {
    test('only the bar whose placement changed is disruptive', () {
      final previous = <BarDefinition>[
        _bar('a'),
        _bar('b', side: SystemBarSide.bottom, thickness: 40),
      ];
      final next = <BarDefinition>[
        _bar('a'),
        _bar('b', side: SystemBarSide.bottom, thickness: 48),
      ];
      expect(
        disruptiveBarIds(
          previous: previous,
          previousSession: const SessionConfig(),
          next: next,
          nextSession: const SessionConfig(),
        ),
        <String>{'b'},
      );
      final moved = <BarDefinition>[
        _bar('a', side: SystemBarSide.bottom),
        _bar('b', side: SystemBarSide.bottom, thickness: 40),
      ];
      expect(
        disruptiveBarIds(
          previous: previous,
          previousSession: const SessionConfig(),
          next: moved,
          nextSession: const SessionConfig(),
        ),
        <String>{'a'},
      );
    });

    test('session layer, namespace, or keyboard reaches every active bar', () {
      final bars = <BarDefinition>[
        _bar('a'),
        _bar('b', side: SystemBarSide.bottom),
      ];
      expect(
        disruptiveBarIds(
          previous: bars,
          previousSession: const SessionConfig(),
          next: bars,
          nextSession: const SessionConfig(),
        ),
        isEmpty,
      );
      expect(
        disruptiveBarIds(
          previous: bars,
          previousSession: const SessionConfig(),
          next: bars,
          nextSession: const SessionConfig(namespace: 'other'),
        ),
        <String>{'a', 'b'},
      );
    });
  });

  group('mergeReloadedConfig bars and edge', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('trickster-bars'));
    tearDown(() => home.deleteSync(recursive: true));

    test('carries configured bars and the --edge override', () {
      final paths = ConfigPaths(configHome: home.path);
      Directory(paths.root).createSync(recursive: true);
      File(paths.outputs).writeAsStringSync('system_bar=top,32\n');
      final settings = BarSettings(
        revision: 2,
        bars: <BarDefinition>[
          _bar('a', thickness: 36),
          _bar('b', connectors: const ['DP-1']),
        ],
        barsDefined: true,
      );
      File(paths.settings).writeAsStringSync(settings.encode());

      final loaded = Bootstrap.load(paths: paths, edge: 'bottom');
      expect(loaded.bars.map((bar) => bar.id), <String>['a', 'b']);
      expect(
        loaded.bars.every((bar) => bar.side == SystemBarSide.bottom),
        isTrue,
      );

      final merged = mergeReloadedConfig(
        loaded: loaded,
        lastGoodOutputs: loaded.outputs,
        lastGoodSettings: const BarSettings(),
      );
      expect(merged.bars.map((bar) => bar.id), <String>['a', 'b']);
      expect(
        merged.bars.every((bar) => bar.side == SystemBarSide.bottom),
        isTrue,
      );
      expect(merged.edgeOverride, 'bottom');
    });

    test('legacy documents keep one default bar and reload keeps bars', () {
      final paths = ConfigPaths(configHome: home.path);
      Directory(paths.root).createSync(recursive: true);
      File(paths.outputs).writeAsStringSync('system_bar=left,44\n');
      File(paths.settings)
          .writeAsStringSync(const BarSettings(modules: ['clock']).encode());

      final loaded = Bootstrap.load(paths: paths);
      final merged = mergeReloadedConfig(
        loaded: loaded,
        lastGoodOutputs: const OutputsConfig(),
        lastGoodSettings: const BarSettings(),
      );
      expect(merged.bars, hasLength(1));
      expect(merged.bars.single.id, 'default');
      expect(merged.bars.single.side, SystemBarSide.left);
      expect(merged.bars.single.thickness, 44);
      expect(merged.bars.single.modules, <String>['clock']);
    });
  });

  group('per-bar strip rendering', () {
    testWidgets('two bars render their own modules independently', (
      tester,
    ) async {
      final first = _bar('first', modules: const ['clock']);
      final second = _bar(
        'second',
        side: SystemBarSide.bottom,
        modules: const ['cpu'],
      );
      final settings = BarSettings(
        revision: 1,
        bars: <BarDefinition>[first, second],
        barsDefined: true,
      );

      await pumpBarHarness(
        tester,
        settings: settings,
        definition: first,
        settle: const Duration(milliseconds: 500),
      );
      expect(find.byType(ClockPill), findsOneWidget);
      expect(find.byType(CpuPill), findsNothing);

      await pumpBarHarness(
        tester,
        settings: settings,
        definition: second,
        side: SystemBarSide.bottom,
        settle: const Duration(milliseconds: 500),
      );
      expect(find.byType(ClockPill), findsNothing);
      expect(find.byType(CpuPill), findsOneWidget);
    });

    testWidgets(
      'root cause regression: stale bar definition from ModuleScope provider shrink does not keep a removed module on a non-default bar',
      (tester) async {
        // ModuleScope/ViewCollection can keep the old bar widget after a
        // module provider leaves or enters; the strip resolves the live bar
        // by id from SettingsBloc so disabled modules leave the strip.
        final settings = BarSettings(
          revision: 2,
          bars: <BarDefinition>[
            BarDefinition(id: 'default', modules: const ['brightness']),
            BarDefinition(
              id: 'bar-2',
              side: SystemBarSide.bottom,
              modules: const <String>[],
            ),
          ],
          barsDefined: true,
        );
        final stale = BarDefinition(
          id: 'bar-2',
          side: SystemBarSide.bottom,
          modules: const ['brightness'],
        );
        await pumpBarHarness(
          tester,
          settings: settings,
          definition: stale,
          side: SystemBarSide.bottom,
          settle: const Duration(milliseconds: 500),
        );
        expect(find.byType(BrightnessPill), findsNothing);
        expect(find.byType(SystemBarEntrance), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ModuleScope union gating', () {
    testWidgets('enables a module bloc when any effective bar includes it', (
      tester,
    ) async {
      final settings = BarSettings(
        revision: 1,
        bars: <BarDefinition>[
          _bar('a', modules: const ['clock']),
          _bar('b', modules: const ['cpu']),
        ],
        barsDefined: true,
      );
      var clockBuilt = 0;
      var cpuBuilt = 0;
      ClockBloc? clock;
      CpuBloc? cpu;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>(create: (_) => SettingsBloc(settings)),
            BlocProvider<SeatIdleBloc>(
              create: (_) =>
                  SeatIdleBloc(changes: () => const Stream<bool>.empty()),
            ),
          ],
          child: ModuleScope(
            clockBuilder: () {
              clockBuilt += 1;
              return ClockBloc(tick: const Duration(hours: 1));
            },
            cpuBuilder: () {
              cpuBuilt += 1;
              return CpuBloc(initial: const CpuSample(0.5));
            },
            child: Builder(
              builder: (context) {
                clock = context.read<ClockBloc>();
                cpu = context.read<CpuBloc>();
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(clockBuilt, 1);
      expect(cpuBuilt, 1);
      expect(clock, isNotNull);
      expect(cpu, isNotNull);
    });

    testWidgets('bars: [] creates no module blocs', (tester) async {
      final settings = BarSettings(
        revision: 1,
        bars: const <BarDefinition>[],
        barsDefined: true,
      );
      var built = 0;
      T? lookup<T extends Object>(BuildContext context) {
        try {
          return context.read<T>();
        } on Object {
          return null;
        }
      }

      ClockBloc? clock;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>(create: (_) => SettingsBloc(settings)),
            BlocProvider<SeatIdleBloc>(
              create: (_) =>
                  SeatIdleBloc(changes: () => const Stream<bool>.empty()),
            ),
          ],
          child: ModuleScope(
            clockBuilder: () {
              built += 1;
              return ClockBloc(tick: const Duration(hours: 1));
            },
            child: Builder(
              builder: (context) {
                clock = lookup<ClockBloc>(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(built, 0);
      expect(clock, isNull);
    });
  });

  group('control status for multi-bar', () {
    testWidgets('status carries bars, strip surfaces, and union modules', (
      tester,
    ) async {
      final settingsTransport = FileSettingsTransport(File('settings.json'));
      final outputsTransport = FileOutputsTransport(File('outputs.conf'));
      late final BuildContext context;
      final bars = <BarDefinition>[
        _bar('a', modules: const ['clock']),
        _bar('b', modules: const ['cpu']),
      ];
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SessionBloc>(create: (_) => SessionBloc()),
            BlocProvider<SettingsBloc>(
              create: (_) => SettingsBloc(
                BarSettings(revision: 1, bars: bars, barsDefined: true),
              ),
            ),
            BlocProvider<OutputsBloc>(create: (_) => OutputsBloc()),
            BlocProvider<SeatIdleBloc>(
              create: (_) => SeatIdleBloc(
                initial: const SeatIdleState(idle: true),
                changes: () => const Stream<bool>.empty(),
              ),
            ),
          ],
          child: Builder(
            builder: (captured) {
              context = captured;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final reply = await handleControlRequest(
        context: context,
        settings: settingsTransport,
        outputs: outputsTransport,
        reload: () => null,
        bars: () => bars,
        stripSurfaces: () async => const <StripSurface>[
          StripSurface(barId: 'a', connector: 'eDP-1', viewId: 7),
          StripSurface(barId: 'b', connector: 'HDMI-A-1', viewId: 8),
        ],
        request: const <String, Object?>{'command': 'status'},
      );

      expect(reply['ok'], isTrue);
      expect(reply['modules'], unorderedEquals(<String>['clock', 'cpu']));
      expect(reply['bars'], <Object?>[for (final bar in bars) bar.toJson()]);
      expect(reply['strip_surfaces'], <Object?>[
        {'bar_id': 'a', 'connector': 'eDP-1', 'view_id': 7},
        {'bar_id': 'b', 'connector': 'HDMI-A-1', 'view_id': 8},
      ]);
      final state = reply['state']! as Map<String, Object?>;
      // Seat idle is gated on the union: cpu lives only on the second bar.
      expect(state['seat_idle'], {'idle': true});
      expect(jsonEncode(reply), isA<String>());
    });

    testWidgets('status with bars: [] has no modules and no seat idle gate', (
      tester,
    ) async {
      final settingsTransport = FileSettingsTransport(File('settings.json'));
      final outputsTransport = FileOutputsTransport(File('outputs.conf'));
      late final BuildContext context;
      var idleCreated = 0;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SessionBloc>(create: (_) => SessionBloc()),
            BlocProvider<SettingsBloc>(
              create: (_) => SettingsBloc(
                const BarSettings(
                  revision: 1,
                  bars: <BarDefinition>[],
                  barsDefined: true,
                ),
              ),
            ),
            BlocProvider<OutputsBloc>(create: (_) => OutputsBloc()),
            BlocProvider<SeatIdleBloc>(
              create: (_) {
                idleCreated += 1;
                return SeatIdleBloc(changes: () => const Stream<bool>.empty());
              },
            ),
          ],
          child: Builder(
            builder: (captured) {
              context = captured;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final reply = await handleControlRequest(
        context: context,
        settings: settingsTransport,
        outputs: outputsTransport,
        reload: () => null,
        request: const <String, Object?>{'command': 'status'},
      );

      expect(reply['modules'], isEmpty);
      expect(reply['bars'], isEmpty);
      expect(reply['strip_surfaces'], isEmpty);
      expect(
        (reply['state']! as Map<String, Object?>).containsKey('seat_idle'),
        isFalse,
      );
      expect(idleCreated, 0);
      expect(jsonEncode(reply), isA<String>());
    });
  });
}
