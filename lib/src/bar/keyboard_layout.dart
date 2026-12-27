import 'package:flutter/widgets.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/stable_width.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/keyboard_layout.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Keyboard glyph plus the active short layout. The full caption and layout
/// set live in the hover tooltip and semantics. No click target.
class KeyboardLayoutPill extends StatelessWidget {
  const KeyboardLayoutPill({
    required this.accent,
    required this.state,
    this.vertical = false,
    super.key,
  });

  final WallpaperAccent accent;
  final KeyboardLayoutState state;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    if (!state.hasLayout) {
      return const SizedBox.shrink();
    }
    final caption = context.l10n.metricKeyboardLayout;
    final active = state.active!;
    final layouts = state.names.isEmpty
        ? active
        : state.names.map((name) => name.toUpperCase()).join(' / ');
    final captionColor = accent.captionColor();
    final keyboardIcon = metricGlyph(
      metricModuleIcon('keyboard_layout'),
      color: captionColor,
    );
    final valueStyle = ShellText.systemBarValue;
    // Reserve the widest layout in the configured set, so switching the
    // active layout changes the glyphs but not the pill's width.
    final activeSamples = <String>{
      active,
      for (final name in state.names) name.toUpperCase(),
    };
    final labels = Semantics(
      label: caption,
      value: active,
      child: ExcludeSemantics(
        child: vertical
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  keyboardIcon,
                  const SizedBox(height: 2),
                  StableWidthText(
                    text: active,
                    samples: activeSamples,
                    style: valueStyle,
                    alignment: Alignment.center,
                  ),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  keyboardIcon,
                  const SizedBox(width: metricIconGap),
                  StableWidthText(
                    text: active,
                    samples: activeSamples,
                    style: valueStyle,
                  ),
                ],
              ),
      ),
    );
    return PillTooltip(
      accent: accent,
      label: '$caption $active · ${context.l10n.keyboardLayoutNames(layouts)}',
      child: SystemBarCard(
        accent: accent,
        padding: EdgeInsets.symmetric(horizontal: vertical ? 6 : 12),
        child: labels,
      ),
    );
  }
}
