import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InkWell, Material, MaterialType, NoSplash, SystemMouseCursors;

import 'package:trickster/src/bar/blur_region.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/backdrop_blur.dart';
import 'package:trickster/src/theme/motion.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Marks a subtree as already painted inside a shared pill card. [SystemBarCard]
/// checks this and paints only its child, so modules grouped into one pill do
/// not stack translucent card chrome on top of each other.
class PillCardScope extends InheritedWidget {
  const PillCardScope({required this.bare, required super.child, super.key});

  final bool bare;

  static bool isBare(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<PillCardScope>()?.bare ??
        false;
  }

  @override
  bool updateShouldNotify(PillCardScope oldWidget) => oldWidget.bare != bare;
}

class SystemBarCard extends StatelessWidget {
  const SystemBarCard({
    required this.accent,
    required this.child,
    this.highlighted = false,
    this.focused = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
    super.key,
  });

  static const Key sheenKey = ValueKey<String>('pill-sheen');

  final WallpaperAccent accent;
  final Widget child;
  final bool highlighted;
  final bool focused;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (PillCardScope.isBare(context)) {
      return child;
    }
    final topFill = highlighted
        ? Color.lerp(accent.cardFillTop(), accent.color, 0.12)!
        : accent.cardFillTop();
    final bottomFill = highlighted
        ? Color.lerp(accent.cardFill(), accent.color, 0.08)!
        : accent.cardFill();
    final blurred = BackdropBlur.of(context);
    final content = Padding(
      padding: padding,
      child: Align(child: child),
    );
    return BlurRegion(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              blurred
                  ? ShellMediaColors.darkness.withValues(alpha: 0.3)
                  : topFill.withValues(alpha: 0.92),
              blurred
                  ? ShellMediaColors.darkness.withValues(alpha: 0.26)
                  : bottomFill.withValues(alpha: 0.88),
            ],
          ),
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          border: focused ? Border.all(color: accent.color, width: 1.5) : null,
        ),
        child: blurred
            ? CustomPaint(
                key: sheenKey,
                painter: const _GlassSheenPainter(),
                child: content,
              )
            : content,
      ),
    );
  }
}

/// Interactive pill: Semantics button plus tap, hover, and keyboard focus,
/// mirroring Denial's `_BatteryActionCard`. Highlight tints toward the
/// accent; focus adds the accent ring.
class TricksterActionCard extends StatefulWidget {
  const TricksterActionCard({
    required this.accent,
    required this.label,
    required this.onPressed,
    required this.child,
    this.hint,
    this.focusNode,
    super.key,
  });

  final WallpaperAccent accent;
  final String label;
  final String? hint;
  final VoidCallback onPressed;
  final Widget child;
  final FocusNode? focusNode;

  @override
  State<TricksterActionCard> createState() => _TricksterActionCardState();
}

class _TricksterActionCardState extends State<TricksterActionCard> {
  var _hovered = false;
  var _focused = false;
  FocusNode? _internalNode;

  FocusNode get _node => widget.focusNode ?? (_internalNode ??= FocusNode());

  @override
  void dispose() {
    _internalNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      hint: widget.hint,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: const BorderRadius.all(Radius.circular(999)),
            mouseCursor: SystemMouseCursors.click,
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Color(0x00000000)),
            focusNode: _node,
            onTap: widget.onPressed,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            child: SystemBarCard(
              accent: widget.accent,
              highlighted: _hovered || _focused,
              focused: _focused,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class SystemBarEntrance extends StatefulWidget {
  const SystemBarEntrance({
    required this.index,
    required this.horizontal,
    required this.child,
    super.key,
  });

  final int index;
  final bool horizontal;
  final Widget child;

  @override
  State<SystemBarEntrance> createState() => _SystemBarEntranceState();
}

class _SystemBarEntranceState extends State<SystemBarEntrance>
    with SingleTickerProviderStateMixin {
  static const double _slideDistance = 12.0;
  static const Duration _stagger = Duration(milliseconds: 60);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.cardSettle,
  );
  Timer? _delay;
  var _started = false;
  BlurRegionController? _blurRegions;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onAnimationTick);
  }

  /// The entrance translates the pill inside its repaint boundary, so the
  /// blur region must re-query the moving bounds on every animation frame.
  void _onAnimationTick() {
    _blurRegions?.resend();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _blurRegions = BlurRegionScope.maybeOf(context);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _delay?.cancel();
      _delay = null;
      _started = true;
      _controller.value = 1.0;
      return;
    }
    if (_started) {
      return;
    }
    _started = true;
    _delay = Timer(_stagger * widget.index, () {
      if (mounted) {
        _controller.forward();
      }
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _controller.removeListener(_onAnimationTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animation = CurvedAnimation(
      parent: _controller,
      curve: Motion.standard,
    );
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = animation.value;
        final travel = (1.0 - t) * _slideDistance;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: widget.horizontal ? Offset(travel, 0) : Offset(0, travel),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// A painted rim light for the dark glass backing: a bright top-left edge
/// fading to a faint opposite edge at the bottom-right, approximating the
/// compositor glass engine's specular rim a guest bar cannot run itself.
class _GlassSheenPainter extends CustomPainter {
  const _GlassSheenPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shader = ui.Gradient.linear(
      rect.topLeft,
      rect.bottomRight,
      const <Color>[
        Color(0x47ffffff),
        Color(0x08ffffff),
        Color(0x05ffffff),
        Color(0x1fffffff),
      ],
      const <double>[0, 0.42, 0.58, 1],
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(0.75),
        Radius.circular(size.shortestSide / 2),
      ),
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _GlassSheenPainter oldDelegate) => false;
}
