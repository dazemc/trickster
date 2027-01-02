import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/services/battery.dart';
import 'package:trickster/src/services/network.dart';

/// Caption-slot glyph size shared by every metric pill.
const double metricIconSize = 13;

/// Gap between a metric glyph and a configured caption or reading.
const double metricIconGap = 5;

/// The Lucide glyph that identifies one metric module. Generic captions paint
/// this glyph alone; configured device/custom captions keep their text beside
/// it, and the full readable label stays in the tooltip and semantics.
IconData metricModuleIcon(String module) {
  return switch (module) {
    'cpu' => LucideIcons.cpu,
    'gpu' => LucideIcons.gpu,
    'vram' => LucideIcons.microchip,
    'ram' => LucideIcons.memoryStick,
    'temperature' => LucideIcons.thermometer,
    'disk' => LucideIcons.hardDrive,
    'brightness' => LucideIcons.sun,
    'keyboard_layout' => LucideIcons.keyboard,
    'media' => LucideIcons.music,
    'battery' => LucideIcons.battery,
    'network' => LucideIcons.network,
    'opencode' => LucideIcons.squareTerminal,
    'weather' => LucideIcons.cloudSun,
    _ => LucideIcons.gauge,
  };
}

/// The condition glyph for a wttr.in WWO weather code. Unknown codes fall
/// back to a plain cloud rather than guessing a condition.
IconData weatherCodeIcon(int? code) {
  return switch (code) {
    113 => LucideIcons.sun,
    116 => LucideIcons.cloudSun,
    119 || 122 => LucideIcons.cloud,
    143 || 248 || 260 => LucideIcons.cloudFog,
    185 || 263 || 266 || 281 || 284 || 293 || 353 => LucideIcons.cloudDrizzle,
    176 ||
    296 ||
    299 ||
    302 ||
    305 ||
    308 ||
    311 ||
    314 ||
    356 ||
    359 => LucideIcons.cloudRain,
    182 ||
    317 ||
    320 ||
    350 ||
    362 ||
    365 ||
    374 ||
    377 => LucideIcons.cloudHail,
    179 ||
    227 ||
    230 ||
    323 ||
    326 ||
    329 ||
    332 ||
    335 ||
    338 ||
    368 ||
    371 => LucideIcons.cloudSnow,
    200 || 386 || 389 || 392 || 395 => LucideIcons.cloudLightning,
    _ => LucideIcons.cloud,
  };
}

/// The network glyph mirrors the interface state: Wi-Fi steps down with the
/// signal, Ethernet keeps its port, limited links warn, and down/off links
/// cross out or unplug.
IconData networkMetricIcon(NetworkSample sample) {
  return switch (sample.pillState) {
    NetworkPillState.wifi => _wifiSignalIcon(sample.signalPercent),
    NetworkPillState.ethernet => LucideIcons.ethernetPort,
    NetworkPillState.connected => LucideIcons.network,
    NetworkPillState.linked => switch (sample.medium) {
      NetworkMedium.wifi => LucideIcons.wifi,
      NetworkMedium.ethernet => LucideIcons.ethernetPort,
      NetworkMedium.unknown => LucideIcons.network,
    },
    NetworkPillState.local => LucideIcons.network,
    NetworkPillState.limited => LucideIcons.triangleAlert,
    NetworkPillState.disconnected || NetworkPillState.disabled =>
      sample.medium == NetworkMedium.wifi
          ? LucideIcons.wifiOff
          : LucideIcons.unplug,
  };
}

IconData _wifiSignalIcon(int? signalPercent) {
  if (signalPercent == null) {
    return LucideIcons.wifi;
  }
  if (signalPercent >= 67) {
    return LucideIcons.wifiHigh;
  }
  if (signalPercent >= 34) {
    return LucideIcons.wifi;
  }
  if (signalPercent > 0) {
    return LucideIcons.wifiLow;
  }
  return LucideIcons.wifiZero;
}

/// The battery glyph reflects charging and the configured low/critical
/// thresholds; the percent keeps its own threshold tint.
IconData batteryMetricIcon(
  BatteryStatus status, {
  int warn = 20,
  int critical = 10,
}) {
  if (status.charging) {
    return LucideIcons.batteryCharging;
  }
  final capacity = status.capacity ?? 0;
  if (capacity <= critical) {
    return LucideIcons.batteryWarning;
  }
  if (capacity <= warn) {
    return LucideIcons.batteryLow;
  }
  return LucideIcons.battery;
}

/// One caption-slot glyph in the standard metric size and color.
Widget metricGlyph(IconData glyph, {required Color color, Key? key}) {
  return Icon(glyph, key: key, size: metricIconSize, color: color);
}
