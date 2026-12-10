import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/l10n/generated/app_localizations_en.dart';
import 'package:trickster/src/config/outputs_store.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/module_options.dart';
import 'package:trickster/src/settings/modules_bloc.dart';
import 'package:trickster/src/settings/pages/modules.dart';

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell()
    : super(channel: const MethodChannel('test/trickster-apps'));

  @override
  Future<List<LayerOutput>> outputs() async => const <LayerOutput>[];
}

const List<DesktopApp> _catalog = <DesktopApp>[
  DesktopApp(
    desktopId: 'firefox.desktop',
    name: 'Firefox',
    icon: '',
    wmClass: 'firefox',
  ),
  DesktopApp(
    desktopId: 'org.gnome.Nautilus.desktop',
    name: 'Files',
    icon: '',
    wmClass: 'org.gnome.Nautilus',
  ),
  DesktopApp(
    desktopId: 'code.desktop',
    name: 'Visual Studio Code',
    icon: '',
    wmClass: 'Code',
  ),
];

const AppPin _firefox = AppPin(
  desktopId: 'firefox.desktop',
  name: 'Firefox',
  icon: '',
  wmClass: 'firefox',
);
const AppPin _files = AppPin(
  desktopId: 'org.gnome.Nautilus.desktop',
  name: 'Files',
  icon: '',
  wmClass: 'org.gnome.Nautilus',
);
const AppPin _code = AppPin(
  desktopId: 'code.desktop',
  name: 'Visual Studio Code',
  icon: '',
  wmClass: 'Code',
);

Future<SettingsAppBloc> _bloc(File file) async {
  final directory = file.parent;
  final bloc = SettingsAppBloc(
    socket: SocketSettingsTransport(socketPath: '${directory.path}/no-bar.sock'),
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

Future<void> _pumpPanel(
  WidgetTester tester,
  SettingsAppBloc bloc, {
  Future<List<DesktopApp>> Function()? catalog,
}) async {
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
                        child: ModuleOptionsPanel(
                          module: 'apps',
                          appsCatalog: catalog ?? () async => _catalog,
                        ),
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

Finder _pageScrollable() {
  return find
      .descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Scrollable),
      )
      .first;
}

Future<void> _pumpModulesPage(
  WidgetTester tester,
  SettingsAppBloc bloc, {
  required Future<List<DesktopApp>> Function() catalog,
}) async {
  final modules = ModulesBloc(
    settings: bloc,
    availabilityProbe: () => const <ModuleAvailability>[],
  );
  addTearDown(modules.close);
  tester.view.physicalSize = const Size(900, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    BlocProvider.value(
      value: bloc,
      child: BlocProvider.value(
        value: modules,
        child: TricksterLocalizationScope(
          locale: const Locale('en'),
          child: MediaQuery(
            data: const MediaQueryData(size: Size(900, 600)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Overlay(
                initialEntries: [
                  OverlayEntry(
                    builder: (context) => SizedBox(
                      width: 900,
                      child: SingleChildScrollView(
                        child: ModulesPage(appsCatalog: catalog),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = _key(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

String _fieldText(WidgetTester tester, Finder field) {
  return tester
      .widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      )
      .controller
      .text;
}

void _expectNoException(WidgetTester tester) {
  expect(tester.takeException(), isNull);
}

List<String> _ids(SettingsAppBloc bloc) => [
  for (final pin in bloc.settings.apps.pins) pin.desktopId,
];

List<String> _persistedIds(File file) => [
  for (final pin in BarSettings.decode(file.readAsStringSync()).apps.pins)
    pin.desktopId,
];

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trickster-apps');
    file = File('${directory.path}/settings.json')
      ..writeAsStringSync(const BarSettings(revision: 2).encode());
  });

  tearDown(() => directory.delete(recursive: true));

  testWidgets('apps owns options and the panel lists pins with actions', (
    tester,
  ) async {
    expect(moduleHasOptions('apps'), isTrue);
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        apps: AppsOptions(pins: <AppPin>[_firefox, _files]),
      ).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    for (final pin in const <AppPin>[_firefox, _files]) {
      expect(_key('apps-pin-${pin.desktopId}'), findsOneWidget);
      expect(_key('apps-pin-up-${pin.desktopId}'), findsOneWidget);
      expect(_key('apps-pin-down-${pin.desktopId}'), findsOneWidget);
      expect(_key('apps-pin-remove-${pin.desktopId}'), findsOneWidget);
    }
    expect(_key('apps-search'), findsOneWidget);
    _expectNoException(tester);
  });

  testWidgets('the apps row gear opens the injected pin editor', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpModulesPage(tester, bloc, catalog: () async => _catalog);

    final gear = _key('module-options-apps');
    await tester.scrollUntilVisible(gear, 160, scrollable: _pageScrollable());
    await tester.pumpAndSettle();
    await tester.tap(gear);
    await tester.pumpAndSettle();

    expect(_key('module-options-panel-apps'), findsOneWidget);
    expect(_key('apps-search'), findsOneWidget);
    expect(_key('apps-candidate-firefox.desktop'), findsOneWidget);
    _expectNoException(tester);
  });

  testWidgets('adding an application appends a pin and clears the search', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    expect(_key('apps-candidate-firefox.desktop'), findsOneWidget);
    await tester.enterText(_key('apps-search'), 'fire');
    await tester.pumpAndSettle();
    expect(_key('apps-candidate-code.desktop'), findsNothing);

    await _tap(tester, 'apps-candidate-firefox.desktop');
    expect(_ids(bloc), <String>['firefox.desktop']);
    expect(bloc.settings.apps.pins.single.name, 'Firefox');
    expect(bloc.settings.apps.pins.single.wmClass, 'firefox');
    expect(_key('apps-pin-firefox.desktop'), findsOneWidget);
    expect(_key('apps-candidate-firefox.desktop'), findsNothing);
    expect(_fieldText(tester, _key('apps-search')), isEmpty);

    await _settle(tester);
    expect(_persistedIds(file), <String>['firefox.desktop']);
    _expectNoException(tester);
  });

  testWidgets('removing a pin deletes it and returns its candidate', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        apps: AppsOptions(pins: <AppPin>[_firefox, _files]),
      ).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    await _tap(tester, 'apps-pin-remove-firefox.desktop');
    expect(_ids(bloc), <String>['org.gnome.Nautilus.desktop']);
    expect(_key('apps-pin-firefox.desktop'), findsNothing);
    expect(_key('apps-candidate-firefox.desktop'), findsOneWidget);

    await _settle(tester);
    expect(_persistedIds(file), <String>['org.gnome.Nautilus.desktop']);
    _expectNoException(tester);
  });

  testWidgets('move buttons reorder pins and disable at the ends', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        apps: AppsOptions(pins: <AppPin>[_firefox, _files, _code]),
      ).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    // First row cannot move earlier; last row cannot move later.
    await _tap(tester, 'apps-pin-up-firefox.desktop');
    expect(_ids(bloc), <String>[
      'firefox.desktop',
      'org.gnome.Nautilus.desktop',
      'code.desktop',
    ]);
    await _tap(tester, 'apps-pin-down-code.desktop');
    expect(_ids(bloc), <String>[
      'firefox.desktop',
      'org.gnome.Nautilus.desktop',
      'code.desktop',
    ]);

    await _tap(tester, 'apps-pin-down-firefox.desktop');
    expect(_ids(bloc), <String>[
      'org.gnome.Nautilus.desktop',
      'firefox.desktop',
      'code.desktop',
    ]);
    await _tap(tester, 'apps-pin-up-code.desktop');
    expect(_ids(bloc), <String>[
      'org.gnome.Nautilus.desktop',
      'code.desktop',
      'firefox.desktop',
    ]);

    await _settle(tester);
    expect(_persistedIds(file), <String>[
      'org.gnome.Nautilus.desktop',
      'code.desktop',
      'firefox.desktop',
    ]);
    _expectNoException(tester);
  });

  testWidgets('search filters by name and desktop id, case-insensitively', (
    tester,
  ) async {
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    await tester.enterText(_key('apps-search'), 'FILES');
    await tester.pumpAndSettle();
    expect(_key('apps-candidate-org.gnome.Nautilus.desktop'), findsOneWidget);
    expect(_key('apps-candidate-firefox.desktop'), findsNothing);
    expect(_key('apps-candidate-code.desktop'), findsNothing);

    await tester.enterText(_key('apps-search'), 'CODE.DESKTOP');
    await tester.pumpAndSettle();
    expect(_key('apps-candidate-code.desktop'), findsOneWidget);
    expect(_key('apps-candidate-firefox.desktop'), findsNothing);
    expect(_key('apps-candidate-org.gnome.Nautilus.desktop'), findsNothing);
    _expectNoException(tester);
  });

  testWidgets('already pinned desktop ids are excluded from candidates', (
    tester,
  ) async {
    file.writeAsStringSync(
      const BarSettings(
        revision: 2,
        apps: AppsOptions(pins: <AppPin>[_firefox]),
      ).encode(),
    );
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    expect(_key('apps-pin-firefox.desktop'), findsOneWidget);
    expect(_key('apps-candidate-firefox.desktop'), findsNothing);
    expect(_key('apps-candidate-org.gnome.Nautilus.desktop'), findsOneWidget);
    expect(_key('apps-candidate-code.desktop'), findsOneWidget);
    _expectNoException(tester);
  });

  testWidgets('empty catalog and no-match states show captions', (
    tester,
  ) async {
    final l10n = AppLocalizationsEn();
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(
      tester,
      bloc,
      catalog: () async => const <DesktopApp>[],
    );

    expect(find.text(l10n.settingsAppsNoApplications), findsOneWidget);
    _expectNoException(tester);
  });

  testWidgets('a query with no match shows the no-match caption', (
    tester,
  ) async {
    final l10n = AppLocalizationsEn();
    final bloc = await _bloc(file);
    addTearDown(bloc.close);
    await _pumpPanel(tester, bloc);

    await tester.enterText(_key('apps-search'), 'zzz-no-such-app');
    await tester.pumpAndSettle();
    expect(find.text(l10n.settingsAppsNoMatches), findsOneWidget);
    _expectNoException(tester);
  });
}
