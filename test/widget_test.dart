import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/apps.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/brightness.dart';
import 'package:trickster/src/bar/clock.dart';
import 'package:trickster/src/bar/cpu.dart';
import 'package:trickster/src/bar/disk.dart';
import 'package:trickster/src/bar/gpu.dart';
import 'package:trickster/src/bar/keyboard_layout.dart';
import 'package:trickster/src/bar/meter.dart';
import 'package:trickster/src/bar/network.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/ram.dart';
import 'package:trickster/src/bar/temperature.dart';
import 'package:trickster/src/bar/vram.dart';
import 'package:trickster/src/bar/workspaces.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/brightness.dart';
import 'package:trickster/src/services/disk.dart';
import 'package:trickster/src/services/gpu.dart';
import 'package:trickster/src/services/keyboard_layout.dart';
import 'package:trickster/src/services/network.dart';
import 'package:trickster/src/services/ram.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/temperature.dart';
import 'package:trickster/src/services/wallpaper.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/brightness_bloc.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/disk_bloc.dart';
import 'package:trickster/src/state/gpu_bloc.dart';
import 'package:trickster/src/state/keyboard_layout_bloc.dart';
import 'package:trickster/src/state/network_bloc.dart';
import 'package:trickster/src/state/ram_bloc.dart';
import 'package:trickster/src/state/temperature_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

import 'support/strip_harness.dart';

Future<void> _pumpClock(
  WidgetTester tester,
  Locale locale, {
  ClockFormat format = ClockFormat.locale,
  bool showDate = true,
  bool showSeconds = false,
  ClockDateStyle dateStyle = ClockDateStyle.short,
  bool vertical = false,
  ClockBloc Function()? clockBuilder,
}) {
  return tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => (clockBuilder ?? ClockBloc.new)()),
      ],
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          locale: locale,
          child: Center(
            child: ClockPill(
              accent: const WallpaperAccent(Color(0xffd0bcff)),
              format: format,
              showDate: showDate,
              showSeconds: showSeconds,
              dateStyle: dateStyle,
              vertical: vertical,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
    await initializeDateFormatting('zh');
  });
  testWidgets('strip shows clock, cpu, battery, and workspaces', (
    tester,
  ) async {
    await pumpBarHarness(tester, output: 'HDMI-A-1');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('CPU'), findsNothing);
    expect(find.byIcon(LucideIcons.cpu), findsOneWidget);
    expect(find.byIcon(LucideIcons.thermometer), findsOneWidget);
    expect(find.byIcon(LucideIcons.clock), findsOneWidget);
    expect(find.byIcon(LucideIcons.layers), findsOneWidget);
    expect(find.byIcon(LucideIcons.batteryCharging), findsOneWidget);
    expect(find.text('42%', findRichText: true), findsOneWidget);
    expect(find.text('87%'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('workspace-pip-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('workspace-pip-2')),
      findsOneWidget,
    );
  });

  testWidgets('disabled modules render nothing', (tester) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock']),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(LucideIcons.cpu), findsNothing);
    expect(find.byIcon(LucideIcons.thermometer), findsNothing);
    expect(find.byIcon(LucideIcons.batteryCharging), findsNothing);
    expect(find.text('CPU'), findsNothing);
    expect(find.text('42%', findRichText: true), findsNothing);
    expect(find.text('87%'), findsNothing);
    expect(find.byKey(const ValueKey<String>('workspace-pip-1')), findsNothing);
  });

  testWidgets('ram pill follows the block state and hides without data', (
    tester,
  ) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(RamPill), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('system-bar-ram')),
      findsOneWidget,
    );
    expect(find.byIcon(LucideIcons.memoryStick), findsOneWidget);
    expect(find.text('RAM'), findsNothing);
    expect(find.text('50%', findRichText: true), findsOneWidget);

    final ram = tester.element(find.byType(TricksterBarStrip)).read<RamBloc>();
    ram.add(
      const RamSampled(
        RamSample(
          usedBytes: 6 * 1024 * 1024,
          totalBytes: 8 * 1024 * 1024,
          history: [0.5, 0.75],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('75%', findRichText: true), findsOneWidget);

    ram.add(const RamSampled(RamSample()));
    await tester.pump();
    expect(find.byType(RamPill), findsNothing);
  });

  testWidgets(
    'vram cards follow the shared GPU state and hide without memory',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpBarHarness(
        tester,
        gpuInitial: const GpuState([
          GpuLoad(
            id: 'card0',
            label: 'AMD0',
            usage: 0.4,
            history: [0.4],
            memoryUsedBytes: 600,
            memoryTotalBytes: 1000,
            memoryHistory: [0.6],
          ),
        ]),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(VramPill), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('system-bar-vram-card0')),
        findsOneWidget,
      );
      expect(find.byIcon(LucideIcons.microchip), findsOneWidget);
      expect(find.text('VRAM'), findsNothing);
      expect(find.text('60%', findRichText: true), findsOneWidget);

      final gpu = tester
          .element(find.byType(TricksterBarStrip))
          .read<GpuBloc>();
      gpu.add(
        const GpuSampled([
          GpuLoad(id: 'card0', label: 'AMD0', usage: 0.4, history: [0.4]),
        ]),
      );
      await tester.pump();
      expect(find.byType(VramPill), findsNothing);
    },
  );

  testWidgets(
    'temperature pill follows the block state and hides without data',
    (tester) async {
      await pumpBarHarness(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TemperaturePill), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('system-bar-temperature')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TemperaturePill),
          matching: find.byIcon(LucideIcons.thermometer),
        ),
        findsOneWidget,
      );
      expect(find.text('CPU'), findsNothing);
      expect(find.text('36°C', findRichText: true), findsOneWidget);

      final temperature = tester
          .element(find.byType(TricksterBarStrip))
          .read<TemperatureBloc>();
      temperature.add(
        const TemperatureSampled(
          TemperatureSample(
            celsius: 55,
            label: 'Tctl',
            chip: 'k10temp',
            isCpu: true,
            history: [36, 55],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('55°C', findRichText: true), findsOneWidget);

      temperature.add(const TemperatureSampled(TemperatureSample()));
      await tester.pump();
      expect(find.byType(TemperaturePill), findsNothing);
    },
  );

  testWidgets('disk pill follows the block state and hides without data', (
    tester,
  ) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DiskPill), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('system-bar-disk')),
      findsOneWidget,
    );
    expect(find.byIcon(LucideIcons.hardDrive), findsOneWidget);
    expect(find.text('DISK'), findsNothing);
    expect(find.text('61%', findRichText: true), findsOneWidget);

    final disk = tester
        .element(find.byType(TricksterBarStrip))
        .read<DiskBloc>();
    disk.add(
      const DiskSampled(
        DiskSample(path: '/', usedBytes: 800, totalBytes: 1000, freeBytes: 200),
      ),
    );
    await tester.pump();
    expect(find.text('80%', findRichText: true), findsOneWidget);

    disk.add(const DiskSampled(DiskSample()));
    await tester.pump();
    expect(find.byType(DiskPill), findsNothing);
  });

  testWidgets('brightness pill follows the bloc and hides without a device', (
    tester,
  ) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(BrightnessPill), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('system-bar-brightness')),
      findsOneWidget,
    );
    expect(find.byIcon(LucideIcons.sun), findsOneWidget);
    expect(find.text('BRI'), findsNothing);
    expect(find.text('63%', findRichText: true), findsOneWidget);

    final brightness = tester
        .element(find.byType(TricksterBarStrip))
        .read<BrightnessBloc>();
    brightness.add(
      const BrightnessSampled(
        BrightnessSample(
          current: 80,
          max: 100,
          actual: 80,
          device: 'intel_backlight',
          type: 'firmware',
        ),
      ),
    );
    await tester.pump();
    expect(find.text('80%', findRichText: true), findsOneWidget);

    brightness.add(const BrightnessSampled(BrightnessSample()));
    await tester.pump();
    expect(find.byType(BrightnessPill), findsNothing);
  });

  testWidgets('network pill follows the block state and hides without data', (
    tester,
  ) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NetworkPill), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('system-bar-network')),
      findsOneWidget,
    );
    expect(find.byIcon(LucideIcons.ethernetPort), findsOneWidget);
    expect(find.text('Ethernet'), findsNothing);
    expect(find.text('↓1.2M/s ↑78.1K/s'), findsOneWidget);

    final network = tester
        .element(find.byType(TricksterBarStrip))
        .read<NetworkBloc>();
    network.add(
      const NetworkSampled(
        NetworkSample(
          interface: 'wlan0',
          medium: NetworkMedium.wifi,
          link: NetworkLink.up,
          adminUp: true,
          defaultRoute: true,
          rxBytesPerSecond: 1024,
          txBytesPerSecond: 512,
          rxBytesTotal: 2048,
          txBytesTotal: 1024,
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(LucideIcons.wifi), findsOneWidget);
    expect(find.text('Wi-Fi'), findsNothing);
    expect(find.text('↓1K/s ↑512 B/s'), findsOneWidget);

    network.add(const NetworkSampled(NetworkSample.none()));
    await tester.pump();
    expect(find.byType(NetworkPill), findsNothing);
  });

  testWidgets('keyboard layout pill follows the block state', (tester) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(KeyboardLayoutPill), findsOneWidget);
    expect(find.byIcon(LucideIcons.keyboard), findsOneWidget);
    expect(find.text('KB'), findsNothing);
    expect(find.text('US'), findsOneWidget);

    final keyboard = tester
        .element(find.byType(TricksterBarStrip))
        .read<KeyboardLayoutBloc>();
    keyboard.add(
      const KeyboardLayoutChanged(
        KeyboardLayoutState(
          available: true,
          backend: 'hyprland',
          active: 'RU',
          index: 1,
          names: ['us', 'ru'],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('RU'), findsOneWidget);

    keyboard.add(
      const KeyboardLayoutChanged(
        KeyboardLayoutState(available: false, backend: 'hyprland'),
      ),
    );
    await tester.pump();
    expect(find.byType(KeyboardLayoutPill), findsNothing);
  });

  testWidgets('gpu cards follow the service list', (tester) async {
    tester.view.physicalSize = const Size(1600, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(GpuPill), findsNothing);

    final gpu = tester.element(find.byType(TricksterBarStrip)).read<GpuBloc>();
    gpu.add(
      const GpuSampled([
        GpuLoad(id: 'card0', label: 'AMD0', usage: 0.4, history: [0.2, 0.4]),
        GpuLoad(id: 'card1', label: 'AMD1', usage: 0.8, history: [0.8]),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(GpuPill), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey<String>('system-bar-gpu-card0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('system-bar-gpu-card1')),
      findsOneWidget,
    );
    expect(find.byIcon(LucideIcons.gpu), findsNWidgets(2));
    expect(find.text('AMD0'), findsOneWidget);
    expect(find.text('AMD1'), findsOneWidget);

    gpu.add(const GpuSampled([]));
    await tester.pump();
    await tester.pump();
    expect(find.byType(GpuPill), findsNothing);
  });

  testWidgets('strip tints captions with the settings accent', (tester) async {
    const accent = Color(0xffff0000);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(accent: accent, modules: ['clock', 'cpu']),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final expected = const WallpaperAccent(accent).captionColor();
    final caption = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.style?.fontSize == ShellText.systemBarCaption.fontSize,
      ),
    );
    expect(caption.style?.color, expected);
  });

  testWidgets('vertical clock drops the date', (tester) async {
    await _pumpClock(tester, const Locale('en', 'US'), vertical: true);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(LucideIcons.clock), findsOneWidget);
    final timeTexts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .where((text) => text.contains(':'));
    expect(timeTexts, hasLength(1));
  });

  testWidgets('vertical strips stack upright pills', (tester) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'cpu']),
      side: SystemBarSide.left,
      thickness: 72,
      settle: const Duration(milliseconds: 500),
    );
    expect(find.byType(RotatedBox), findsNothing);
    expect(find.byIcon(LucideIcons.cpu), findsOneWidget);
    expect(find.text('CPU'), findsNothing);
    expect(find.text('42%'), findsOneWidget);
  });

  testWidgets('wallpaper accent source colors the strip', (tester) async {
    final directory = Directory.systemTemp.createTempSync('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final cacheFile = File('${directory.path}/awww/OUTPUT');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('/tmp/wall.png');

    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
      sampleCandidates: (_) async => const [
        Color(0xffe01020),
        Color(0xff2050e0),
      ],
      watch: false,
    );
    addTearDown(controller.close);

    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['workspaces'],
        accentSource: AccentSource.wallpaper,
      ),
      output: 'HDMI-A-1',
      wallpaperAccent: controller,
      settle: const Duration(milliseconds: 500),
    );
    controller.add(const WallpaperAccentEnabled(enabled: true));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(controller.state.color, const Color(0xffe01020));

    Color? pipColor() {
      final pip = tester.widget<AnimatedDefaultTextStyle>(
        find
            .descendant(
              of: find.byKey(const ValueKey<String>('workspace-pip-1')),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .last,
      );
      return pip.style.color;
    }

    // No pick: the dominant (first) candidate is the accent.
    expect(pipColor(), const Color(0xffe01020));

    // A stored pick chooses the candidate closest to it in hue.
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['workspaces'],
        accentSource: AccentSource.wallpaper,
        accentWallpaperPick: '#2050E0',
      ),
      output: 'HDMI-A-1',
      wallpaperAccent: controller,
      settle: const Duration(milliseconds: 500),
    );
    expect(pipColor(), const Color(0xff2050e0));
  });

  testWidgets('each display resolves its own wallpaper pick', (tester) async {
    final directory = Directory.systemTemp.createTempSync('trickster-wall');
    addTearDown(() => directory.delete(recursive: true));
    final cacheFile = File('${directory.path}/awww/OUTPUT');
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsStringSync('/tmp/wall.png');

    final controller = WallpaperAccentBloc(
      cache: WallpaperCache(root: cacheFile.parent),
      sampleCandidates: (_) async => const [
        Color(0xffe01020),
        Color(0xff2050e0),
      ],
      watch: false,
    );
    addTearDown(controller.close);
    controller.add(const WallpaperAccentEnabled(enabled: true));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(controller.state.color, const Color(0xffe01020));

    Future<Color?> accentFor(String output, String pick) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpBarHarness(
        tester,
        settings: BarSettings(
          modules: const ['workspaces'],
          accentSource: AccentSource.wallpaper,
          displayAppearance: {
            output: DisplayAppearance(accentWallpaperPick: pick),
          },
        ),
        output: output,
        workspacesBuilder: () => WorkspacesBloc(
          initial: WorkspacesState([
            Workspace(id: '1', name: '1', output: output, focused: true),
          ]),
        ),
        wallpaperAccent: controller,
        settle: const Duration(milliseconds: 500),
      );
      return _pipStyle(tester, '1').color;
    }

    // Each display resolves its own pick from the shared candidates.
    expect(await accentFor('HDMI-A-1', '#2050E0'), const Color(0xff2050e0));
    expect(await accentFor('HDMI-A-2', '#E01020'), const Color(0xffe01020));
  });

  testWidgets('rail mirrors the compositor placement per output', (
    tester,
  ) async {
    const accent = Color(0xffd0bcff);
    final handle = tester.ensureSemantics();
    await pumpBarHarness(
      tester,
      settings: const BarSettings(accent: accent, modules: ['workspaces']),
      output: 'HDMI-A-1',
      workspacesBuilder: () => WorkspacesBloc(
        initial: const WorkspacesState([
          Workspace(
            id: '1',
            name: '1',
            output: 'HDMI-A-2',
            focused: true,
            occupied: true,
          ),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1'),
          Workspace(id: '3', name: '3', output: 'HDMI-A-1', focused: true),
          Workspace(id: '4', name: '4', output: 'HDMI-A-1', occupied: true),
        ]),
      ),
      settle: const Duration(milliseconds: 500),
    );
    // The foreign workspace stays off this rail; the output's own are shown
    // in place, with empty/active/occupied each reading differently.
    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(
      _pipStyle(tester, '2').color,
      ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.3),
    );
    expect(_pipStyle(tester, '3').color, accent);
    expect(_pipStyle(tester, '4').color, ShellMediaColors.lightForeground);
    final lens = tester.widget<AnimatedAlign>(
      find.byKey(WorkspacesPill.lensKey),
    );
    expect(lens.alignment, Alignment.center);
    expect(find.bySemanticsLabel('Workspace 2, empty'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('workspace rail centers independently of the cluster', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['workspaces', 'clock']),
      settle: const Duration(milliseconds: 500),
    );
    final rail = find.byType(WorkspacesPill);
    expect(rail, findsOneWidget);
    final stripCenter = tester.getCenter(find.byType(TricksterBarStrip)).dx;
    expect(tester.getCenter(rail).dx, closeTo(stripCenter, 0.5));
    expect(
      tester.getCenter(rail).dx,
      lessThan(tester.getCenter(find.byType(ClockPill)).dx),
    );
  });

  testWidgets('apps cluster pins to the leading edge', (tester) async {
    tester.view.physicalSize = const Size(1200, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'apps']),
      trayBuilder: () => TrayBloc(
        initial: const TrayState([
          SystemTrayItem(
            id: 'app',
            title: 'App',
            status: SystemTrayStatus.active,
            iconName: 'icon',
            iconThemePath: '',
            iconPixmap: null,
            menuAvailable: false,
            primaryOpensMenu: false,
          ),
        ]),
      ),
    );
    // The entrance timer fires, then the ticker starts on the following
    // frame; two pumps settle it to its resting offset.
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 300));
    final apps = find.byType(AppsTrayPill);
    expect(apps, findsOneWidget);
    final stripLeft = tester.getTopLeft(find.byType(TricksterBarStrip)).dx;
    expect(tester.getTopLeft(apps).dx, lessThan(stripLeft + 20));
    expect(
      tester.getCenter(apps).dx,
      lessThan(tester.getCenter(find.byType(ClockPill)).dx),
    );
  });

  testWidgets('module placement assigns zones', (tester) async {
    tester.view.physicalSize = const Size(1200, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        modules: ['clock', 'apps'],
        modulePlacement: {
          'clock': ModuleZone.leading,
          'apps': ModuleZone.trailing,
        },
      ),
      trayBuilder: () => TrayBloc(
        initial: const TrayState([
          SystemTrayItem(
            id: 'app',
            title: 'App',
            status: SystemTrayStatus.active,
            iconName: 'icon',
            iconThemePath: '',
            iconPixmap: null,
            menuAvailable: false,
            primaryOpensMenu: false,
          ),
        ]),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 300));
    final strip = tester.getRect(find.byType(TricksterBarStrip));
    expect(
      tester.getCenter(find.byType(ClockPill)).dx,
      lessThan(strip.center.dx),
    );
    expect(
      tester.getCenter(find.byType(AppsTrayPill)).dx,
      greaterThan(strip.center.dx),
    );
  });

  testWidgets('each rail shows only its output workspaces', (tester) async {
    const settings = BarSettings(modules: ['workspaces']);
    const workspaces = WorkspacesState([
      Workspace(id: '1', name: '1', output: 'HDMI-A-2'),
      Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
    ]);

    await pumpBarHarness(
      tester,
      settings: settings,
      output: 'HDMI-A-1',
      workspacesBuilder: () => WorkspacesBloc(initial: workspaces),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: settings,
      output: 'HDMI-A-2',
      workspacesBuilder: () => WorkspacesBloc(initial: workspaces),
      settle: const Duration(milliseconds: 500),
    );
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsNothing);
  });

  testWidgets('numbered rails keep numbers and drop specials', (tester) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['workspaces']),
      output: 'HDMI-A-1',
      workspacesBuilder: () => WorkspacesBloc(
        initial: const WorkspacesState([
          Workspace(id: '1', name: '1:web', output: 'HDMI-A-1'),
          Workspace(id: '-99', name: 'special:magic', output: 'HDMI-A-1'),
          Workspace(id: '3', name: '3', output: 'HDMI-A-2'),
          Workspace(id: '2', name: '2', output: 'HDMI-A-1', focused: true),
        ]),
      ),
      settle: const Duration(milliseconds: 500),
    );
    // Decorated names keep their number; named/special and foreign
    // workspaces stay off the numbered rail.
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1:web'), findsNothing);
    expect(find.text('special:magic'), findsNothing);
    expect(find.text('3'), findsNothing);
  });

  testWidgets('strip renders modules in configured order', (tester) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['clock', 'cpu']),
      settle: const Duration(milliseconds: 500),
    );
    debugPrint('clock rect: ${tester.getRect(find.byType(ClockPill))}');
    debugPrint('cpu rect: ${tester.getRect(find.byType(CpuPill))}');
    debugPrint(
      'trailing zone: ${tester.getRect(find.byKey(const ValueKey<String>('strip-zone-trailing')))}',
    );
    expect(
      tester.getCenter(find.byType(ClockPill)).dx,
      lessThan(tester.getCenter(find.byType(CpuPill)).dx),
    );

    // Tear the first provider tree down so the second seeds a fresh
    // SettingsBloc; BlocProvider keeps blocs across same-shape rebuilds.
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['cpu', 'clock']),
      settle: const Duration(milliseconds: 500),
    );
    expect(
      tester.getCenter(find.byType(CpuPill)).dx,
      lessThan(tester.getCenter(find.byType(ClockPill)).dx),
    );
  });

  testWidgets('overgrown zones clamp instead of overlapping the rail', (
    tester,
  ) async {
    // The strip asks the host to grow the band once the wrapped rows need it.
    final requests = <double>[];
    const channel = MethodChannel('org.trickster.bar/layer_shell');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'surfaceThickness') {
        requests.add(
          ((call.arguments as Map<Object?, Object?>)['thickness'] as num)
              .toDouble(),
        );
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpBarHarness(
      tester,
      settings: const BarSettings(modules: ['workspaces', 'apps', 'clock']),
      trayBuilder: () => TrayBloc(
        initial: TrayState([
          for (var i = 0; i < 30; i++)
            SystemTrayItem(
              id: 'item-$i',
              title: 'Item $i',
              status: SystemTrayStatus.active,
              iconName: 'icon',
              iconThemePath: '',
              iconPixmap: null,
              menuAvailable: false,
              primaryOpensMenu: false,
            ),
        ]),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    final strip = tester.getRect(find.byType(TricksterBarStrip));
    final leading = tester.getRect(
      find.byKey(const ValueKey<String>('strip-zone-leading')),
    );
    final center = tester.getRect(
      find.byKey(const ValueKey<String>('strip-zone-center')),
    );
    final trailing = tester.getRect(
      find.byKey(const ValueKey<String>('strip-zone-trailing')),
    );

    // The tray outgrows its half, so it clamps to what the centered rail
    // leaves and never crosses it. The strip's edge padding sits outside the
    // zones, so the clamp lands just inside the geometric half.
    expect(leading.right, lessThanOrEqualTo(center.left + 0.5));
    expect(center.right, lessThanOrEqualTo(trailing.left + 0.5));
    expect(
      leading.width,
      lessThanOrEqualTo((strip.width - center.width) / 2 + 1),
    );
    debugPrint('requests: $requests');
    debugPrint('leading rect: $leading center: $center trailing: $trailing');
    debugPrint(
      'tray: ${find.byKey(const ValueKey<String>('tray-item-item-0')).evaluate().length}',
    );
    // Three tray rows later the strip has asked for a taller band.
    expect(requests, isNotEmpty);
    expect(requests.last, greaterThan(32));
  });

  testWidgets('clock follows the US 12-hour cycle', (tester) async {
    await _pumpClock(tester, const Locale('en', 'US'));
    await tester.pump(const Duration(milliseconds: 500));
    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, anyOf(contains('AM'), contains('PM')));
  });

  testWidgets('clock options force 24h and 12h', (tester) async {
    await _pumpClock(
      tester,
      const Locale('en', 'US'),
      format: ClockFormat.hour24,
    );
    await tester.pump(const Duration(milliseconds: 500));
    var texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, isNot(contains('AM')));
    expect(texts, isNot(contains('PM')));

    await _pumpClock(
      tester,
      const Locale('en', 'US'),
      format: ClockFormat.hour12,
    );
    await tester.pump(const Duration(milliseconds: 500));
    texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, anyOf(contains('AM'), contains('PM')));
  });

  testWidgets('the bar paints meter sparklines by default', (tester) async {
    await pumpBarHarness(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(LoadMeter.sparklineKey), findsWidgets);
  });

  testWidgets('the bar hides meter sparklines with meter.sparkline off', (
    tester,
  ) async {
    await pumpBarHarness(
      tester,
      settings: const BarSettings(
        cpu: CpuOptions(sparkline: false),
        ram: RamOptions(sparkline: false),
        temperature: TemperatureOptions(sparkline: false),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(LoadMeter.sparklineKey), findsNothing);
  });

  testWidgets('seconds render and tick every second', (tester) async {
    var current = DateTime(2026, 1, 1, 12, 0, 0);
    await _pumpClock(
      tester,
      const Locale('en', 'US'),
      showSeconds: true,
      clockBuilder: () => ClockBloc(now: () => current),
    );
    await tester.pump(const Duration(milliseconds: 500));
    String clock() => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(clock(), contains('12:00:00'));

    current = current.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(clock(), contains('12:00:01'));
  });

  testWidgets('date styles shape the caption', (tester) async {
    await _pumpClock(
      tester,
      const Locale('en', 'US'),
      dateStyle: ClockDateStyle.weekday,
    );
    await tester.pump(const Duration(milliseconds: 500));
    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, matches(RegExp(r'[A-Z][a-z]{2}')));

    await _pumpClock(
      tester,
      const Locale('en', 'US'),
      dateStyle: ClockDateStyle.long,
    );
    await tester.pump(const Duration(milliseconds: 500));
    final long = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(long, isNot(equals(texts)));
  });

  testWidgets('the clock date caption hides with show_date off', (
    tester,
  ) async {
    final date = formatBarDate(DateTime.now(), 'en_US');

    await _pumpClock(tester, const Locale('en', 'US'));
    await tester.pump(const Duration(milliseconds: 500));
    var texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, contains(date));

    await _pumpClock(tester, const Locale('en', 'US'), showDate: false);
    await tester.pump(const Duration(milliseconds: 500));
    texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, isNot(contains(date)));
    expect(texts, anyOf(contains(':'), contains('AM'), contains('PM')));
  });

  testWidgets('action card announces, taps, and rings on focus', (
    tester,
  ) async {
    var pressed = 0;
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      TricksterLocalizationScope(
        locale: const Locale('en', 'US'),
        child: Center(
          child: TricksterActionCard(
            accent: const WallpaperAccent(Color(0xffd0bcff)),
            label: 'Test action',
            onPressed: () => pressed++,
            focusNode: node,
            child: const Text('go'),
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Test action'), findsOneWidget);
    await tester.tap(find.text('go'));
    await tester.pump();
    expect(pressed, 1);
    node.requestFocus();
    // Focus notification is delivered asynchronously behind the full
    // ancestor chain; the first pump applies focus, the second rebuilds.
    await tester.pump();
    await tester.pump();
    final ringed = find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).border != null,
    );
    expect(ringed, findsOneWidget);
  });

  test('bar date caption follows the locale', () {
    final fixed = DateTime(2026, 9, 12);
    expect(formatBarDate(fixed, 'en_US'), 'Sep 12');
    expect(formatBarDate(fixed, 'de_DE'), contains('Sept'));
  });

  testWidgets('clock follows the Chinese 24-hour cycle', (tester) async {
    await _pumpClock(tester, const Locale('zh'));
    await tester.pump(const Duration(milliseconds: 500));
    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join(' ');
    expect(texts, isNot(anyOf(contains('AM'), contains('PM'))));
    expect(texts, matches(RegExp(r'\b\d{1,2}:\d{2}\b')));
  });
}

TextStyle _pipStyle(WidgetTester tester, String id) {
  final pip = tester.widget<AnimatedDefaultTextStyle>(
    find
        .descendant(
          of: find.byKey(ValueKey<String>('workspace-pip-$id')),
          matching: find.byType(AnimatedDefaultTextStyle),
        )
        .last,
  );
  return pip.style;
}
