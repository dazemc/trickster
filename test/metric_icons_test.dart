import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/services/battery.dart';
import 'package:trickster/src/services/network.dart';

void main() {
  test('every metric module maps to its Lucide glyph', () {
    expect(metricModuleIcon('cpu'), LucideIcons.cpu);
    expect(metricModuleIcon('gpu'), LucideIcons.gpu);
    expect(metricModuleIcon('vram'), LucideIcons.microchip);
    expect(metricModuleIcon('ram'), LucideIcons.memoryStick);
    expect(metricModuleIcon('temperature'), LucideIcons.thermometer);
    expect(metricModuleIcon('disk'), LucideIcons.hardDrive);
    expect(metricModuleIcon('brightness'), LucideIcons.sun);
    expect(metricModuleIcon('keyboard_layout'), LucideIcons.keyboard);
    expect(metricModuleIcon('media'), LucideIcons.music);
    expect(metricModuleIcon('battery'), LucideIcons.battery);
    expect(metricModuleIcon('network'), LucideIcons.network);
    expect(metricModuleIcon('opencode'), LucideIcons.squareTerminal);
    expect(metricModuleIcon('weather'), LucideIcons.cloudSun);
  });

  test('weather glyph follows the wttr.in condition code', () {
    expect(weatherCodeIcon(113), LucideIcons.sun);
    expect(weatherCodeIcon(116), LucideIcons.cloudSun);
    expect(weatherCodeIcon(119), LucideIcons.cloud);
    expect(weatherCodeIcon(122), LucideIcons.cloud);
    expect(weatherCodeIcon(143), LucideIcons.cloudFog);
    expect(weatherCodeIcon(248), LucideIcons.cloudFog);
    expect(weatherCodeIcon(260), LucideIcons.cloudFog);
    expect(weatherCodeIcon(263), LucideIcons.cloudDrizzle);
    expect(weatherCodeIcon(296), LucideIcons.cloudRain);
    expect(weatherCodeIcon(308), LucideIcons.cloudRain);
    expect(weatherCodeIcon(317), LucideIcons.cloudHail);
    expect(weatherCodeIcon(326), LucideIcons.cloudSnow);
    expect(weatherCodeIcon(230), LucideIcons.cloudSnow);
    expect(weatherCodeIcon(200), LucideIcons.cloudLightning);
    expect(weatherCodeIcon(389), LucideIcons.cloudLightning);
    expect(weatherCodeIcon(999), LucideIcons.cloud);
    expect(weatherCodeIcon(null), LucideIcons.cloud);
  });

  test('network glyph follows medium, signal, and link state', () {
    NetworkSample wifi({
      int? signal,
      NetworkStatus status = NetworkStatus.online,
      NetworkLink link = NetworkLink.up,
      bool adminUp = true,
    }) {
      return NetworkSample(
        interface: 'wlan0',
        medium: NetworkMedium.wifi,
        link: link,
        adminUp: adminUp,
        defaultRoute: true,
        status: status,
        source: NetworkSource.networkManager,
        signalPercent: signal,
        ssid: 'home',
      );
    }

    expect(networkMetricIcon(wifi(signal: 80)), LucideIcons.wifiHigh);
    expect(networkMetricIcon(wifi(signal: 50)), LucideIcons.wifi);
    expect(networkMetricIcon(wifi(signal: 10)), LucideIcons.wifiLow);
    expect(networkMetricIcon(wifi(signal: 0)), LucideIcons.wifiZero);
    expect(networkMetricIcon(wifi()), LucideIcons.wifi);
    expect(
      networkMetricIcon(wifi(status: NetworkStatus.disabled)),
      LucideIcons.wifiOff,
    );
    expect(
      networkMetricIcon(wifi(status: NetworkStatus.limited)),
      LucideIcons.triangleAlert,
    );

    const ethernet = NetworkSample(
      interface: 'enp42s0',
      medium: NetworkMedium.ethernet,
      link: NetworkLink.up,
      adminUp: true,
      defaultRoute: true,
    );
    expect(networkMetricIcon(ethernet), LucideIcons.ethernetPort);

    const down = NetworkSample(
      interface: 'enp42s0',
      medium: NetworkMedium.ethernet,
      link: NetworkLink.down,
      adminUp: true,
    );
    expect(networkMetricIcon(down), LucideIcons.unplug);

    const unknown = NetworkSample(
      interface: 'wwan0',
      medium: NetworkMedium.unknown,
      link: NetworkLink.up,
      adminUp: true,
      defaultRoute: true,
    );
    expect(networkMetricIcon(unknown), LucideIcons.network);
  });

  test('battery glyph follows charging and thresholds', () {
    expect(
      batteryMetricIcon(const BatteryStatus(capacity: 87, charging: true)),
      LucideIcons.batteryCharging,
    );
    expect(
      batteryMetricIcon(const BatteryStatus(capacity: 50)),
      LucideIcons.battery,
    );
    expect(
      batteryMetricIcon(const BatteryStatus(capacity: 15)),
      LucideIcons.batteryLow,
    );
    expect(
      batteryMetricIcon(const BatteryStatus(capacity: 8)),
      LucideIcons.batteryWarning,
    );
  });
}
