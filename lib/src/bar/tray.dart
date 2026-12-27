import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/bar/flow.dart';
import 'package:trickster/src/bar/hover_icon_overlay.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/running_crescent.dart';
import 'package:trickster/src/layout/shell_keys.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/tray_bloc.dart';
import 'package:trickster/src/state/tray_menu.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

class TrayPill extends StatelessWidget {
  const TrayPill({
    required this.accent,
    required this.items,
    required this.onActivate,
    this.side = SystemBarSide.top,
    this.thickness = 32,
    this.vertical = false,
    super.key,
  });

  final WallpaperAccent accent;
  final List<SystemTrayItem> items;
  final void Function(SystemTrayItem item, Offset position) onActivate;

  /// Which edge the strip sits on; menus open toward the output's interior.
  final SystemBarSide side;

  /// Cross-axis size of the strip band, used to keep menus off the bar.
  final double thickness;

  /// Side strips stack their items instead of laying them in a row.
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    return Overlay.wrap(
      clipBehavior: Clip.none,
      alwaysSizeToContent: true,
      child: SystemBarCard(
        accent: accent,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: BarFlow(
          horizontal: !vertical,
          alignment: MainAxisAlignment.start,
          spacing: 2,
          // The tray wraps inside its pill; items keep their natural size.
          children: [
            for (final item in items)
              TrayItemButton(
                key: ValueKey<String>('tray-item-${item.id}'),
                accent: accent,
                item: item,
                onActivate: onActivate,
                side: side,
                thickness: thickness,
              ),
          ],
        ),
      ),
    );
  }
}

class TrayItemButton extends StatefulWidget {
  const TrayItemButton({
    required this.accent,
    required this.item,
    required this.onActivate,
    this.side = SystemBarSide.top,
    this.thickness = 32,
    this.tooltipDelay = const Duration(milliseconds: 500),
    super.key,
  });

  static const double hitExtent = 22;

  /// Matches the apps segment's 10 px icon extent: a 10 px icon in the 22 px cell keeps a
  /// ~2 logical px gap to the top crescent's inner circle (11 px would leave
  /// ~1.3 px, 12 px only ~0.6 px at the top corners).
  static const double iconExtent = 10;
  static const double attentionDotExtent = 4;

  final WallpaperAccent accent;
  final SystemTrayItem item;
  final void Function(SystemTrayItem item, Offset position) onActivate;
  final SystemBarSide side;
  final double thickness;

  /// Hover intent delay before the tooltip appears.
  final Duration tooltipDelay;

  @override
  State<TrayItemButton> createState() => _TrayItemButtonState();
}

class _TrayItemButtonState extends State<TrayItemButton>
    with SingleTickerProviderStateMixin {
  Offset? _primaryPosition;
  var _focused = false;
  var _hovered = false;
  var _disableAnimations = false;
  var _attentionInitialized = false;
  OverlayTooltipBloc? _tooltip;
  Timer? _tooltipTimer;
  late final AnimationController _pendulum;

  @override
  void initState() {
    super.initState();
    _pendulum = AnimationController(
      vsync: this,
      duration: RunningCrescentPendulum.period,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tooltip = context.read<OverlayTooltipBloc>();
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disabled != _disableAnimations) {
      _disableAnimations = disabled;
      _syncAttention();
    }
    if (!_attentionInitialized) {
      _attentionInitialized = true;
      _syncAttention();
    }
  }

  @override
  void didUpdateWidget(covariant TrayItemButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.status != widget.item.status) {
      _syncAttention();
    }
  }

  void _syncAttention() {
    final attention = widget.item.status == SystemTrayStatus.needsAttention;
    if (attention && !_disableAnimations) {
      if (!_pendulum.isAnimating) {
        _pendulum.duration = RunningCrescentPendulum.period;
        _pendulum.value = 0;
        _pendulum.repeat();
      }
    } else if (_pendulum.isAnimating) {
      _pendulum.stop();
      _pendulum.reset();
    }
  }

  @override
  void dispose() {
    _pendulum.dispose();
    _tooltipTimer?.cancel();
    _tooltip?.add(OverlayTooltipDismissed(itemId: widget.item.id));
    super.dispose();
  }

  String get _tooltipLabel {
    final l10n = context.l10n;
    return widget.item.title.isNotEmpty
        ? widget.item.title
        : widget.item.iconName.isNotEmpty
        ? widget.item.iconName
        : l10n.trayItemFallbackLabel;
  }

  void _handleEnter(PointerEnterEvent event) {
    if (!_hovered) {
      setState(() => _hovered = true);
    }
    final tooltip = _tooltip;
    if (tooltip == null) {
      return;
    }
    _tooltipTimer?.cancel();
    _tooltipTimer = Timer(widget.tooltipDelay, () {
      _tooltipTimer = null;
      if (!mounted) {
        return;
      }
      tooltip.add(
        OverlayTooltipRequested(
          barViewId: View.of(context).viewId,
          itemId: widget.item.id,
          label: _tooltipLabel,
          accent: widget.accent,
          click: _center(),
          side: widget.side,
          thickness: widget.thickness,
        ),
      );
    });
  }

  void _handleExit(PointerExitEvent event) {
    if (_hovered) {
      setState(() => _hovered = false);
    }
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    _tooltip?.add(OverlayTooltipDismissed(itemId: widget.item.id));
  }

  void _hideTooltip() {
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    _tooltip?.add(OverlayTooltipDismissed(itemId: widget.item.id));
  }

  Offset _center() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) {
      return Offset.zero;
    }
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  Future<void> _openContextMenu(Offset position) async {
    _hideTooltip();
    final menu = context.read<TrayMenuBloc>();
    final bloc = context.read<TrayBloc>();
    if (menu.state.isOpen) {
      menu.add(const TrayMenuDismissed());
      return;
    }
    final entries = await bloc.loadMenu(widget.item);
    if (!mounted) {
      return;
    }
    final visible = entries
        ?.where((entry) => entry.visible)
        .toList(growable: false);
    if (visible == null || visible.isEmpty) {
      await bloc.invoke(widget.item, SystemTrayAction.contextMenu, position);
      return;
    }
    menu.add(
      TrayMenuRequested(
        barViewId: View.of(context).viewId,
        item: widget.item,
        entries: visible,
        accent: widget.accent,
        click: position,
        side: widget.side,
        thickness: widget.thickness,
      ),
    );
  }

  Future<void> _activatePrimary(Offset position) async {
    if (widget.item.primaryOpensMenu) {
      await _openContextMenu(position);
      return;
    }
    _hideTooltip();
    widget.onActivate(widget.item, position);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final attention = item.status == SystemTrayStatus.needsAttention;
    final pendulum = attention && !_disableAnimations;
    final passive = item.status == SystemTrayStatus.passive;
    final l10n = context.l10n;
    final crescent = RunningCrescent(
      key: ValueKey<String>('tray-running-${item.id}'),
      color: widget.accent.color,
      side: RunningCrescentSide.top,
    );
    final label = item.title.isNotEmpty
        ? item.title
        : item.iconName.isNotEmpty
        ? item.iconName
        : l10n.trayItemFallbackLabel;
    return Semantics(
      button: true,
      label: label,
      value: switch (item.status) {
        SystemTrayStatus.passive => l10n.trayStatusPassive,
        SystemTrayStatus.active => l10n.trayStatusActive,
        SystemTrayStatus.needsAttention => l10n.trayStatusNeedsAttention,
      },
      hint: l10n.trayItemHint,
      onTap: () => unawaited(_activatePrimary(_center())),
      child: ExcludeSemantics(
        child: MouseRegion(
          onEnter: _handleEnter,
          onExit: _handleExit,
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.click,
            onShowFocusHighlight: (value) => setState(() => _focused = value),
            actions: <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (intent) {
                  unawaited(_activatePrimary(_center()));
                  return null;
                },
              ),
              ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                onInvoke: (intent) {
                  unawaited(_activatePrimary(_center()));
                  return null;
                },
              ),
              TrayMenuIntent: CallbackAction<TrayMenuIntent>(
                onInvoke: (intent) {
                  unawaited(_openContextMenu(_center()));
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => _primaryPosition = details.globalPosition,
              onTap: () =>
                  unawaited(_activatePrimary(_primaryPosition ?? _center())),
              onSecondaryTapDown: (details) =>
                  unawaited(_openContextMenu(details.globalPosition)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.accent.color.withValues(
                    alpha: _focused ? 0.12 : 0.0,
                  ),
                  border: _focused
                      ? Border.all(color: widget.accent.color, width: 1.5)
                      : null,
                ),
                child: SizedBox.square(
                  dimension: TrayItemButton.hitExtent,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Center(
                        child: HoverIconOverlay(
                          hovered: _hovered,
                          enabled: !_disableAnimations,
                          overlayKey: ValueKey<String>('tray-hover-${item.id}'),
                          icon: Opacity(
                            opacity: passive ? 0.52 : 1,
                            child: RepaintBoundary(
                              child: SizedBox.square(
                                dimension: TrayItemButton.iconExtent,
                                child: _TrayIcon(item: item),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: pendulum
                            ? AnimatedBuilder(
                                key: ValueKey<String>(
                                  'tray-attention-${item.id}',
                                ),
                                animation: _pendulum,
                                builder: (context, child) {
                                  final angle =
                                      RunningCrescentPendulum.rotationAt(
                                        _pendulum.value,
                                      );
                                  return Transform.rotate(
                                    angle: angle,
                                    child: child,
                                  );
                                },
                                child: crescent,
                              )
                            : crescent,
                      ),
                      // With animations disabled the pendulum is skipped; a
                      // static bottom-center dot still marks attention where
                      // the static top crescent leaves it clear.
                      if (attention && !pendulum)
                        Positioned(
                          bottom: 0,
                          left:
                              (TrayItemButton.hitExtent -
                                  TrayItemButton.attentionDotExtent) /
                              2,
                          child: DecoratedBox(
                            key: ValueKey<String>('tray-attention-${item.id}'),
                            decoration: BoxDecoration(
                              color: widget.accent.color,
                              shape: BoxShape.circle,
                            ),
                            child: const SizedBox.square(
                              dimension: TrayItemButton.attentionDotExtent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrayIcon extends StatelessWidget {
  const _TrayIcon({required this.item});

  final SystemTrayItem item;

  @override
  Widget build(BuildContext context) {
    final pixmap = item.iconPixmap;
    return pixmap == null
        ? const _TrayIconPlaceholder()
        : _RawTrayIcon(pixmap: pixmap);
  }
}

class _RawTrayIcon extends StatefulWidget {
  const _RawTrayIcon({required this.pixmap});

  final SystemTrayIconPixmap pixmap;

  @override
  State<_RawTrayIcon> createState() => _RawTrayIconState();
}

class _RawTrayIconState extends State<_RawTrayIcon> {
  ui.Image? _decoded;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void didUpdateWidget(covariant _RawTrayIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pixmap != widget.pixmap) {
      unawaited(_decode());
    }
  }

  Future<void> _decode() async {
    final generation = ++_generation;
    final pixmap = widget.pixmap;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? decoded;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(pixmap.rgba);
      descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: pixmap.width,
        height: pixmap.height,
        rowBytes: pixmap.width * 4,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      codec = await descriptor.instantiateCodec();
      decoded = (await codec.getNextFrame()).image;
    } on Object {
      decoded?.dispose();
      decoded = null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
    if (!mounted || generation != _generation) {
      decoded?.dispose();
      return;
    }
    final previous = _decoded;
    setState(() => _decoded = decoded);
    previous?.dispose();
  }

  @override
  void dispose() {
    _generation += 1;
    _decoded?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _decoded;
    if (image == null) {
      return const _TrayIconPlaceholder();
    }
    return RawImage(
      image: image,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }
}

class _TrayIconPlaceholder extends StatelessWidget {
  const _TrayIconPlaceholder();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(4)),
        border: Border.all(
          color: ShellMediaColors.lightForegroundSecondary.withValues(
            alpha: 0.5,
          ),
        ),
      ),
    );
  }
}
