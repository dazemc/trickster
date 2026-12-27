import 'package:flutter/widgets.dart';

import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/theme/accent.dart';

/// One shared card around a module group's members and crossed-crescent
/// dividers. [SystemBarCard] renders the single outer fill/glass/sheen; the
/// [PillCardScope] below it makes each member's own [SystemBarCard] bare so
/// no pill stacks a second card inside it.
class ModuleGroupPill extends StatelessWidget {
  const ModuleGroupPill({
    required this.accent,
    required this.child,
    this.vertical = false,
    this.cardKey,
    super.key,
  });

  final WallpaperAccent accent;
  final Widget child;

  /// True on a vertical strip, where the outer card uses the compact vertical
  /// side padding.
  final bool vertical;

  /// Key placed on the one shared [SystemBarCard] (for tests and focus).
  final Key? cardKey;

  @override
  Widget build(BuildContext context) {
    return SystemBarCard(
      key: cardKey,
      accent: accent,
      padding: EdgeInsets.symmetric(horizontal: vertical ? 4 : 12),
      child: PillCardScope(bare: true, child: child),
    );
  }
}
