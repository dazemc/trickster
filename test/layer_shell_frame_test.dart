import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/platform/layer_shell.dart';

/// Native asks for a frame after remapping a retained strip; the Dart side
/// forces one and acknowledges the map generation back for the watchdog.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('org.trickster.bar/layer_shell');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> deliver(Object? arguments) {
    return messenger.handlePlatformMessage(
      'org.trickster.bar/layer_shell',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('frameRequested', arguments),
      ),
      (_) {},
    );
  }

  testWidgets('frameRequested forces a frame and acknowledges its generation', (
    tester,
  ) async {
    final presented = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'framePresented') {
        presented.add(call);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    LayerShell();

    await deliver({'viewId': 7, 'generation': 2});
    await tester.pump();

    expect(presented, hasLength(1));
    expect(presented.single.arguments, {'viewId': 7, 'generation': 2});
  });

  testWidgets('malformed frame requests are ignored without an ack', (
    tester,
  ) async {
    final presented = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'framePresented') {
        presented.add(call);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    LayerShell();

    await deliver(null);
    await deliver('not-a-map');
    await deliver({'viewId': 7});
    await deliver({'viewId': '7', 'generation': 2});
    await tester.pump();

    expect(presented, isEmpty);
  });
}
