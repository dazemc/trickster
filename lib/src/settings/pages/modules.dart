import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' show Scrollbar;
import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/module_options.dart';
import 'package:trickster/src/settings/modules_bloc.dart';
import 'package:trickster/src/settings/settings_theme.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Pulls a module's display name from the shared catalog.
String moduleLabel(AppLocalizations l10n, String module) {
  return switch (module) {
    'workspaces' => l10n.moduleWorkspaces,
    'apps' => l10n.moduleApps,
    'media' => l10n.moduleMedia,
    'cpu' => l10n.moduleCpu,
    'gpu' => l10n.moduleGpu,
    'vram' => l10n.moduleVram,
    'ram' => l10n.moduleRam,
    'temperature' => l10n.moduleTemperature,
    'disk' => l10n.moduleDisk,
    'keyboard_layout' => l10n.moduleKeyboardLayout,
    'brightness' => l10n.moduleBrightness,
    'battery' => l10n.moduleBattery,
    'network' => l10n.moduleNetwork,
    'clock' => l10n.moduleClock,
    'opencode' => l10n.moduleOpencode,
    _ => module,
  };
}

/// The configured group containing [module], or null when it is ungrouped.
List<String>? moduleGroupContaining(BarSettings settings, String module) {
  return moduleGroupContainingIn(settings.moduleGroups, module);
}

List<String>? moduleGroupContainingIn(
  List<List<String>> groups,
  String module,
) {
  for (final group in groups) {
    if (group.contains(module)) {
      return group;
    }
  }
  return null;
}

String _reasonLabel(AppLocalizations l10n, ModuleUnavailableReason reason) {
  return switch (reason) {
    ModuleUnavailableReason.noBattery => l10n.settingsUnavailableNoBattery,
    ModuleUnavailableReason.noGpu => l10n.settingsUnavailableNoGpu,
    ModuleUnavailableReason.noVram => l10n.settingsUnavailableNoVram,
    ModuleUnavailableReason.noTemperature =>
      l10n.settingsUnavailableNoTemperature,
    ModuleUnavailableReason.noDisk => l10n.settingsUnavailableNoDisk,
    ModuleUnavailableReason.noNetwork => l10n.settingsUnavailableNoNetwork,
    ModuleUnavailableReason.noKeyboardLayoutBackend =>
      l10n.settingsUnavailableNoKeyboardLayoutBackend,
    ModuleUnavailableReason.noBacklight => l10n.settingsUnavailableNoBacklight,
  };
}

String _zoneLabel(AppLocalizations l10n, ModuleZone zone) {
  return switch (zone) {
    ModuleZone.leading => l10n.settingsPlacementLeading,
    ModuleZone.center => l10n.settingsPlacementCenter,
    ModuleZone.trailing => l10n.settingsPlacementTrailing,
  };
}

/// Modules page: every module the bar knows, grouped by placement zone and
/// ordered as the strip renders it. Dragging a row lifts it whole, opens a
/// live gap where it would land, and commits on release.
class ModulesPage extends StatefulWidget {
  const ModulesPage({this.workspaceNames, this.appsCatalog, super.key});

  /// Source of live workspace names for the pip mapping editor; null asks
  /// the running bar over the control socket.
  final Future<List<String>> Function()? workspaceNames;

  /// Loads the installed desktop applications for the Apps pin editor; null
  /// scans the freedesktop application roots.
  final AppsCatalogLoader? appsCatalog;

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

class _ModulesPageState extends State<ModulesPage> {
  /// Pointer distance from a viewport edge that starts auto-scroll.
  static const double _autoScrollEdge = 64;

  /// How far past a zone's heading or card still counts as entering that
  /// segment for a disabled-origin drag. Small enough that the page header is
  /// never mistaken for a drop target.
  static const double _zoneEntryReach = 16;

  /// How far past a zone's card an enabled-row release still counts, used
  /// when the page target accepted the whole column rather than a zone.
  static const double _zoneDropReach = 120;

  /// Maximum pixels per auto-scroll tick at the very edge.
  static const double _autoScrollStep = 22;

  static const Duration _autoScrollTick = Duration(milliseconds: 16);

  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};
  final Map<ModuleZone, GlobalKey> _zoneKeys = <ModuleZone, GlobalKey>{};
  final Map<ModuleZone, GlobalKey> _zoneHeadingKeys = <ModuleZone, GlobalKey>{};
  final Map<String, FocusNode> _optionsFocus = <String, FocusNode>{};
  final OverlayPortalController _optionsPortal = OverlayPortalController(
    debugLabel: 'module-options',
  );

  final GlobalKey _disabledKey = GlobalKey();
  final GlobalKey _newGroupKey = GlobalKey();
  final Map<int, GlobalKey> _groupRowKeys = <int, GlobalKey>{};

  Timer? _autoScrollTimer;
  Offset? _autoScrollPointer;
  FocusNode? _optionsReturnFocus;

  GlobalKey _rowKey(String module) =>
      _rowKeys.putIfAbsent(module, GlobalKey.new);

  GlobalKey _zoneKey(ModuleZone zone) =>
      _zoneKeys.putIfAbsent(zone, GlobalKey.new);

  GlobalKey _zoneHeadingKey(ModuleZone zone) =>
      _zoneHeadingKeys.putIfAbsent(zone, GlobalKey.new);

  GlobalKey _groupRowKey(int index) =>
      _groupRowKeys.putIfAbsent(index, GlobalKey.new);

  FocusNode _optionsFocusNode(String module) => _optionsFocus.putIfAbsent(
    module,
    () => FocusNode(debugLabel: 'module-options-$module'),
  );

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    for (final node in _optionsFocus.values) {
      node.dispose();
    }
    _optionsFocus.clear();
    _optionsReturnFocus = null;
    super.dispose();
  }

  void _startAutoScroll() {
    _autoScrollTimer ??= Timer.periodic(_autoScrollTick, (_) {
      _autoScroll();
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollPointer = null;
  }

  /// Keeps the lifted row moving toward the pointer when the pointer rests
  /// near a viewport edge. A custom Draggable does not scroll a parent; this
  /// timer is the edge-scroll that lets leading/trailing meet at small
  /// windows.
  void _autoScroll() {
    if (!mounted) {
      _stopAutoScroll();
      return;
    }
    final modules = context.read<ModulesBloc>();
    final pointer = _autoScrollPointer;
    if (modules.state.dragging == null) {
      _stopAutoScroll();
      return;
    }
    if (pointer == null) {
      return;
    }
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) {
      return;
    }
    final viewport = scrollable.context.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) {
      return;
    }
    final rect = viewport.localToGlobal(Offset.zero) & viewport.size;
    var delta = 0.0;
    if (pointer.dy < rect.top + _autoScrollEdge) {
      final distance = (rect.top + _autoScrollEdge - pointer.dy).clamp(
        0.0,
        _autoScrollEdge,
      );
      delta = -_autoScrollStep * (distance / _autoScrollEdge);
    } else if (pointer.dy > rect.bottom - _autoScrollEdge) {
      final distance = (pointer.dy - (rect.bottom - _autoScrollEdge)).clamp(
        0.0,
        _autoScrollEdge,
      );
      delta = _autoScrollStep * (distance / _autoScrollEdge);
    }
    if (delta == 0) {
      return;
    }
    final position = scrollable.position;
    final next = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((next - position.pixels).abs() < 0.5) {
      return;
    }
    position.jumpTo(next);
    // The rows moved under a stationary pointer; refresh the landing gap.
    _updateDrag(modules, pointer, fromAutoScroll: true);
  }

  void _toggleOptions(ModulesBloc modules, String module) {
    if (modules.state.optionsModule == module) {
      _closeOptions();
      return;
    }
    _optionsReturnFocus = _optionsFocusNode(module);
    modules.add(ModulesOptionsToggled(module));
  }

  /// Closes the inspector and, after the scrim and its focus exclusion leave
  /// the tree, returns keyboard focus to the gear that opened it.
  void _closeOptions() {
    final modules = context.read<ModulesBloc>();
    if (modules.state.optionsModule == null) {
      return;
    }
    modules.add(const ModulesOptionsClosed());
    final node = _optionsReturnFocus;
    _optionsReturnFocus = null;
    if (node == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node.context == null || !node.canRequestFocus) {
        return;
      }
      node.requestFocus();
    });
  }

  void _syncOptionsPortal(ModulesState state) {
    if (state.optionsModule != null) {
      if (!_optionsPortal.isShowing) {
        _optionsPortal.show();
      }
    } else if (_optionsPortal.isShowing) {
      _optionsPortal.hide();
    }
  }

  Widget _buildOptionsOverlay(BuildContext context) {
    final module = context.watch<ModulesBloc>().state.optionsModule;
    if (module == null) {
      return const SizedBox.shrink();
    }
    return _ModuleOptionsOverlay(
      module: module,
      workspaceNames: widget.workspaceNames,
      appsCatalog: widget.appsCatalog,
      onClose: _closeOptions,
    );
  }

  /// Tracks the pointer over the segment geometry so the gap follows the
  /// drag before release.
  ///
  /// A row lifted from a zone follows the nearest zone wherever the pointer
  /// is, so releasing under the last row appends there. A row lifted from
  /// Disabled has no zone slot yet: it previews nothing until the pointer is
  /// actually inside a segment, and clears its preview when it leaves again.
  /// Hovering the Disabled area leaves the preview alone (only the pointer is
  /// recorded): that card is the drag-to-disable gesture.
  void _updateDrag(
    ModulesBloc modules,
    Offset position, {
    bool fromAutoScroll = false,
  }) {
    _autoScrollPointer = position;
    final state = modules.state;
    final dragging = state.dragging;
    if (dragging == null) {
      return;
    }
    if (_groupTargetAt(position)) {
      // Group drop targets own the pointer: clear the zone preview so no
      // insertion line suggests a reorder while hovering a group.
      modules.add(
        ModulesDragPreviewed(zone: null, index: 0, position: position),
      );
      return;
    }
    final disabledBox =
        _disabledKey.currentContext?.findRenderObject() as RenderBox?;
    if (disabledBox != null) {
      final disabledRect =
          disabledBox.localToGlobal(Offset.zero) & disabledBox.size;
      if (disabledRect.contains(position)) {
        modules.add(
          ModulesDragPreviewed(
            zone: state.previewZone,
            index: state.previewIndex,
            position: position,
          ),
        );
        return;
      }
    }
    final settingsBloc = context.read<SettingsAppBloc>();
    final bar = selectedBar(
      settingsBloc.settings,
      settingsBloc.outputs,
      state.selectedBarId,
    );
    final groups = bar == null
        ? <ModuleZone, List<String>>{
            for (final candidate in ModuleZone.values)
              candidate: const <String>[],
          }
        : moduleGroupsForBar(bar, state.unavailable, exclude: dragging);
    ModuleZone? zone = _zoneAt(position);
    if (zone == null && state.draggingFromDisabled) {
      // Scrolling moves the segment under a stationary pointer; keep the
      // preview the user already entered rather than turning a valid release
      // into a header drop. A real pointer move that leaves the segments
      // still clears the preview below.
      if (fromAutoScroll && state.previewZone != null) {
        modules.add(
          ModulesDragPreviewed(
            zone: state.previewZone,
            index: state.previewIndex,
            position: position,
          ),
        );
        return;
      }
      // Leaving every segment (for example over the page header) must not
      // leave a phantom preview behind. Only the pointer is recorded until a
      // real segment is entered.
      modules.add(
        ModulesDragPreviewed(zone: null, index: 0, position: position),
      );
      return;
    }
    if (zone == null) {
      var bestDistance = double.infinity;
      for (final entry in groups.entries) {
        final box =
            _zoneKey(entry.key).currentContext?.findRenderObject()
                as RenderBox?;
        if (box == null) {
          continue;
        }
        final rect = box.localToGlobal(Offset.zero) & box.size;
        final distance = position.dy < rect.top
            ? rect.top - position.dy
            : position.dy > rect.bottom
            ? position.dy - rect.bottom
            : 0.0;
        if (zone == null || distance < bestDistance) {
          bestDistance = distance;
          zone = entry.key;
        }
      }
    }
    if (zone == null) {
      return;
    }
    var index = 0;
    for (final candidate in groups[zone]!) {
      final rowBox =
          _rowKey(candidate).currentContext?.findRenderObject() as RenderBox?;
      if (rowBox == null) {
        continue;
      }
      final rowRect = rowBox.localToGlobal(Offset.zero) & rowBox.size;
      if (position.dy > rowRect.center.dy) {
        index += 1;
      }
    }
    modules.add(
      ModulesDragPreviewed(zone: zone, index: index, position: position),
    );
  }

  /// True when [position] is over the New group drop target or any existing
  /// group row, whether or not that target accepts the current drag.
  bool _groupTargetAt(Offset position) {
    for (final key in [_newGroupKey, ..._groupRowKeys.values]) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        continue;
      }
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(position)) {
        return true;
      }
    }
    return false;
  }

  /// The placement segment [position] is inside, if any. A segment owns its
  /// heading and its card; a disabled-origin drag uses these strict bounds,
  /// so the page header just above a segment is not a target until the
  /// pointer is actually in the segment.
  ModuleZone? _zoneAt(Offset position) {
    for (final zone in ModuleZone.values) {
      for (final key in [_zoneHeadingKey(zone), _zoneKey(zone)]) {
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) {
          continue;
        }
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (rect.inflate(_zoneEntryReach).contains(position)) {
          return zone;
        }
      }
    }
    return null;
  }

  /// True when [position] sits in a placement segment, or just past one for
  /// an enabled-row drag; used when the page target accepted the whole
  /// column rather than a zone. A disabled-origin drag uses the preview
  /// state instead of geometry.
  bool _withinSegment(Offset position) {
    for (final zone in ModuleZone.values) {
      final box =
          _zoneKey(zone).currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        continue;
      }
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.inflate(_zoneDropReach).contains(position)) {
        return true;
      }
    }
    return false;
  }

  /// The zone's rows without the module currently in flight; the dragged row
  /// stays in the tree (collapsed) so the drag survives rebuilds, but an
  /// emptied zone still shows its drop hint.
  List<String> _visibleModules(List<String> modules, String? dragging) {
    if (dragging == null) {
      return modules;
    }
    return [
      for (final module in modules)
        if (module != dragging) module,
    ];
  }

  /// The always-present "Drop a module here" strip at the end of a zone and
  /// in an empty Disabled section.
  Widget _dropHere({required String label, required bool active}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: active
              ? ShellBrandColors.defaultAccent.withValues(alpha: 0.10)
              : null,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          border: Border.all(
            color: active
                ? ShellBrandColors.defaultAccent
                : SettingsColors.outline,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          // Keep the label's space when highlighted so the card never
          // resizes under the pointer; hovering just fades the text out.
          child: Opacity(
            opacity: active ? 0 : 1,
            child: Text(
              label,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (settings, outputs) = context.select(
      (SettingsAppBloc bloc) => (bloc.state.settings, bloc.state.outputs),
    );
    final modules = context.watch<ModulesBloc>();
    final state = modules.state;
    final bars = settings.effectiveBars(outputs);
    final bar = selectedBar(settings, outputs, state.selectedBarId);
    // The dragged row stays in the tree (its Draggable collapses it to a
    // zero-height slot) so the drag survives the preview rebuilds.
    final groups = bar == null
        ? <ModuleZone, List<String>>{
            for (final zone in ModuleZone.values) zone: const <String>[],
          }
        : moduleGroupsForBar(bar, state.unavailable);
    final unavailableReasons = <String, ModuleUnavailableReason>{
      for (final unavailable in state.unavailable)
        unavailable.module: unavailable.reason,
    };
    final disabled = <String>[
      for (final module in BarSettings.knownModules)
        if (!(bar?.includes(module) ?? false)) module,
    ];
    final enabledUnavailable = <ModuleAvailability>[
      for (final unavailable in state.unavailable)
        if (bar?.includes(unavailable.module) ?? false) unavailable,
    ];

    Widget moduleRow(
      String module, {
      required ModuleZone zone,
      required bool reorderable,
      required double feedbackWidth,
      bool draggableOut = false,
      String? note,
    }) {
      final hasOptions = moduleHasOptions(module);
      return _ModuleRow(
        key: ValueKey<String>('module-$module'),
        module: module,
        label: moduleLabel(l10n, module),
        note: note,
        enabled: bar?.includes(module) ?? false,
        reorderable: reorderable || draggableOut,
        optionsFocusNode: hasOptions ? _optionsFocusNode(module) : null,
        optionsExpanded: state.optionsModule == module,
        onToggleOptions: hasOptions
            ? () => _toggleOptions(modules, module)
            : null,
        feedbackWidth: feedbackWidth,
        onDragStart: () {
          modules.add(
            ModulesDragStarted(
              module: module,
              zone: zone,
              fromDisabled: draggableOut,
            ),
          );
          _startAutoScroll();
        },
        onDragUpdate: (position) => _updateDrag(modules, position),
        onDragEnd: (accepted) {
          _stopAutoScroll();
          final state = modules.state;
          final pointer = modules.lastPointer;
          // For a disabled-origin drag the preview is the proof of intent:
          // it only exists after the pointer entered a real segment, and a
          // pointer move out of every segment clears it. Geometry alone is
          // unreliable while edge auto-scroll moves the page under the
          // pointer. A release over any group target never reorders.
          final withinSegment = state.draggingFromDisabled
              ? state.previewZone != null
              : pointer != null &&
                    !_groupTargetAt(pointer) &&
                    _withinSegment(pointer);
          modules.add(
            ModulesDragEnded(accepted: accepted, withinSegment: withinSegment),
          );
        },
        onToggle: (value) =>
            modules.add(ModulesToggled(module: module, enabled: value)),
        keyboardReorder: !draggableOut,
        onKeyboardMove: draggableOut
            ? (_) {}
            : (delta) => modules.add(
                ModulesMovedWithinZone(module: module, delta: delta),
              ),
        onKeyboardZone: (delta) =>
            modules.add(ModulesMovedZoneBy(module: module, delta: delta)),
      );
    }

    List<Widget> segmentChildren(
      ModuleZone zone,
      List<String> modules,
      double feedbackWidth,
    ) {
      final dragging = state.dragging;
      final showPreview = dragging != null && state.previewZone == zone;
      // The preview index counts the rows without the lifted one, while the
      // rendered list still holds its collapsed slot; step past that slot
      // so the gap lands under the half of the row the pointer is on.
      var previewAt = state.previewIndex.clamp(0, modules.length);
      if (showPreview) {
        final sourceIndex = modules.indexOf(dragging);
        if (sourceIndex >= 0 && sourceIndex < previewAt) {
          previewAt += 1;
        }
      }
      return <Widget>[
        for (var index = 0; index < modules.length; index++)
          _RowSlot(
            key: _rowKey(modules[index]),
            lineAbove: showPreview && index == previewAt,
            lineBelow:
                showPreview &&
                previewAt == modules.length &&
                index == modules.length - 1,
            child: moduleRow(
              modules[index],
              zone: zone,
              reorderable: true,
              feedbackWidth: feedbackWidth,
            ),
          ),
      ];
    }

    bool canJoinGroup(String module, List<String> group) {
      if (!(bar?.includes(module) ?? false)) {
        return false;
      }
      final current = moduleGroupContainingIn(
        bar?.moduleGroups ?? const <List<String>>[],
        module,
      );
      return current == null || current.first != group.first;
    }

    Widget groupRow(int index, List<String> group) {
      final joined = group.join('+');
      return Padding(
        key: _groupRowKey(index),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: DragTarget<String>(
          key: ValueKey<String>('module-group-row-$joined'),
          onWillAcceptWithDetails: (details) =>
              canJoinGroup(details.data, group),
          onAcceptWithDetails: (details) => modules.add(
            ModulesGroupJoined(module: details.data, other: group.first),
          ),
          builder: (context, candidates, rejected) {
            final active = candidates.isNotEmpty;
            return Semantics(
              hint: l10n.settingsModuleGroupJoinHint,
              child: DecoratedBox(
                key: ValueKey<String>('module-group-row-surface-$joined'),
                decoration: BoxDecoration(
                  color: active
                      ? ShellBrandColors.defaultAccent.withValues(alpha: 0.10)
                      : null,
                  borderRadius: const BorderRadius.all(Radius.circular(14)),
                  border: Border.all(
                    color: active
                        ? ShellBrandColors.defaultAccent
                        : SettingsColors.outline,
                    width: active ? 1.5 : 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final module in group)
                              _GroupMemberChip(
                                key: ValueKey<String>(
                                  'module-group-chip-$module',
                                ),
                                module: module,
                                label: moduleLabel(l10n, module),
                                draggable: bar?.includes(module) ?? false,
                                removeKey: ValueKey<String>(
                                  'module-group-remove-$module',
                                ),
                                removeLabel: l10n.settingsModuleGroupRemove(
                                  moduleLabel(l10n, module),
                                ),
                                onRemove: () => modules.add(
                                  ModulesGroupMemberRemoved(member: module),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      _GroupControlButton(
                        key: ValueKey<String>('module-group-ungroup-$joined'),
                        label: l10n.settingsModuleGroupUngroup,
                        semanticLabel: l10n.settingsModuleGroupUngroupLabel(
                          group
                              .map((module) => moduleLabel(l10n, module))
                              .join(', '),
                        ),
                        onPressed: () => modules.add(
                          ModulesGroupUngrouped(module: group.first),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    Widget newGroupTarget() {
      return Padding(
        key: _newGroupKey,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: DragTarget<String>(
          key: const ValueKey<String>('module-group-new'),
          onWillAcceptWithDetails: (details) =>
              bar?.includes(details.data) ?? false,
          onAcceptWithDetails: (details) =>
              modules.add(ModulesGroupCreated(module: details.data)),
          builder: (context, candidates, rejected) {
            final active = candidates.isNotEmpty;
            final accent = ShellBrandColors.defaultAccent;
            return Semantics(
              hint: l10n.settingsModuleGroupNewHint,
              child: DecoratedBox(
                key: const ValueKey<String>('module-group-new-surface'),
                decoration: BoxDecoration(
                  color: active ? accent.withValues(alpha: 0.10) : null,
                  borderRadius: const BorderRadius.all(Radius.circular(12)),
                  border: Border.all(
                    color: active ? accent : SettingsColors.outline,
                    width: active ? 1.5 : 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? accent : SettingsColors.outline,
                          ),
                        ),
                        child: SizedBox.square(
                          dimension: 24,
                          child: Center(
                            child: Text(
                              '+',
                              style: ShellText.systemBarValue.copyWith(
                                color: active
                                    ? accent
                                    : ShellMediaColors.lightForegroundSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.settingsModuleGroupNew,
                              style: ShellText.systemBarValue.copyWith(
                                color: active
                                    ? accent
                                    : ShellMediaColors.lightForeground,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.settingsModuleGroupNewHint,
                              style: ShellText.systemBarCaption.copyWith(
                                color:
                                    ShellMediaColors.lightForegroundSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    final content = LayoutBuilder(
      builder: (context, constraints) => DragTarget<String>(
        onWillAcceptWithDetails: (details) => true,
        onAcceptWithDetails: (_) {},
        builder: (context, candidates, rejected) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SettingsHeading(
                    title: l10n.settingsModulesTitle,
                    caption: l10n.settingsModulesCaption,
                  ),
                ),
                if (bar != null)
                  SettingsResetButton(
                    key: const ValueKey<String>('reset-modules'),
                    label: l10n.settingsResetOption(l10n.settingsModulesTitle),
                    enabled:
                        !listEquals(bar.modules, BarSettings.knownModules) ||
                        bar.modulePlacement.isNotEmpty ||
                        bar.moduleGroups.isNotEmpty,
                    onPressed: () => modules.add(const ModulesReset()),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (bars.isEmpty)
              SettingsCard(
                key: const ValueKey<String>('module-bars-empty'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(
                  l10n.settingsModulesNoBars,
                  style: ShellText.systemBarCaption.copyWith(
                    color: ShellMediaColors.lightForegroundSecondary,
                  ),
                ),
              )
            else ...[
              SettingsHeading(
                key: const ValueKey<String>('module-bar-heading'),
                title: l10n.settingsModulesBarLabel,
              ),
              const SizedBox(height: 10),
              Wrap(
                key: const ValueKey<String>('module-bar-selector'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final candidate in bars)
                    SettingsChoiceChip(
                      key: ValueKey<String>('module-bar-${candidate.id}'),
                      label: candidate.id,
                      selected: candidate.id == bar?.id,
                      onPressed: () =>
                          modules.add(ModulesBarSelected(candidate.id)),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              if (bar != null) ...[
                SettingsHeading(
                  key: const ValueKey<String>('module-groups-heading'),
                  title: l10n.settingsModulesGroups,
                ),
                const SizedBox(height: 10),
                SettingsCard(
                  key: const ValueKey<String>('module-groups-card'),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      newGroupTarget(),
                      for (
                        var index = 0;
                        index < bar.moduleGroups.length;
                        index++
                      )
                        groupRow(index, bar.moduleGroups[index]),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                for (final entry in groups.entries) ...[
                  KeyedSubtree(
                    key: _zoneHeadingKey(entry.key),
                    child: SettingsHeading(
                      key: ValueKey<String>('module-zone-${entry.key.wire}'),
                      title: _zoneLabel(l10n, entry.key),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DecoratedBox(
                    key: _zoneKey(entry.key),
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(Radius.circular(18)),
                      border:
                          state.dragging != null &&
                              state.previewZone == entry.key
                          ? Border.all(
                              color: ShellBrandColors.defaultAccent,
                              width: 1.5,
                            )
                          : null,
                    ),
                    child: SettingsCard(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          ...segmentChildren(
                            entry.key,
                            entry.value,
                            constraints.maxWidth,
                          ),
                          // The dragged row stays in the tree (collapsed) so the
                          // drag survives; an emptied zone keeps its hint for the
                          // whole drag so the layout never toggles under the
                          // pointer.
                          if (_visibleModules(
                            entry.value,
                            state.dragging,
                          ).isEmpty)
                            _dropHere(
                              label: l10n.settingsModulesEmptyZone,
                              active: state.previewZone == entry.key,
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (enabledUnavailable.isNotEmpty) ...[
                  SettingsHeading(
                    key: const ValueKey<String>('module-zone-unavailable'),
                    title: l10n.settingsModulesUnavailable,
                  ),
                  const SizedBox(height: 10),
                  SettingsCard(
                    key: const ValueKey<String>('module-zone-unavailable-card'),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        for (final unavailable in enabledUnavailable)
                          _UnavailableRow(
                            key: ValueKey<String>(
                              'module-unavailable-${unavailable.module}',
                            ),
                            module: unavailable.module,
                            label: moduleLabel(l10n, unavailable.module),
                            reason: _reasonLabel(l10n, unavailable.reason),
                            onToggle: (value) => modules.add(
                              ModulesToggled(
                                module: unavailable.module,
                                enabled: value,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                SettingsHeading(
                  key: const ValueKey<String>('module-zone-disabled'),
                  title: l10n.settingsModulesDisabled,
                ),
                const SizedBox(height: 10),
                DragTarget<String>(
                  key: const ValueKey<String>('module-zone-disabled-drop'),
                  onWillAcceptWithDetails: (_) => true,
                  onAcceptWithDetails: (details) =>
                      modules.add(ModulesDroppedOnDisabled(details.data)),
                  builder: (context, candidates, rejected) => DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(Radius.circular(18)),
                      border: candidates.isNotEmpty
                          ? Border.all(
                              color: ShellBrandColors.defaultAccent,
                              width: 1.5,
                            )
                          : null,
                    ),
                    child: SettingsCard(
                      key: _disabledKey,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      // Rows stay in the tree (the dragged one collapses) so the
                      // drag survives; an emptied section keeps its hint. The
                      // hint never changes size, so hovering cannot toggle it.
                      child: Column(
                        children: [
                          for (final module in disabled)
                            moduleRow(
                              module,
                              zone: bar.zoneFor(module),
                              reorderable: false,
                              draggableOut: true,
                              feedbackWidth: constraints.maxWidth,
                              // An unavailable module that is off still belongs
                              // here: the reason explains why it renders nothing,
                              // and its toggle is the way back.
                              note: switch (unavailableReasons[module]) {
                                null => null,
                                final reason => _reasonLabel(l10n, reason),
                              },
                            ),
                          if (_visibleModules(disabled, state.dragging).isEmpty)
                            _dropHere(
                              label: l10n.settingsModulesEmptyZone,
                              active: candidates.isNotEmpty,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );

    return BlocListener<ModulesBloc, ModulesState>(
      listenWhen: (previous, next) =>
          previous.optionsModule != next.optionsModule,
      listener: (context, state) => _syncOptionsPortal(state),
      child: OverlayPortal(
        controller: _optionsPortal,
        overlayChildBuilder: _buildOptionsOverlay,
        child: ExcludeFocus(
          excluding: state.optionsModule != null,
          child: ExcludeSemantics(
            excluding: state.optionsModule != null,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Paints the insertion line over a row's top or bottom edge without
/// changing the layout, so dragging never shifts the rows under the pointer.
class _RowSlot extends StatelessWidget {
  const _RowSlot({
    required this.child,
    required this.lineAbove,
    required this.lineBelow,
    super.key,
  });

  final Widget child;
  final bool lineAbove;
  final bool lineBelow;

  @override
  Widget build(BuildContext context) {
    // Always a Stack: the child must never be reparented mid-drag, or its
    // gesture state is disposed and the drag cancels.
    return Stack(
      children: [
        child,
        if (lineAbove)
          Positioned(left: 16, right: 16, top: 0, height: 3, child: _line()),
        if (lineBelow)
          Positioned(left: 16, right: 16, bottom: 0, height: 3, child: _line()),
      ],
    );
  }

  Widget _line() {
    return Container(
      key: const ValueKey<String>('module-drop-preview'),
      decoration: BoxDecoration(
        color: ShellBrandColors.defaultAccent,
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
    );
  }
}

/// A module this machine cannot run, with the reason why.
class _UnavailableRow extends StatelessWidget {
  const _UnavailableRow({
    required this.module,
    required this.label,
    required this.reason,
    required this.onToggle,
    super.key,
  });

  final String module;
  final String label;
  final String reason;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(
              label,
              style: ShellText.systemBarValue.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            flex: 2,
            child: Text(
              reason,
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary.withValues(
                  alpha: 0.7,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          SettingsToggle(
            key: ValueKey<String>('module-toggle-$module'),
            label: label,
            enabled: true,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    required this.module,
    required this.label,
    this.note,
    required this.enabled,
    required this.reorderable,
    required this.optionsFocusNode,
    required this.optionsExpanded,
    required this.onToggleOptions,
    required this.feedbackWidth,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onToggle,
    required this.onKeyboardMove,
    required this.onKeyboardZone,
    required this.keyboardReorder,
    super.key,
  });

  final String module;
  final String label;
  final String? note;
  final bool enabled;
  final bool reorderable;
  final FocusNode? optionsFocusNode;
  final bool optionsExpanded;
  final VoidCallback? onToggleOptions;
  final double feedbackWidth;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onKeyboardMove;
  final ValueChanged<int> onKeyboardZone;

  /// False for rows lifted out of the Disabled section: Ctrl+Arrow reorder is
  /// not meaningful there, but Ctrl+Shift+Arrow still assigns a zone.
  final bool keyboardReorder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          _ModuleDragHandle(
            key: ValueKey<String>('module-drag-$module'),
            label: l10n.settingsModuleDrag,
            hint: keyboardReorder
                ? l10n.settingsModuleDragHint
                : l10n.settingsModuleDragZoneHint,
            enabled: reorderable,
            onKeyboardMove: onKeyboardMove,
            onKeyboardZone: onKeyboardZone,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: ShellText.systemBarValue.copyWith(
                color: enabled
                    ? ShellMediaColors.lightForeground
                    : ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ),
          if (onToggleOptions != null) ...[
            _ModuleOptionsButton(
              key: ValueKey<String>('module-options-$module'),
              focusNode: optionsFocusNode!,
              label: l10n.settingsModuleOptions(label),
              expanded: optionsExpanded,
              onPressed: onToggleOptions!,
            ),
            const SizedBox(width: 8),
          ],
          SettingsToggle(
            key: ValueKey<String>('module-toggle-$module'),
            label: label,
            enabled: enabled,
            onChanged: onToggle,
          ),
        ],
      ),
    );
    final Widget top = !reorderable
        ? header
        // The row travels whole and its slot closes behind it; the proxy
        // keeps the segment's width so the move previews its landing shape.
        : Draggable<String>(
            data: module,
            maxSimultaneousDrags: 1,
            feedback: SizedBox(
              key: const ValueKey<String>('module-drag-feedback'),
              width: feedbackWidth,
              child: _DragFeedback(label: label),
            ),
            childWhenDragging: const SizedBox.shrink(),
            onDragStarted: onDragStart,
            onDragUpdate: (details) => onDragUpdate(details.globalPosition),
            onDragEnd: (details) => onDragEnd(details.wasAccepted),
            child: header,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        top,
        if (note case final note?)
          Padding(
            padding: const EdgeInsets.only(left: 64, right: 16, top: 2),
            child: Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary.withValues(
                  alpha: 0.7,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Compact pill-like control used by group rows and member chips.
class _GroupControlButton extends StatefulWidget {
  const _GroupControlButton({
    required this.label,
    required this.semanticLabel,
    required this.onPressed,
    super.key,
  });

  final String label;
  final String semanticLabel;
  final VoidCallback onPressed;

  @override
  State<_GroupControlButton> createState() => _GroupControlButtonState();
}

class _GroupControlButtonState extends State<_GroupControlButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'module-group-control');
  var _focused = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          focusNode: _focus,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed();
                return null;
              },
            ),
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: SettingsColors.surface,
                  borderRadius: const BorderRadius.all(Radius.circular(999)),
                  border: Border.all(
                    color: _focused
                        ? ShellBrandColors.defaultAccent
                        : SettingsColors.outline,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Text(
                    widget.label,
                    style: ShellText.systemBarCaption.copyWith(
                      color: _focused
                          ? ShellBrandColors.defaultAccent
                          : ShellMediaColors.lightForegroundSecondary,
                    ),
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

/// One member of a module group with a remove action; enabled members are
/// draggable to another group row or the New group target.
class _GroupMemberChip extends StatelessWidget {
  const _GroupMemberChip({
    required this.module,
    required this.label,
    required this.draggable,
    required this.removeKey,
    required this.removeLabel,
    required this.onRemove,
    super.key,
  });

  final String module;
  final String label;
  final bool draggable;
  final Key removeKey;
  final String removeLabel;
  final VoidCallback onRemove;

  Widget _chip({required bool withRemove}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: SettingsColors.surfaceHigh,
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        border: Border.all(color: SettingsColors.outline),
      ),
      child: Padding(
        padding: withRemove
            ? const EdgeInsets.only(left: 10, right: 4, top: 3, bottom: 3)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: ShellText.systemBarValue.copyWith(fontSize: 12)),
            if (withRemove) ...[
              const SizedBox(width: 4),
              _GroupControlButton(
                key: removeKey,
                label: '×',
                semanticLabel: removeLabel,
                onPressed: onRemove,
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chip = _chip(withRemove: true);
    if (!draggable) {
      return chip;
    }
    return Draggable<String>(
      data: module,
      maxSimultaneousDrags: 1,
      feedback: _chip(withRemove: false),
      childWhenDragging: Opacity(
        opacity: 0.35,
        child: _chip(withRemove: false),
      ),
      child: chip,
    );
  }
}

/// The gear that opens one module's typed options.
class _ModuleOptionsButton extends StatefulWidget {
  const _ModuleOptionsButton({
    required this.focusNode,
    required this.label,
    required this.expanded,
    required this.onPressed,
    super.key,
  });

  /// Owned by the page so closing the inspector can restore focus here.
  final FocusNode focusNode;
  final String label;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  State<_ModuleOptionsButton> createState() => _ModuleOptionsButtonState();
}

class _ModuleOptionsButtonState extends State<_ModuleOptionsButton> {
  var _focused = false;

  void _activate() {
    widget.focusNode.requestFocus();
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: widget.expanded,
      label: widget.label,
      onTap: _activate,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          focusNode: widget.focusNode,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _activate();
                return null;
              },
            ),
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _activate,
              child: SizedBox.square(
                dimension: 24,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: _focused
                          ? Border.all(
                              color: ShellBrandColors.defaultAccent,
                              width: 1.5,
                            )
                          : null,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        LucideIcons.settings,
                        size: 15,
                        color: widget.expanded
                            ? ShellBrandColors.defaultAccent
                            : ShellMediaColors.lightForegroundSecondary,
                      ),
                    ),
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

/// The full-window options surface: a modal scrim plus a right-edge inspector
/// that never participates in the modules page layout.
class _ModuleOptionsOverlay extends StatefulWidget {
  const _ModuleOptionsOverlay({
    required this.module,
    required this.workspaceNames,
    required this.appsCatalog,
    required this.onClose,
  });

  final String module;
  final Future<List<String>> Function()? workspaceNames;
  final AppsCatalogLoader? appsCatalog;
  final VoidCallback onClose;

  @override
  State<_ModuleOptionsOverlay> createState() => _ModuleOptionsOverlayState();
}

class _ModuleOptionsOverlayState extends State<_ModuleOptionsOverlay> {
  static const double _edge = 24;
  static const double _maxWidth = 560;

  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant _ModuleOptionsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.module != widget.module && _scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = moduleLabel(l10n, widget.module);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          _maxWidth,
          math.max(0.0, constraints.maxWidth - _edge * 2),
        );
        return BlockSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                child: GestureDetector(
                  key: const ValueKey<String>('module-options-inspector-scrim'),
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: ColoredBox(
                    color: SettingsColors.background.withValues(alpha: 0.72),
                  ),
                ),
              ),
              Positioned(
                top: _edge,
                right: _edge,
                bottom: _edge,
                width: width,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: Semantics(
                    scopesRoute: true,
                    namesRoute: true,
                    explicitChildNodes: true,
                    label: l10n.settingsModuleOptions(label),
                    child: Shortcuts(
                      shortcuts: const <ShortcutActivator, Intent>{
                        SingleActivator(LogicalKeyboardKey.escape):
                            DismissIntent(),
                      },
                      child: Actions(
                        actions: <Type, Action<Intent>>{
                          DismissIntent: CallbackAction<DismissIntent>(
                            onInvoke: (_) {
                              widget.onClose();
                              return null;
                            },
                          ),
                        },
                        child: FocusScope(
                          autofocus: true,
                          child: FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            child: DecoratedBox(
                              key: const ValueKey<String>(
                                'module-options-inspector',
                              ),
                              decoration: BoxDecoration(
                                color: SettingsGlass.panel(
                                  context,
                                  SettingsColors.surface,
                                ),
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(18),
                                ),
                                border: Border.all(
                                  color: SettingsColors.outline,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      16,
                                      12,
                                      12,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          // The route label already names the
                                          // inspector; keep the visible title
                                          // out of the tree so it is not read
                                          // twice.
                                          child: ExcludeSemantics(
                                            child: Text(
                                              l10n.settingsModuleOptions(label),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: ShellText.systemBarValue
                                                  .copyWith(fontSize: 15),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        _OptionsCloseButton(
                                          label: l10n.settingsOptionsClose,
                                          onPressed: widget.onClose,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    height: 1,
                                    color: SettingsColors.outline,
                                  ),
                                  Expanded(
                                    child: Scrollbar(
                                      key: const ValueKey<String>(
                                        'module-options-inspector-scrollbar',
                                      ),
                                      controller: _scroll,
                                      thumbVisibility: true,
                                      child: SingleChildScrollView(
                                        key: const ValueKey<String>(
                                          'module-options-inspector-scroll',
                                        ),
                                        controller: _scroll,
                                        padding: const EdgeInsets.fromLTRB(
                                          20,
                                          16,
                                          20,
                                          20,
                                        ),
                                        child: ModuleOptionsPanel(
                                          key: ValueKey<String>(
                                            'module-options-panel-${widget.module}',
                                          ),
                                          module: widget.module,
                                          workspaceNames: widget.workspaceNames,
                                          appsCatalog: widget.appsCatalog,
                                        ),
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
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A focusable, keyboard-activatable close control for the options inspector.
class _OptionsCloseButton extends StatefulWidget {
  const _OptionsCloseButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  State<_OptionsCloseButton> createState() => _OptionsCloseButtonState();
}

class _OptionsCloseButtonState extends State<_OptionsCloseButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'module-options-close');
  var _focused = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          focusNode: _focus,
          autofocus: true,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed();
                return null;
              },
            ),
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: const ValueKey<String>('module-options-inspector-close'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: SizedBox.square(
                dimension: 30,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: SettingsGlass.control(
                        context,
                        _focused
                            ? SettingsColors.surfaceHigh
                            : SettingsColors.surface,
                      ),
                      border: Border.all(
                        color: _focused
                            ? ShellBrandColors.defaultAccent
                            : SettingsColors.outline,
                      ),
                    ),
                    child: const SizedBox.square(
                      dimension: 30,
                      child: Center(
                        child: Icon(
                          LucideIcons.x,
                          size: 14,
                          color: ShellMediaColors.lightForegroundSecondary,
                        ),
                      ),
                    ),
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

class _ModuleDragHandle extends StatefulWidget {
  const _ModuleDragHandle({
    required this.label,
    required this.hint,
    required this.enabled,
    required this.onKeyboardMove,
    required this.onKeyboardZone,
    super.key,
  });

  final String label;
  final String hint;
  final bool enabled;
  final ValueChanged<int> onKeyboardMove;
  final ValueChanged<int> onKeyboardZone;

  @override
  State<_ModuleDragHandle> createState() => _ModuleDragHandleState();
}

class _ModuleDragHandleState extends State<_ModuleDragHandle> {
  final FocusNode _focus = FocusNode();
  var _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!mounted) {
        return;
      }
      setState(() => _focused = _focus.hasFocus);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.enabled
        ? ShellMediaColors.lightForegroundSecondary
        : ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.3);
    return Semantics(
      label: widget.label,
      hint: widget.hint,
      enabled: widget.enabled,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? _focus.requestFocus : null,
          child: Focus(
            focusNode: _focus,
            canRequestFocus: widget.enabled,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent ||
                  !HardwareKeyboard.instance.isControlPressed) {
                return KeyEventResult.ignored;
              }
              final shift = HardwareKeyboard.instance.isShiftPressed;
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.arrowUp) {
                shift ? widget.onKeyboardZone(-1) : widget.onKeyboardMove(-1);
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowDown) {
                shift ? widget.onKeyboardZone(1) : widget.onKeyboardMove(1);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(6)),
                border: _focused
                    ? Border.all(
                        color: ShellBrandColors.defaultAccent,
                        width: 1.5,
                      )
                    : null,
              ),
              child: MouseRegion(
                cursor: widget.enabled
                    ? SystemMouseCursors.grab
                    : SystemMouseCursors.basic,
                child: SizedBox.square(
                  dimension: 24,
                  child: Center(
                    child: Icon(
                      LucideIcons.gripVertical,
                      size: 15,
                      color: color,
                    ),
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

/// The lifted row under the pointer: the row's own layout at the segment's
/// width, so the proxy reads as the row moving rather than a floating label.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: SettingsColors.surfaceHigh,
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        border: Border.all(color: SettingsColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 24,
              child: Center(
                child: Icon(
                  LucideIcons.gripVertical,
                  size: 15,
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: ShellText.systemBarValue)),
            SettingsToggle(label: label, enabled: true, onChanged: (_) {}),
          ],
        ),
      ),
    );
  }
}
