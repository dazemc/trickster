import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The shared module-group divider mark: two slender accent crescents tilted
/// in opposite diagonals (±40°) whose centers overlap, visibly crossing at the
/// middle into an X-like twin-crescent mark. On a horizontal strip it occupies
/// a 16x22 box centered in the 22 px band; on a vertical strip the motif
/// rotates 90 degrees into a 22x16 box.
///
/// The painter scales the motif down if a smaller band constrains it, so a
/// grouped pill never overflows or clips its divider.
class CrossedCrescentDivider extends StatelessWidget {
  const CrossedCrescentDivider({
    required this.color,
    this.vertical = false,
    super.key,
  });

  final Color color;

  /// True on a vertical strip: rotates the motif 90 degrees.
  final bool vertical;

  static const double motifWidth = 16;
  static const double motifHeight = 22;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: vertical
          ? const Size(motifHeight, motifWidth)
          : const Size(motifWidth, motifHeight),
      painter: CrossedCrescentPainter(color: color, vertical: vertical),
    );
  }
}

class CrossedCrescentPainter extends CustomPainter {
  const CrossedCrescentPainter({required this.color, this.vertical = false});

  final Color color;
  final bool vertical;

  /// Tilt of each crescent away from the vertical, ±40 degrees.
  static const double tilt = 40 * math.pi / 180;

  // Local parenthesis crescent centered on its bounding box before tilt:
  // pointed tips at y = ±11, outer bow +0.75, inner bow -0.35.
  static const List<Offset> _localControls = <Offset>[
    Offset(-0.75, 11),
    Offset(2.25, 0),
    Offset(-0.75, -11),
    Offset(0.05, 0),
  ];

  static List<Offset> _rotatePoints(List<Offset> points, double angle) {
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    return <Offset>[
      for (final point in points)
        Offset(
          point.dx * cos - point.dy * sin,
          point.dx * sin + point.dy * cos,
        ),
    ];
  }

  static List<double> _axisBounds(double p0, double control, double p2) {
    var low = math.min(p0, p2);
    var high = math.max(p0, p2);
    final denominator = p0 - 2 * control + p2;
    if (denominator.abs() > 1e-9) {
      final t = (p0 - control) / denominator;
      if (t > 0 && t < 1) {
        final value =
            (1 - t) * (1 - t) * p0 + 2 * t * (1 - t) * control + t * t * p2;
        low = math.min(low, value);
        high = math.max(high, value);
      }
    }
    return <double>[low, high];
  }

  /// Exact bounds of the two quadratic curves in [points]
  /// (p0 -> control0 -> p2 -> control1 -> p0).
  static Rect _boundsOf(List<Offset> points) {
    final curves = <(Offset, Offset, Offset)>[
      (points[0], points[1], points[2]),
      (points[2], points[3], points[0]),
    ];
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final (p0, control, p2) in curves) {
      final xb = _axisBounds(p0.dx, control.dx, p2.dx);
      final yb = _axisBounds(p0.dy, control.dy, p2.dy);
      minX = math.min(minX, xb[0]);
      maxX = math.max(maxX, xb[1]);
      minY = math.min(minY, yb[0]);
      maxY = math.max(maxY, yb[1]);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static List<Offset> _centerPoints(List<Offset> points) {
    final bounds = _boundsOf(points);
    final offset = bounds.center;
    return <Offset>[for (final point in points) point - offset];
  }

  static Path _pathFrom(List<Offset> points, Offset center, double scale) {
    Offset at(int index) => points[index] * scale + center;
    final top = at(0);
    final outer = at(1);
    final bottom = at(2);
    final inner = at(3);
    return Path()
      ..moveTo(top.dx, top.dy)
      ..quadraticBezierTo(outer.dx, outer.dy, bottom.dx, bottom.dy)
      ..quadraticBezierTo(inner.dx, inner.dy, top.dx, top.dy)
      ..close();
  }

  /// The two oppositely tilted crescent paths for a divider box of [size].
  List<Path> buildPaths(Size size) {
    var first = _centerPoints(_rotatePoints(_localControls, tilt));
    // The second crescent mirrors the first across the vertical midline:
    // opposite diagonal, coincident bounding center, overlapping at the middle.
    var second = <Offset>[
      for (final point in first) Offset(-point.dx, point.dy),
    ];
    if (vertical) {
      first = _centerPoints(_rotatePoints(first, math.pi / 2));
      second = _centerPoints(_rotatePoints(second, math.pi / 2));
    }
    final natural = _boundsOf(first);
    final scale = math.min(
      1.0,
      math.min(size.width / natural.width, size.height / natural.height),
    );
    final center = size.center(Offset.zero);
    return <Path>[
      _pathFrom(first, center, scale),
      _pathFrom(second, center, scale),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    for (final path in buildPaths(size)) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CrossedCrescentPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.vertical != vertical;
}
