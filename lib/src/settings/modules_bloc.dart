import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart' show Offset;

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/saver.dart';

const _unset = Object();

/// How long an availability-relevant edit settles before the page re-probes.
/// Short enough to feel immediate, long enough that typing a path does not
/// probe every keystroke.
const _availabilityRefreshDelay = Duration(milliseconds: 250);

/// Keeps the options inspector open only while its module still renders a
/// gear. An enabled module moves to the Unavailable row without one; a
/// disabled module keeps its gear in Available, reason note and all.
String? pruneOptions(
  String? module,
  BarSettings settings,
  List<ModuleAvailability> unavailable,
) {
  return _pruneOptions(module, settings.includes, unavailable);
}

String? pruneOptionsForBar(
  String? module,
  BarDefinition bar,
  List<ModuleAvailability> unavailable,
) {
  return _pruneOptions(module, bar.includes, unavailable);
}

/// Keeps the options inspector open while the module is known and at least one
/// effective bar exists. Unavailable modules keep their row and gear now that
/// availability is display metadata instead of moving to an Unavailable list.
String? pruneOptionsForBars(
  String? module,
  List<BarDefinition> bars,
  List<ModuleAvailability> unavailable,
) {
  if (module == null || !BarSettings.knownModules.contains(module)) {
    return null;
  }
  if (bars.isEmpty) {
    return null;
  }
  return module;
}

String? _pruneOptions(
  String? module,
  bool Function(String module) includes,
  List<ModuleAvailability> unavailable,
) {
  if (module == null || !BarSettings.knownModules.contains(module)) {
    return null;
  }
  return module;
}

/// The bar id the Modules page edits: [selected] when it still names an
/// effective bar, otherwise the first bar; null when no bars are configured.
String? resolveSelectedBarId(
  BarSettings settings,
  OutputsConfig outputs,
  String? selected,
) {
  final bars = settings.effectiveBars(outputs);
  if (bars.isEmpty) {
    return null;
  }
  if (selected != null && bars.any((bar) => bar.id == selected)) {
    return selected;
  }
  return bars.first.id;
}

/// The bar the Modules page edits, or null when the document defines none.
BarDefinition? selectedBar(
  BarSettings settings,
  OutputsConfig outputs,
  String? selected,
) {
  final id = resolveSelectedBarId(settings, outputs, selected);
  if (id == null) {
    return null;
  }
  for (final bar in settings.effectiveBars(outputs)) {
    if (bar.id == id) {
      return bar;
    }
  }
  return null;
}

/// The configured modules per zone, in strip order; [exclude] removes the
/// row currently in flight.
Map<ModuleZone, List<String>> moduleGroups(
  BarSettings settings,
  List<ModuleAvailability> unavailable, {
  String? exclude,
}) {
  return _moduleGroups(
    settings.modules,
    settings.zoneFor,
    unavailable,
    exclude: exclude,
  );
}

Map<ModuleZone, List<String>> moduleGroupsForBar(
  BarDefinition bar,
  List<ModuleAvailability> unavailable, {
  String? exclude,
}) {
  return _moduleGroups(bar.modules, bar.zoneFor, unavailable, exclude: exclude);
}

Map<ModuleZone, List<String>> _moduleGroups(
  List<String> modules,
  ModuleZone Function(String module) zoneFor,
  List<ModuleAvailability> unavailable, {
  String? exclude,
}) {
  final missing = <String>{for (final entry in unavailable) entry.module};
  final configured = BarSettings.renderableModules(modules);
  return <ModuleZone, List<String>>{
    for (final zone in ModuleZone.values)
      zone: [
        for (final module in configured)
          if (module != exclude &&
              !missing.contains(module) &&
              zoneFor(module) == zone)
            module,
      ],
  };
}

/// One rendered lane item on a bar: either an ordinary module row or a group
/// card. A group card owns its members' [anchorIndex]/[lastIndex] range in
/// [BarDefinition.modules] so drops can insert before or after it without
/// splitting the group when a new module lands in the same zone.
class BarLaneEntry extends Equatable {
  const BarLaneEntry({
    required this.modules,
    required this.isGroup,
    required this.anchorModule,
    required this.anchorIndex,
    required this.lastIndex,
  });

  /// Members in rendered order (stored group order for a group).
  final List<String> modules;

  /// True when this entry represents a configured group, including a
  /// one-member group held open for its next drop.
  final bool isGroup;

  /// The module whose slot in [BarDefinition.modules] anchors this entry;
  /// inserting before the entry inserts before this module.
  final String anchorModule;
  final int anchorIndex;
  final int lastIndex;

  String get joined => modules.join('+');
  String get module => modules.first;

  @override
  List<Object?> get props => [
    ...modules,
    isGroup,
    anchorModule,
    anchorIndex,
    lastIndex,
  ];
}

/// The lane layout for [bar]: every enabled module renders in its zone, and
/// every configured group with at least one enabled member renders as a group
/// card in the zone of its first enabled member. Availability is display
/// metadata only: it never hides a row, a group member, or a group card.
/// Entries are ordered by their earliest member's position in
/// [BarDefinition.modules], matching how the strip orders stations.
Map<ModuleZone, List<BarLaneEntry>> laneEntriesForBar(
  BarDefinition bar,
  List<ModuleAvailability> unavailable,
) {
  // Availability (unavailable parameter) is intentionally not a visibility
  // filter here; the page shows it as a badge/note.
  final configured = BarSettings.renderableModules(bar.modules);
  final enabled = <String>[...configured];
  final enabledSet = enabled.toSet();
  final claimed = <String>{};
  final groupFor = <String, List<String>>{};
  for (final raw in bar.moduleGroups) {
    final members = <String>[];
    final seen = <String>{};
    for (final module in raw) {
      if (enabledSet.contains(module) &&
          !claimed.contains(module) &&
          seen.add(module)) {
        members.add(module);
      }
    }
    if (members.isEmpty) {
      continue;
    }
    final group = List<String>.unmodifiable(members);
    claimed.addAll(group);
    for (final module in group) {
      groupFor[module] = group;
    }
  }
  final entries = <ModuleZone, List<BarLaneEntry>>{
    for (final zone in ModuleZone.values) zone: <BarLaneEntry>[],
  };
  final emitted = Set<List<String>>.identity();
  for (final module in enabled) {
    final group = groupFor[module];
    if (group == null) {
      final index = bar.modules.indexOf(module);
      entries[bar.zoneFor(module)]!.add(
        BarLaneEntry(
          modules: List<String>.unmodifiable([module]),
          isGroup: false,
          anchorModule: module,
          anchorIndex: index,
          lastIndex: index,
        ),
      );
      continue;
    }
    if (!emitted.add(group)) {
      continue;
    }
    final indices = <int>[
      for (final member in group) bar.modules.indexOf(member),
    ];
    var first = indices.first;
    var last = indices.first;
    var anchor = group.first;
    for (var i = 1; i < indices.length; i += 1) {
      if (indices[i] < first) {
        first = indices[i];
        anchor = group[i];
      }
      if (indices[i] > last) {
        last = indices[i];
      }
    }
    entries[bar.zoneFor(group.first)]!.add(
      BarLaneEntry(
        modules: group,
        isGroup: true,
        anchorModule: anchor,
        anchorIndex: first,
        lastIndex: last,
      ),
    );
  }
  return <ModuleZone, List<BarLaneEntry>>{
    for (final entry in entries.entries)
      entry.key: List<BarLaneEntry>.unmodifiable(entry.value),
  };
}

/// Events the settings modules page dispatches.
sealed class ModulesEvent extends Equatable {
  const ModulesEvent();

  @override
  List<Object?> get props => [];
}

/// Enables or disables [module] on one bar only.
class ModulesToggled extends ModulesEvent {
  const ModulesToggled({
    required this.module,
    required this.enabled,
    required this.barId,
  });

  final String module;
  final bool enabled;
  final String barId;

  @override
  List<Object?> get props => [module, enabled, barId];
}

/// Selects the bar the Modules page edits.
class ModulesBarSelected extends ModulesEvent {
  const ModulesBarSelected(this.barId);

  final String barId;

  @override
  List<Object?> get props => [barId];
}

/// Creates a new one-member group holding [module], removing it from any
/// previous group first. Dropping onto the New group target uses this.
class ModulesGroupCreated extends ModulesEvent {
  const ModulesGroupCreated({required this.module, required this.barId});

  final String module;
  final String barId;

  @override
  List<Object?> get props => [module, barId];
}

/// Reorders [module] before [before] inside its group (or moves it into the
/// group containing [before] first). Null [before] appends to the group.
class ModulesGroupMemberReordered extends ModulesEvent {
  const ModulesGroupMemberReordered({
    required this.module,
    required this.before,
    required this.barId,
  });

  final String module;
  final String? before;
  final String barId;

  @override
  List<Object?> get props => [module, before, barId];
}

class ModulesOptionsToggled extends ModulesEvent {
  const ModulesOptionsToggled(this.module);

  final String module;

  @override
  List<Object?> get props => [module];
}

/// Dismisses the options inspector, returning focus to its gear.
class ModulesOptionsClosed extends ModulesEvent {
  const ModulesOptionsClosed();
}

/// Drops [module] into [toBarId]'s [zone]. When [fromBarId] is null the
/// module comes from the available pool (enabling it on the target bar);
/// otherwise it moves from that bar, removing it from the source when the
/// bars differ. [beforeModule] inserts before that module; null appends after
/// the zone's last lane entry. [leaveGroup] also removes the module from its
/// group, used when dragging a group chip out to a lane.
class ModulesPlaced extends ModulesEvent {
  const ModulesPlaced({
    required this.module,
    required this.fromBarId,
    required this.toBarId,
    required this.zone,
    this.beforeModule,
    this.leaveGroup = false,
  });

  final String module;
  final String? fromBarId;
  final String toBarId;
  final ModuleZone zone;
  final String? beforeModule;
  final bool leaveGroup;

  @override
  List<Object?> get props => [
    module,
    fromBarId,
    toBarId,
    zone,
    beforeModule,
    leaveGroup,
  ];
}

/// Groups [module] with [other] on [barId]: joins [other]'s group when it has
/// one, else creates a two-member group preserving their strip order.
class ModulesGroupedWith extends ModulesEvent {
  const ModulesGroupedWith({
    required this.module,
    required this.other,
    required this.barId,
  });

  final String module;
  final String other;
  final String barId;

  @override
  List<Object?> get props => [module, other, barId];
}

/// Removes [member] from its group; the module stays enabled on the bar and an
/// emptied group dissolves while a one-member group stays open.
class ModulesGroupMemberRemoved extends ModulesEvent {
  const ModulesGroupMemberRemoved({required this.member, required this.barId});

  final String member;
  final String barId;

  @override
  List<Object?> get props => [member, barId];
}

/// Removes every group containing [module] on [barId], leaving its modules
/// ungrouped.
class ModulesGroupUngrouped extends ModulesEvent {
  const ModulesGroupUngrouped({required this.module, required this.barId});

  final String module;
  final String barId;

  @override
  List<Object?> get props => [module, barId];
}

/// Asks the injected async loader for the bar's live availability.
class ModulesAvailabilityRequested extends ModulesEvent {
  const ModulesAvailabilityRequested();
}

/// Applies a fresh availability list and prunes panels that can no longer
/// render.
class ModulesAvailabilityLoaded extends ModulesEvent {
  const ModulesAvailabilityLoaded(this.unavailable);

  final List<ModuleAvailability> unavailable;

  @override
  List<Object?> get props => unavailable;
}

class ModulesMovedWithinZone extends ModulesEvent {
  const ModulesMovedWithinZone({
    required this.module,
    required this.delta,
    required this.barId,
  });

  final String module;
  final int delta;
  final String barId;

  @override
  List<Object?> get props => [module, delta, barId];
}

class ModulesMovedZoneBy extends ModulesEvent {
  const ModulesMovedZoneBy({
    required this.module,
    required this.delta,
    required this.barId,
  });

  final String module;
  final int delta;
  final String barId;

  @override
  List<Object?> get props => [module, delta, barId];
}

class ModulesDragStarted extends ModulesEvent {
  const ModulesDragStarted({
    required this.module,
    required this.fromBarId,
    this.zone,
    this.fromPool = false,
    this.fromGroup = false,
  });

  final String module;

  /// Source bar id, or null when lifted out of the bar's available pool.
  final String? fromBarId;
  final ModuleZone? zone;
  final bool fromPool;
  final bool fromGroup;

  @override
  List<Object?> get props => [module, fromBarId, zone, fromPool, fromGroup];
}

class ModulesDragPreviewed extends ModulesEvent {
  const ModulesDragPreviewed({
    required this.barId,
    required this.zone,
    required this.before,
    required this.position,
  });

  final String? barId;
  final ModuleZone? zone;
  final String? before;
  final Offset position;

  @override
  List<Object?> get props => [barId, zone, before, position];
}

class ModulesDragEnded extends ModulesEvent {
  const ModulesDragEnded();
}

class ModulesReset extends ModulesEvent {
  const ModulesReset({required this.barId});

  final String barId;

  @override
  List<Object?> get props => [barId];
}

/// The modules page's availability, inspector, and drag state.
class ModulesState extends Equatable {
  const ModulesState({
    this.unavailable = const <ModuleAvailability>[],
    this.selectedBarId,
    this.optionsModule,
    this.dragging,
    this.draggingFromBarId,
    this.draggingFromZone,
    this.draggingFromPool = false,
    this.draggingFromGroup = false,
    this.previewBarId,
    this.previewZone,
    this.previewBefore,
    this.lastPointer,
  });

  /// Hardware this machine cannot run, with the reason.
  final List<ModuleAvailability> unavailable;

  /// The effective bar id the Modules page edits; null picks the first bar.
  final String? selectedBarId;

  /// The module whose options inspector is open, if any.
  final String? optionsModule;

  /// The module currently lifted by a drag.
  final String? dragging;
  final String? draggingFromBarId;
  final ModuleZone? draggingFromZone;

  /// Whether the lifted row came from a bar's available pool.
  final bool draggingFromPool;

  /// Whether the lifted module is a group member chip.
  final bool draggingFromGroup;

  /// The lane the drag is currently over, if any.
  final String? previewBarId;
  final ModuleZone? previewZone;

  /// The module before which the insertion line renders; null with a non-null
  /// [previewZone] means append after the lane's last entry.
  final String? previewBefore;
  final Offset? lastPointer;

  ModulesState copyWith({
    List<ModuleAvailability>? unavailable,
    Object? selectedBarId = _unset,
    Object? optionsModule = _unset,
    Object? dragging = _unset,
    Object? draggingFromBarId = _unset,
    Object? draggingFromZone = _unset,
    bool? draggingFromPool,
    bool? draggingFromGroup,
    Object? previewBarId = _unset,
    Object? previewZone = _unset,
    Object? previewBefore = _unset,
    Object? lastPointer = _unset,
  }) {
    return ModulesState(
      unavailable: unavailable ?? this.unavailable,
      selectedBarId: identical(selectedBarId, _unset)
          ? this.selectedBarId
          : selectedBarId as String?,
      optionsModule: identical(optionsModule, _unset)
          ? this.optionsModule
          : optionsModule as String?,
      dragging: identical(dragging, _unset)
          ? this.dragging
          : dragging as String?,
      draggingFromBarId: identical(draggingFromBarId, _unset)
          ? this.draggingFromBarId
          : draggingFromBarId as String?,
      draggingFromZone: identical(draggingFromZone, _unset)
          ? this.draggingFromZone
          : draggingFromZone as ModuleZone?,
      draggingFromPool: draggingFromPool ?? this.draggingFromPool,
      draggingFromGroup: draggingFromGroup ?? this.draggingFromGroup,
      previewBarId: identical(previewBarId, _unset)
          ? this.previewBarId
          : previewBarId as String?,
      previewZone: identical(previewZone, _unset)
          ? this.previewZone
          : previewZone as ModuleZone?,
      previewBefore: identical(previewBefore, _unset)
          ? this.previewBefore
          : previewBefore as String?,
      lastPointer: identical(lastPointer, _unset)
          ? this.lastPointer
          : lastPointer as Offset?,
    );
  }

  @override
  List<Object?> get props => [
    ...unavailable.map((entry) => Object.hash(entry.module, entry.reason)),
    selectedBarId,
    optionsModule,
    dragging,
    draggingFromBarId,
    draggingFromZone,
    draggingFromPool,
    draggingFromGroup,
    previewBarId,
    previewZone,
    previewBefore,
    lastPointer,
  ];

  Map<String, Object?> toJson() => {
    'unavailable': [
      for (final entry in unavailable)
        {'module': entry.module, 'reason': entry.reason.name},
    ],
    if (selectedBarId != null) 'selected_bar_id': selectedBarId,
    if (optionsModule != null) 'options_module': optionsModule,
    if (dragging != null) 'dragging': dragging,
    if (draggingFromBarId != null) 'dragging_from_bar': draggingFromBarId,
    if (draggingFromZone != null) 'dragging_from_zone': draggingFromZone!.wire,
    'dragging_from_pool': draggingFromPool,
    'dragging_from_group': draggingFromGroup,
    if (previewBarId != null) 'preview_bar': previewBarId,
    if (previewZone != null) 'preview_zone': previewZone!.wire,
    if (previewBefore != null) 'preview_before': previewBefore,
    if (lastPointer != null)
      'last_pointer': {'dx': lastPointer!.dx, 'dy': lastPointer!.dy},
  };

  static ModulesState fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('modules state must be an object');
    }
    final unavailable = json['unavailable'];
    final pointer = json['last_pointer'];
    ModuleZone? zone(Object? raw) {
      if (raw is! String) {
        return null;
      }
      try {
        return ModuleZone.parse(raw);
      } on FormatException {
        return null;
      }
    }

    return ModulesState(
      unavailable: unavailable is List
          ? [
              for (final entry in unavailable)
                if (entry is Map<String, dynamic>)
                  ModuleAvailability(
                    module: '${entry['module']}',
                    reason: ModuleUnavailableReason.values.firstWhere(
                      (reason) => reason.name == entry['reason'],
                      orElse: () => ModuleUnavailableReason.noBattery,
                    ),
                  ),
            ]
          : const <ModuleAvailability>[],
      selectedBarId: json['selected_bar_id'] is String
          ? json['selected_bar_id'] as String
          : null,
      optionsModule: json['options_module'] is String
          ? json['options_module'] as String
          : null,
      dragging: json['dragging'] is String ? json['dragging'] as String : null,
      draggingFromBarId: json['dragging_from_bar'] is String
          ? json['dragging_from_bar'] as String
          : null,
      draggingFromZone: zone(json['dragging_from_zone']),
      draggingFromPool: json['dragging_from_pool'] == true,
      draggingFromGroup: json['dragging_from_group'] == true,
      previewBarId: json['preview_bar'] is String
          ? json['preview_bar'] as String
          : null,
      previewZone: zone(json['preview_zone']),
      previewBefore: json['preview_before'] is String
          ? json['preview_before'] as String
          : null,
      lastPointer: pointer is Map<String, dynamic>
          ? Offset(
              (pointer['dx'] as num?)?.toDouble() ?? 0,
              (pointer['dy'] as num?)?.toDouble() ?? 0,
            )
          : null,
    );
  }
}

/// The modules page's decisions: each bar's module layout, the availability
/// probe, the options panels, and the drag session.
class ModulesBloc extends Bloc<ModulesEvent, ModulesState> {
  ModulesBloc({
    required SettingsAppBloc settings,
    List<ModuleAvailability> Function()? availabilityProbe,
    Future<List<ModuleAvailability>> Function(BarSettings settings)?
    availabilityLoader,
  }) : _settings = settings,
       _availabilityProbe = availabilityProbe,
       _availabilityLoader = availabilityLoader,
       super(
         ModulesState(
           unavailable:
               availabilityProbe?.call() ??
               probeModuleAvailability(
                 settings: availabilityProbeSettings(
                   settings.settings,
                   settings.outputs,
                 ),
               ),
         ),
       ) {
    on<ModulesToggled>(_onToggled);
    on<ModulesBarSelected>(_onBarSelected);
    on<ModulesGroupCreated>(_onGroupCreated);
    on<ModulesGroupMemberReordered>(_onGroupMemberReordered);
    on<ModulesOptionsToggled>(_onOptionsToggled);
    on<ModulesOptionsClosed>(_onOptionsClosed);
    on<ModulesGroupedWith>(_onGroupedWith);
    on<ModulesGroupMemberRemoved>(_onGroupMemberRemoved);
    on<ModulesGroupUngrouped>(_onGroupUngrouped);
    on<ModulesAvailabilityRequested>(_onAvailabilityRequested);
    on<ModulesAvailabilityLoaded>(_onAvailabilityLoaded);
    on<ModulesMovedWithinZone>(_onMovedWithinZone);
    on<ModulesMovedZoneBy>(_onMovedZoneBy);
    on<ModulesPlaced>(_onPlaced);
    on<ModulesDragStarted>(_onDragStarted);
    on<ModulesDragPreviewed>(_onDragPreviewed);
    on<ModulesDragEnded>(_onDragEnded);
    on<ModulesReset>(_onReset);
    // The probe reads the configured disk path and pinned network interface,
    // so a document edit can invalidate its answer. Track those two inputs
    // and re-probe once the edit settles; no timer runs while they hold.
    _observedDiskPath = _document.disk.path;
    _observedInterface = _document.network.interface;
    _probedDiskPath = _observedDiskPath;
    _probedInterface = _observedInterface;
    _settingsBusy = settings.state.busy;
    _settingsSubscription = settings.stream.listen(_onSettingsChanged);
    if (availabilityLoader != null) {
      add(const ModulesAvailabilityRequested());
    }
  }

  final SettingsAppBloc _settings;
  final List<ModuleAvailability> Function()? _availabilityProbe;
  final Future<List<ModuleAvailability>> Function(BarSettings settings)?
  _availabilityLoader;
  DebouncedSaver? _saver;

  StreamSubscription<SettingsAppState>? _settingsSubscription;
  Timer? _availabilityTimer;

  /// The availability inputs the listener has already scheduled (or probed)
  /// for, so one document value never queues two probes.
  late String _observedDiskPath;
  late String? _observedInterface;

  /// The inputs the latest applied availability answer was probed with.
  late String _probedDiskPath;
  late String? _probedInterface;

  /// The last settings busy flag; a true-to-false edge is a completed save.
  var _settingsBusy = false;

  /// Drops a loader answer that belongs to an older document.
  var _probeGeneration = 0;
  int? _inFlightGeneration;
  String? _inFlightDiskPath;
  String? _inFlightInterface;

  /// The latest pointer position. Deliberately outside [ModulesState] so a
  /// pointer move inside the same preview slot does not rebuild every row,
  /// while the drop still needs the exact release position.
  Offset? _lastPointer;

  Offset? get lastPointer => _lastPointer;

  BarSettings get _document => _settings.settings;

  List<BarDefinition> get _bars => _document.effectiveBars(_settings.outputs);

  BarDefinition? _barById(List<BarDefinition> bars, String id) {
    for (final bar in bars) {
      if (bar.id == id) {
        return bar;
      }
    }
    return null;
  }

  BarDefinition? _bar(String id) => _barById(_bars, id);

  BarSettings _writeBars(
    BarSettings settings,
    List<BarDefinition> nextBars, {
    required bool mirrorDefault,
  }) {
    final unmodifiable = List<BarDefinition>.unmodifiable(nextBars);
    if (!mirrorDefault) {
      return settings.copyWith(bars: unmodifiable);
    }
    final defaultBar = _barById(nextBars, 'default');
    if (defaultBar == null) {
      return settings.copyWith(bars: unmodifiable);
    }
    return settings.copyWith(
      bars: unmodifiable,
      modules: defaultBar.modules,
      modulePlacement: defaultBar.modulePlacement,
      moduleGroups: defaultBar.moduleGroups,
    );
  }

  /// Applies [update] to bar [barId] in [settings], writing canonical `bars`.
  /// When the edited bar is the legacy `default` bar its modules, placement,
  /// and groups also mirror onto the top-level keys so single-bar documents
  /// and older readers keep seeing the same layout.
  BarSettings _updateBar(
    BarSettings settings,
    String barId,
    BarDefinition Function(BarDefinition bar) update,
  ) {
    final bars = settings.effectiveBars(_settings.outputs);
    final index = bars.indexWhere((bar) => bar.id == barId);
    if (index < 0) {
      return settings;
    }
    final updated = update(bars[index]);
    final next = List<BarDefinition>.of(bars);
    next[index] = updated;
    final unmodifiable = List<BarDefinition>.unmodifiable(next);
    if (updated.id == 'default') {
      return settings.copyWith(
        bars: unmodifiable,
        modules: updated.modules,
        modulePlacement: updated.modulePlacement,
        moduleGroups: updated.moduleGroups,
      );
    }
    return settings.copyWith(bars: unmodifiable);
  }

  /// Applies [update] to one bar, pruning the options inspector against the
  /// resulting effective bars. [closeOptionsFor] closes the inspector when
  /// that module was the one just disabled.
  void _applyBar(
    String barId,
    BarDefinition Function(BarDefinition bar) update,
    Emitter<ModulesState> emit, {
    bool pruneOptions = true,
    String? closeOptionsFor,
  }) {
    final bars = _bars;
    final bar = _barById(bars, barId);
    if (bar == null) {
      return;
    }
    final updated = update(bar);
    if (updated == bar) {
      return;
    }
    if (pruneOptions || closeOptionsFor != null) {
      final nextBars = List<BarDefinition>.of(bars);
      nextBars[nextBars.indexWhere((candidate) => candidate.id == barId)] =
          updated;
      var nextOptions = state.optionsModule;
      if (closeOptionsFor != null && nextOptions == closeOptionsFor) {
        nextOptions = null;
      } else if (pruneOptions) {
        nextOptions = pruneOptionsForBars(
          nextOptions,
          nextBars,
          state.unavailable,
        );
      }
      if (nextOptions != state.optionsModule) {
        emit(state.copyWith(optionsModule: nextOptions));
      }
    }
    _apply((settings) => _updateBar(settings, barId, update));
  }

  /// Re-probes availability on demand. Availability-relevant document edits
  /// call this after their debounce; pages may also call it after a save so
  /// the Unavailable section cannot keep a stale reason.
  void refreshAvailability() {
    if (isClosed) {
      return;
    }
    add(const ModulesAvailabilityRequested());
  }

  /// Watches the settings document for the inputs the probe reads. Hardware
  /// availability itself is static; only configured paths and interfaces can
  /// invalidate a previous answer, so unrelated edits never probe.
  void _onSettingsChanged(SettingsAppState next) {
    if (isClosed) {
      return;
    }
    final wasBusy = _settingsBusy;
    _settingsBusy = next.busy;
    final settings = next.settings;
    final diskPath = settings.disk.path;
    final networkInterface = settings.network.interface;
    if (diskPath != _observedDiskPath ||
        networkInterface != _observedInterface) {
      _observedDiskPath = diskPath;
      _observedInterface = networkInterface;
      _scheduleAvailabilityRefresh();
      return;
    }
    // The preview can land after the debounced probe already saw the edit;
    // when it did not, refresh at save completion so a lagging watcher can
    // never leave the page stale.
    if (wasBusy &&
        !next.busy &&
        (diskPath != _probedDiskPath || networkInterface != _probedInterface) &&
        !_inFlightMatches(settings)) {
      _scheduleAvailabilityRefresh(immediate: true);
    }
  }

  void _scheduleAvailabilityRefresh({bool immediate = false}) {
    _availabilityTimer?.cancel();
    _availabilityTimer = null;
    if (immediate) {
      refreshAvailability();
      return;
    }
    _availabilityTimer = Timer(_availabilityRefreshDelay, () {
      _availabilityTimer = null;
      refreshAvailability();
    });
  }

  bool _inFlightMatches(BarSettings settings) {
    return _inFlightGeneration != null &&
        _inFlightDiskPath == settings.disk.path &&
        _inFlightInterface == settings.network.interface;
  }

  void _recordProbed(String diskPath, String? networkInterface) {
    _probedDiskPath = diskPath;
    _probedInterface = networkInterface;
  }

  /// Applies [change] as a live preview and saves it after the debounce.
  void _apply(BarSettings Function(BarSettings) change) {
    (_saver ??= DebouncedSaver(_settings)).apply(change);
  }

  static List<List<String>> _normalizeGroups(List<List<String>> groups) {
    final claimed = <String>{};
    final normalized = <List<String>>[];
    for (final group in groups) {
      final members = <String>[];
      final seen = <String>{};
      for (final module in group) {
        if (BarSettings.knownModules.contains(module) &&
            !claimed.contains(module) &&
            seen.add(module)) {
          members.add(module);
        }
      }
      if (members.isNotEmpty) {
        claimed.addAll(members);
        normalized.add(List<String>.unmodifiable(members));
      }
    }
    return List<List<String>>.unmodifiable(normalized);
  }

  static List<List<String>> _removeMemberFromGroups(
    List<List<String>> groups,
    String module,
  ) {
    final next = <List<String>>[];
    var changed = false;
    for (final group in groups) {
      if (group.contains(module)) {
        changed = true;
        final members = <String>[
          for (final member in group)
            if (member != module) member,
        ];
        if (members.isNotEmpty) {
          next.add(members);
        }
      } else {
        next.add(List<String>.of(group));
      }
    }
    return changed ? _normalizeGroups(next) : groups;
  }

  void _onToggled(ModulesToggled event, Emitter<ModulesState> emit) {
    if (!BarSettings.knownModules.contains(event.module)) {
      return;
    }
    final bars = _bars;
    final bar = _barById(bars, event.barId);
    if (bar == null) {
      return;
    }
    final nextModules = List<String>.of(bar.modules);
    if (event.enabled) {
      if (!nextModules.contains(event.module)) {
        nextModules.add(event.module);
      }
    } else {
      nextModules.remove(event.module);
    }
    final updated = bar.copyWith(modules: nextModules);
    if (updated == bar) {
      return;
    }
    final nextBars = List<BarDefinition>.of(bars);
    nextBars[nextBars.indexWhere((candidate) => candidate.id == event.barId)] =
        updated;
    var nextOptions = state.optionsModule;
    if (!event.enabled && nextOptions == event.module) {
      // Disabling via the row itself closes its inspector, as before.
      nextOptions = null;
    } else {
      nextOptions = pruneOptionsForBars(
        nextOptions,
        nextBars,
        state.unavailable,
      );
    }
    if (nextOptions != state.optionsModule) {
      emit(state.copyWith(optionsModule: nextOptions));
    }
    _apply(
      (settings) => _updateBar(settings, event.barId, (bar) {
        final modules = List<String>.of(bar.modules);
        if (event.enabled) {
          if (!modules.contains(event.module)) {
            modules.add(event.module);
          }
        } else {
          modules.remove(event.module);
        }
        return bar.copyWith(modules: modules);
      }),
    );
  }

  void _onBarSelected(ModulesBarSelected event, Emitter<ModulesState> emit) {
    if (_bar(event.barId) == null) {
      return;
    }
    if (state.selectedBarId == event.barId) {
      return;
    }
    emit(state.copyWith(selectedBarId: event.barId));
  }

  void _onGroupCreated(ModulesGroupCreated event, Emitter<ModulesState> emit) {
    if (!BarSettings.knownModules.contains(event.module)) {
      return;
    }
    _applyBar(
      event.barId,
      (bar) {
        final groups = <List<String>>[
          for (final group in bar.moduleGroups)
            if (!group.contains(event.module)) List<String>.of(group),
          <String>[event.module],
        ];
        return bar.copyWith(moduleGroups: _normalizeGroups(groups));
      },
      emit,
      pruneOptions: false,
    );
  }

  void _onGroupMemberReordered(
    ModulesGroupMemberReordered event,
    Emitter<ModulesState> emit,
  ) {
    if (!BarSettings.knownModules.contains(event.module) ||
        event.before == event.module) {
      return;
    }
    _applyBar(
      event.barId,
      (bar) {
        final groups = [
          for (final group in bar.moduleGroups) List<String>.of(group),
        ];
        final sourceIndex = groups.indexWhere(
          (group) => group.contains(event.module),
        );
        if (sourceIndex < 0) {
          return bar;
        }
        final targetGroupContains = event.before == null
            ? null
            : groups.indexWhere((group) => group.contains(event.before));
        if (event.before != null && targetGroupContains == null) {
          return bar;
        }
        groups[sourceIndex].remove(event.module);
        final targetIndex = event.before == null
            ? sourceIndex
            : groups.indexWhere((group) => group.contains(event.before));
        if (targetIndex < 0) {
          return bar;
        }
        final insertAt = event.before == null
            ? groups[targetIndex].length
            : groups[targetIndex].indexOf(event.before!);
        groups[targetIndex].insert(insertAt, event.module);
        groups.removeWhere((group) => group.isEmpty);
        final normalized = _normalizeGroups(groups);
        // Ignore a no-op reorder before comparing to the original bar.
        final unchanged = normalized.length == bar.moduleGroups.length &&
            [
              for (var i = 0; i < normalized.length; i += 1)
                listEquals(normalized[i], bar.moduleGroups[i]),
            ].every((equal) => equal);
        return unchanged ? bar : bar.copyWith(moduleGroups: normalized);
      },
      emit,
      pruneOptions: false,
    );
  }

  void _onOptionsToggled(
    ModulesOptionsToggled event,
    Emitter<ModulesState> emit,
  ) {
    emit(
      state.copyWith(
        optionsModule: state.optionsModule == event.module
            ? null
            : event.module,
      ),
    );
  }

  void _onOptionsClosed(
    ModulesOptionsClosed event,
    Emitter<ModulesState> emit,
  ) {
    if (state.optionsModule == null) {
      return;
    }
    emit(state.copyWith(optionsModule: null));
  }

  void _onGroupedWith(ModulesGroupedWith event, Emitter<ModulesState> emit) {
    if (event.module == event.other) {
      return;
    }
    _applyBar(
      event.barId,
      (bar) {
        final targetIndex = bar.moduleGroups.indexWhere(
          (group) => group.contains(event.other),
        );
        final groups = [
          for (final group in bar.moduleGroups) List<String>.of(group),
        ];
        if (targetIndex >= 0) {
          if (groups[targetIndex].contains(event.module)) {
            return bar;
          }
          final sourceIndex = groups.indexWhere(
            (group) => group.contains(event.module),
          );
          if (sourceIndex == targetIndex) {
            return bar;
          }
          if (sourceIndex >= 0) {
            groups[sourceIndex].remove(event.module);
            if (groups[sourceIndex].isEmpty) {
              groups.removeAt(sourceIndex);
            }
          }
          final target = groups.indexWhere(
            (group) => group.contains(event.other),
          );
          if (target < 0) {
            return bar;
          }
          groups[target].add(event.module);
          return bar.copyWith(moduleGroups: _normalizeGroups(groups));
        }
        // Neither module has a target group: create a two-member group
        // preserving their strip order.
        final moduleIndex = bar.modules.indexOf(event.module);
        final otherIndex = bar.modules.indexOf(event.other);
        if (moduleIndex < 0 || otherIndex < 0) {
          return bar;
        }
        final sourceIndex = groups.indexWhere(
          (group) => group.contains(event.module),
        );
        if (sourceIndex >= 0) {
          groups[sourceIndex].remove(event.module);
          if (groups[sourceIndex].isEmpty) {
            groups.removeAt(sourceIndex);
          }
        }
        groups.add(
          moduleIndex < otherIndex
              ? <String>[event.module, event.other]
              : <String>[event.other, event.module],
        );
        return bar.copyWith(moduleGroups: _normalizeGroups(groups));
      },
      emit,
      pruneOptions: false,
    );
  }

  void _onGroupMemberRemoved(
    ModulesGroupMemberRemoved event,
    Emitter<ModulesState> emit,
  ) {
    _applyBar(
      event.barId,
      (bar) {
        final groups = [
          for (final group in bar.moduleGroups) List<String>.of(group),
        ];
        final index = groups.indexWhere(
          (group) => group.contains(event.member),
        );
        if (index < 0) {
          return bar;
        }
        groups[index].remove(event.member);
        return bar.copyWith(moduleGroups: _normalizeGroups(groups));
      },
      emit,
      pruneOptions: false,
    );
  }

  void _onGroupUngrouped(
    ModulesGroupUngrouped event,
    Emitter<ModulesState> emit,
  ) {
    _applyBar(
      event.barId,
      (bar) {
        final groups = <List<String>>[];
        var changed = false;
        for (final group in bar.moduleGroups) {
          if (group.contains(event.module)) {
            changed = true;
            continue;
          }
          groups.add(List<String>.of(group));
        }
        if (!changed) {
          return bar;
        }
        return bar.copyWith(moduleGroups: groups);
      },
      emit,
      pruneOptions: false,
    );
  }

  /// The index after the target zone's last visible lane entry; an empty lane
  /// appends at the end of the module list.
  int _appendIndex(BarDefinition bar, ModuleZone zone) {
    final entries = laneEntriesForBar(bar, state.unavailable)[zone]!;
    if (entries.isEmpty) {
      return bar.modules.length;
    }
    return entries.last.lastIndex + 1;
  }

  BarDefinition? _placeInBar(BarDefinition bar, ModulesPlaced event) {
    final module = event.module;
    if (!BarSettings.knownModules.contains(module)) {
      return null;
    }
    var groups = bar.moduleGroups;
    if (event.leaveGroup) {
      groups = _removeMemberFromGroups(groups, module);
    }
    final placement = Map<String, ModuleZone>.of(bar.modulePlacement);
    if (event.zone == defaultModuleZone(module)) {
      placement.remove(module);
    } else {
      placement[module] = event.zone;
    }
    final modules = List<String>.of(bar.modules)..remove(module);
    final tentative = bar.copyWith(
      modules: modules,
      modulePlacement: placement,
      moduleGroups: groups,
    );
    final before = event.beforeModule;
    final int insertAt;
    if (before != null && modules.contains(before)) {
      insertAt = modules.indexOf(before);
    } else {
      insertAt = _appendIndex(tentative, event.zone);
    }
    modules.insert(insertAt.clamp(0, modules.length), module);
    final next = tentative.copyWith(modules: modules);
    return next == bar ? null : next;
  }

  BarSettings _placeAcrossBars(BarSettings settings, ModulesPlaced event) {
    final fromBarId = event.fromBarId;
    if (fromBarId == null || fromBarId == event.toBarId) {
      return settings;
    }
    final bars = settings.effectiveBars(_settings.outputs);
    final fromIndex = bars.indexWhere((bar) => bar.id == fromBarId);
    final toIndex = bars.indexWhere((bar) => bar.id == event.toBarId);
    if (fromIndex < 0 || toIndex < 0 || fromIndex == toIndex) {
      return settings;
    }
    final source = bars[fromIndex];
    if (!source.includes(event.module)) {
      return settings;
    }
    var sourceGroups = source.moduleGroups;
    if (event.leaveGroup) {
      sourceGroups = _removeMemberFromGroups(sourceGroups, event.module);
    }
    final nextSource = source.copyWith(
      modules: [
        for (final module in source.modules)
          if (module != event.module) module,
      ],
      moduleGroups: sourceGroups,
    );
    final placed = _placeInBar(bars[toIndex], event);
    if (placed == null) {
      return settings;
    }
    final nextBars = List<BarDefinition>.of(bars);
    nextBars[fromIndex] = nextSource;
    nextBars[toIndex] = placed;
    return _writeBars(
      settings,
      nextBars,
      mirrorDefault: source.id == 'default' || bars[toIndex].id == 'default',
    );
  }

  void _onPlaced(ModulesPlaced event, Emitter<ModulesState> emit) {
    if (!BarSettings.knownModules.contains(event.module)) {
      return;
    }
    // Availability is display metadata; the UI keeps unavailable palette
    // chips non-draggable but their keyboard/click add path must still work.
    if (event.fromBarId != null && event.fromBarId != event.toBarId) {
      _apply((settings) => _placeAcrossBars(settings, event));
      return;
    }
    final bar = _bar(event.toBarId);
    if (bar == null) {
      return;
    }
    final updated = _placeInBar(bar, event);
    if (updated == null) {
      return;
    }
    _apply(
      (settings) => _updateBar(settings, event.toBarId, (current) {
        return _placeInBar(current, event) ?? current;
      }),
    );
  }

  Future<void> _onAvailabilityRequested(
    ModulesAvailabilityRequested event,
    Emitter<ModulesState> emit,
  ) async {
    final request = ++_probeGeneration;
    final document = _document;
    final probeDocument = availabilityProbeSettings(
      document,
      _settings.outputs,
    );
    final diskPath = document.disk.path;
    final networkInterface = document.network.interface;
    final loader = _availabilityLoader;
    if (loader == null) {
      final unavailable =
          _availabilityProbe?.call() ??
          probeModuleAvailability(settings: probeDocument);
      if (isClosed || request != _probeGeneration) {
        return;
      }
      _recordProbed(diskPath, networkInterface);
      emit(_availabilityState(unavailable));
      return;
    }
    _inFlightGeneration = request;
    _inFlightDiskPath = diskPath;
    _inFlightInterface = networkInterface;
    final List<ModuleAvailability> unavailable;
    try {
      unavailable = await loader(probeDocument);
    } on Object {
      // A socket/loader failure is a failed refresh, not a bloc error: keep
      // the last good answer and let the next edit or explicit refresh retry.
      if (request == _probeGeneration) {
        _clearInFlight();
      }
      return;
    }
    if (isClosed || request != _probeGeneration) {
      return;
    }
    if (diskPath != _document.disk.path ||
        networkInterface != _document.network.interface) {
      // The document changed while the loader was out. The listener already
      // has a refresh queued for the new inputs; this answer is stale.
      _clearInFlight();
      return;
    }
    _clearInFlight();
    _recordProbed(diskPath, networkInterface);
    emit(_availabilityState(unavailable));
  }

  void _clearInFlight() {
    _inFlightGeneration = null;
    _inFlightDiskPath = null;
    _inFlightInterface = null;
  }

  ModulesState _availabilityState(List<ModuleAvailability> unavailable) {
    return state.copyWith(
      unavailable: unavailable,
      optionsModule: pruneOptionsForBars(
        state.optionsModule,
        _bars,
        unavailable,
      ),
    );
  }

  void _onAvailabilityLoaded(
    ModulesAvailabilityLoaded event,
    Emitter<ModulesState> emit,
  ) {
    // A directly applied answer supersedes any loader request still running.
    _probeGeneration += 1;
    _clearInFlight();
    _observeCurrentInputsAsProbed();
    emit(_availabilityState(event.unavailable));
  }

  void _observeCurrentInputsAsProbed() {
    _recordProbed(_document.disk.path, _document.network.interface);
  }

  /// Keyboard reorder within a lane: moves the ordinary module row past its
  /// adjacent lane entry (row or group card).
  void _onMovedWithinZone(
    ModulesMovedWithinZone event,
    Emitter<ModulesState> emit,
  ) {
    final bar = _bar(event.barId);
    if (bar == null) {
      return;
    }
    final entries =
        laneEntriesForBar(bar, state.unavailable)[bar.zoneFor(event.module)] ??
        const <BarLaneEntry>[];
    final index = entries.indexWhere(
      (entry) =>
          !entry.isGroup &&
          entry.modules.length == 1 &&
          entry.modules.first == event.module,
    );
    if (index < 0) {
      return;
    }
    final target = index + event.delta;
    if (target < 0 || target >= entries.length) {
      return;
    }
    final modules = List<String>.of(bar.modules)..remove(event.module);
    final entry = entries[target];
    final int insertAt;
    if (event.delta < 0) {
      insertAt = modules.indexOf(entry.anchorModule);
      if (insertAt < 0) {
        return;
      }
    } else {
      final anchor =
          entry.lastIndex >= 0 && entry.lastIndex < bar.modules.length
          ? bar.modules[entry.lastIndex]
          : entry.anchorModule;
      final position = modules.indexOf(anchor);
      if (position < 0) {
        return;
      }
      insertAt = position + 1;
    }
    modules.insert(insertAt.clamp(0, modules.length), event.module);
    _applyBar(
      event.barId,
      (current) => current.copyWith(modules: modules),
      emit,
      pruneOptions: false,
    );
  }

  void _onMovedZoneBy(ModulesMovedZoneBy event, Emitter<ModulesState> emit) {
    final bar = _bar(event.barId);
    if (bar == null) {
      return;
    }
    final current = bar.zoneFor(event.module);
    final next = ModuleZone.values.indexOf(current) + event.delta;
    if (next < 0 || next >= ModuleZone.values.length) {
      return;
    }
    final placed = ModulesPlaced(
      module: event.module,
      fromBarId: event.barId,
      toBarId: event.barId,
      zone: ModuleZone.values[next],
    );
    final updated = _placeInBar(bar, placed);
    if (updated == null) {
      return;
    }
    _applyBar(
      event.barId,
      (current) => _placeInBar(current, placed) ?? current,
      emit,
      pruneOptions: false,
    );
  }

  void _onDragStarted(ModulesDragStarted event, Emitter<ModulesState> emit) {
    _lastPointer = null;
    emit(
      state.copyWith(
        optionsModule: null,
        dragging: event.module,
        draggingFromBarId: event.fromBarId,
        draggingFromZone: event.zone,
        draggingFromPool: event.fromPool,
        draggingFromGroup: event.fromGroup,
        previewBarId: null,
        previewZone: null,
        previewBefore: null,
        lastPointer: null,
      ),
    );
  }

  void _onDragPreviewed(
    ModulesDragPreviewed event,
    Emitter<ModulesState> emit,
  ) {
    _lastPointer = event.position;
    if (event.barId == state.previewBarId &&
        event.zone == state.previewZone &&
        event.before == state.previewBefore) {
      return;
    }
    emit(
      state.copyWith(
        previewBarId: event.barId,
        previewZone: event.zone,
        previewBefore: event.before,
        lastPointer: event.position,
      ),
    );
  }

  void _onDragEnded(ModulesDragEnded event, Emitter<ModulesState> emit) {
    _lastPointer = null;
    if (state.dragging == null &&
        state.previewZone == null &&
        state.previewBarId == null) {
      return;
    }
    emit(
      state.copyWith(
        dragging: null,
        draggingFromBarId: null,
        draggingFromZone: null,
        draggingFromPool: false,
        draggingFromGroup: false,
        previewBarId: null,
        previewZone: null,
        previewBefore: null,
        lastPointer: null,
      ),
    );
  }

  void _onReset(ModulesReset event, Emitter<ModulesState> emit) {
    _applyBar(
      event.barId,
      (bar) => bar.copyWith(
        modules: BarSettings.knownModules,
        modulePlacement: const <String, ModuleZone>{},
        moduleGroups: const <List<String>>[],
      ),
      emit,
    );
  }

  @override
  Future<void> close() async {
    _availabilityTimer?.cancel();
    _availabilityTimer = null;
    // Flush the debounced edit before the settings bloc is closed; disposing
    // the saver adds that save event synchronously, in the same order the
    // page used before it observed the document.
    _saver?.dispose();
    final closing = super.close();
    await _settingsSubscription?.cancel();
    _settingsSubscription = null;
    return closing;
  }
}
