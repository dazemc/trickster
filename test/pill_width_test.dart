import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/battery.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/disk.dart';
import 'package:trickster/src/bar/keyboard_layout.dart';
import 'package:trickster/src/bar/media.dart';
import 'package:trickster/src/bar/network.dart';
import 'package:trickster/src/bar/opencode.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/battery.dart';
import 'package:trickster/src/services/disk.dart';
import 'package:trickster/src/services/keyboard_layout.dart';
import 'package:trickster/src/services/mpris.dart';
import 'package:trickster/src/services/network.dart';
import 'package:trickster/src/services/opencode.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/media_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';
import 'package:trickster/src/state/visualizer_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

import 'support/fake_bands.dart';
import 'support/fake_volume.dart';
import 'support/strip_harness.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

/// One pill above the overlay blocs every strip carries.
Widget _surface(Widget child) {
  return withOverlayBlocs(
    TricksterLocalizationScope(
      locale: const Locale('en', 'US'),
      child: Center(child: child),
    ),
  );
}

/// The pill's painted width. Every pill root is a [SystemBarCard]; the
/// tooltip and card padding are part of it, so this is the space the strip
/// actually allocates.
double _cardWidth(WidgetTester tester) {
  return tester.getSize(find.byType(SystemBarCard)).width;
}

NetworkSample _wifi({
  required String ssid,
  int rx = 1024,
  int tx = 512,
}) {
  return NetworkSample(
    interface: 'wlan0',
    medium: NetworkMedium.wifi,
    link: NetworkLink.up,
    adminUp: true,
    defaultRoute: true,
    status: NetworkStatus.online,
    source: NetworkSource.networkManager,
    ssid: ssid,
    signalPercent: 72,
    frequencyMhz: 5180,
    band: WifiBand.band5,
    rxBytesPerSecond: rx,
    txBytesPerSecond: tx,
    rxBytesTotal: 2048,
    txBytesTotal: 1024,
  );
}

Future<double> _networkWidth(
  WidgetTester tester,
  NetworkSample sample, {
  bool vertical = false,
}) async {
  await tester.pumpWidget(
    _surface(
      NetworkPill(accent: _accent, sample: sample, vertical: vertical),
    ),
  );
  return _cardWidth(tester);
}

Future<double> _batteryWidth(WidgetTester tester, int capacity) async {
  await tester.pumpWidget(
    _surface(
      BatteryPill(
        accent: _accent,
        status: BatteryStatus(capacity: capacity),
        onPressed: () {},
      ),
    ),
  );
  return _cardWidth(tester);
}

Future<Size> _clockSize(
  WidgetTester tester,
  DateTime now, {
  ClockFormat format = ClockFormat.hour24,
  bool showSeconds = false,
  bool showDate = true,
  ClockDateStyle dateStyle = ClockDateStyle.short,
}) async {
  final bloc = ClockBloc(now: () => now);
  await tester.pumpWidget(
    _surface(
      BlocProvider<ClockBloc>.value(
        value: bloc,
        child: ClockPill(
          accent: _accent,
          format: format,
          showSeconds: showSeconds,
          showDate: showDate,
          dateStyle: dateStyle,
        ),
      ),
    ),
  );
  final size = tester.getSize(find.byType(SystemBarCard));
  await tester.pumpWidget(const SizedBox());
  // Awaiting close inside a FakeAsync test body stalls; the call cancels the
  // cadence timer synchronously and the microtask queue finishes at teardown.
  unawaited(bloc.close());
  return size;
}

class _FakeMediaPlayerService extends MediaPlayerService {
  @override
  Future<void> start({bool paused = false}) async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> playPause() async {}

  @override
  Future<void> next() async {}

  @override
  Future<void> previous() async {}
}

MprisPlaybackState _playback({
  String title = 'Test Song',
  String artist = 'Test Artist',
  String album = 'Test Album',
}) {
  return MprisPlaybackState(
    serviceName: 'org.mpris.MediaPlayer2.fake',
    identity: 'Fake Player',
    title: title,
    artists: artist.isEmpty ? const <String>[] : <String>[artist],
    album: album,
    artUrl: '',
    length: const Duration(seconds: 180),
    position: const Duration(seconds: 42),
    observedAt: DateTime.fromMillisecondsSinceEpoch(0),
    status: MprisPlaybackStatus.playing,
    canGoNext: true,
    canGoPrevious: true,
    canPlay: true,
    canPause: true,
  );
}

/// Pumps the media pill in full mode and returns its width. When [volume] is
/// non-null the fake sink emits it so the readout paints.
Future<double> _mediaWidth(
  WidgetTester tester,
  MprisPlaybackState state, {
  double? volume,
  String? volumeLabel,
}) async {
  final media = MediaBloc(
    service: _FakeMediaPlayerService(),
    initial: state,
  );
  final settings = SettingsBloc();
  final visualizer = VisualizerBloc(analyzer: FakeBandAnalyzer());
  final sink = SinkVolumeBloc(volume: FakePipeWireVolume(emitOnStart: volume));
  sink.add(const SinkVolumeStarted());
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: <BlocProvider<dynamic>>[
        BlocProvider<MediaBloc>.value(value: media),
        BlocProvider<SettingsBloc>.value(value: settings),
        BlocProvider<VisualizerBloc>.value(value: visualizer),
        BlocProvider<SinkVolumeBloc>.value(value: sink),
      ],
      child: _surface(
        MediaPill(accent: _accent, mode: MediaMode.full),
      ),
    ),
  );
  for (
    var i = 0;
    i < 20 &&
        volume != null &&
        volumeLabel != null &&
        find.text(volumeLabel).evaluate().isEmpty;
    i++
  ) {
    await tester.pump();
  }
  if (volumeLabel != null) {
    expect(find.text(volumeLabel), findsOneWidget);
  }
  final width = _cardWidth(tester);
  await tester.pumpWidget(const SizedBox());
  unawaited(media.close());
  unawaited(settings.close());
  unawaited(visualizer.close());
  unawaited(sink.close());
  return width;
}

OpencodeUsage _usage({
  double rolling = 26,
  OpencodeSessionUsage? session,
}) {
  return OpencodeUsage(
    available: true,
    workspaceName: 'Default',
    rolling: OpencodeMeterUsage(percent: rolling),
    weekly: const OpencodeMeterUsage(percent: 40),
    monthly: const OpencodeMeterUsage(percent: 20),
    session: session,
  );
}

Future<double> _opencodeWidth(
  WidgetTester tester,
  OpencodeUsage usage, {
  bool vertical = false,
}) async {
  await tester.pumpWidget(
    _surface(
      OpencodePill(
        accent: _accent,
        usage: usage,
        vertical: vertical,
        onPressed: () {},
      ),
    ),
  );
  return _cardWidth(tester);
}

KeyboardLayoutState _layout(String active, List<String> names) {
  return KeyboardLayoutState(
    available: true,
    backend: 'hyprland',
    active: active,
    index: 0,
    names: names,
  );
}

Future<double> _keyboardWidth(
  WidgetTester tester,
  KeyboardLayoutState state,
) async {
  await tester.pumpWidget(
    _surface(KeyboardLayoutPill(accent: _accent, state: state)),
  );
  return _cardWidth(tester);
}

DiskSample _disk(int used, int total) {
  return DiskSample(
    path: '/',
    usedBytes: used,
    totalBytes: total,
    freeBytes: total - used,
  );
}

Future<double> _diskWidth(WidgetTester tester, DiskSample sample) async {
  await tester.pumpWidget(
    _surface(
      DiskPill(accent: _accent, sample: sample, vertical: true),
    ),
  );
  return _cardWidth(tester);
}

void main() {
  testWidgets('network keeps its width from a 1-char SSID to a long SSID', (
    tester,
  ) async {
    final short = await _networkWidth(tester, _wifi(ssid: 'a'));
    const longSsid = 'a very long network name that has to ellipsize visibly';
    final long = await _networkWidth(tester, _wifi(ssid: longSsid));

    expect(long, short);
    // The full identity survives outside the visible, ellipsized text.
    final tooltip = tester.widget<PillTooltip>(find.byType(PillTooltip));
    expect(tooltip.label, contains(longSsid));
    expect(find.text(longSsid), findsOneWidget);
    // The full value paints only in the ellipsized identity slot.
    expect(
      tester.widget<Text>(find.text(longSsid)).overflow,
      TextOverflow.ellipsis,
    );
  });

  testWidgets('network keeps its width from 0 B/s to the widest rate', (
    tester,
  ) async {
    final idle = await _networkWidth(tester, _wifi(ssid: 'home', rx: 0, tx: 0));
    final busy = await _networkWidth(
      tester,
      _wifi(ssid: 'home', rx: 1023 * 1024 * 1024, tx: 1023 * 1024 * 1024),
    );
    expect(busy, idle);
  });

  testWidgets('vertical network keeps its width across SSID and rates', (
    tester,
  ) async {
    final short = await _networkWidth(
      tester,
      _wifi(ssid: 'a', rx: 0, tx: 0),
      vertical: true,
    );
    final long = await _networkWidth(
      tester,
      _wifi(ssid: 'an extremely long network name', rx: 1023, tx: 1023),
      vertical: true,
    );
    expect(long, short);
  });

  testWidgets('battery keeps one width for 0%, 9%, 99%, and 100%', (
    tester,
  ) async {
    final widths = <double>[
      for (final capacity in <int>[0, 9, 99, 100])
        await _batteryWidth(tester, capacity),
    ];
    expect(widths.toSet(), hasLength(1));
  });

  testWidgets('clock keeps one width across 1- and 2-digit times', (
    tester,
  ) async {
    final oneDigit = await _clockSize(
      tester,
      DateTime(2024, 1, 1, 9, 5, 9),
      showSeconds: true,
    );
    final twoDigit = await _clockSize(
      tester,
      DateTime(2024, 1, 1, 18, 58, 59),
      showSeconds: true,
    );
    expect(twoDigit.width, oneDigit.width);
  });

  testWidgets('clock keeps one width across dates within a style', (
    tester,
  ) async {
    final early = await _clockSize(
      tester,
      DateTime(2024, 1, 5, 9, 41),
      dateStyle: ClockDateStyle.weekday,
    );
    final late = await _clockSize(
      tester,
      DateTime(2024, 9, 30, 9, 41),
      dateStyle: ClockDateStyle.weekday,
    );
    expect(late.width, early.width);
  });

  testWidgets('clock keeps its width while the time cross-fades', (
    tester,
  ) async {
    final bloc = ClockBloc(now: () => DateTime(2024, 1, 1, 9, 5));
    await tester.pumpWidget(
      _surface(
        BlocProvider<ClockBloc>.value(
          value: bloc,
          child: ClockPill(accent: _accent, format: ClockFormat.hour24),
        ),
      ),
    );
    final before = _cardWidth(tester);
    bloc.add(ClockTicked(DateTime(2024, 1, 1, 18, 58)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final during = _cardWidth(tester);
    await tester.pump(const Duration(seconds: 1));
    final after = _cardWidth(tester);
    await tester.pumpWidget(const SizedBox());
    unawaited(bloc.close());

    expect(during, before);
    expect(after, before);
  });

  testWidgets('media full mode keeps its width across title extremes', (
    tester,
  ) async {
    final short = await _mediaWidth(tester, _playback(title: 'A'));
    final long = await _mediaWidth(
      tester,
      _playback(
        title: 'A very long title that cannot fit in the reserved title cell',
        artist:
            'An equally long artist name that has to ellipsize in its cell',
      ),
    );
    expect(long, short);
  });

  testWidgets('media full mode keeps its width as the volume steps', (
    tester,
  ) async {
    final quiet = await _mediaWidth(
      tester,
      _playback(),
      volume: 0.01,
      volumeLabel: '1%',
    );
    final loud = await _mediaWidth(
      tester,
      _playback(),
      volume: 1.0,
      volumeLabel: '100%',
    );
    expect(loud, quiet);
  });

  testWidgets('media full mode reserves an empty artist slot consistently', (
    tester,
  ) async {
    final withArtist = await _mediaWidth(tester, _playback(artist: 'Artist'));
    final withoutArtist = await _mediaWidth(
      tester,
      _playback(artist: '', album: ''),
    );
    expect(withoutArtist, withArtist);
  });

  testWidgets('opencode keeps one width from 0% to 100%', (tester) async {
    final full = await _opencodeWidth(tester, _usage(rolling: 0));
    final empty = await _opencodeWidth(tester, _usage(rolling: 100));
    expect(empty, full);
  });

  testWidgets('opencode keeps one width across cost strings, cost right', (
    tester,
  ) async {
    final small = await _opencodeWidth(
      tester,
      _usage(session: const OpencodeSessionUsage(id: 's', cost: 0.0027)),
    );
    final large = await _opencodeWidth(
      tester,
      _usage(session: const OpencodeSessionUsage(id: 's', cost: 9999.99)),
    );
    expect(large, small);
    expect(
      find
          .ancestor(
            of: find.text('9999.99 USD'),
            matching: find.byType(Align),
          )
          .evaluate()
          .map((element) => (element.widget as Align).alignment),
      contains(Alignment.centerRight),
    );
  });

  testWidgets('vertical opencode keeps one width from 0% to 100%', (
    tester,
  ) async {
    final full = await _opencodeWidth(tester, _usage(rolling: 0), vertical: true);
    final empty = await _opencodeWidth(
      tester,
      _usage(rolling: 100),
      vertical: true,
    );
    expect(empty, full);
  });

  testWidgets('keyboard layout keeps its width across the configured set', (
    tester,
  ) async {
    final us = await _keyboardWidth(tester, _layout('US', ['us', 'ru']));
    final ru = await _keyboardWidth(tester, _layout('RU', ['us', 'ru']));
    expect(ru, us);
  });

  testWidgets('vertical meter keeps one width from 9% to 100%', (tester) async {
    final low = await _diskWidth(tester, _disk(9, 100));
    final full = await _diskWidth(tester, _disk(100, 100));
    expect(full, low);
  });
}
