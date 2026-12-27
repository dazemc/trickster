import 'package:flutter/widgets.dart';

/// Wraps an icon and, on hover, paints a smoothly enlarged copy through the
/// nearest [Overlay] so it pops above sibling cells and card chrome without
/// changing layout or hit targets. Requires an [Overlay] ancestor (the pills
/// wrap themselves in an unclipped sizing overlay).
class HoverIconOverlay extends StatefulWidget {
  const HoverIconOverlay({
    required this.hovered,
    required this.enabled,
    required this.icon,
    required this.overlayKey,
    this.scale = 2.0,
    this.duration = const Duration(milliseconds: 150),
    super.key,
  });

  final bool hovered;
  final bool enabled;
  final Widget icon;
  final Key overlayKey;
  final double scale;
  final Duration duration;

  @override
  State<HoverIconOverlay> createState() => _HoverIconOverlayState();
}

class _HoverIconOverlayState extends State<HoverIconOverlay>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  late final AnimationController _controller;
  late Animation<double> _scaleAnimation;
  var _hasOverlay = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener(_handleStatus);
    _scaleAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    ).drive(Tween<double>(begin: 1.0, end: widget.scale));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hasOverlay = Overlay.maybeOf(context) != null;
    if (widget.hovered && widget.enabled && _hasOverlay) {
      _scheduleShow();
    }
  }

  @override
  void didUpdateWidget(covariant HoverIconOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scale != widget.scale) {
      _scaleAnimation = CurvedAnimation(
        parent: _controller,
        curve: Curves.easeOut,
      ).drive(Tween<double>(begin: 1.0, end: widget.scale));
    }
    if (!widget.enabled) {
      _hideImmediately();
      return;
    }
    if (widget.hovered && (!oldWidget.hovered || !oldWidget.enabled)) {
      _scheduleShow();
    } else if (!widget.hovered && oldWidget.hovered) {
      _hide();
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.hovered) {
          return;
        }
        if (_portal.isShowing) {
          _portal.hide();
        }
      });
    }
  }

  void _scheduleShow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hasOverlay || !widget.hovered || !widget.enabled) {
        return;
      }
      if (!_portal.isShowing) {
        _portal.show();
      }
      _controller.forward();
    });
  }

  void _hide() {
    if (!_portal.isShowing) {
      return;
    }
    _controller.reverse();
  }

  void _hideImmediately() {
    _controller.stop();
    _controller.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || (_hasOverlay && widget.hovered && widget.enabled)) {
        return;
      }
      if (_portal.isShowing) {
        _portal.hide();
      }
    });
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = CompositedTransformTarget(link: _link, child: widget.icon);
    if (!_hasOverlay) {
      return target;
    }
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        return OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          minHeight: 0,
          maxHeight: double.infinity,
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: Alignment.center,
            followerAnchor: Alignment.center,
            child: IgnorePointer(
              child: ScaleTransition(
                scale: _scaleAnimation,
                alignment: Alignment.center,
                child: KeyedSubtree(key: widget.overlayKey, child: widget.icon),
              ),
            ),
          ),
        );
      },
      child: target,
    );
  }
}
