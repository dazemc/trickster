import 'package:flutter/widgets.dart';

import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/stable_width.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/motion.dart';
import 'package:trickster/src/theme/tokens.dart';

/// One load meter: a caption tag naming the source, a sparkline of the recent
/// history, and the percentage. Identity comes from the tag, never from the
/// line color alone.
class LoadMeter extends StatelessWidget {
  const LoadMeter({
    required this.accent,
    required this.label,
    required this.current,
    required this.history,
    required this.capacity,
    this.valueColor,
    this.sparkline = true,
    this.vertical = false,
    this.readingText,
    this.readingUnit = '%',
    this.stacked = false,
    this.icon,
    this.showLabel = true,
    super.key,
  });

  static const Key sparklineKey = ValueKey<String>('load-sparkline');

  final WallpaperAccent accent;
  final String label;
  final double? current;
  final List<double> history;
  final int capacity;

  /// The metric's Lucide glyph painted in the caption slot. When null the
  /// meter falls back to the text caption alone.
  final IconData? icon;

  /// Whether the readable [label] paints beside [icon]. Generic captions
  /// hide it so the glyph carries the identity; configured device and custom
  /// captions keep their text. Semantics always retain [label].
  final bool showLabel;

  /// Overrides the percent text color when a threshold is crossed.
  final Color? valueColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  /// Vertical strips stack the caption over the percent.
  final bool vertical;

  /// Optional reading text, used by non-percent meters such as temperature.
  /// When null the meter renders the 0-1 [current] as a percentage.
  final String? readingText;

  /// Unit appended to the reading; defaults to `%`.
  final String readingUnit;

  /// Stacks the caption above the reading in a vertical strip.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final percent = ((current ?? 0.0) * 100).round();
    final text = readingText ?? '$percent';
    final unit = readingUnit;
    final captionColor = accent.captionColor();
    final captionStyle = ShellText.systemBarCaption.copyWith(
      color: captionColor,
    );
    final glyph = icon;
    final glyphWidget = glyph == null
        ? null
        : metricGlyph(glyph, color: captionColor);
    final valueStyle = withTabularFigures(
      ShellText.systemBarValue.copyWith(color: valueColor),
    );
    final unitStyle = withTabularFigures(
      ShellText.systemBarCaption.copyWith(color: captionColor),
    );
    // Every reading keeps the same cell in both orientations: `0` and `100`
    // share it, so samples never resize the meter.
    final readingWidth = readingText == null ? 34.0 : 44.0;
    if (vertical) {
      return Semantics(
        label: label,
        value: '$text$unit',
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (stacked)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (glyphWidget != null && showLabel)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          glyphWidget,
                          const SizedBox(width: metricIconGap),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: captionStyle,
                            ),
                          ),
                        ],
                      )
                    else if (glyphWidget != null)
                      glyphWidget
                    else
                      Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: captionStyle,
                      ),
                    SizedBox(
                      width: readingWidth,
                      child: Text(
                        '$text$unit',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: valueStyle,
                      ),
                    ),
                  ],
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (glyphWidget != null) ...[
                      glyphWidget,
                      if (showLabel) const SizedBox(width: metricIconGap),
                    ],
                    if (showLabel)
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: captionStyle,
                        ),
                      ),
                    const SizedBox(width: 4),
                    // Flexible so a strip narrower than the reserve can
                    // shrink the cell instead of overflowing it.
                    Flexible(
                      child: SizedBox(
                        width: readingWidth,
                        child: Text(
                          '$text$unit',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: valueStyle,
                        ),
                      ),
                    ),
                  ],
                ),
              if (sparkline) ...[
                const SizedBox(height: 3),
                RepaintBoundary(
                  child: CustomPaint(
                    key: sparklineKey,
                    size: const Size(38, 10),
                    painter: _SparklinePainter(
                      history: history,
                      capacity: capacity,
                      accent: accent.color,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Semantics(
      label: label,
      value: '$text$unit',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (glyphWidget != null) ...[
              glyphWidget,
              if (showLabel) const SizedBox(width: metricIconGap),
            ],
            if (showLabel)
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: Motion.duration(context, Motion.wallpaperReveal),
                  curve: Motion.standard,
                  style: captionStyle,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (sparkline) ...[
              const SizedBox(width: 6),
              RepaintBoundary(
                child: CustomPaint(
                  key: sparklineKey,
                  size: const Size(38, 14),
                  painter: _SparklinePainter(
                    history: history,
                    capacity: capacity,
                    accent: accent.color,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 7),
            SizedBox(
              width: readingWidth,
              child: Text.rich(
                TextSpan(
                  text: text,
                  style: valueStyle,
                  children: [TextSpan(text: unit, style: unitStyle)],
                ),
                textAlign: TextAlign.right,
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The percent tint for one meter reading: the configured threshold colors
/// when set, the shell telemetry defaults otherwise.
Color? meterValueColor({
  required double? current,
  required double warn,
  required double critical,
  Color? warnColor,
  Color? criticalColor,
}) {
  if (current == null) {
    return null;
  }
  if (current >= critical) {
    return criticalColor ?? ShellTelemetryColors.danger;
  }
  if (current >= warn) {
    return warnColor ?? ShellTelemetryColors.warning;
  }
  return null;
}

/// Maps [history] (oldest first, 0-1 values) onto sparkline points inside
/// [size]. The newest sample sits on the right edge; a partial history leaves
/// the left side empty so the line grows leftward as samples arrive.
@visibleForTesting
List<Offset> sparklinePoints(List<double> history, Size size, int capacity) {
  if (history.isEmpty || size.isEmpty || capacity < 2) {
    return const <Offset>[];
  }
  final step = size.width / (capacity - 1);
  return List<Offset>.generate(history.length, (index) {
    final fromEnd = history.length - 1 - index;
    return Offset(
      size.width - fromEnd * step,
      size.height * (1.0 - history[index].clamp(0.0, 1.0)),
    );
  }, growable: false);
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.history,
    required this.capacity,
    required this.accent,
  });

  final List<double> history;
  final int capacity;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final points = sparklinePoints(history, size, capacity);
    if (points.length < 2) {
      return;
    }
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      line.lineTo(point.dx, point.dy);
    }
    final fill = Path.from(line)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: 0.35),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.history != history ||
        oldDelegate.capacity != capacity ||
        oldDelegate.accent != accent;
  }
}
