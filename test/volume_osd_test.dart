import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/volume_osd.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';
import 'package:trickster/src/state/volume_osd_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

import 'support/fake_volume.dart';
import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));
const _session = VolumeOsdSession(
  viewId: 200,
  barViewId: 7,
  accent: _accent,
  side: SystemBarSide.top,
  thickness: 32,
);

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell() : super(channel: const MethodChannel('test/trickster/osd'));

  final List<int> opened = <int>[];
  final List<String> sides = <String>[];
  final List<int> shown = <int>[];
  final List<int> closed = <int>[];
  final Map<(int, String), int> _views = <(int, String), int>{};
  var nextViewId = 200;
  var failOpen = false;

  @override
  Future<int?> openVolumeOsdSurface({
    required int barViewId,
    required String side,
  }) async {
    opened.add(barViewId);
    sides.add(side);
    if (failOpen) {
      return null;
    }
    return _views.putIfAbsent((barViewId, side), () => nextViewId++);
  }

  @override
  Future<void> showVolumeOsdSurface({required int viewId}) async {
    shown.add(viewId);
  }

  @override
  Future<void> closeVolumeOsdSurface({required int viewId}) async {
    closed.add(viewId);
  }
}

class _ScriptedSinkVolume extends SinkVolumeBloc {
  _ScriptedSinkVolume() : super(volume: FakePipeWireVolume());

  void push(SinkVolumeState next) => emit(next);
}

VolumeOsdRequested _request({int barViewId = 7}) {
  return VolumeOsdRequested(
    barViewId: barViewId,
    accent: _accent,
    side: SystemBarSide.top,
    thickness: 32,
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Color? _fillColor(WidgetTester tester) {
  return tester
      .widget<ColoredBox>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('volume-osd-fill')),
          matching: find.byType(ColoredBox),
        ),
      )
      .color;
}

void main() {
  testWidgets('request opens, refreshes, and auto-hides one reused surface', (
    tester,
  ) async {
    final shell = _FakeLayerShell();
    final bloc = VolumeOsdBloc(
      layerShell: shell,
      autoHide: const Duration(milliseconds: 1500),
    );
    addTearDown(bloc.close);

    bloc.add(_request());
    await _settle(tester);
    expect(shell.opened, <int>[7]);
    expect(shell.sides, <String>['top']);
    expect(shell.shown, <int>[200]);
    expect(bloc.state.sessionForBar(7)?.viewId, 200);
    expect(bloc.state.isOsdView(200), isTrue);

    await tester.pump(const Duration(milliseconds: 1000));
    expect(bloc.state.isOpen, isTrue);

    bloc.add(_request());
    await _settle(tester);
    expect(shell.opened, <int>[
      7,
    ], reason: 'a refresh updates the existing session instead of reopening');
    expect(shell.shown, <int>[200]);

    await tester.pump(const Duration(milliseconds: 1000));
    expect(
      bloc.state.isOpen,
      isTrue,
      reason: 'the refresh restarted the auto-hide timer',
    );

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(bloc.state.isOpen, isFalse);
    expect(shell.closed, <int>[200]);
    expect(
      bloc.state.isOsdView(200),
      isTrue,
      reason: 'a hidden OSD surface stays retained for the next change',
    );

    bloc.add(_request());
    await _settle(tester);
    expect(bloc.state.sessionForBar(7)?.viewId, 200);
    expect(shell.shown, <int>[200, 200]);
  });

  test(
    'separate bar views own independent sessions and close together',
    () async {
      final shell = _FakeLayerShell();
      final bloc = VolumeOsdBloc(layerShell: shell);
      addTearDown(bloc.close);

      bloc.add(_request(barViewId: 7));
      bloc.add(_request(barViewId: 8));
      await pumpEventQueue();
      final viewA = bloc.state.sessionForBar(7)!.viewId;
      final viewB = bloc.state.sessionForBar(8)!.viewId;
      expect(viewA, isNot(viewB));
      expect(bloc.state.osdViewIds, <int>{viewA, viewB});

      bloc.add(const VolumeOsdDismissed(barViewId: 7));
      await pumpEventQueue();
      expect(bloc.state.sessionForBar(7), isNull);
      expect(bloc.state.sessionForBar(8)?.viewId, viewB);
      expect(shell.closed, <int>[viewA]);

      await bloc.close();
      expect(shell.closed, <int>[viewA, viewB]);
    },
  );

  test('a refused surface open stays closed without throwing', () async {
    final shell = _FakeLayerShell()..failOpen = true;
    final bloc = VolumeOsdBloc(layerShell: shell);
    addTearDown(bloc.close);

    bloc.add(_request());
    await pumpEventQueue();
    expect(bloc.state.isOpen, isFalse);
    expect(shell.shown, isEmpty);
  });

  test('retaining views drops lost sessions and stale OSD ownership', () async {
    final shell = _FakeLayerShell();
    final bloc = VolumeOsdBloc(layerShell: shell);
    addTearDown(bloc.close);
    bloc.add(_request());
    await pumpEventQueue();
    expect(bloc.state.isOsdView(200), isTrue);

    bloc.add(const VolumeOsdViewsRetained(<int>{999}));
    await pumpEventQueue();
    expect(bloc.state.sessions, isEmpty);
    expect(bloc.state.osdViewIds, isEmpty);
  });

  test('state JSON keeps view ownership and open session metadata', () {
    final state = VolumeOsdState(
      sessions: const <int, VolumeOsdSession>{7: _session},
      osdViewIds: const <int>{200, 100},
    );
    final json = state.toJson();
    expect(json['osd_views'], <int>[100, 200]);
    expect((json['open']! as List<Object?>), hasLength(1));

    final decoded = VolumeOsdState.fromJson(Map<String, dynamic>.from(json));
    expect(decoded.osdViewIds, <int>{100, 200});
    expect(decoded.sessions, isEmpty);
    expect(() => VolumeOsdState.fromJson('nope'), throwsFormatException);
  });

  testWidgets(
    'listener ignores startup, first reading, and active-only changes, then '
    'shows on volume or mute changes and obeys the toggle',
    (tester) async {
      final shell = _FakeLayerShell();
      final osd = VolumeOsdBloc(layerShell: shell);
      final volume = _ScriptedSinkVolume();
      addTearDown(osd.close);
      addTearDown(volume.close);
      var enabled = true;
      late StateSetter setEnabled;

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SinkVolumeBloc>.value(value: volume),
            BlocProvider<VolumeOsdBloc>.value(value: osd),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: StatefulBuilder(
              builder: (context, setState) {
                setEnabled = setState;
                return VolumeOsdListener(
                  barViewId: 7,
                  accent: _accent,
                  side: SystemBarSide.top,
                  thickness: 32,
                  enabled: enabled,
                  child: const Text('strip'),
                );
              },
            ),
          ),
        ),
      );

      volume.push(volume.state.copyWith(active: true));
      await _settle(tester);
      expect(osd.state.isOpen, isFalse, reason: 'startup activation is silent');

      volume.push(
        volume.state.copyWith(hasReading: true, volume: 0.4, muted: false),
      );
      await _settle(tester);
      expect(
        osd.state.isOpen,
        isFalse,
        reason: 'the first reading is a baseline',
      );

      volume.push(volume.state.copyWith(muted: true));
      await _settle(tester);
      expect(osd.state.isOpen, isTrue);
      expect(shell.opened, <int>[7]);
      expect(shell.shown, <int>[200]);

      volume.push(volume.state.copyWith(volume: 0.6));
      await _settle(tester);
      expect(osd.state.sessionForBar(7)?.viewId, 200);
      expect(shell.opened, <int>[
        7,
      ], reason: 'a repeated change refreshes the same retained surface');

      volume.push(volume.state.copyWith(volume: 0.6));
      await _settle(tester);
      expect(shell.opened, <int>[7], reason: 'an unchanged sample is ignored');

      setEnabled(() => enabled = false);
      await _settle(tester);
      expect(osd.state.isOpen, isFalse);
      expect(shell.closed, <int>[200]);

      volume.push(volume.state.copyWith(volume: 0.8));
      await _settle(tester);
      expect(osd.state.isOpen, isFalse, reason: 'the toggle disables the OSD');

      setEnabled(() => enabled = true);
      await _settle(tester);
      volume.push(volume.state.copyWith(volume: 0.9));
      await _settle(tester);
      expect(osd.state.isOpen, isTrue);
      expect(osd.state.sessionForBar(7)?.viewId, 200);
      expect(shell.shown, <int>[200, 200]);
    },
  );

  testWidgets('the strip wires sink changes into the OSD and respects the '
      'media.volume_osd option', (tester) async {
    Future<void> expectStrip(VolumeOsdBloc Function() osd, bool shows) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      final fake = FakePipeWireVolume();
      await pumpBarHarness(
        tester,
        settings: BarSettings(media: MediaOptions(volumeOsd: shows)),
        volumeBuilder: () =>
            SinkVolumeBloc(volume: fake)..add(const SinkVolumeStarted()),
      );
      final bloc = osd();
      fake.emit(0.4);
      await tester.pump();
      await tester.pump();
      expect(bloc.state.isOpen, isFalse, reason: 'first reading is ignored');
      fake.emit(0.7);
      await tester.pump();
      await tester.pump();
      expect(bloc.state.isOpen, shows);
    }

    late VolumeOsdBloc osd;
    await expectStrip(() {
      osd = tester
          .element(find.byType(TricksterBarStrip))
          .read<VolumeOsdBloc>();
      return osd;
    }, true);
    expect(osd.state.sessionForBar(0)?.viewId, 2);

    await expectStrip(() {
      osd = tester
          .element(find.byType(TricksterBarStrip))
          .read<VolumeOsdBloc>();
      return osd;
    }, false);
    expect(osd.state.isOpen, isFalse);
  });

  testWidgets(
    'surface renders the level, muted state, bottom-centered layout, and '
    'ignores pointer input',
    (tester) async {
      final volume = _ScriptedSinkVolume();
      addTearDown(volume.close);
      volume.push(
        const SinkVolumeState(
          volume: 0.5,
          muted: false,
          active: true,
          hasReading: true,
        ),
      );

      Future<void> pumpSurface(Size size) {
        return tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider(
                create: (_) => SettingsBloc(
                  const BarSettings(
                    appearance: AppearanceOptions(blur: true, popupOpacity: 0),
                  ),
                ),
              ),
              BlocProvider(
                create: (_) =>
                    CapabilitiesBloc(initial: const Capabilities(blur: true)),
              ),
              BlocProvider<SinkVolumeBloc>.value(value: volume),
            ],
            child: TricksterLocalizationScope(
              locale: const Locale('en', 'US'),
              child: MediaQuery(
                data: MediaQueryData(size: size),
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: const VolumeOsdSurface(session: _session),
                ),
              ),
            ),
          ),
        );
      }

      await pumpSurface(const Size(800, 600));
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('volume-osd-panel')),
        findsOneWidget,
      );
      final decoration =
          tester
                  .widget<DecoratedBox>(
                    find.byKey(const ValueKey<String>('volume-osd-panel')),
                  )
                  .decoration
              as BoxDecoration;
      final panelGradient = decoration.gradient! as LinearGradient;
      expect(panelGradient.colors[0].a, closeTo(0.30, 1e-3));
      expect(panelGradient.colors[1].a, closeTo(0.26, 1e-3));
      expect(find.text('50%'), findsOneWidget);
      expect(find.byIcon(LucideIcons.volume1), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('volume-osd-muted')),
        findsNothing,
      );
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey<String>('volume-osd-fill')),
      );
      expect(fill.widthFactor, closeTo(0.5, 0.0001));
      expect(_fillColor(tester), _accent.color);

      final icon = tester.widget<Icon>(
        find.byKey(const ValueKey<String>('volume-osd-icon')),
      );
      expect(icon.color, _accent.color);
      final value = tester.widget<Text>(
        find.byKey(const ValueKey<String>('volume-osd-value')),
      );
      expect(value.style!.color, _accent.color);

      final panel = tester.getRect(
        find.byKey(const ValueKey<String>('volume-osd-panel')),
      );
      expect(panel.center.dx, closeTo(400, 0.5));
      expect(600 - panel.bottom, closeTo(VolumeOsdLayout.bottomGap, 0.5));
      expect(panel.width, 260);

      final iconRect = tester.getRect(
        find.byKey(const ValueKey<String>('volume-osd-icon')),
      );
      final valueRect = tester.getRect(
        find.byKey(const ValueKey<String>('volume-osd-value')),
      );
      final trackRect = tester.getRect(
        find.byKey(const ValueKey<String>('volume-osd-track')),
      );
      expect(iconRect.center.dx, closeTo(panel.center.dx, 0.5));
      expect(valueRect.center.dx, closeTo(panel.center.dx, 0.5));
      expect(trackRect.center.dx, closeTo(panel.center.dx, 0.5));
      expect(trackRect.width, closeTo(panel.width - 32, 0.5));
      expect(iconRect.top, lessThan(valueRect.top));
      expect(valueRect.bottom, lessThan(trackRect.top));

      final surface = find.byType(VolumeOsdSurface);
      final ignore = tester.widget<IgnorePointer>(
        find.descendant(of: surface, matching: find.byType(IgnorePointer)),
      );
      expect(ignore.ignoring, isTrue);
      expect(
        find.descendant(of: surface, matching: find.byType(Focus)),
        findsNothing,
        reason: 'the OSD never requests keyboard focus',
      );

      volume.push(
        const SinkVolumeState(
          volume: 0.5,
          muted: true,
          active: true,
          hasReading: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('volume-osd-muted')),
        findsOneWidget,
      );
      expect(find.text('Muted'), findsOneWidget);
      expect(find.byIcon(LucideIcons.volumeX), findsOneWidget);
      expect(
        tester
            .widget<Icon>(find.byKey(const ValueKey<String>('volume-osd-icon')))
            .color,
        _accent.color,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('volume-osd-value')),
            )
            .style
            ?.color,
        _accent.color,
      );
      final mutedLabel = tester.widget<Text>(
        find.byKey(const ValueKey<String>('volume-osd-muted')),
      );
      expect(mutedLabel.style?.color, _accent.color);
      expect(
        tester
            .getRect(find.byKey(const ValueKey<String>('volume-osd-muted')))
            .center
            .dx,
        closeTo(panel.center.dx, 0.5),
      );
      final mutedFill = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey<String>('volume-osd-fill')),
      );
      expect(mutedFill.widthFactor, 0);
      expect(_fillColor(tester), _accent.color);
    },
  );
}
