import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// Which side of an icon cell a [RunningCrescent] wraps.
enum RunningCrescentSide {
  /// Running pins: thick at bottom center, pointed tips up the sides.
  bottom,

  /// Tray items: thick at top center, pointed tips down the sides.
  top,

  /// Unpinned running windows: thick at right center, pointed tips up/down.
  right,
}

/// Pendulum motion used for launch clicks and attention/urgency states:
/// the crescent starts at 3/4 amplitude on one side, swings to 3/4 on the
/// other, grows through 5/6 and full sweep, then reverses back to 3/4 and
/// loops smoothly. The oscillation and its envelope are cosine-shaped, so the
/// tips ease in and out at every extremum.
class RunningCrescentPendulum {
  const RunningCrescentPendulum._();

  static const Duration period = Duration(milliseconds: 2400);

  /// Full back-and-forth oscillations per [period]. Three oscillations give
  /// six half-swings, growing then reversing.
  static const int swingsPerCycle = 3;

  /// Maximum rotation offset from the static side position, in radians.
  static const double maxSweep = 3 * math.pi / 4;

  /// Fraction of [maxSweep] at the start/end of the loop (3/4 up a side).
  static const double startAmplitude = 0.75;

  static double _phase(double phase) => phase - phase.floorToDouble();

  /// Amplitude envelope in [startAmplitude, 1] as a smooth cosine curve.
  static double amplitudeAt(double phase) {
    final t = _phase(phase);
    return startAmplitude +
        (1 - startAmplitude) * (0.5 - 0.5 * math.cos(2 * math.pi * t));
  }

  /// Rotation offset in radians around the icon center at [phase] (0..1
  /// loops). Positive is clockwise screen rotation.
  static double rotationAt(double phase) {
    final t = _phase(phase);
    return maxSweep *
        amplitudeAt(t) *
        math.cos(2 * math.pi * swingsPerCycle * t);
  }
}

/// Accent running indicator: a crescent-moon band. The default hugs the bottom
/// of an app cell (thick at bottom center, pointed tips up the sides).
/// [RunningCrescentSide.top] draws the vertically mirrored crescent that wraps
/// the top of a tray icon, and [RunningCrescentSide.right] draws the
/// quarter-turned crescent to the right of an unpinned running window icon.
class RunningCrescent extends StatelessWidget {
  const RunningCrescent({
    required this.color,
    this.side = RunningCrescentSide.bottom,
    super.key,
  });

  final Color color;

  /// Which side of the cell the crescent wraps.
  final RunningCrescentSide side;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: RunningCrescentPainter(color: color, side: side),
      ),
    );
  }
}

/// Paints the crescent as the boundary of an outer circle minus an offset
/// inner circle. For the default bottom orientation the outer arc spans the
/// lower 3/4 circle from the upper-right to the upper-left tip; the inner
/// circle intersects it exactly at those tips, so the band is
/// [bottomThickness] thick at bottom center and tapers smoothly to zero at
/// both ends. The inner hole stays outside the centered 10x10 icon with a
/// ~2 px gap. [side] mirrors or rotates the same geometry vertically or onto
/// the right side of the cell.
class RunningCrescentPainter extends CustomPainter {
  const RunningCrescentPainter({
    required this.color,
    this.side = RunningCrescentSide.bottom,
  });

  final Color color;

  /// Which side of the cell the crescent wraps.
  final RunningCrescentSide side;

  static const double outerRadius = 10.8;
  static const double bottomThickness = 2.0;
  static const double startAngle = -math.pi / 4;
  static const double sweepAngle = 3 * math.pi / 2;

  /// Upward offset of the inner circle center that puts the circle
  /// intersections at the ±45° outer arc tips while keeping
  /// [bottomThickness]. The inner circle clears the centered 10x10 icon with
  /// ~2 logical px of empty space at its closest corner.
  static double get innerOffset {
    const r = outerRadius;
    const t = bottomThickness;
    return (2 * r * t - t * t) / (2 * r - 2 * t + math.sqrt(2) * r);
  }

  static double get innerRadius => outerRadius - bottomThickness + innerOffset;

  /// Radial thickness of the crescent at [angle] (screen coordinates: 0 is
  /// right, +π/2 is bottom) for [side]. Zero at the two tips, maximal at the
  /// centre of the wrapped side.
  static double thicknessAt(
    double angle, {
    RunningCrescentSide side = RunningCrescentSide.bottom,
  }) {
    switch (side) {
      case RunningCrescentSide.bottom:
        break;
      case RunningCrescentSide.top:
        angle = -angle;
      case RunningCrescentSide.right:
        angle += math.pi / 2;
    }
    final offset = innerOffset;
    final radius = innerRadius;
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    final innerHit =
        -offset * sin +
        math.sqrt(math.max(0, radius * radius - offset * offset * cos * cos));
    return math.max(0, outerRadius - innerHit);
  }

  Path _bottomPath(Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = Rect.fromCircle(center: center, radius: outerRadius);
    final inner = Rect.fromCircle(
      center: Offset(center.dx, center.dy - innerOffset),
      radius: innerRadius,
    );
    final tipX = outerRadius * math.cos(math.pi / 4);
    final tipY = -outerRadius * math.sin(math.pi / 4);
    final innerTipY = tipY + innerOffset;
    final innerStart = math.atan2(innerTipY, -tipX);
    final innerEnd = math.atan2(innerTipY, tipX);
    final innerSweep = -(2 * math.pi - (innerEnd - innerStart));
    return Path()
      ..arcTo(outer, startAngle, sweepAngle, true)
      ..arcTo(inner, innerStart, innerSweep, false)
      ..close();
  }

  /// Builds the closed crescent path for a cell of [size].
  Path buildPath(Size size) {
    final path = _bottomPath(size);
    switch (side) {
      case RunningCrescentSide.bottom:
        return path;
      case RunningCrescentSide.top:
        // Mirror y -> size.height - y around the horizontal midline.
        final flip = Float64List.fromList(<double>[
          1, 0, 0, 0, //
          0, -1, 0, 0, //
          0, 0, 1, 0, //
          0, size.height, 0, 1, //
        ]);
        return path.transform(flip);
      case RunningCrescentSide.right:
        // Rotate -90 degrees around the cell center: bottom -> right.
        final cx = size.width / 2;
        final cy = size.height / 2;
        final turn = Float64List.fromList(<double>[
          0, -1, 0, 0, //
          1, 0, 0, 0, //
          0, 0, 1, 0, //
          cx - cy, cx + cy, 0, 1, //
        ]);
        return path.transform(turn);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      buildPath(size),
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant RunningCrescentPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.side != side;
}
