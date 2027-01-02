import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Positions a measured overlay panel against the strip's inner edge,
/// centered on the click and clamped inside the output so a pill near a
/// corner never pushes it off screen.
///
/// [margin] is the gap kept between the panel and the strip's inner edge,
/// and from the output's other edges when clamping; `0` places the panel
/// flush against the strip. [offset] moves the panel this much further from
/// the strip's inner edge along the side's approaching axis; `0` leaves the
/// [margin] placement unchanged.
class OverlayPanelLayoutDelegate extends SingleChildLayoutDelegate {
  const OverlayPanelLayoutDelegate({
    required this.anchor,
    required this.side,
    this.margin = defaultMargin,
    this.offset = 0,
  });

  final Offset anchor;
  final SystemBarSide side;
  final double margin;
  final double offset;

  /// Gap used by overlays that float away from the strip edge.
  static const double defaultMargin = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return constraints.loosen();
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = math.max(margin, size.width - childSize.width - margin);
    final maxY = math.max(margin, size.height - childSize.height - margin);
    double clampX(double x) => x.clamp(margin, maxX).toDouble();
    double clampY(double y) => y.clamp(margin, maxY).toDouble();
    return switch (side) {
      SystemBarSide.top || SystemBarSide.hidden => Offset(
        clampX(anchor.dx - childSize.width / 2),
        clampY(anchor.dy + margin + offset),
      ),
      SystemBarSide.bottom => Offset(
        clampX(anchor.dx - childSize.width / 2),
        clampY(anchor.dy - childSize.height - margin - offset),
      ),
      SystemBarSide.left => Offset(
        clampX(anchor.dx + margin + offset),
        clampY(anchor.dy - childSize.height / 2),
      ),
      SystemBarSide.right => Offset(
        clampX(anchor.dx - childSize.width - margin - offset),
        clampY(anchor.dy - childSize.height / 2),
      ),
    };
  }

  @override
  bool shouldRelayout(OverlayPanelLayoutDelegate oldDelegate) {
    return oldDelegate.anchor != anchor ||
        oldDelegate.side != side ||
        oldDelegate.margin != margin ||
        oldDelegate.offset != offset;
  }
}

/// The panel fill every overlay shares: the pills' hosted-blur glass when
/// the host advertises it, the opaque accent fill otherwise. When [opacity]
/// is given, the fill is the accent card fill at that alpha instead (no
/// gradient; `0` fully transparent, `1` fully opaque); the border, radius, and
/// shadow stay unchanged either way.
BoxDecoration overlayPanelDecoration(
  BuildContext context,
  WallpaperAccent accent, {
  double? opacity,
}) {
  final fill = accent.cardFill();
  final explicitOpacity = opacity != null;
  final factor = opacity == null
      ? 1.0
      : opacity.isFinite
      ? opacity.clamp(0.0, 1.0).toDouble()
      : 1.0;
  final glass =
      !explicitOpacity &&
      context.select((CapabilitiesBloc bloc) => bloc.state.blur) &&
      context.select((SettingsBloc bloc) => bloc.state.appearance.blur);
  return BoxDecoration(
    color: explicitOpacity
        ? fill.withValues(alpha: factor)
        : (glass ? null : fill),
    gradient: !explicitOpacity && glass
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ShellMediaColors.darkness.withValues(alpha: 0.30),
              ShellMediaColors.darkness.withValues(alpha: 0.26),
            ],
          )
        : null,
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    border: Border.all(color: ShellMediaColors.glassSurface),
    boxShadow: const [
      BoxShadow(color: Color(0x88000000), blurRadius: 18, spreadRadius: 1),
    ],
  );
}
