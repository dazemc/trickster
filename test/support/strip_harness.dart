import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/bar.dart';
import 'package:trickster/src/bar/blur_region.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/battery.dart';
import 'package:trickster/src/services/brightness.dart';
import 'package:trickster/src/services/cpu.dart';
import 'package:trickster/src/services/disk.dart';
import 'package:trickster/src/services/gpu.dart';
import 'package:trickster/src/services/keyboard_layout.dart';
import 'package:trickster/src/services/mpris.dart';
import 'package:trickster/src/services/network.dart';
import 'package:trickster/src/services/opencode.dart';
import 'package:trickster/src/services/ram.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/temperature.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/bar_menu_bloc.dart';
import 'package:trickster/src/state/battery_bloc.dart';
import 'package:trickster/src/state/brightness_bloc.dart';
import 'package:trickster/src/state/calendar_bloc.dart';
import 'package:trickster/src/state/clock_bloc.dart';
import 'package:trickster/src/state/cpu_bloc.dart';
import 'package:trickster/src/state/disk_bloc.dart';
import 'package:trickster/src/state/gpu_bloc.dart';
import 'package:trickster/src/state/keyboard_layout_bloc.dart';
import 'package:trickster/src/state/media_bloc.dart';
import 'package:trickster/src/state/module_scope.dart';
import 'package:trickster/src/state/network_bloc.dart';
import 'package:trickster/src/state/opencode_bloc.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/ram_bloc.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';
import 'package:trickster/src/state/temperature_bloc.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/tray_menu.dart';
import 'package:trickster/src/state/visualizer_bloc.dart';
import 'package:trickster/src/state/volume_osd_bloc.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/state/weather_bloc.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';

import 'fake_bands.dart';
import 'fake_volume.dart';

/// A layer shell whose surfaces live only inside the test binding.
class SilentLayerShell extends LayerShell {
  SilentLayerShell() : super(channel: const MethodChannel('test/trickster'));

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async => 1;

  @override
  Future<void> showMenuSurface({required int viewId}) async {}

  @override
  Future<void> closeMenuSurface({required int viewId}) async {}

  @override
  Future<int?> openTooltipSurface({
    required int barViewId,
    required String side,
  }) async => 1;

  @override
  Future<void> showTooltipSurface({required int viewId}) async {}

  @override
  Future<void> closeTooltipSurface({required int viewId}) async {}

  @override
  Future<int?> openVolumeOsdSurface({
    required int barViewId,
    required String side,
  }) async => 2;

  @override
  Future<void> showVolumeOsdSurface({required int viewId}) async {}

  @override
  Future<void> closeVolumeOsdSurface({required int viewId}) async {}
}

/// A compositor backend that never connects, for the shared monitor's default
/// in widget tests.
class _IdleWorkspaceBackend extends WorkspaceBackend {
  @override
  Stream<List<Workspace>> get snapshots =>
      const Stream<List<Workspace>>.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> dispose() async {}
}

/// The strip's production band: the layer surface is exactly one strip tall
/// (or wide on a side bar), so pills lay out against the configured
/// thickness rather than the test viewport.
Widget _band(
  SystemBarSide side,
  double thickness,
  String? output, {
  BarDefinition? definition,
}) {
  return Align(
    alignment: side.isHorizontal ? Alignment.topCenter : Alignment.centerLeft,
    child: SizedBox(
      width: side.isHorizontal ? double.infinity : thickness,
      height: side.isHorizontal ? thickness : double.infinity,
      child: TricksterBarStrip(
        side: side,
        thickness: thickness,
        output: output,
        definition: definition,
      ),
    ),
  );
}

/// Wraps [child] in the overlay host blocs the strip always carries, for
/// tests that pump one pill instead of the whole strip.
Widget withOverlayBlocs(Widget child) {
  final shell = SilentLayerShell();
  return BlocProvider<TrayMenuBloc>(
    create: (_) => TrayMenuBloc(layerShell: shell),
    child: BlocProvider<BarMenuBloc>(
      create: (_) => BarMenuBloc(layerShell: shell),
      child: BlocProvider<AppsMenuBloc>(
        create: (_) => AppsMenuBloc(layerShell: shell),
        child: BlocProvider<CalendarBloc>(
          create: (_) => CalendarBloc(layerShell: shell),
          child: BlocProvider<WeatherForecastBloc>(
            create: (_) => WeatherForecastBloc(layerShell: shell),
            child: BlocProvider<OverlayTooltipBloc>(
              create: (_) => OverlayTooltipBloc(layerShell: shell),
              child: BlocProvider<VolumeOsdBloc>(
                create: (_) => VolumeOsdBloc(layerShell: shell),
                child: child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Workspaces every harnessed strip renders: one focused, one urgent.
const harnessWorkspaces = [
  Workspace(id: '1', name: '1', output: 'HDMI-A-1', focused: true),
  Workspace(id: '2', name: '2', output: 'HDMI-A-1', urgent: true),
];

/// One connected Ethernet sample so the default strip never reads procfs.
const harnessNetworkSample = NetworkSample(
  interface: 'enp42s0',
  medium: NetworkMedium.ethernet,
  link: NetworkLink.up,
  adminUp: true,
  defaultRoute: true,
  ethernetSpeedMbps: 1000,
  rxBytesPerSecond: 1250000,
  txBytesPerSecond: 80000,
  rxBytesTotal: 12400000000,
  txBytesTotal: 1100000000,
);

/// OpenCode Go state every harnessed strip renders without a live server.
const harnessOpencodeUsage = OpencodeUsage(
  available: true,
  workspaceName: 'Default',
  rolling: OpencodeMeterUsage(percent: 26),
  weekly: OpencodeMeterUsage(percent: 40),
  monthly: OpencodeMeterUsage(percent: 20),
  session: OpencodeSessionUsage(
    id: 'ses_1',
    cost: 0.25,
    input: 100,
    output: 20,
    reasoning: 5,
    cacheRead: 900,
    cacheWrite: 10,
  ),
);

/// Weather state every harnessed strip renders without a live wttr.in fetch.
const harnessWeatherSample = WeatherSample(
  available: true,
  celsius: 12,
  fahrenheit: 53.6,
  feelsLikeCelsius: 10,
  feelsLikeFahrenheit: 50,
  humidity: 64,
  windKmph: 15,
  windMph: 9,
  windDirection: 'NW',
  code: 116,
  condition: 'Partly cloudy',
  location: 'Tokyo',
);

/// Pumps the production nesting — config providers above a [ModuleScope]
/// above the real strip — with seeded module states, so no sampler starts.
///
/// The widget-test contract lives in `docs_site/content/development.md`:
/// states are seeded through constructors, providers own bloc lifecycle, and
/// nothing awaits `pumpEventQueue` under FakeAsync. The `*Builder` hooks let
/// a test swap one bloc (for example one that notes its own close) without
/// changing the shape of the tree.
Future<void> pumpBarHarness(
  WidgetTester tester, {
  BarSettings settings = const BarSettings(),
  Locale locale = const Locale('en', 'US'),
  SystemBarSide side = SystemBarSide.top,
  double thickness = 32,
  String? output,
  BarDefinition? definition,
  WallpaperAccentBloc? wallpaperAccent,
  ClockBloc Function()? clockBuilder,
  CpuBloc Function()? cpuBuilder,
  RamBloc Function()? ramBuilder,
  TemperatureBloc Function()? temperatureBuilder,
  DiskBloc Function()? diskBuilder,
  BrightnessBloc Function()? brightnessBuilder,
  KeyboardLayoutBloc Function()? keyboardLayoutBuilder,
  NetworkBloc Function()? networkBuilder,
  GpuBloc Function({required bool includeUsage, required bool includeMemory})?
  gpuBuilder,
  GpuState gpuInitial = const GpuState(),
  NetworkSample networkInitial = harnessNetworkSample,
  BrightnessSample brightnessInitial = const BrightnessSample(
    current: 63,
    max: 100,
    actual: 63,
    device: 'intel_backlight',
    type: 'firmware',
    scale: 'linear',
  ),
  CpuSampler Function()? cpuSamplerBuilder,
  RamSampler Function()? ramSamplerBuilder,
  TemperatureSampler Function()? temperatureSamplerBuilder,
  DiskSampler Function()? diskSamplerBuilder,
  BrightnessSampler Function()? brightnessSamplerBuilder,
  NetworkSampler Function()? networkSamplerBuilder,
  GpuSampler Function()? gpuSamplerBuilder,
  BatterySampler Function()? batterySamplerBuilder,
  OpencodeSampler Function()? opencodeSamplerBuilder,
  WeatherService Function()? weatherSamplerBuilder,
  TrayBloc Function()? trayBuilder,
  BatteryBloc Function()? batteryBuilder,
  WorkspaceMonitor Function()? workspaceMonitorBuilder,
  WorkspacesBloc Function()? workspacesBuilder,
  AppsBloc Function()? appsBuilder,
  WindowsBloc Function(WorkspaceMonitor monitor)? windowsBuilder,
  MediaBloc Function()? mediaBuilder,
  MediaPlayerClient Function()? mediaServiceBuilder,
  VisualizerBloc Function()? visualizerBuilder,
  SinkVolumeBloc Function()? volumeBuilder,
  OpencodeBloc Function()? opencodeBuilder,
  WeatherBloc Function()? weatherBuilder,
  Stream<bool>? seatIdleChanges,
  SeatIdleState? initialSeatIdle,
  Duration settle = Duration.zero,
  BlurRegionController? blurRegions,
  bool disableAnimations = false,
}) async {
  Widget strip() {
    Widget result = _band(side, thickness, output, definition: definition);
    if (blurRegions != null) {
      result = BlurRegionScope(controller: blurRegions, child: result);
    }
    if (disableAnimations) {
      result = MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: result,
      );
    }
    return result;
  }

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => SettingsBloc(settings)),
        BlocProvider(create: (_) => SessionBloc()),
        BlocProvider(create: (_) => OutputsBloc()),
        BlocProvider(
          create: (_) => SeatIdleBloc(
            initial: initialSeatIdle,
            changes: () => seatIdleChanges ?? const Stream<bool>.empty(),
          ),
        ),
      ],
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          locale: locale,
          child: ModuleScope(
            clockBuilder: clockBuilder ?? ClockBloc.new,
            cpuBuilder:
                cpuBuilder ??
                (cpuSamplerBuilder == null
                    ? () => CpuBloc(initial: const CpuSample(0.42))
                    : null),
            ramBuilder:
                ramBuilder ??
                (ramSamplerBuilder == null
                    ? () => RamBloc(
                        initial: const RamSample(
                          usedBytes: 4 * 1024 * 1024 * 1024,
                          totalBytes: 8 * 1024 * 1024 * 1024,
                          history: [0.5],
                        ),
                      )
                    : null),
            temperatureBuilder:
                temperatureBuilder ??
                (temperatureSamplerBuilder == null
                    ? () => TemperatureBloc(
                        initial: const TemperatureSample(
                          celsius: 36,
                          label: 'Tctl',
                          chip: 'k10temp',
                          isCpu: true,
                          history: [36],
                        ),
                      )
                    : null),
            diskBuilder:
                diskBuilder ??
                (diskSamplerBuilder == null
                    ? () => DiskBloc(
                        initial: const DiskSample(
                          path: '/',
                          usedBytes: 620 * 1024 * 1024 * 1024,
                          totalBytes: 1024 * 1024 * 1024 * 1024,
                          freeBytes: 404 * 1024 * 1024 * 1024,
                        ),
                      )
                    : null),
            keyboardLayoutBuilder:
                keyboardLayoutBuilder ??
                () => KeyboardLayoutBloc(
                  initial: const KeyboardLayoutState(
                    available: true,
                    backend: 'hyprland',
                    active: 'US',
                    index: 0,
                    names: ['us'],
                  ),
                ),
            brightnessBuilder:
                brightnessBuilder ??
                (brightnessSamplerBuilder == null
                    ? () => BrightnessBloc(initial: brightnessInitial)
                    : null),
            networkBuilder:
                networkBuilder ??
                (networkSamplerBuilder == null
                    ? () => NetworkBloc(initial: networkInitial)
                    : null),
            gpuBuilder:
                gpuBuilder ??
                (gpuSamplerBuilder == null
                    ? ({
                        required bool includeUsage,
                        required bool includeMemory,
                      }) => GpuBloc(
                        initial: gpuInitial,
                        includeUsage: includeUsage,
                        includeMemory: includeMemory,
                      )
                    : null),
            cpuSamplerBuilder: cpuSamplerBuilder,
            ramSamplerBuilder: ramSamplerBuilder,
            temperatureSamplerBuilder: temperatureSamplerBuilder,
            diskSamplerBuilder: diskSamplerBuilder,
            brightnessSamplerBuilder: brightnessSamplerBuilder,
            networkSamplerBuilder: networkSamplerBuilder,
            gpuSamplerBuilder: gpuSamplerBuilder,
            trayBuilder:
                trayBuilder ?? () => TrayBloc(initial: const TrayState()),
            batteryBuilder:
                batteryBuilder ??
                (batterySamplerBuilder == null
                    ? () => BatteryBloc(
                        initial: const BatteryStatus(
                          capacity: 87,
                          charging: true,
                        ),
                      )
                    : null),
            batterySamplerBuilder: batterySamplerBuilder,
            workspaceMonitorBuilder:
                workspaceMonitorBuilder ??
                () => WorkspaceMonitor(backend: _IdleWorkspaceBackend()),
            workspacesBuilder:
                workspacesBuilder ??
                () => WorkspacesBloc(
                  initial: const WorkspacesState(harnessWorkspaces),
                ),
            appsBuilder:
                appsBuilder ?? () => AppsBloc(initial: const AppsState()),
            windowsBuilder:
                windowsBuilder ??
                (monitor) => WindowsBloc(initial: const WindowsState()),
            mediaBuilder:
                mediaBuilder ??
                (mediaServiceBuilder == null
                    ? () => MediaBloc(initial: MprisPlaybackState.unavailable())
                    : null),
            mediaServiceBuilder: mediaServiceBuilder,
            visualizerBuilder:
                visualizerBuilder ??
                () => VisualizerBloc(analyzer: FakeBandAnalyzer()),
            volumeBuilder:
                volumeBuilder ??
                () => SinkVolumeBloc(volume: FakePipeWireVolume()),
            opencodeBuilder:
                opencodeBuilder ??
                (opencodeSamplerBuilder == null
                    ? () => OpencodeBloc(initial: harnessOpencodeUsage)
                    : null),
            opencodeSamplerBuilder: opencodeSamplerBuilder,
            weatherBuilder:
                weatherBuilder ??
                (weatherSamplerBuilder == null
                    ? () => WeatherBloc(initial: harnessWeatherSample)
                    : null),
            weatherSamplerBuilder: weatherSamplerBuilder,
            child: wallpaperAccent == null
                ? BlocProvider<WallpaperAccentBloc>(
                    create: (_) => WallpaperAccentBloc(watch: false),
                    child: strip(),
                  )
                : BlocProvider<WallpaperAccentBloc>.value(
                    value: wallpaperAccent,
                    child: strip(),
                  ),
          ),
        ),
      ),
    ),
  );
  if (settle > Duration.zero) {
    await tester.pump(settle);
  }
}
