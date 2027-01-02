import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/module_options.dart';

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell()
    : super(channel: const MethodChannel('test/trickster-weather'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[];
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

Future<void> _pumpPanel(WidgetTester tester, SettingsAppBloc bloc) async {
  tester.view.physicalSize = const Size(640, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: TricksterLocalizationScope(
        locale: const Locale('en'),
        child: MediaQuery(
          data: const MediaQueryData(size: Size(640, 900)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (context) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 600,
                      child: SingleChildScrollView(
                        child: ModuleOptionsPanel(module: 'weather'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = _key(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await _settle(tester);
}

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trickster-weather');
    file = File('${directory.path}/settings.json')
      ..writeAsStringSync(const BarSettings(revision: 2).encode());
  });

  tearDown(() => directory.delete(recursive: true));

  test('weather is a known trailing module with typed options', () {
    expect(BarSettings.knownModules, contains('weather'));
    expect(defaultModuleZone('weather'), ModuleZone.trailing);
    expect(moduleHasOptions('weather'), isTrue);
    expect(const WeatherOptions().location, isNull);
    expect(const WeatherOptions().units, WeatherUnits.celsius);
    expect(const WeatherOptions().toJson(), isEmpty);
    expect(const WeatherOptions(location: 'Tokyo').toJson(), {
      'location': 'Tokyo',
    });
    expect(const WeatherOptions(units: WeatherUnits.fahrenheit).toJson(), {
      'units': 'fahrenheit',
    });
    expect(
      WeatherOptions.fromJson(const {
        'location': '  Tokyo  ',
        'units': 'fahrenheit',
      }),
      const WeatherOptions(location: 'Tokyo', units: WeatherUnits.fahrenheit),
    );
    expect(WeatherOptions.fromJson(const {'location': '   '}).location, isNull);
    expect(
      () => WeatherOptions.fromJson(<String, dynamic>{'units': 'kelvin'}),
      throwsFormatException,
    );
    expect(
      () => WeatherOptions.fromJson(<String, dynamic>{'location': 7}),
      throwsFormatException,
    );
    expect(
      () => BarSettings.decode('{"revision": 1, "weather": "Tokyo"}'),
      throwsFormatException,
    );
    expect(
      WeatherOptions(
        location: 'Tokyo',
        units: WeatherUnits.fahrenheit,
      ).copyWith(location: '  '),
      const WeatherOptions(units: WeatherUnits.fahrenheit),
    );
  });

  testWidgets('the weather options panel edits location, units, and resets', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    expect(_key('weather-location'), findsOneWidget);
    expect(_key('weather-units-celsius'), findsOneWidget);
    expect(_key('weather-units-fahrenheit'), findsOneWidget);
    expect(_key('reset-weather-location'), findsOneWidget);
    expect(_key('reset-weather-units'), findsOneWidget);
    final field = tester.widget<TextField>(_key('weather-location'));
    expect(field.decoration?.hintText, 'Auto (by IP)');

    await tester.enterText(_key('weather-location'), 'Tokyo');
    await _settle(tester);
    expect(bloc.settings.weather.location, 'Tokyo');
    var persisted = BarSettings.decode(file.readAsStringSync());
    expect(persisted.weather.location, 'Tokyo');
    expect(persisted.weather.units, WeatherUnits.celsius);

    await _tap(tester, 'weather-units-fahrenheit');
    expect(bloc.settings.weather.units, WeatherUnits.fahrenheit);
    persisted = BarSettings.decode(file.readAsStringSync());
    expect(persisted.weather.units, WeatherUnits.fahrenheit);
    final raw = persisted.toJson()['weather']! as Map<String, Object?>;
    expect(raw, {'location': 'Tokyo', 'units': 'fahrenheit'});

    await _tap(tester, 'reset-weather-units');
    expect(bloc.settings.weather.units, WeatherUnits.celsius);
    persisted = BarSettings.decode(file.readAsStringSync());
    expect(persisted.weather.units, WeatherUnits.celsius);

    await _tap(tester, 'reset-weather-location');
    expect(bloc.settings.weather.location, isNull);
    persisted = BarSettings.decode(file.readAsStringSync());
    expect(persisted.weather.location, isNull);
    expect(persisted.toJson()['weather'], <String, Object?>{});
  });
}
