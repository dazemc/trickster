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
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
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

/// The glyph shown before a module's label on the Modules page.
IconData moduleIcon(String module) {
  return switch (module) {
    'workspaces' => LucideIcons.panelsTopLeft,
    'apps' => LucideIcons.appWindow,
    'clock' => LucideIcons.clock,
    _ => metricModuleIcon(module),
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

String _sideLabel(AppLocalizations l10n, SystemBarSide side) {
  return switch (side) {
    SystemBarSide.top => l10n.settingsSideTop,
    SystemBarSide.bottom => l10n.settingsSideBottom,
    SystemBarSide.left => l10n.settingsSideLeft,
    SystemBarSide.right => l10n.settingsSideRight,
    SystemBarSide.hidden => l10n.settingsSideHidden,
  };
}

/// What a module drag carries: the module, where it came from (null bar for
/// the available pool), and whether it was a group member chip.
@immutable
class ModuleDragData {
  const ModuleDragData({
    required this.module,
    this.fromBarId,
    this.fromZone,
    this.fromPool = false,
    this.fromGroup = false,
  });

  final String module;
  final String? fromBarId;
  final ModuleZone? fromZone;
  final bool fromPool;
  final bool fromGroup;
}

/// Modules page: one card per effective bar, each with Leading/Center/Trailing
/// lanes, an Unavailable section, and an Available modules pool. Every bar is
/// visible at once; dragging between lanes and cards moves modules, dropping a
/// row on another row groups them, and dropping on a group card joins it.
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

  /// How far outside a lane's box still counts as entering it.
  static const double _laneEntryReach = 8;

  /// Maximum pixels per auto-scroll tick at the very edge.
  static const double _autoScrollStep = 22;

  static const Duration _autoScrollTick = Duration(milliseconds: 16);

  final Map<String, GlobalKey> _entryKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _laneKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _groupKeys = <String, GlobalKey>{};
  final Map<String, FocusNode> _optionsFocus = <String, FocusNode>{};
  final OverlayPortalController _optionsPortal = OverlayPortalController(
    debugLabel: 'module-options',
  );

  Timer? _autoScrollTimer;
  Offset? _autoScrollPointer;
  FocusNode? _optionsReturnFocus;
  String? _actionsKey;

  GlobalKey _entryKey(String barId, ModuleZone zone, String anchor) =>
      _entryKeys.putIfAbsent('$barId|${zone.wire}|$anchor', GlobalKey.new);

  GlobalKey _laneKey(String barId, ModuleZone zone) =>
      _laneKeys.putIfAbsent('$barId|${zone.wire}', GlobalKey.new);

  GlobalKey _groupKey(String barId, String joined) =>
      _groupKeys.putIfAbsent('$barId|$joined', GlobalKey.new);

  FocusNode _optionsFocusNode(String module, String barId) =>
      _optionsFocus.putIfAbsent(
        '$module@$barId',
        () => FocusNode(debugLabel: 'module-options-$module@$barId'),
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
  /// timer is the edge-scroll that lets distant bars meet in small windows.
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
    // The lanes moved under a stationary pointer; refresh the landing slot.
    _updateDrag(modules, pointer);
  }

  void _closeActions() {
    if (_actionsKey == null) {
      return;
    }
    setState(() => _actionsKey = null);
  }

  void _toggleActions(String module, String barId) {
    final key = '$module@$barId';
    setState(() => _actionsKey = _actionsKey == key ? null : key);
  }

  void _toggleOptions(ModulesBloc modules, String module, String barId) {
    _closeActions();
    if (modules.state.optionsModule == module) {
      _closeOptions();
      return;
    }
    _optionsReturnFocus = _optionsFocusNode(module, barId);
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

  List<BarDefinition> _currentBars() {
    final settingsBloc = context.read<SettingsAppBloc>();
    return settingsBloc.settings.effectiveBars(settingsBloc.outputs);
  }

  bool _moduleAvailable(String module, Set<String> hidden) =>
      BarSettings.knownModules.contains(module) && !hidden.contains(module);

  BarDefinition? _barById(List<BarDefinition> bars, String id) {
    for (final bar in bars) {
      if (bar.id == id) {
        return bar;
      }
    }
    return null;
  }

  bool _canGroupWithData(
    ModuleDragData data,
    BarDefinition bar,
    String other,
    Set<String> hidden,
  ) {
    if (data.module == other || data.fromBarId != bar.id) {
      return false;
    }
    if (!_moduleAvailable(data.module, hidden) ||
        !_moduleAvailable(other, hidden)) {
      return false;
    }
    if (!bar.includes(data.module) || !bar.includes(other)) {
      return false;
    }
    final target = moduleGroupContainingIn(bar.moduleGroups, other);
    if (target != null && target.contains(data.module)) {
      return false;
    }
    return true;
  }

  bool _canJoinGroupData(
    ModuleDragData data,
    BarDefinition bar,
    List<String> group,
    Set<String> hidden,
  ) {
    if (data.fromBarId != bar.id) {
      return false;
    }
    if (!_moduleAvailable(data.module, hidden)) {
      return false;
    }
    if (!bar.includes(data.module) || group.contains(data.module)) {
      return false;
    }
    return true;
  }

  bool _overAnyGroupCard(Offset position) {
    final state = context.read<ModulesBloc>().state;
    for (final bar in _currentBars()) {
      final entries = laneEntriesForBar(bar, state.unavailable);
      for (final zone in ModuleZone.values) {
        for (final entry in entries[zone]!) {
          if (!entry.isGroup) {
            continue;
          }
          final box =
              _groupKey(bar.id, entry.joined).currentContext?.findRenderObject()
                  as RenderBox?;
          if (box == null) {
            continue;
          }
          final rect = box.localToGlobal(Offset.zero) & box.size;
          if (rect.contains(position)) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// The module before which a drop at [pointer] lands inside [barId]'s
  /// [zone], or null to append after the zone's last visible entry.
  String? _beforeModuleAt(
    Offset? pointer,
    String barId,
    ModuleZone zone,
    ModuleDragData data,
  ) {
    if (pointer == null) {
      return null;
    }
    final bars = _currentBars();
    final bar = _barById(bars, barId);
    if (bar == null) {
      return null;
    }
    final unavailable = context.read<ModulesBloc>().state.unavailable;
    final entries = laneEntriesForBar(bar, unavailable)[zone]!;
    final skipSource = data.fromBarId == barId && data.fromZone == zone;
    for (final entry in entries) {
      if (skipSource && entry.modules.contains(data.module)) {
        continue;
      }
      final box =
          _entryKey(
                barId,
                zone,
                entry.anchorModule,
              ).currentContext?.findRenderObject()
              as RenderBox?;
      if (box == null) {
        continue;
      }
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (pointer.dy < rect.center.dy) {
        return entry.anchorModule;
      }
    }
    return null;
  }

  /// Tracks the pointer over the lane geometry so the insertion line follows
  /// the drag before release. Hovering a group or row drop target that accepts
  /// the drag clears the lane preview.
  void _updateDrag(ModulesBloc modules, Offset position) {
    _autoScrollPointer = position;
    final state = modules.state;
    final module = state.dragging;
    if (module == null) {
      return;
    }
    final hidden = <String>{
      for (final entry in state.unavailable) entry.module,
    };
    final data = ModuleDragData(
      module: module,
      fromBarId: state.draggingFromBarId,
      fromZone: state.draggingFromZone,
      fromPool: state.draggingFromPool,
      fromGroup: state.draggingFromGroup,
    );
    final bars = _currentBars();
    for (final bar in bars) {
      final entriesByZone = laneEntriesForBar(bar, state.unavailable);
      for (final zone in ModuleZone.values) {
        for (final entry in entriesByZone[zone]!) {
          if (entry.isGroup) {
            final box =
                _groupKey(
                      bar.id,
                      entry.joined,
                    ).currentContext?.findRenderObject()
                    as RenderBox?;
            if (box == null) {
              continue;
            }
            final rect = box.localToGlobal(Offset.zero) & box.size;
            if (rect.contains(position)) {
              modules.add(
                ModulesDragPreviewed(
                  barId: null,
                  zone: null,
                  before: null,
                  position: position,
                ),
              );
              return;
            }
            continue;
          }
          final targetModule = entry.modules.first;
          if (!_canGroupWithData(data, bar, targetModule, hidden)) {
            continue;
          }
          final box =
              _entryKey(
                    bar.id,
                    zone,
                    entry.anchorModule,
                  ).currentContext?.findRenderObject()
                  as RenderBox?;
          if (box == null) {
            continue;
          }
          final rect = box.localToGlobal(Offset.zero) & box.size;
          if (rect.contains(position)) {
            modules.add(
              ModulesDragPreviewed(
                barId: null,
                zone: null,
                before: null,
                position: position,
              ),
            );
            return;
          }
        }
      }
    }
    for (final bar in bars) {
      final entriesByZone = laneEntriesForBar(bar, state.unavailable);
      for (final zone in ModuleZone.values) {
        final box =
            _laneKey(bar.id, zone).currentContext?.findRenderObject()
                as RenderBox?;
        if (box == null) {
          continue;
        }
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (!rect.inflate(_laneEntryReach).contains(position)) {
          continue;
        }
        final before = _beforeModuleAtForBar(
          position,
          bar.id,
          zone,
          data,
          bar,
          entriesByZone[zone]!,
        );
        modules.add(
          ModulesDragPreviewed(
            barId: bar.id,
            zone: zone,
            before: before,
            position: position,
          ),
        );
        return;
      }
    }
    modules.add(
      ModulesDragPreviewed(
        barId: null,
        zone: null,
        before: null,
        position: position,
      ),
    );
  }

  String? _beforeModuleAtForBar(
    Offset pointer,
    String barId,
    ModuleZone zone,
    ModuleDragData data,
    BarDefinition bar,
    List<BarLaneEntry> entries,
  ) {
    final skipSource = data.fromBarId == barId && data.fromZone == zone;
    for (final entry in entries) {
      if (skipSource && entry.modules.contains(data.module)) {
        continue;
      }
      final box =
          _entryKey(
                barId,
                zone,
                entry.anchorModule,
              ).currentContext?.findRenderObject()
              as RenderBox?;
      if (box == null) {
        continue;
      }
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (pointer.dy < rect.center.dy) {
        return entry.anchorModule;
      }
    }
    return null;
  }

  void _onDragStart(
    ModulesBloc modules,
    ModuleDragData data,
    ModuleZone? zone,
  ) {
    if (_actionsKey != null) {
      setState(() => _actionsKey = null);
    }
    modules.add(
      ModulesDragStarted(
        module: data.module,
        fromBarId: data.fromBarId,
        zone: zone ?? data.fromZone,
        fromPool: data.fromPool,
        fromGroup: data.fromGroup,
      ),
    );
    _startAutoScroll();
  }

  Widget _dropHere({required String label, required bool active}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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

  Widget _actionButton({
    required Key key,
    required String label,
    required VoidCallback onPressed,
  }) {
    return _GroupControlButton(
      key: key,
      label: label,
      semanticLabel: label,
      onPressed: () {
        _closeActions();
        onPressed();
      },
    );
  }

  Widget _buildModuleRow({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required ModulesState state,
    required BarDefinition bar,
    required String module,
    required ModuleZone zone,
    required bool inPool,
    required bool draggable,
    required double feedbackWidth,
    required Set<String> hidden,
    String? note,
  }) {
    final label = moduleLabel(l10n, module);
    final hasOptions = moduleHasOptions(module);
    final checked = !inPool;
    final rowKey = ValueKey<String>('module-row-$module@${bar.id}');
    final optionsNode = hasOptions ? _optionsFocusNode(module, bar.id) : null;
    final actionsKey = '$module@${bar.id}';
    final availableForGroup = !inPool
        ? <String>[
            for (final candidate in BarSettings.renderableModules(bar.modules))
              if (candidate != module && !hidden.contains(candidate)) candidate,
          ]
        : const <String>[];
    final actions = <Widget>[];
    if (!inPool) {
      actions.add(
        _actionButton(
          key: ValueKey('module-action-up-$module@${bar.id}'),
          label: l10n.settingsModuleMoveUp,
          onPressed: () => modules.add(
            ModulesMovedWithinZone(module: module, delta: -1, barId: bar.id),
          ),
        ),
      );
      actions.add(
        _actionButton(
          key: ValueKey('module-action-down-$module@${bar.id}'),
          label: l10n.settingsModuleMoveDown,
          onPressed: () => modules.add(
            ModulesMovedWithinZone(module: module, delta: 1, barId: bar.id),
          ),
        ),
      );
    }
    final currentZone = bar.zoneFor(module);
    for (final option in ModuleZone.values) {
      if (!inPool && option == currentZone) {
        continue;
      }
      final zoneName = _zoneLabel(l10n, option);
      final labelText = inPool
          ? l10n.settingsModuleAddToZone(zoneName)
          : l10n.settingsModuleMoveToZone(zoneName);
      actions.add(
        _actionButton(
          key: ValueKey(
            'module-action-${inPool ? 'add' : 'move'}-${option.wire}-$module@${bar.id}',
          ),
          label: labelText,
          onPressed: () => modules.add(
            ModulesPlaced(
              module: module,
              fromBarId: inPool ? null : bar.id,
              toBarId: bar.id,
              zone: option,
            ),
          ),
        ),
      );
    }
    if (!inPool) {
      for (final other in availableForGroup) {
        actions.add(
          _actionButton(
            key: ValueKey('module-action-group-$module-with-$other@${bar.id}'),
            label: l10n.settingsModuleGroupWith(moduleLabel(l10n, other)),
            onPressed: () => modules.add(
              ModulesGroupedWith(module: module, other: other, barId: bar.id),
            ),
          ),
        );
      }
    }
    final zoneForDrag = zone;
    final dragData = ModuleDragData(
      module: module,
      fromBarId: inPool ? null : bar.id,
      fromZone: inPool ? null : zoneForDrag,
      fromPool: inPool,
    );
    return _ModuleRow(
      key: rowKey,
      module: module,
      barId: bar.id,
      label: label,
      icon: moduleIcon(module),
      note: note,
      checked: checked,
      draggable: draggable,
      dragData: dragData,
      feedbackWidth: feedbackWidth,
      onDragStart: () {
        _onDragStart(modules, dragData, zoneForDrag);
      },
      onDragUpdate: (position) => _updateDrag(modules, position),
      onDragEnd: (_) {
        _stopAutoScroll();
        modules.add(const ModulesDragEnded());
      },
      onToggle: (value) => modules.add(
        ModulesToggled(module: module, enabled: value, barId: bar.id),
      ),
      dragKey: ValueKey('module-drag-$module@${bar.id}'),
      toggleKey: ValueKey('module-toggle-$module@${bar.id}'),
      actionsKey: ValueKey('module-actions-$module@${bar.id}'),
      optionsKey: ValueKey('module-options-$module@${bar.id}'),
      optionsFocusNode: optionsNode,
      optionsExpanded:
          state.optionsModule == module &&
          identical(_optionsReturnFocus, optionsNode),
      onToggleOptions: hasOptions
          ? () => _toggleOptions(modules, module, bar.id)
          : null,
      actionsOpen: _actionsKey == actionsKey,
      onToggleActions: actions.isNotEmpty
          ? () => _toggleActions(module, bar.id)
          : null,
      actionButtons: actions,
      reorderable: !inPool && draggable,
      onKeyboardMove: (delta) => modules.add(
        ModulesMovedWithinZone(module: module, delta: delta, barId: bar.id),
      ),
      onKeyboardZone: (delta) => modules.add(
        ModulesMovedZoneBy(module: module, delta: delta, barId: bar.id),
      ),
      dragHint: inPool
          ? l10n.settingsModuleDragZoneHint
          : l10n.settingsModuleDragHint,
    );
  }

  Widget _buildLane({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required ModulesState state,
    required BarDefinition bar,
    required ModuleZone zone,
    required List<BarLaneEntry> entries,
    required double feedbackWidth,
    required Set<String> hidden,
  }) {
    final activePreview =
        state.previewBarId == bar.id && state.previewZone == zone;
    final before = state.previewBefore;
    final hasBefore =
        activePreview &&
        before != null &&
        entries.any((entry) => entry.modules.contains(before));
    final appendLine = activePreview && before == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        hint: l10n.settingsModuleLaneHint(_zoneLabel(l10n, zone)),
        child: DragTarget<ModuleDragData>(
          key: ValueKey('module-lane-${zone.wire}@${bar.id}'),
          onWillAcceptWithDetails: (details) =>
              _moduleAvailable(details.data.module, hidden),
          onAcceptWithDetails: (details) {
            final pointer = modules.lastPointer;
            if (pointer != null && _overAnyGroupCard(pointer)) {
              return;
            }
            final beforeModule = _beforeModuleAt(
              pointer,
              bar.id,
              zone,
              details.data,
            );
            modules.add(
              ModulesPlaced(
                module: details.data.module,
                fromBarId: details.data.fromBarId,
                toBarId: bar.id,
                zone: zone,
                beforeModule: beforeModule,
                leaveGroup: details.data.fromGroup,
              ),
            );
          },
          builder: (context, candidates, rejected) {
            return DecoratedBox(
              key: _laneKey(bar.id, zone),
              decoration: BoxDecoration(
                color: activePreview
                    ? ShellBrandColors.defaultAccent.withValues(alpha: 0.06)
                    : null,
                borderRadius: const BorderRadius.all(Radius.circular(14)),
                border: Border.all(
                  color: activePreview
                      ? ShellBrandColors.defaultAccent
                      : SettingsColors.outline,
                  width: 1.5,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                      child: Text(
                        _zoneLabel(l10n, zone),
                        style: ShellText.systemBarCaption.copyWith(
                          color: ShellMediaColors.lightForegroundSecondary,
                        ),
                      ),
                    ),
                    if (entries.isEmpty)
                      _dropHere(
                        label: l10n.settingsModulesEmptyZone,
                        active: activePreview,
                      )
                    else
                      for (var index = 0; index < entries.length; index++) ...[
                        if (index > 0) const SizedBox(height: 6),
                        _RowSlot(
                          key: _entryKey(
                            bar.id,
                            zone,
                            entries[index].anchorModule,
                          ),
                          lineAbove:
                              activePreview &&
                              hasBefore &&
                              entries[index].modules.contains(before),
                          lineBelow: appendLine && index == entries.length - 1,
                          child: entries[index].isGroup
                              ? _buildGroupCard(
                                  l10n: l10n,
                                  modules: modules,
                                  bar: bar,
                                  zone: zone,
                                  entry: entries[index],
                                  hidden: hidden,
                                )
                              : _buildRowEntry(
                                  l10n: l10n,
                                  modules: modules,
                                  state: state,
                                  bar: bar,
                                  zone: zone,
                                  module: entries[index].modules.first,
                                  feedbackWidth: feedbackWidth,
                                  hidden: hidden,
                                ),
                        ),
                      ],
                    if (entries.isNotEmpty) const SizedBox(height: 10),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildRowEntry({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required ModulesState state,
    required BarDefinition bar,
    required ModuleZone zone,
    required String module,
    required double feedbackWidth,
    required Set<String> hidden,
  }) {
    final row = _buildModuleRow(
      l10n: l10n,
      modules: modules,
      state: state,
      bar: bar,
      module: module,
      zone: zone,
      inPool: false,
      draggable: true,
      feedbackWidth: feedbackWidth,
      hidden: hidden,
    );
    return DragTarget<ModuleDragData>(
      onWillAcceptWithDetails: (details) =>
          _canGroupWithData(details.data, bar, module, hidden),
      onAcceptWithDetails: (details) => modules.add(
        ModulesGroupedWith(
          module: details.data.module,
          other: module,
          barId: bar.id,
        ),
      ),
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            border: Border.all(
              color: active
                  ? ShellBrandColors.defaultAccent
                  : const Color(0x00000000),
              width: 1.5,
            ),
          ),
          child: row,
        );
      },
    );
  }

  Widget _buildGroupCard({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required BarDefinition bar,
    required ModuleZone zone,
    required BarLaneEntry entry,
    required Set<String> hidden,
  }) {
    final joined = entry.joined;
    final group = entry.modules;
    return DragTarget<ModuleDragData>(
      key: ValueKey('module-group-row-$joined@${bar.id}'),
      onWillAcceptWithDetails: (details) =>
          _canJoinGroupData(details.data, bar, group, hidden),
      onAcceptWithDetails: (details) => modules.add(
        ModulesGroupedWith(
          module: details.data.module,
          other: group.first,
          barId: bar.id,
        ),
      ),
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return Semantics(
          container: true,
          label: group.map((module) => moduleLabel(l10n, module)).join(', '),
          hint: l10n.settingsModuleGroupJoinHint,
          child: KeyedSubtree(
            key: _groupKey(bar.id, joined),
            child: DecoratedBox(
              key: ValueKey('module-group-row-surface-$joined@${bar.id}'),
              decoration: BoxDecoration(
                color: active
                    ? ShellBrandColors.defaultAccent.withValues(alpha: 0.10)
                    : SettingsColors.surfaceHigh.withValues(alpha: 0.55),
                borderRadius: const BorderRadius.all(Radius.circular(14)),
                border: Border.all(
                  color: active
                      ? ShellBrandColors.defaultAccent
                      : SettingsColors.outline,
                  width: active ? 1.5 : 1,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final member in group)
                            _GroupMemberChip(
                              key: ValueKey(
                                'module-group-chip-$member@${bar.id}',
                              ),
                              module: member,
                              label: moduleLabel(l10n, member),
                              icon: moduleIcon(member),
                              dragData: ModuleDragData(
                                module: member,
                                fromBarId: bar.id,
                                fromZone: zone,
                                fromGroup: true,
                              ),
                              removeKey: ValueKey(
                                'module-group-remove-$member@${bar.id}',
                              ),
                              removeLabel: l10n.settingsModuleGroupRemove(
                                moduleLabel(l10n, member),
                              ),
                              onDragStart: () => _onDragStart(
                                modules,
                                ModuleDragData(
                                  module: member,
                                  fromBarId: bar.id,
                                  fromZone: zone,
                                  fromGroup: true,
                                ),
                                zone,
                              ),
                              onDragUpdate: (position) =>
                                  _updateDrag(modules, position),
                              onDragEnd: () {
                                _stopAutoScroll();
                                modules.add(const ModulesDragEnded());
                              },
                              onRemove: () => modules.add(
                                ModulesGroupMemberRemoved(
                                  member: member,
                                  barId: bar.id,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _GroupControlButton(
                      key: ValueKey('module-group-ungroup-$joined@${bar.id}'),
                      label: l10n.settingsModuleGroupUngroup,
                      semanticLabel: l10n.settingsModuleGroupUngroupLabel(
                        group
                            .map((module) => moduleLabel(l10n, module))
                            .join(', '),
                      ),
                      onPressed: () => modules.add(
                        ModulesGroupUngrouped(
                          module: group.first,
                          barId: bar.id,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildUnavailableSection({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required BarDefinition bar,
    required List<ModuleAvailability> enabledUnavailable,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.settingsModulesUnavailable,
          key: ValueKey('module-zone-unavailable@${bar.id}'),
          style: ShellText.systemBarValue.copyWith(fontSize: 13),
        ),
        const SizedBox(height: 6),
        DecoratedBox(
          key: ValueKey('module-zone-unavailable-card@${bar.id}'),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            border: Border.all(color: SettingsColors.outline),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final unavailable in enabledUnavailable)
                  _UnavailableRow(
                    key: ValueKey(
                      'module-unavailable-${unavailable.module}@${bar.id}',
                    ),
                    module: unavailable.module,
                    barId: bar.id,
                    label: moduleLabel(l10n, unavailable.module),
                    icon: moduleIcon(unavailable.module),
                    reason: _reasonLabel(l10n, unavailable.reason),
                    onToggle: (value) => modules.add(
                      ModulesToggled(
                        module: unavailable.module,
                        enabled: value,
                        barId: bar.id,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAvailableSection({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required ModulesState state,
    required BarDefinition bar,
    required List<String> availableModules,
    required double feedbackWidth,
    required Set<String> hidden,
    required Map<String, ModuleUnavailableReason> unavailableReasons,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.settingsModulesAvailable,
          key: ValueKey('module-zone-available-heading@${bar.id}'),
          style: ShellText.systemBarValue.copyWith(fontSize: 13),
        ),
        const SizedBox(height: 6),
        DragTarget<ModuleDragData>(
          key: ValueKey('module-available@${bar.id}'),
          onWillAcceptWithDetails: (details) =>
              details.data.fromBarId == bar.id &&
              _moduleAvailable(details.data.module, hidden),
          onAcceptWithDetails: (details) => modules.add(
            ModulesToggled(
              module: details.data.module,
              enabled: false,
              barId: bar.id,
            ),
          ),
          builder: (context, candidates, rejected) {
            final active = candidates.isNotEmpty;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: active
                    ? ShellBrandColors.defaultAccent.withValues(alpha: 0.06)
                    : null,
                borderRadius: const BorderRadius.all(Radius.circular(14)),
                border: Border.all(
                  color: active
                      ? ShellBrandColors.defaultAccent
                      : SettingsColors.outline,
                  width: 1.5,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final module in availableModules)
                      _buildModuleRow(
                        l10n: l10n,
                        modules: modules,
                        state: state,
                        bar: bar,
                        module: module,
                        zone: bar.zoneFor(module),
                        inPool: true,
                        draggable: !hidden.contains(module),
                        feedbackWidth: feedbackWidth,
                        hidden: hidden,
                        note: switch (unavailableReasons[module]) {
                          null => null,
                          final reason => _reasonLabel(l10n, reason),
                        },
                      ),
                    if (availableModules.isEmpty)
                      _dropHere(
                        label: l10n.settingsModulesEmptyZone,
                        active: active,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildBarCard({
    required AppLocalizations l10n,
    required ModulesBloc modules,
    required ModulesState state,
    required BarDefinition bar,
    required Set<String> hidden,
    required Map<String, ModuleUnavailableReason> unavailableReasons,
    required double pageWidth,
  }) {
    final innerWidth = math.max(0.0, pageWidth - 32);
    final entries = laneEntriesForBar(bar, state.unavailable);
    final enabledUnavailable = <ModuleAvailability>[
      for (final entry in state.unavailable)
        if (bar.includes(entry.module)) entry,
    ];
    final availableModules = <String>[
      for (final module in BarSettings.knownModules)
        if (!bar.includes(module)) module,
    ];
    final resetEnabled =
        !listEquals(bar.modules, BarSettings.knownModules) ||
        bar.modulePlacement.isNotEmpty ||
        bar.moduleGroups.isNotEmpty;
    final summary = l10n.settingsModulesBarSummary(
      _sideLabel(l10n, bar.side),
      bar.thickness.isFinite ? bar.thickness.round() : 32,
      bar.connectors.isEmpty
          ? l10n.settingsOutputAll
          : bar.connectors.join(', '),
    );
    return SettingsCard(
      key: ValueKey('module-bar-card@${bar.id}'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bar.id,
                      style: ShellText.systemBarValue.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ShellText.systemBarCaption.copyWith(
                        color: ShellMediaColors.lightForegroundSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SettingsResetButton(
                key: ValueKey('reset-modules@${bar.id}'),
                label: l10n.settingsModulesResetBar(bar.id),
                enabled: resetEnabled,
                onPressed: () => modules.add(ModulesReset(barId: bar.id)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final zone in ModuleZone.values)
            _buildLane(
              l10n: l10n,
              modules: modules,
              state: state,
              bar: bar,
              zone: zone,
              entries: entries[zone]!,
              feedbackWidth: innerWidth,
              hidden: hidden,
            ),
          if (enabledUnavailable.isNotEmpty) ...[
            _buildUnavailableSection(
              l10n: l10n,
              modules: modules,
              bar: bar,
              enabledUnavailable: enabledUnavailable,
            ),
            const SizedBox(height: 12),
          ],
          _buildAvailableSection(
            l10n: l10n,
            modules: modules,
            state: state,
            bar: bar,
            availableModules: availableModules,
            feedbackWidth: innerWidth,
            hidden: hidden,
            unavailableReasons: unavailableReasons,
          ),
        ],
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
    final hidden = <String>{
      for (final entry in state.unavailable) entry.module,
    };
    final unavailableReasons = <String, ModuleUnavailableReason>{
      for (final unavailable in state.unavailable)
        unavailable.module: unavailable.reason,
    };

    final content = LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeading(
            title: l10n.settingsModulesTitle,
            caption: l10n.settingsModulesCaption,
          ),
          const SizedBox(height: 16),
          if (bars.isEmpty)
            SettingsCard(
              key: const ValueKey<String>('module-bars-empty'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                l10n.settingsModulesNoBars,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
            )
          else
            for (final bar in bars) ...[
              _buildBarCard(
                l10n: l10n,
                modules: modules,
                state: state,
                bar: bar,
                hidden: hidden,
                unavailableReasons: unavailableReasons,
                pageWidth: constraints.maxWidth,
              ),
              const SizedBox(height: 16),
            ],
        ],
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
          Positioned(left: 12, right: 12, top: 0, height: 3, child: _line()),
        if (lineBelow)
          Positioned(left: 12, right: 12, bottom: 0, height: 3, child: _line()),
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
    required this.barId,
    required this.label,
    required this.icon,
    required this.reason,
    required this.onToggle,
    super.key,
  });

  final String module;
  final String barId;
  final String label;
  final IconData icon;
  final String reason;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(
            icon,
            size: 15,
            color: ShellMediaColors.lightForegroundSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              label,
              style: ShellText.systemBarValue.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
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
          const SizedBox(width: 10),
          SettingsToggle(
            key: ValueKey<String>('module-toggle-$module@$barId'),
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
    required this.barId,
    required this.label,
    required this.icon,
    this.note,
    required this.checked,
    required this.draggable,
    required this.dragData,
    required this.feedbackWidth,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onToggle,
    required this.dragKey,
    required this.toggleKey,
    required this.actionsKey,
    required this.optionsKey,
    required this.optionsFocusNode,
    required this.optionsExpanded,
    required this.onToggleOptions,
    required this.actionsOpen,
    required this.onToggleActions,
    required this.actionButtons,
    required this.reorderable,
    required this.onKeyboardMove,
    required this.onKeyboardZone,
    required this.dragHint,
    super.key,
  });

  final String module;
  final String barId;
  final String label;
  final IconData icon;
  final String? note;
  final bool checked;
  final bool draggable;
  final ModuleDragData dragData;
  final double feedbackWidth;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;
  final ValueChanged<bool> onToggle;
  final Key dragKey;
  final Key toggleKey;
  final Key actionsKey;
  final Key optionsKey;
  final FocusNode? optionsFocusNode;
  final bool optionsExpanded;
  final VoidCallback? onToggleOptions;
  final bool actionsOpen;
  final VoidCallback? onToggleActions;
  final List<Widget> actionButtons;
  final bool reorderable;
  final ValueChanged<int> onKeyboardMove;
  final ValueChanged<int> onKeyboardZone;
  final String dragHint;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Row(
        children: [
          _ModuleDragHandle(
            key: dragKey,
            label: l10n.settingsModuleDrag,
            hint: dragHint,
            enabled: draggable,
            keyboardActive: reorderable,
            onKeyboardMove: onKeyboardMove,
            onKeyboardZone: onKeyboardZone,
          ),
          const SizedBox(width: 8),
          Icon(
            icon,
            size: 15,
            color: checked
                ? ShellMediaColors.lightForegroundSecondary
                : ShellMediaColors.lightForegroundSecondary.withValues(
                    alpha: 0.75,
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: ShellText.systemBarValue.copyWith(
                color: checked
                    ? ShellMediaColors.lightForeground
                    : ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ),
          if (onToggleActions != null)
            _ModuleIconButton(
              key: actionsKey,
              icon: LucideIcons.ellipsisVertical,
              label: l10n.settingsModuleActionsLabel(label),
              expanded: actionsOpen,
              onPressed: onToggleActions!,
            ),
          if (onToggleActions != null) const SizedBox(width: 6),
          if (onToggleOptions != null)
            _ModuleOptionsButton(
              key: optionsKey,
              focusNode: optionsFocusNode!,
              label: l10n.settingsModuleOptions(label),
              expanded: optionsExpanded,
              onPressed: onToggleOptions!,
            ),
          if (onToggleOptions != null) const SizedBox(width: 8),
          SettingsToggle(
            key: toggleKey,
            label: label,
            enabled: checked,
            onChanged: onToggle,
          ),
        ],
      ),
    );
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        if (note case final note?)
          Padding(
            padding: const EdgeInsets.only(left: 56, right: 12, top: 2),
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
        if (actionsOpen && actionButtons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Wrap(spacing: 6, runSpacing: 6, children: actionButtons),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (draggable)
          Draggable<ModuleDragData>(
            data: dragData,
            maxSimultaneousDrags: 1,
            feedback: SizedBox(
              key: const ValueKey<String>('module-drag-feedback'),
              width: feedbackWidth,
              child: _DragFeedback(module: module, label: label, icon: icon),
            ),
            childWhenDragging: const SizedBox.shrink(),
            onDragStarted: onDragStart,
            onDragUpdate: (details) => onDragUpdate(details.globalPosition),
            onDragEnd: (details) => onDragEnd(details.wasAccepted),
            child: content,
          )
        else
          content,
      ],
    );
  }
}

/// Compact pill-like control used by group rows and row action panels.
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

/// One member of a module group with a remove action; the whole chip is
/// draggable to a lane (leave the group) or to another group card (move).
class _GroupMemberChip extends StatelessWidget {
  const _GroupMemberChip({
    required this.module,
    required this.label,
    required this.icon,
    required this.dragData,
    required this.removeKey,
    required this.removeLabel,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onRemove,
    super.key,
  });

  final String module;
  final String label;
  final IconData icon;
  final ModuleDragData dragData;
  final Key removeKey;
  final String removeLabel;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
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
            ? const EdgeInsets.only(left: 9, right: 3, top: 3, bottom: 3)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 12,
              color: ShellMediaColors.lightForegroundSecondary,
            ),
            const SizedBox(width: 5),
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
    return Draggable<ModuleDragData>(
      data: dragData,
      maxSimultaneousDrags: 1,
      feedback: _chip(withRemove: false),
      childWhenDragging: Opacity(
        opacity: 0.35,
        child: _chip(withRemove: false),
      ),
      onDragStarted: onDragStart,
      onDragUpdate: (details) => onDragUpdate(details.globalPosition),
      onDragEnd: (_) => onDragEnd(),
      child: _chip(withRemove: true),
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

/// Overflow button opening a row's keyboard- and pointer-reachable actions.
class _ModuleIconButton extends StatefulWidget {
  const _ModuleIconButton({
    required this.icon,
    required this.label,
    required this.expanded,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  State<_ModuleIconButton> createState() => _ModuleIconButtonState();
}

class _ModuleIconButtonState extends State<_ModuleIconButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'module-row-action');
  var _focused = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _activate() {
    _focus.requestFocus();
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
          focusNode: _focus,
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
                        widget.icon,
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
    required this.keyboardActive,
    required this.onKeyboardMove,
    required this.onKeyboardZone,
    super.key,
  });

  final String label;
  final String hint;
  final bool enabled;

  /// Whether Ctrl/Alt+Arrow shortcuts are meaningful on this row.
  final bool keyboardActive;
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
              if (!widget.keyboardActive ||
                  event is! KeyDownEvent ||
                  !(HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isAltPressed)) {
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
  const _DragFeedback({
    required this.module,
    required this.label,
    required this.icon,
  });

  final String module;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: SettingsColors.surfaceHigh,
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        border: Border.all(color: SettingsColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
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
            const SizedBox(width: 8),
            Icon(
              icon,
              size: 15,
              color: ShellMediaColors.lightForegroundSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: ShellText.systemBarValue)),
            SettingsToggle(label: label, enabled: true, onChanged: (_) {}),
          ],
        ),
      ),
    );
  }
}
