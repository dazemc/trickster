import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/bar/media.dart' show formatVolumeLabel;
import 'package:trickster/src/bar/overlay_panel.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/state/sink_volume_bloc.dart';
import 'package:trickster/src/state/volume_osd_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/icons.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Listens to the default sink around one strip and asks the volume OSD bloc
/// to show or refresh the overlay on its output whenever a reading after the
/// first changes the level or mute state. Startup, the first reading, and
/// active-only changes are ignored.
class VolumeOsdListener extends StatefulWidget {
  const VolumeOsdListener({
    required this.barViewId,
    required this.accent,
    required this.side,
    required this.thickness,
    required this.enabled,
    required this.child,
    super.key,
  });

  final int barViewId;
  final WallpaperAccent accent;
  final SystemBarSide side;
  final double thickness;
  final bool enabled;
  final Widget child;

  @override
  State<VolumeOsdListener> createState() => _VolumeOsdListenerState();
}

class _VolumeOsdListenerState extends State<VolumeOsdListener> {
  VolumeOsdBloc? _osd;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _osd = context.read<VolumeOsdBloc>();
  }

  @override
  void didUpdateWidget(covariant VolumeOsdListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _dismiss();
    }
  }

  void _dismiss() {
    final osd = _osd;
    if (osd == null || osd.isClosed) {
      return;
    }
    try {
      osd.add(VolumeOsdDismissed(barViewId: widget.barViewId));
    } on StateError {
      // The bloc closed during teardown; there is no surface left to hide.
    }
  }

  @override
  void dispose() {
    _dismiss();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<SinkVolumeBloc, SinkVolumeState>(
      listenWhen: (previous, next) =>
          widget.enabled &&
          next.hasReading &&
          previous.hasReading &&
          (previous.volume != next.volume || previous.muted != next.muted),
      listener: (context, state) {
        final osd = _osd;
        if (osd == null || osd.isClosed) {
          return;
        }
        osd.add(
          VolumeOsdRequested(
            barViewId: widget.barViewId,
            accent: widget.accent,
            side: widget.side,
            thickness: widget.thickness,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// The contents of one automatic volume OSD surface: a transparent
/// click-through overlay with a card centered near the bottom showing the live
/// sink glyph, percentage, mute state, and a horizontal level track.
class VolumeOsdSurface extends StatelessWidget {
  const VolumeOsdSurface({required this.session, super.key});

  final VolumeOsdSession session;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: CustomSingleChildLayout(
          delegate: const VolumeOsdLayout(),
          child: _VolumeOsdCard(accent: session.accent),
        ),
      ),
    );
  }
}

/// Centres the OSD card near the bottom edge, clamped inside the output.
class VolumeOsdLayout extends SingleChildLayoutDelegate {
  const VolumeOsdLayout();

  static const double margin = 12;
  static const double bottomGap = 56;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.max(0.0, constraints.maxWidth - 2 * margin);
    return BoxConstraints(maxWidth: maxWidth);
  }

  double _clamp(double value, double max) =>
      value.clamp(0.0, max < 0 ? 0.0 : max);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = math.max(margin, size.width - childSize.width - margin);
    final maxY = math.max(margin, size.height - childSize.height - bottomGap);
    return Offset(
      _clamp((size.width - childSize.width) / 2, maxX),
      _clamp(size.height - childSize.height - bottomGap, maxY),
    );
  }

  @override
  bool shouldRelayout(VolumeOsdLayout oldDelegate) => false;
}

class _VolumeOsdCard extends StatelessWidget {
  const _VolumeOsdCard({required this.accent});

  final WallpaperAccent accent;

  @override
  Widget build(BuildContext context) {
    final volume = context.select((SinkVolumeBloc bloc) => bloc.state);
    final muted = volume.muted;
    final level = volume.volume.clamp(0.0, 1.0);
    final foreground = muted ? accent.color : ShellMediaColors.lightForeground;
    return DecoratedBox(
      key: const ValueKey<String>('volume-osd-panel'),
      decoration: overlayPanelDecoration(context, accent),
      child: SizedBox(
        width: 260,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    volumeGlyphFor(volume.volume, muted: muted),
                    key: const ValueKey<String>('volume-osd-icon'),
                    size: 22,
                    color: foreground,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    formatVolumeLabel(volume.volume),
                    key: const ValueKey<String>('volume-osd-value'),
                    style: ShellText.systemBarValue.copyWith(fontSize: 15),
                  ),
                  if (muted) ...[
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.mediaMuted,
                      key: const ValueKey<String>('volume-osd-muted'),
                      style: ShellText.systemBarCaption.copyWith(
                        color: accent.color,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                key: const ValueKey<String>('volume-osd-track'),
                height: 8,
                child: ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: ShellMediaColors.glassSurface),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          key: const ValueKey<String>('volume-osd-fill'),
                          widthFactor: muted ? 0 : level,
                          heightFactor: 1,
                          child: ColoredBox(color: accent.color),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
