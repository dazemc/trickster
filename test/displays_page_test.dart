import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/l10n/generated/app_localizations_en.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/control_socket.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/pages/displays.dart';

void main() {
  late Directory directory;
  late File settingsFile;
  late File outputsFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trickster-displays');
    settingsFile = File('${directory.path}/settings.json');
    outputsFile = File('${directory.path}/outputs.conf');
  });

  tearDown(() => directory.delete(recursive: true));

  testWidgets('a failed settings write is visible and stays unapplied', (
    tester,
  ) async {
    final failing = _FailingSettingsTransport();
    final bloc = _bloc(
      settingsFile: settingsFile,
      outputsFile: outputsFile,
      settingsSocket: failing,
    );
    addTearDown(bloc.close);
    await _load(bloc);
    await _pump(tester, bloc);

    final l10n = AppLocalizationsEn();
    expect(find.text(l10n.settingsOutputsSaveError), findsNothing);

    final failed = bloc.stream.firstWhere((state) => state.error != null);
    await tester.tap(find.byKey(const ValueKey<String>('side-bottom')));
    final state = await failed;
    await tester.pumpAndSettle();

    expect(state.error, contains('read-only'));
    expect(find.text(l10n.settingsOutputsSaveError), findsOneWidget);
    expect(find.textContaining('read-only'), findsOneWidget);
    expect(failing.writes, 1);
    // The transport never accepted the change, so the document it still
    // serves is the original placement. The banner says the bar keeps it.
    final current = BarSettings.decode((await failing.read()).json);
    expect(
      current.effectiveBars(const OutputsConfig()).single.side,
      SystemBarSide.top,
    );
    expect(outputsFile.existsSync(), isFalse);
  });

  testWidgets('a pending slider preview is saved on direct unmount', (
    tester,
  ) async {
    final bloc = _bloc(settingsFile: settingsFile, outputsFile: outputsFile);
    addTearDown(bloc.close);
    await _load(bloc);
    await _pump(tester, bloc);

    final slider = find.byKey(const ValueKey<String>('thickness-slider'));
    final rect = tester.getRect(slider);
    final gesture = await tester.startGesture(rect.center);
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();

    final pending = bloc.settings.effectiveBars(bloc.outputs).single.thickness;
    expect(pending, isNot(32));
    // The 250ms debounce has not fired; the only way this value survives is
    // the saver flush on dispose.
    expect(
      BarSettings.decode(settingsFile.readAsStringSync()).barsDefined,
      isFalse,
    );

    await tester.pumpWidget(const SizedBox());
    await gesture.cancel();

    for (var attempt = 0; attempt < 50; attempt++) {
      final decoded = BarSettings.decode(settingsFile.readAsStringSync());
      if (decoded.barsDefined) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 10));
    }
    final decoded = BarSettings.decode(settingsFile.readAsStringSync());
    expect(decoded.barsDefined, isTrue);
    expect(decoded.bars.single.thickness, pending);
    expect(outputsFile.existsSync(), isFalse);
  });

  testWidgets('hidden ignores and discards the visible selection', (
    tester,
  ) async {
    final bloc = _bloc(settingsFile: settingsFile, outputsFile: outputsFile);
    addTearDown(bloc.close);
    await _load(bloc);
    await _pump(tester, bloc);

    final l10n = AppLocalizationsEn();
    await tester.tap(find.byKey(const ValueKey<String>('output-eDP-1')));
    await tester.pumpAndSettle();
    var decoded = BarSettings.decode(settingsFile.readAsStringSync());
    expect(decoded.bars.single.connectors, const <String>['HDMI-A-1']);
    expect(outputsFile.existsSync(), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('side-hidden')));
    await tester.pumpAndSettle();
    decoded = BarSettings.decode(settingsFile.readAsStringSync());
    expect(decoded.bars.single.side, SystemBarSide.hidden);
    expect(decoded.bars.single.connectors, isEmpty);
    expect(find.text(l10n.settingsHiddenNote), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('output-eDP-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('side-top')));
    await tester.pumpAndSettle();
    decoded = BarSettings.decode(settingsFile.readAsStringSync());
    final bar = decoded.bars.single;
    expect(bar.side, SystemBarSide.top);
    expect(bar.thickness, 32);
    expect(bar.connectors, isEmpty);
    expect(find.text(l10n.settingsHiddenNote), findsNothing);
    expect(find.text(l10n.settingsOutputAll), findsOneWidget);
    expect(outputsFile.existsSync(), isFalse);
  });
}

SettingsAppBloc _bloc({
  required File settingsFile,
  required File outputsFile,
  SettingsDocumentTransport? settingsSocket,
}) {
  return SettingsAppBloc(
    socket: settingsSocket ?? _NoBarSettingsTransport(),
    file: FileSettingsTransport(settingsFile, asyncLock: false),
    outputsSocket: _NoBarOutputsTransport(),
    outputsFile: FileOutputsTransport(outputsFile),
    layerShell: _FakeLayerShell(),
  );
}

Future<void> _load(SettingsAppBloc bloc) async {
  bloc.add(const SettingsAppLoadRequested());
  await bloc.stream.firstWhere((state) => state.loaded);
}

Future<void> _pump(WidgetTester tester, SettingsAppBloc bloc) {
  tester.view.physicalSize = const Size(980, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: TricksterLocalizationScope(
        locale: const Locale('en'),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => const SingleChildScrollView(
                  padding: EdgeInsets.all(24),
                  child: DisplaysPage(),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell() : super(channel: const MethodChannel('test/trickster'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[
    LayerOutput(name: 'eDP-1', width: 1920, height: 1080),
    LayerOutput(name: 'HDMI-A-1', width: 2560, height: 1440),
  ];
}

class _NoBarSettingsTransport implements SettingsDocumentTransport {
  @override
  Future<SettingsDocument> read() async =>
      throw const ControlSocketException('no bar');

  @override
  Future<SettingsDocument> write({
    required int expectedRevision,
    required String document,
  }) async => throw const ControlSocketException('no bar');
}

class _FailingSettingsTransport implements SettingsDocumentTransport {
  var writes = 0;
  final _document = SettingsDocument(
    revision: 1,
    json: const BarSettings().encode(),
  );

  @override
  Future<SettingsDocument> read() async => _document;

  @override
  Future<SettingsDocument> write({
    required int expectedRevision,
    required String document,
  }) async {
    writes += 1;
    throw FileSystemException('read-only file system', _document.json);
  }
}

class _NoBarOutputsTransport implements OutputsDocumentTransport {
  @override
  Future<String> read() async => throw const ControlSocketException('no bar');

  @override
  Future<String> write(String document) async =>
      throw const ControlSocketException('no bar');
}
