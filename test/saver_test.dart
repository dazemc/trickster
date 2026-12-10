import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/saver.dart';

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell()
    : super(channel: const MethodChannel('test/trickster-saver'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[
    LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
  ];
}

Future<SettingsAppBloc> _bloc(File file) async {
  final directory = file.parent;
  final bloc = SettingsAppBloc(
    socket: SocketSettingsTransport(
      socketPath: '${directory.path}/no-bar.sock',
    ),
    file: FileSettingsTransport(file, asyncLock: false),
    outputsSocket: SocketOutputsTransport(
      socketPath: '${directory.path}/no-bar.sock',
    ),
    outputsFile: FileOutputsTransport(File('${directory.path}/outputs.conf')),
    layerShell: _FakeLayerShell(),
  );
  bloc.add(const SettingsAppLoadRequested());
  await bloc.stream.firstWhere((state) => state.loaded);
  return bloc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late File file;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('trickster-saver-');
    file = File('${directory.path}/settings.json')
      ..writeAsStringSync(const BarSettings(revision: 1).encode());
  });

  tearDown(() {
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  });

  Future<DebouncedSaver> saverFor(SettingsAppBloc bloc) async {
    final saver = DebouncedSaver(bloc, delay: const Duration(hours: 1));
    addTearDown(() => saver.dispose(flush: false));
    return saver;
  }

  testWidgets('10,000 keyed drag events retain one change and save the last', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = await saverFor(bloc);

    for (var i = 0; i < 10000; i++) {
      final color = Color(0xff000000 | i);
      saver.apply(
        (settings) => settings.withAccent(color),
        coalesceKey: 'appearance-accent',
      );
    }
    expect(saver.pendingChangeCount, 1);

    await saver.flush(wait: true);
    await bloc.settled;

    final saved = BarSettings.decode(file.readAsStringSync());
    expect(saved.accent, const Color(0xff00270f));
  });

  testWidgets('unkeyed applies keep appending and all compose', (tester) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = await saverFor(bloc);

    saver.apply((settings) => settings.withAccent(const Color(0xff112233)));
    saver.apply((settings) => settings.withLocale('zh'));
    saver.apply((settings) => settings.withAccent(const Color(0xff445566)));
    expect(saver.pendingChangeCount, 3);

    await saver.flush(wait: true);
    await bloc.settled;

    final saved = BarSettings.decode(file.readAsStringSync());
    expect(saved.accent, const Color(0xff445566));
    expect(saved.locale, 'zh');
  });

  testWidgets('two distinct keys both survive and the latest wins per key', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = await saverFor(bloc);

    saver.apply(
      (settings) => settings.withAccent(const Color(0xff010203)),
      coalesceKey: 'appearance-accent',
    );
    saver.apply((settings) => settings.withLocale('en'), coalesceKey: 'locale');
    saver.apply(
      (settings) => settings.withAccent(const Color(0xff040506)),
      coalesceKey: 'appearance-accent',
    );
    expect(saver.pendingChangeCount, 2);

    await saver.flush(wait: true);
    await bloc.settled;

    final saved = BarSettings.decode(file.readAsStringSync());
    expect(saved.accent, const Color(0xff040506));
    expect(saved.locale, 'en');
  });

  testWidgets('a rebase onto an external revision keeps both fields', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = await saverFor(bloc);

    for (var i = 0; i < 10000; i++) {
      final color = Color(0xff000000 | i);
      saver.apply(
        (settings) => settings.withAccent(color),
        coalesceKey: 'appearance-accent',
      );
    }
    expect(saver.pendingChangeCount, 1);

    // The bar writes an unrelated field and advances the revision while the
    // close drain holds this batch.
    file.writeAsStringSync(
      const BarSettings(revision: 2, locale: 'zh').encode(),
    );
    DebouncedSaver.rebaseFor(bloc, await bloc.readLatest());

    await saver.flush(wait: true);
    await bloc.settled;

    final saved = BarSettings.decode(file.readAsStringSync());
    expect(saved.accent, const Color(0xff00270f));
    expect(saved.locale, 'zh');
  });

  testWidgets('flush replays a keyed batch onto a newer document', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    final saver = await saverFor(bloc);

    saver.apply(
      (settings) => settings.withAccent(const Color(0xff0a0b0c)),
      coalesceKey: 'appearance-accent',
    );
    expect(saver.pendingChangeCount, 1);

    // A save of the current document lands before the debounce, advancing the
    // revision under the retained change. The flush must rebuild it over the
    // newer document instead of its stale base.
    await bloc.saveNow(const BarSettings(revision: 1, locale: 'zh'));
    await bloc.settled;
    expect(bloc.settings.revision, 2);
    expect(bloc.settings.locale, 'zh');
    expect(bloc.settings.accent, isNull);

    await saver.flush(wait: true);
    await bloc.settled;

    final saved = BarSettings.decode(file.readAsStringSync());
    expect(saved.accent, const Color(0xff0a0b0c));
    expect(saved.locale, 'zh');
  });
}
