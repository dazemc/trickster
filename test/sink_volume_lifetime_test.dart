import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/volume.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';

const _channel = MethodChannel('org.trickster.bar/volume');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late List<SinkVolumeBloc> blocs;
  late List<PipeWireVolume> volumes;

  setUp(() {
    calls = <MethodCall>[];
    blocs = <SinkVolumeBloc>[];
    volumes = <PipeWireVolume>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return call.method == 'volumeStart' ? true : null;
        });
  });

  tearDown(() async {
    for (final bloc in blocs) {
      if (!bloc.isClosed) {
        await bloc.close();
      }
    }
    blocs.clear();
    for (final volume in volumes) {
      if (volume.isRunning) {
        await volume.stop();
      }
      volume.dispose();
    }
    volumes.clear();
    await pumpEventQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<void> deliver(double volume, {bool muted = false}) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          _channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('volume', <String, Object>{
              'volume': volume,
              'muted': muted,
            }),
          ),
          (_) {},
        );
    await pumpEventQueue();
  }

  Future<void> waitFor(
    SinkVolumeBloc bloc,
    bool Function(SinkVolumeState state) test,
  ) async {
    if (test(bloc.state)) {
      return;
    }
    await bloc.stream.firstWhere(test).timeout(const Duration(seconds: 2));
  }

  Future<SinkVolumeBloc> startBloc() async {
    final bloc = SinkVolumeBloc();
    blocs.add(bloc);
    bloc.add(const SinkVolumeStarted());
    await waitFor(bloc, (state) => state.active);
    await pumpEventQueue();
    return bloc;
  }

  Future<void> closeBloc(SinkVolumeBloc bloc) async {
    blocs.remove(bloc);
    await bloc.close();
    await pumpEventQueue();
  }

  test(
    'two blocs share one watcher and closing the old one keeps it live',
    () async {
      final first = await startBloc();
      expect(calls.map((call) => call.method), ['volumeStart']);
      await deliver(0.4);
      await waitFor(
        first,
        (state) => state.hasReading && (state.volume - 0.4).abs() < 0.001,
      );

      final second = await startBloc();
      expect(calls.where((call) => call.method == 'volumeStart'), hasLength(1));
      await waitFor(
        second,
        (state) => state.hasReading && (state.volume - 0.4).abs() < 0.001,
      );

      await closeBloc(first);
      expect(calls.where((call) => call.method == 'volumeStop'), isEmpty);

      await deliver(0.65);
      await waitFor(
        second,
        (state) => state.hasReading && (state.volume - 0.65).abs() < 0.001,
      );
      expect(calls.where((call) => call.method == 'volumeStart'), hasLength(1));
      expect(calls.where((call) => call.method == 'volumeStop'), isEmpty);

      await closeBloc(second);
      await pumpEventQueue();
      expect(calls.where((call) => call.method == 'volumeStop'), hasLength(1));
    },
  );

  test('closing before a new start stops once and restarts cleanly', () async {
    final first = await startBloc();
    await deliver(0.3);
    await waitFor(
      first,
      (state) => state.hasReading && (state.volume - 0.3).abs() < 0.001,
    );

    await closeBloc(first);
    expect(calls.map((call) => call.method), <String>[
      'volumeStart',
      'volumeStop',
    ]);

    final second = await startBloc();
    expect(calls.map((call) => call.method), <String>[
      'volumeStart',
      'volumeStop',
      'volumeStart',
    ]);
    expect(second.state.hasReading, isFalse);

    await deliver(0.5);
    await waitFor(
      second,
      (state) => state.hasReading && (state.volume - 0.5).abs() < 0.001,
    );

    await closeBloc(second);
    expect(calls.where((call) => call.method == 'volumeStop'), hasLength(2));
  });

  test(
    'shared handles start and stop natively once and dispose once',
    () async {
      final first = PipeWireVolume();
      final second = PipeWireVolume();
      volumes.addAll(<PipeWireVolume>[first, second]);

      expect(await first.start(), isTrue);
      expect(await second.start(), isTrue);
      expect(first.isRunning, isTrue);
      expect(second.isRunning, isTrue);
      expect(calls.map((call) => call.method), <String>['volumeStart']);

      await first.stop();
      first.dispose();
      first.dispose();
      expect(first.isRunning, isFalse);
      expect(second.isRunning, isTrue);
      expect(calls.where((call) => call.method == 'volumeStop'), isEmpty);

      await second.stop();
      second.dispose();
      second.dispose();
      expect(second.isRunning, isFalse);
      expect(calls.map((call) => call.method), <String>[
        'volumeStart',
        'volumeStop',
      ]);
      volumes.clear();
    },
  );
}
