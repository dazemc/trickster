import 'package:flutter/widgets.dart';
import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/stable_width.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/battery.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

class BatteryPill extends StatelessWidget {
  const BatteryPill({
    required this.accent,
    required this.status,
    required this.onPressed,
    this.warn = 20,
    this.critical = 10,
    this.vertical = false,
    super.key,
  });

  final WallpaperAccent accent;
  final BatteryStatus status;
  final VoidCallback onPressed;
  final int warn;
  final int critical;

  /// Side strips keep the short glyph-and-percent layout.
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final capacity = status.capacity ?? 0;
    final state = _stateLabel(l10n, status);
    final detail = _timeLabel(l10n, status);
    final label =
        '${l10n.batteryTitle}, '
        '${l10n.batteryStateAndPercent(state, capacity)}'
        '${detail == null ? '' : ', $detail'}';
    final levelColor = status.charging
        ? null
        : capacity <= critical
        ? ShellTelemetryColors.danger
        : capacity <= warn
        ? ShellTelemetryColors.warning
        : null;
    final percentStyle = withTabularFigures(
      ShellText.systemBarValue.copyWith(color: levelColor),
    );
    return PillTooltip(
      accent: accent,
      label: label,
      child: TricksterActionCard(
        accent: accent,
        label: label,
        hint: l10n.batteryHint,
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            metricGlyph(
              batteryMetricIcon(status, warn: warn, critical: critical),
              color: accent.captionColor(),
            ),
            const SizedBox(width: 8),
            // `0%` through `100%` share one box, so a charge change never
            // moves the glyph or the pills after this one.
            StableWidthText(
              text: '$capacity%',
              samples: const <String>['0%', '9%', '99%', '100%'],
              style: percentStyle,
            ),
          ],
        ),
      ),
    );
  }
}

String _stateLabel(AppLocalizations l10n, BatteryStatus status) {
  return switch (status.state) {
    BatteryState.charging => l10n.batteryCharging,
    BatteryState.discharging => l10n.batteryDischarging,
    BatteryState.full => l10n.batteryFull,
    BatteryState.notCharging => l10n.batteryNotCharging,
    BatteryState.unknown =>
      status.charging ? l10n.batteryCharging : l10n.batteryDischarging,
  };
}

String? _timeLabel(AppLocalizations l10n, BatteryStatus status) {
  final toEmpty = status.timeToEmpty;
  if (toEmpty != null && toEmpty > Duration.zero) {
    return l10n.batteryTimeRemaining(_formatDuration(l10n, toEmpty));
  }
  final toFull = status.timeToFull;
  if (toFull != null && toFull > Duration.zero) {
    return l10n.batteryTimeToFull(_formatDuration(l10n, toFull));
  }
  return null;
}

String _formatDuration(AppLocalizations l10n, Duration duration) {
  final totalMinutes = (duration.inSeconds + 59) ~/ 60;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0 && minutes > 0) {
    return l10n.batteryDurationHoursMinutes(hours, minutes);
  }
  if (hours > 0) {
    return l10n.batteryDurationHours(hours);
  }
  return l10n.batteryDurationMinutes(minutes);
}
