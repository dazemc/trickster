import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/media.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/mpris.dart';
import 'package:trickster/src/state/media_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';
import 'package:trickster/src/state/visualizer_bloc.dart';
import 'package:trickster/src/state/volume_slider_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/icons.dart';

import 'support/fake_bands.dart';
import 'support/fake_volume.dart';
import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

final _epoch = DateTime.fromMillisecondsSinceEpoch(0);

class _FakeMediaPlayerService extends MediaPlayerService {
  final calls = <String>[];

  @override
  Future<void> start({bool paused = false}) async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> playPause() async => calls.add('playPause');

  @override
  Future<void> next() async => calls.add('next');

  @override
  Future<void> previous() async => calls.add('previous');
}

MprisPlaybackState _state({
  MprisPlaybackStatus status = MprisPlaybackStatus.playing,
  bool canGoNext = true,
  bool canGoPrevious = true,
}) {
  return MprisPlaybackState(
    serviceName: 'org.mpris.MediaPlayer2.fake',
    identity: 'Fake Player',
    title: 'Test Song',
    artists: const <String>['Test Artist'],
    album: 'Test Album',
    artUrl: '',
    length: const Duration(seconds: 180),
    position: const Duration(seconds: 42),
    observedAt: _epoch,
    status: status,
    canGoNext: canGoNext,
    canGoPrevious: canGoPrevious,
    canPlay: true,
    canPause: true,
  );
}

Future<void> _pump(
  WidgetTester tester,
  MprisPlaybackState state,
  _FakeMediaPlayerService service, {
  bool vertical = false,
  MediaMode mode = MediaMode.semi,
  int bars = MediaOptions.defaultBars,
  double volumeStep = MediaOptions.defaultVolumeStep / 100,
  FakeBandAnalyzer? analyzer,
  FakePipeWireVolume? volume,
  VolumeSliderBloc? slider,
  SettingsBloc? settings,
  bool disableAnimations = false,
}) async {
  final bloc = MediaBloc(service: service, initial: state);
  addTearDown(bloc.close);
  // The pill persists its mode cycle through the settings bloc, drives the
  // visualizer through its own, and paints the sink readout from the volume
  // bloc; _pump owns whichever instances it uses.
  final settingsBloc = settings ?? SettingsBloc();
  addTearDown(settingsBloc.close);
  final visualizer = VisualizerBloc(analyzer: analyzer ?? FakeBandAnalyzer());
  addTearDown(visualizer.close);
  final volumeBloc = SinkVolumeBloc(volume: volume ?? FakePipeWireVolume())
    ..add(const SinkVolumeStarted());
  addTearDown(volumeBloc.close);
  final sliderBloc = slider ?? VolumeSliderBloc(layerShell: SilentLayerShell());
  addTearDown(sliderBloc.close);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<MediaBloc>.value(value: bloc),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
        BlocProvider<VisualizerBloc>.value(value: visualizer),
        BlocProvider<SinkVolumeBloc>.value(value: volumeBloc),
        BlocProvider<VolumeSliderBloc>.value(value: sliderBloc),
      ],
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: disableAnimations),
            child: Center(
              child: MediaPill(
                accent: _accent,
                mode: mode,
                bars: bars,
                volumeStep: volumeStep,
                vertical: vertical,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Pumps until [ready], so the test never guesses how many frames the
/// post-frame dispatch and the bloc's async start/stop chain need.
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 30 && !ready(); i++) {
    await tester.pump();
  }
  expect(ready(), isTrue);
}

/// The mark's painter, read back to pin what the bars paint.
EqualizerPainter _equalizerPainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byKey(MediaPill.equalizerKey),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as EqualizerPainter;
}

/// Right-clicks the pill: the card-level cycle, wherever the pointer is.
Future<void> _cycle(WidgetTester tester) async {
  await tester.tap(
    find.byType(SystemBarCard).first,
    buttons: kSecondaryMouseButton,
  );
  await tester.pump();
}

void main() {
  testWidgets('vertical shows only the controls', (tester) async {
    final service = _FakeMediaPlayerService();
    await _pump(tester, _state(), service, vertical: true);

    expect(find.text('Test Song'), findsNothing);
    expect(find.bySemanticsLabel('Previous track'), findsOneWidget);
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
  });

  testWidgets('full mode shows the text beside the equalizer and keys', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    await _pump(tester, _state(), service, mode: MediaMode.full);

    expect(find.text('Test Song'), findsOneWidget);
    expect(find.text('Test Artist'), findsOneWidget);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.bySemanticsLabel('Previous track'), findsOneWidget);
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Next track'));
    await tester.pump();
    expect(service.calls, <String>['next']);
  });

  testWidgets('paused playback shows play and drives the player', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    await _pump(tester, _state(status: MprisPlaybackStatus.paused), service);

    expect(find.bySemanticsLabel('Pause'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(service.calls, <String>['playPause']);
  });

  testWidgets('the configured mode sets what shows without a tap', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    await _pump(tester, _state(), service, mode: MediaMode.full);
    expect(find.text('Test Song'), findsOneWidget);
    expect(find.text('Test Artist'), findsOneWidget);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);

    await _pump(tester, _state(), service, mode: MediaMode.semi);
    expect(find.text('Test Song'), findsNothing);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);

    await _pump(tester, _state(), service, mode: MediaMode.compact);
    expect(find.text('Test Song'), findsNothing);
    expect(find.byKey(MediaPill.equalizerKey), findsNothing);
    expect(find.byIcon(LucideIcons.music), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
  });

  testWidgets('right-clicking cycles the modes and saves the choice', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final saved = <MediaMode>[];
    final settings = SettingsBloc(
      const BarSettings(),
      (next) async => saved.add(next.media.mode),
    );
    await _pump(
      tester,
      _state(),
      service,
      mode: MediaMode.semi,
      settings: settings,
    );
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.text('Test Song'), findsNothing);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);

    // semi -> compact: the keys alone remain.
    await _cycle(tester);
    expect(find.byKey(MediaPill.equalizerKey), findsNothing);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
    expect(settings.state.media.mode, MediaMode.compact);

    // compact -> full: keys, equalizer, and text together.
    await _cycle(tester);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.text('Test Song'), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
    expect(settings.state.media.mode, MediaMode.full);

    // full -> semi: the text drops again.
    await _cycle(tester);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(find.text('Test Song'), findsNothing);
    expect(settings.state.media.mode, MediaMode.semi);
    expect(saved, [MediaMode.compact, MediaMode.full, MediaMode.semi]);
  });

  testWidgets('the capture follows the visualizer through the mode cycle', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer();
    await _pump(tester, _state(), service, analyzer: analyzer);
    await _until(tester, () => analyzer.starts.length == 1);

    // semi -> compact: the equalizer hides, so the monitor closes.
    await _cycle(tester);
    await _until(tester, () => analyzer.stops.isNotEmpty);

    // compact -> full: it shows again and the monitor reopens.
    await _cycle(tester);
    await _until(tester, () => analyzer.starts.length == 2);
  });

  test('equalizer levels fold bands into bars', () {
    expect(equalizerLevels(const <double>[]), const <double>[0, 0, 0, 0]);
    expect(
      equalizerLevels(const <double>[1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
      <double>[1, 0, 0, 0],
    );
    expect(equalizerLevels(const <double>[0, 0.6, 0, 0.9, 0.9, 0.9]), <double>[
      0,
      0.3,
      0.9,
      0.9,
    ]);
  });

  test('the mark width follows the bar count', () {
    expect(equalizerMarkWidth(4), closeTo(16, 0.001));
    expect(equalizerMarkWidth(8), greaterThan(equalizerMarkWidth(4)));
  });

  testWidgets('the equalizer paints the configured bar count', (tester) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer();
    await _pump(
      tester,
      _state(),
      service,
      analyzer: analyzer,
      mode: MediaMode.full,
      bars: 8,
    );
    await _until(tester, () => analyzer.starts.length == 1);

    analyzer.emit(List<double>.filled(12, 0.5));
    await _until(tester, () => _equalizerPainter(tester).levels.first > 0.4);

    final painter = _equalizerPainter(tester);
    expect(painter.levels, hasLength(8));
    expect(painter.levels, everyElement(closeTo(0.5, 0.001)));
  });

  testWidgets('the equalizer paints the analyzer levels', (tester) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer();
    await _pump(
      tester,
      _state(),
      service,
      analyzer: analyzer,
      mode: MediaMode.full,
    );
    await _until(tester, () => analyzer.starts.length == 1);

    analyzer.emit(const <double>[1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    await _until(tester, () => _equalizerPainter(tester).levels.first > 0.9);

    final painter = _equalizerPainter(tester);
    expect(painter.levels, hasLength(4));
    expect(painter.levels.first, closeTo(1, 0.001));
    expect(painter.levels[1], closeTo(0, 0.001));
  });

  testWidgets('reduced motion rests the bars', (tester) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer();
    await _pump(
      tester,
      _state(),
      service,
      analyzer: analyzer,
      mode: MediaMode.full,
      disableAnimations: true,
    );
    await _until(tester, () => analyzer.starts.length == 1);

    analyzer.emit(const <double>[1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]);
    await tester.pump();
    await tester.pump();

    expect(_equalizerPainter(tester).levels, everyElement(0));
  });

  testWidgets('reduced motion zeroes control transitions', (tester) async {
    final service = _FakeMediaPlayerService();
    await _pump(
      tester,
      _state(),
      service,
      mode: MediaMode.full,
      disableAnimations: true,
    );

    final next = find.descendant(
      of: find.bySemanticsLabel('Next track'),
      matching: find.byType(AnimatedContainer),
    );
    expect(tester.widget<AnimatedContainer>(next).duration, Duration.zero);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(next));
    await tester.pump();

    final painted = tester.widget<DecoratedBox>(
      find.descendant(of: next, matching: find.byType(DecoratedBox)).first,
    );
    expect(
      (painted.decoration as BoxDecoration).color,
      _accent.color.withValues(alpha: 0.18),
    );
  });

  testWidgets('an unavailable capture keeps the static rest', (tester) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer(startResult: false);
    await _pump(
      tester,
      _state(),
      service,
      analyzer: analyzer,
      mode: MediaMode.full,
    );
    await _until(tester, () => analyzer.starts.isNotEmpty);

    expect(_equalizerPainter(tester).levels, everyElement(0));
  });

  test('the volume label rounds to whole percent', () {
    expect(formatVolumeLabel(0.58), '58%');
    expect(formatVolumeLabel(0), '0%');
    expect(formatVolumeLabel(1), '100%');
  });

  test('volume glyphs follow the level', () {
    expect(volumeGlyphFor(0.1), LucideIcons.volume);
    expect(volumeGlyphFor(0.5), LucideIcons.volume1);
    expect(volumeGlyphFor(0.9), LucideIcons.volume2);
    expect(volumeGlyphFor(0.9, muted: true), LucideIcons.volumeX);
  });

  testWidgets('the pill paints the glyph that matches the level', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);

    volume.emit(0.1);
    await _until(
      tester,
      () => find
          .byWidgetPredicate(
            (widget) => widget is Icon && widget.icon == LucideIcons.volume,
          )
          .evaluate()
          .isNotEmpty,
    );

    volume.emit(0.9);
    await _until(
      tester,
      () => find
          .byWidgetPredicate(
            (widget) => widget is Icon && widget.icon == LucideIcons.volume2,
          )
          .evaluate()
          .isNotEmpty,
    );
  });

  testWidgets('the pill paints the sink volume readout', (tester) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);
    expect(find.text('58%'), findsNothing);

    volume.emit(0.58);
    await _until(tester, () => find.text('58%').evaluate().isNotEmpty);
    expect(find.text('58%'), findsOneWidget);

    // A later reading repaints the readout.
    volume.emit(0.31);
    await _until(tester, () => find.text('31%').evaluate().isNotEmpty);
    expect(find.text('58%'), findsNothing);
  });

  testWidgets('vertical strips stay keys-only', (tester) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, vertical: true, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);

    volume.emit(0.58);
    await tester.pump();
    await tester.pump();

    expect(find.text('58%'), findsNothing);
  });

  testWidgets('a muted sink paints the readout in the accent color', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);

    volume.emit(0.58, muted: true);
    await _until(tester, () => find.text('58%').evaluate().isNotEmpty);

    final text = tester.widget<Text>(find.text('58%'));
    expect(text.style?.color, _accent.color);
    final glyph = tester.widget<Icon>(
      find.byWidgetPredicate(
        (widget) => widget is Icon && widget.icon == LucideIcons.volumeX,
      ),
    );
    expect(glyph.color, _accent.color);
  });

  test('scrolling steps the level and clamps', () {
    expect(volumeAfterScroll(0.5, 0.05), closeTo(0.55, 0.0001));
    expect(volumeAfterScroll(0.5, -0.05), closeTo(0.45, 0.0001));
    expect(volumeAfterScroll(0.98, 0.05), 1.0);
    expect(volumeAfterScroll(0.02, -0.05), 0.0);
  });

  testWidgets('scrolling the readout steps the sink', (tester) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);
    volume.emit(0.5);
    await _until(tester, () => find.text('50%').evaluate().isNotEmpty);

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(MediaPill.volumeKey));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -40)));
    await tester.pump();
    expect(volume.sets, hasLength(1));
    expect(volume.sets.single, closeTo(0.55, 0.0001));

    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 40)));
    await tester.pump();
    expect(volume.sets, hasLength(2));
    expect(volume.sets.last, closeTo(0.5, 0.0001));
  });

  testWidgets('the scroll step follows the configured size', (tester) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume, volumeStep: 0.1);
    await _until(tester, () => volume.starts.isNotEmpty);
    volume.emit(0.5);
    await _until(tester, () => find.text('50%').evaluate().isNotEmpty);

    final pointer = TestPointer(3, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(MediaPill.volumeKey));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -40)));
    await tester.pump();

    expect(volume.sets.single, closeTo(0.6, 0.0001));
  });

  testWidgets('tapping the readout opens the volume slider', (tester) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    final slider = VolumeSliderBloc(layerShell: SilentLayerShell());
    await _pump(tester, _state(), service, volume: volume, slider: slider);
    await _until(tester, () => volume.starts.isNotEmpty);
    volume.emit(0.5);
    await _until(tester, () => find.text('50%').evaluate().isNotEmpty);

    await tester.tap(find.byKey(MediaPill.volumeKey));
    await _until(tester, () => slider.state.isOpen);
  });

  testWidgets('scrolling elsewhere on the pill leaves the sink alone', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final volume = FakePipeWireVolume();
    await _pump(tester, _state(), service, volume: volume);
    await _until(tester, () => volume.starts.isNotEmpty);
    volume.emit(0.5);
    await _until(tester, () => find.text('50%').evaluate().isNotEmpty);

    final pointer = TestPointer(2, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(MediaPill.equalizerKey));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -40)));
    await tester.pump();

    expect(volume.sets, isEmpty);
  });

  testWidgets('unavailable capabilities absorb taps without collapsing', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    await _pump(tester, _state(canGoNext: false), service);

    await tester.tap(find.bySemanticsLabel('Next track'));
    await tester.pump();
    expect(service.calls, isEmpty);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
  });

  testWidgets('idle pill shows idle text, disabled controls, and live volume', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final analyzer = FakeBandAnalyzer();
    final volume = FakePipeWireVolume();
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      MprisPlaybackState.unavailable(),
      service,
      mode: MediaMode.full,
      analyzer: analyzer,
      volume: volume,
    );
    await _until(tester, () => volume.starts.isNotEmpty);

    expect(find.text('Nothing playing'), findsOneWidget);
    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    expect(analyzer.starts, isEmpty);

    final tooltip = tester.widget<PillTooltip>(find.byType(PillTooltip));
    expect(tooltip.label, 'Nothing playing');
    final pill = tester.getSemantics(find.bySemanticsLabel('Media controls'));
    expect(pill.value, 'Nothing playing');
    for (final label in ['Previous track', 'Play', 'Next track']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node.flagsCollection.isEnabled,
        ui.Tristate.isFalse,
        reason: label,
      );
    }

    volume.emit(0.42);
    await _until(tester, () => find.text('42%').evaluate().isNotEmpty);
    expect(find.text('42%'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.tap(find.bySemanticsLabel('Next track'));
    await tester.pump();
    expect(service.calls, isEmpty);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('idle pill still cycles modes on right click', (tester) async {
    final service = _FakeMediaPlayerService();
    final saved = <MediaMode>[];
    final settings = SettingsBloc(
      const BarSettings(),
      (next) async => saved.add(next.media.mode),
    );
    await _pump(
      tester,
      MprisPlaybackState.unavailable(),
      service,
      mode: MediaMode.semi,
      settings: settings,
    );

    expect(find.byKey(MediaPill.equalizerKey), findsOneWidget);
    await _cycle(tester);
    expect(find.byKey(MediaPill.equalizerKey), findsNothing);
    expect(find.byIcon(LucideIcons.music), findsOneWidget);
    expect(settings.state.media.mode, MediaMode.compact);

    await _cycle(tester);
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(settings.state.media.mode, MediaMode.full);
    expect(saved, [MediaMode.compact, MediaMode.full]);
  });

  testWidgets('idle vertical pill shows disabled controls and idle tooltip', (
    tester,
  ) async {
    final service = _FakeMediaPlayerService();
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      MprisPlaybackState.unavailable(),
      service,
      vertical: true,
    );

    expect(find.text('Nothing playing'), findsNothing);
    expect(find.bySemanticsLabel('Previous track'), findsOneWidget);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    expect(find.bySemanticsLabel('Next track'), findsOneWidget);
    final tooltip = tester.widget<PillTooltip>(find.byType(PillTooltip));
    expect(tooltip.label, 'Nothing playing');
    final node = tester.getSemantics(find.bySemanticsLabel('Play'));
    expect(node.flagsCollection.isEnabled, ui.Tristate.isFalse);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(service.calls, isEmpty);
    semantics.dispose();
  });

  testWidgets('bar hides media while unavailable and auto-hide is on', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['media']),
      settle: const Duration(milliseconds: 500),
    );

    expect(find.byType(MediaPill), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bar keeps media visible in idle state when auto-hide is off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['media'],
        media: MediaOptions(mode: MediaMode.full, autoHide: false),
      ),
      settle: const Duration(milliseconds: 500),
    );

    expect(find.byType(MediaPill), findsOneWidget);
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
