import 'package:flutter/widgets.dart';
import 'package:trickster/src/bar/format.dart';
import 'package:trickster/src/bar/meter.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/ram.dart';
import 'package:trickster/src/theme/accent.dart';

class RamPill extends StatelessWidget {
  const RamPill({
    required this.accent,
    required this.sample,
    this.warn = 0.85,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
    this.vertical = false,
    super.key,
  });

  final WallpaperAccent accent;
  final RamSample sample;
  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final current = sample.current;
    if (current == null) {
      return const SizedBox.shrink();
    }
    final customLabel =
        captionSource == MeterCaptionSource.custom &&
            (captionPrefix?.isNotEmpty ?? false)
        ? captionPrefix
        : null;
    final label = customLabel ?? context.l10n.metricRam;
    final swap = sample.swapFraction;
    final swapUsed = sample.swapUsedBytes;
    final swapTotal = sample.swapTotalBytes;
    final swapDetail = swap == null || swapUsed == null || swapTotal == null
        ? ''
        : ' · ${context.l10n.swapUsageDetail((swap * 100).round(), formatIecBytes(swapUsed), formatIecBytes(swapTotal))}';
    return PillTooltip(
      accent: accent,
      label: '$label ${(current * 100).round()}%$swapDetail',
      child: SystemBarCard(
        accent: accent,
        padding: EdgeInsets.symmetric(horizontal: vertical ? 6 : 12),
        child: LoadMeter(
          accent: accent,
          label: label,
          icon: metricModuleIcon('ram'),
          showLabel: customLabel != null,
          current: current,
          history: sample.history,
          capacity: RamSample.capacity,
          valueColor: meterValueColor(
            current: current,
            warn: warn,
            critical: critical,
            warnColor: warnColor,
            criticalColor: criticalColor,
          ),
          sparkline: sparkline,
          vertical: vertical,
        ),
      ),
    );
  }
}
