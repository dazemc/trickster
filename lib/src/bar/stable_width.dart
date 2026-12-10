import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Stable-width text for pills whose data changes while the bar runs.
///
/// A pill that lets each new value choose its own intrinsic width makes every
/// later pill (and the whole strip) shift. The helpers here reserve the extent
/// of the widest value a field can paint, measured from the style that will
/// actually render, so live data rewrites the glyphs inside a fixed box.
/// Settings and mode changes may still select a different box; data may not.
///
/// Measurement is one [TextPainter] layout per sample and happens in `build`,
/// never in a paint or layout callback. Pills sample a handful of widest-case
/// strings, so the cost is negligible against the value change that triggered
/// the rebuild.

/// Adds [FontFeature.tabularFigures] to [style], keeping features it already
/// carries. Monospace stacks already give digits an equal advance; tabular
/// figures keep fallback faces (proportional Latin, CJK) from reflowing a
/// value when a `1` becomes a `4`.
TextStyle withTabularFigures(TextStyle style) {
  return style.copyWith(
    fontFeatures: <FontFeature>[
      ...?style.fontFeatures,
      const FontFeature.tabularFigures(),
    ],
  );
}

/// One line's painted width under the current direction and text scale.
double measureSpanWidth(BuildContext context, InlineSpan span) {
  final painter = TextPainter(
    text: span,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The widest of [samples] in [style].
///
/// [samples] must cover every value the field can paint; callers derive them
/// from the widest valid number (`100%`), the configured format's widest
/// template, or the localized vocabulary. A sample shorter than a later value
/// would let that value widen the pill.
double reservedTextWidth(
  BuildContext context,
  Iterable<String> samples,
  TextStyle style,
) {
  var widest = 0.0;
  for (final sample in samples) {
    widest = math.max(
      widest,
      measureSpanWidth(context, TextSpan(text: sample, style: style)),
    );
  }
  return widest;
}

/// A single text line held in a fixed, measured box.
///
/// The visible text ellipsizes if it somehow exceeds the reserve; semantics
/// and the pill tooltip label live outside this widget and keep the full
/// value.
class StableWidthText extends StatelessWidget {
  const StableWidthText({
    required this.text,
    required this.samples,
    required this.style,
    this.alignment = Alignment.centerLeft,
    this.extent,
    super.key,
  });

  /// The value to paint now.
  final String text;

  /// Strings that bound the field's width; see [reservedTextWidth].
  final Iterable<String> samples;

  final TextStyle style;

  /// Where [text] sits inside the reserved box.
  final AlignmentGeometry alignment;

  /// Overrides the measured extent, for callers that deliberately cap it
  /// (a side strip's identity text, for example).
  final double? extent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: extent ?? reservedTextWidth(context, samples, style),
      child: Align(
        alignment: alignment,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }
}
