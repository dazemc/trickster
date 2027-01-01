import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/app.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/config/paths.dart';
import 'package:trickster/src/config/session.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';

class _CountingLayerShell extends LayerShell {
  _CountingLayerShell() : super(channel: const MethodChannel('test/outputs'));

  var calls = 0;

  @override
  Future<List<LayerOutput>> outputs() async {
    calls += 1;
    return const <LayerOutput>[
      LayerOutput(name: 'HDMI-A-2', viewId: 1, width: 1920, height: 1080),
    ];
  }

  @override
  Future<List<StripSurface>> stripSurfaces() async => const <StripSurface>[
    StripSurface(barId: 'default', connector: 'HDMI-A-2', viewId: 1),
  ];

  @override
  Future<void> configureBar({
    required String barId,
    required SystemBarSide side,
    required double thickness,
    required String layer,
    required String namespace,
    required String keyboard,
  }) async {}
}

class _NativeOutputsLayerShell extends LayerShell {
  _NativeOutputsLayerShell() : super();

  var calls = 0;

  @override
  Future<List<LayerOutput>> outputs() async {
    calls += 1;
    return const <LayerOutput>[
      LayerOutput(name: 'HDMI-A-2', viewId: 1, width: 1920, height: 1080),
    ];
  }

  @override
  Future<List<StripSurface>> stripSurfaces() async => const <StripSurface>[
    StripSurface(barId: 'default', connector: 'HDMI-A-2', viewId: 1),
  ];

  @override
  Future<void> configureBar({
    required String barId,
    required SystemBarSide side,
    required double thickness,
    required String layer,
    required String namespace,
    required String keyboard,
  }) async {}
}

Future<void> _pumpApp(WidgetTester tester, LayerShell layerShell) async {
  final directory = Directory.systemTemp.createTempSync('trickster-outputs');
  addTearDown(() => directory.delete(recursive: true));
  final paths = ConfigPaths(configHome: directory.path);
  final runtime = RuntimeConfig(
    paths: paths,
    session: const SessionConfig(),
    outputs: const OutputsConfig(),
    settings: const BarSettings(revision: 1, modules: <String>['clock']),
  );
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
        layerShell: layerShell,
        contentBuilder: (_) => const SizedBox.shrink(),
        postFrameScheduler: (_) {},
      ),
    ),
  );
}

void main() {
  testWidgets('metrics changes always re-enumerate outputs', (tester) async {
    final shell = _CountingLayerShell();
    await _pumpApp(tester, shell);
    expect(shell.calls, 0);

    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(
      shell.calls,
      1,
      reason:
          'a metrics change with the same view set must still reconcile: '
          'a returning monitor can reuse an existing FlView',
    );

    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(shell.calls, 2);
  });

  testWidgets('native outputsChanged re-enumerates outputs', (tester) async {
    final shell = _NativeOutputsLayerShell();
    await _pumpApp(tester, shell);
    expect(shell.calls, 0);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'org.trickster.bar/layer_shell',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('outputsChanged'),
          ),
          (_) {},
        );
    await tester.pump();
    expect(shell.calls, 1);
  });
}
