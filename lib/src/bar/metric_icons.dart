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
    'clock' => LucideIcons.clock,
    'media' => LucideIcons.music,
    'workspaces' => LucideIcons.layers,
    'battery' => LucideIcons.battery,
    'network' => LucideIcons.network,
    'opencode' => LucideIcons.squareTerminal,
    _ => LucideIcons.gauge,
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
    NetworkPillState.disconnected ||
    NetworkPillState.disabled => sample.medium == NetworkMedium.wifi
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
