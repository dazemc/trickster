import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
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
/// disabled module keeps its gear in Disabled, reason note and all.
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

String? _pruneOptions(
  String? module,
  bool Function(String module) includes,
  List<ModuleAvailability> unavailable,
) {
  if (module == null || !BarSettings.knownModules.contains(module)) {
    return null;
  }
  final hidden = <String>{for (final entry in unavailable) entry.module};
  if (includes(module) && hidden.contains(module)) {
    return null;
  }
  return module;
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

/// The selected bar id resolved against the current document's effective
/// bars; null when the document defines no bars at all.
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

/// The bar the Modules page is currently editing, or null when no bars exist.
BarDefinition? selectedBar(
  BarSettings settings,
  OutputsConfig outputs,
  String? selected,
) {
  final bars = settings.effectiveBars(outputs);
  if (bars.isEmpty) {
    return null;
  }
  final id = resolveSelectedBarId(settings, outputs, selected);
  return bars.firstWhere((bar) => bar.id == id);
}

/// Events the settings modules page dispatches.
sealed class ModulesEvent extends Equatable {
  const ModulesEvent();

  @override
  List<Object?> get props => [];
}

class ModulesToggled extends ModulesEvent {
  const ModulesToggled({required this.module, required this.enabled});

  final String module;
  final bool enabled;

  @override
  List<Object?> get props => [module, enabled];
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

/// Selects the bar whose module layout the seeded Modules page edits.
class ModulesBarSelected extends ModulesEvent {
  const ModulesBarSelected(this.barId);

  final String? barId;

  @override
  List<Object?> get props => [barId];
}

/// Creates a new one-member group holding [module], removing it from any
/// previous group first. Dropping onto the New group target uses this.
class ModulesGroupCreated extends ModulesEvent {
  const ModulesGroupCreated({required this.module});

  final String module;

  @override
  List<Object?> get props => [module];
}

/// Adds or moves [module] into the group containing [other] without merging
/// the source group's remaining members. Dropping onto an existing group row
/// uses this.
class ModulesGroupJoined extends ModulesEvent {
  const ModulesGroupJoined({required this.module, required this.other});

  final String module;
  final String other;

  @override
  List<Object?> get props => [module, other];
}

/// Removes [member] from its group; an emptied group dissolves while a
/// remaining one-member group stays open for another drop.
class ModulesGroupMemberRemoved extends ModulesEvent {
  const ModulesGroupMemberRemoved({required this.member});

  final String member;

  @override
  List<Object?> get props => [member];
}

/// Removes every group containing [module], leaving its modules ungrouped.
class ModulesGroupUngrouped extends ModulesEvent {
  const ModulesGroupUngrouped({required this.module});

  final String module;

  @override
  List<Object?> get props => [module];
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
  const ModulesMovedWithinZone({required this.module, required this.delta});

  final String module;
  final int delta;

  @override
  List<Object?> get props => [module, delta];
}

class ModulesMovedZoneBy extends ModulesEvent {
  const ModulesMovedZoneBy({required this.module, required this.delta});

  final String module;
  final int delta;

  @override
  List<Object?> get props => [module, delta];
}

class ModulesDragStarted extends ModulesEvent {
  const ModulesDragStarted({
    required this.module,
    required this.zone,
    this.fromDisabled = false,
  });

  final String module;
  final ModuleZone zone;

  /// True for a row lifted out of the Disabled section. That row has no
  /// rendered zone slot until the pointer enters a real segment.
  final bool fromDisabled;

  @override
  List<Object?> get props => [module, zone, fromDisabled];
}

class ModulesDragPreviewed extends ModulesEvent {
  const ModulesDragPreviewed({
    required this.zone,
    required this.index,
    required this.position,
  });

  final ModuleZone? zone;
  final int index;
  final Offset position;

  @override
  List<Object?> get props => [zone, index, position];
}

class ModulesDragEnded extends ModulesEvent {
  const ModulesDragEnded({required this.accepted, required this.withinSegment});

  final bool accepted;
  final bool withinSegment;

  @override
  List<Object?> get props => [accepted, withinSegment];
}

class ModulesDroppedOnDisabled extends ModulesEvent {
  const ModulesDroppedOnDisabled(this.module);

  final String module;

  @override
  List<Object?> get props => [module];
}

class ModulesReset extends ModulesEvent {
  const ModulesReset();
}

/// The modules page's availability, inspector, and drag state.
class ModulesState extends Equatable {
  const ModulesState({
    this.unavailable = const <ModuleAvailability>[],
    this.selectedBarId,
    this.optionsModule,
    this.dragging,
    this.draggingFromDisabled = false,
    this.previewZone,
    this.previewIndex = 0,
    this.lastPointer,
    this.dropHandled = false,
  });

  /// Hardware this machine cannot run, with the reason.
  final List<ModuleAvailability> unavailable;

  /// The bar whose modules, placement, and groups the page edits; null when
  /// the document defines no bars.
  final String? selectedBarId;

  /// The module whose options inspector is open, if any.
  final String? optionsModule;

  /// The module currently lifted by a drag.
  final String? dragging;

  /// Whether the lifted row came from the Disabled section, which has no
  /// rendered zone slot to preview until a real segment is entered.
  final bool draggingFromDisabled;
  final ModuleZone? previewZone;
  final int previewIndex;
  final Offset? lastPointer;
  final bool dropHandled;

  ModulesState copyWith({
    List<ModuleAvailability>? unavailable,
    Object? selectedBarId = _unset,
    Object? optionsModule = _unset,
    Object? dragging = _unset,
    bool? draggingFromDisabled,
    Object? previewZone = _unset,
    int? previewIndex,
    Object? lastPointer = _unset,
    bool? dropHandled,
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
      draggingFromDisabled: draggingFromDisabled ?? this.draggingFromDisabled,
      previewZone: identical(previewZone, _unset)
          ? this.previewZone
          : previewZone as ModuleZone?,
      previewIndex: previewIndex ?? this.previewIndex,
      lastPointer: identical(lastPointer, _unset)
          ? this.lastPointer
          : lastPointer as Offset?,
      dropHandled: dropHandled ?? this.dropHandled,
    );
  }

  @override
  List<Object?> get props => [
    ...unavailable.map((entry) => Object.hash(entry.module, entry.reason)),
    selectedBarId,
    optionsModule,
    dragging,
    draggingFromDisabled,
    previewZone,
    previewIndex,
    lastPointer,
    dropHandled,
  ];

  Map<String, Object?> toJson() => {
    'unavailable': [
      for (final entry in unavailable)
        {'module': entry.module, 'reason': entry.reason.name},
    ],
    if (selectedBarId != null) 'selected_bar_id': selectedBarId,
    if (optionsModule != null) 'options_module': optionsModule,
    if (dragging != null) 'dragging': dragging,
    'dragging_from_disabled': draggingFromDisabled,
    if (previewZone != null) 'preview_zone': previewZone!.wire,
    'preview_index': previewIndex,
    if (lastPointer != null)
      'last_pointer': {'dx': lastPointer!.dx, 'dy': lastPointer!.dy},
    'drop_handled': dropHandled,
  };

  static ModulesState fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('modules state must be an object');
    }
    final unavailable = json['unavailable'];
    final selectedBarId = json['selected_bar_id'];
    final optionsModule = json['options_module'];
    final pointer = json['last_pointer'];
    final zone = json['preview_zone'];
    ModuleZone? previewZone;
    if (zone is String) {
      try {
        previewZone = ModuleZone.parse(zone);
      } on FormatException {
        previewZone = null;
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
      selectedBarId: selectedBarId is String ? selectedBarId : null,
      optionsModule: optionsModule is String ? optionsModule : null,
      dragging: json['dragging'] as String?,
      draggingFromDisabled: json['dragging_from_disabled'] == true,
      previewZone: previewZone,
      previewIndex: (json['preview_index'] as num?)?.toInt() ?? 0,
      lastPointer: pointer is Map<String, dynamic>
          ? Offset(
              (pointer['dx'] as num?)?.toDouble() ?? 0,
              (pointer['dy'] as num?)?.toDouble() ?? 0,
            )
          : null,
      dropHandled: json['drop_handled'] == true,
    );
  }
}

/// The modules page's decisions: which modules are enabled and where they
/// sit, the availability probe, the options panels, and the drag session.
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
           selectedBarId: resolveSelectedBarId(
             settings.settings,
             settings.outputs,
             null,
           ),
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
    on<ModulesOptionsToggled>(_onOptionsToggled);
    on<ModulesOptionsClosed>(_onOptionsClosed);
    on<ModulesGroupCreated>(_onGroupCreated);
    on<ModulesGroupJoined>(_onGroupJoined);
    on<ModulesGroupMemberRemoved>(_onGroupMemberRemoved);
    on<ModulesGroupUngrouped>(_onGroupUngrouped);
    on<ModulesAvailabilityRequested>(_onAvailabilityRequested);
    on<ModulesAvailabilityLoaded>(_onAvailabilityLoaded);
    on<ModulesMovedWithinZone>(_onMovedWithinZone);
    on<ModulesMovedZoneBy>(_onMovedZoneBy);
    on<ModulesDragStarted>(_onDragStarted);
    on<ModulesDragPreviewed>(_onDragPreviewed);
    on<ModulesDragEnded>(_onDragEnded);
    on<ModulesDroppedOnDisabled>(_onDroppedOnDisabled);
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

  /// The latest pointer position. This is deliberately outside
  /// [ModulesState]: a pointer move inside the same preview slot must not
  /// rebuild every module row, but the drop fallback still needs the exact
  /// release position.
  Offset? _lastPointer;

  Offset? get lastPointer => _lastPointer;

  BarSettings get _document => _settings.settings;

  /// The bar currently selected for editing in [settings].
  BarDefinition? _selectedBar([BarSettings? settings]) {
    return selectedBar(
      settings ?? _document,
      _settings.outputs,
      state.selectedBarId,
    );
  }

  /// Applies [update] to the selected bar now, capturing its id so a later
  /// selection change before the debounce fires cannot redirect the edit.
  void _applyToSelectedBar(BarDefinition Function(BarDefinition bar) update) {
    final barId = _selectedBar()?.id;
    if (barId == null) {
      return;
    }
    _apply((settings) => _updateBar(settings, barId, update));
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
    final resolvedBar = resolveSelectedBarId(
      settings,
      _settings.outputs,
      state.selectedBarId,
    );
    if (resolvedBar != state.selectedBarId) {
      add(ModulesBarSelected(resolvedBar));
    }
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

  /// The configured modules per zone, in strip order; [exclude] removes the
  /// row currently in flight.
  Map<ModuleZone, List<String>> _groupsFor(
    BarSettings settings, {
    String? exclude,
  }) {
    final bar = _selectedBar(settings);
    if (bar == null) {
      return <ModuleZone, List<String>>{
        for (final zone in ModuleZone.values) zone: const <String>[],
      };
    }
    return moduleGroupsForBar(bar, state.unavailable, exclude: exclude);
  }

  void _onBarSelected(ModulesBarSelected event, Emitter<ModulesState> emit) {
    final bars = _document.effectiveBars(_settings.outputs);
    String? next;
    if (event.barId != null && bars.any((bar) => bar.id == event.barId)) {
      next = event.barId;
    } else {
      next = bars.isEmpty ? null : bars.first.id;
    }
    if (next == state.selectedBarId && state.dragging == null) {
      return;
    }
    _lastPointer = null;
    final matches = bars.where((bar) => bar.id == next);
    final bar = matches.isEmpty ? null : matches.first;
    emit(
      state.copyWith(
        selectedBarId: next,
        dragging: null,
        draggingFromDisabled: false,
        previewZone: null,
        previewIndex: 0,
        lastPointer: null,
        dropHandled: false,
        optionsModule: bar == null
            ? null
            : pruneOptionsForBar(state.optionsModule, bar, state.unavailable),
      ),
    );
  }

  void _onToggled(ModulesToggled event, Emitter<ModulesState> emit) {
    final bar = _selectedBar();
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
    if (!event.enabled && state.optionsModule == event.module) {
      // Disabling via the row itself closes its inspector, as before.
      emit(state.copyWith(optionsModule: null));
    } else {
      _pruneOptionsFor(bar.copyWith(modules: nextModules), emit);
    }
    _applyToSelectedBar((bar) {
      final modules = List<String>.of(bar.modules);
      if (event.enabled) {
        if (!modules.contains(event.module)) {
          modules.add(event.module);
        }
      } else {
        modules.remove(event.module);
      }
      return bar.copyWith(modules: modules);
    });
  }

  /// Closes the inspector when [next] would enable [ModulesState.optionsModule]
  /// while it is unavailable: that row loses its gear.
  void _pruneOptionsFor(BarDefinition? next, Emitter<ModulesState> emit) {
    if (next == null) {
      if (state.optionsModule != null) {
        emit(state.copyWith(optionsModule: null));
      }
      return;
    }
    final pruned = pruneOptionsForBar(
      state.optionsModule,
      next,
      state.unavailable,
    );
    if (pruned != state.optionsModule) {
      emit(state.copyWith(optionsModule: pruned));
    }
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

  void _onGroupCreated(ModulesGroupCreated event, Emitter<ModulesState> emit) {
    emit(state.copyWith(dropHandled: true));
    _applyToSelectedBar((bar) {
      if (!bar.includes(event.module)) {
        return bar;
      }
      final groups = [
        for (final group in bar.moduleGroups) List<String>.of(group),
      ];
      if (groups.length == 1 &&
          groups.first.length == 1 &&
          groups.first.first == event.module) {
        return bar;
      }
      for (final group in groups) {
        group.remove(event.module);
      }
      groups.removeWhere((group) => group.isEmpty);
      groups.add(<String>[event.module]);
      return bar.copyWith(moduleGroups: _normalizeGroups(groups));
    });
  }

  void _onGroupJoined(ModulesGroupJoined event, Emitter<ModulesState> emit) {
    if (event.module == event.other) {
      return;
    }
    emit(state.copyWith(dropHandled: true));
    _applyToSelectedBar((bar) {
      if (!bar.includes(event.module) || !bar.includes(event.other)) {
        return bar;
      }
      final groups = [
        for (final group in bar.moduleGroups) List<String>.of(group),
      ];
      final targetIndex = groups.indexWhere(
        (group) => group.contains(event.other),
      );
      if (targetIndex < 0) {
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
      final target = groups.indexWhere((group) => group.contains(event.other));
      if (target < 0) {
        return bar;
      }
      groups[target].add(event.module);
      return bar.copyWith(moduleGroups: _normalizeGroups(groups));
    });
  }

  void _onGroupMemberRemoved(
    ModulesGroupMemberRemoved event,
    Emitter<ModulesState> emit,
  ) {
    _applyToSelectedBar((bar) {
      final groups = [
        for (final group in bar.moduleGroups) List<String>.of(group),
      ];
      final index = groups.indexWhere((group) => group.contains(event.member));
      if (index < 0) {
        return bar;
      }
      groups[index].remove(event.member);
      return bar.copyWith(moduleGroups: _normalizeGroups(groups));
    });
  }

  void _onGroupUngrouped(
    ModulesGroupUngrouped event,
    Emitter<ModulesState> emit,
  ) {
    _applyToSelectedBar((bar) {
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
    });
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
    final bar = _selectedBar();
    return state.copyWith(
      unavailable: unavailable,
      optionsModule: bar == null
          ? null
          : pruneOptionsForBar(state.optionsModule, bar, unavailable),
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

  /// Keyboard reorder within a zone: swaps the module with its neighbour.
  void _onMovedWithinZone(
    ModulesMovedWithinZone event,
    Emitter<ModulesState> emit,
  ) {
    _applyToSelectedBar((bar) {
      final zone = bar.zoneFor(event.module);
      final missing = <String>{
        for (final unavailable in state.unavailable) unavailable.module,
      };
      final segment = [
        for (final candidate in BarSettings.renderableModules(bar.modules))
          if (!missing.contains(candidate) && bar.zoneFor(candidate) == zone)
            candidate,
      ];
      final index = segment.indexOf(event.module);
      final target = index + event.delta;
      if (index < 0 || target < 0 || target >= segment.length) {
        return bar;
      }
      final modules = List<String>.of(bar.modules);
      final other = segment[target];
      final a = modules.indexOf(event.module);
      final b = modules.indexOf(other);
      modules[a] = other;
      modules[b] = event.module;
      return bar.copyWith(modules: modules);
    });
  }

  /// Places [dragged] at [index] within [zone] (clamped); the rest of the
  /// strip keeps its order.
  void _dropOn({
    required String dragged,
    required ModuleZone zone,
    required int index,
  }) {
    _applyToSelectedBar((bar) {
      final placement = Map<String, ModuleZone>.of(bar.modulePlacement);
      if (zone == defaultModuleZone(dragged)) {
        placement.remove(dragged);
      } else {
        placement[dragged] = zone;
      }
      final modules = List<String>.of(bar.modules)..remove(dragged);
      // Only rows the page actually renders count here: platform-unavailable
      // modules stay in the document but are hidden, so they must not shift
      // the insertion index the preview promised.
      final missing = <String>{
        for (final unavailable in state.unavailable) unavailable.module,
      };
      final inZone = [
        for (final candidate in BarSettings.renderableModules(modules))
          if (!missing.contains(candidate) &&
              (placement[candidate] ?? defaultModuleZone(candidate)) == zone)
            candidate,
      ];
      final at = index.clamp(0, inZone.length);
      final insertAt = inZone.isEmpty
          ? modules.length
          : at < inZone.length
          ? modules.indexOf(inZone[at])
          : modules.indexOf(inZone.last) + 1;
      modules.insert(insertAt, dragged);
      return bar.copyWith(modulePlacement: placement, modules: modules);
    });
  }

  void _onMovedZoneBy(ModulesMovedZoneBy event, Emitter<ModulesState> emit) {
    final bar = _selectedBar();
    if (bar == null) {
      return;
    }
    final current = bar.zoneFor(event.module);
    final next = ModuleZone.values.indexOf(current) + event.delta;
    if (next < 0 || next >= ModuleZone.values.length) {
      return;
    }
    final target = ModuleZone.values[next];
    final groups = _groupsFor(_document, exclude: event.module);
    _dropOn(
      dragged: event.module,
      zone: target,
      index: groups[target]?.length ?? 0,
    );
  }

  void _onDragStarted(ModulesDragStarted event, Emitter<ModulesState> emit) {
    final current = _groupsFor(_document)[event.zone] ?? const <String>[];
    final index = current.indexOf(event.module);
    // A module lifted from Disabled is not in any zone's rendered list yet.
    // Starting with no preview keeps the page from lighting a phantom slot
    // until the pointer actually enters a zone.
    final present = index >= 0 && !event.fromDisabled;
    _lastPointer = null;
    emit(
      state.copyWith(
        optionsModule: null,
        dragging: event.module,
        draggingFromDisabled: event.fromDisabled,
        previewZone: present ? event.zone : null,
        previewIndex: present ? index.clamp(0, current.length) : 0,
        lastPointer: null,
        dropHandled: false,
      ),
    );
  }

  void _onDragPreviewed(
    ModulesDragPreviewed event,
    Emitter<ModulesState> emit,
  ) {
    _lastPointer = event.position;
    if (event.zone == state.previewZone && event.index == state.previewIndex) {
      return;
    }
    emit(
      state.copyWith(
        previewZone: event.zone,
        previewIndex: event.index,
        lastPointer: event.position,
      ),
    );
  }

  void _onDragEnded(ModulesDragEnded event, Emitter<ModulesState> emit) {
    final module = state.dragging;
    final zone = state.previewZone;
    final index = state.previewIndex;
    final handled = state.dropHandled;
    _lastPointer = null;
    emit(
      state.copyWith(
        dragging: null,
        draggingFromDisabled: false,
        previewZone: null,
        lastPointer: null,
        dropHandled: false,
      ),
    );
    if (handled || module == null || zone == null) {
      return;
    }
    // The page target accepts the whole column, so a page-level drop is not
    // proof of intent. Only a release that entered a zone may move/enable
    // the row; a header drop must leave it untouched.
    if (!event.withinSegment) {
      return;
    }
    _dropOn(dragged: module, zone: zone, index: index);
  }

  void _onDroppedOnDisabled(
    ModulesDroppedOnDisabled event,
    Emitter<ModulesState> emit,
  ) {
    emit(
      state.copyWith(
        dropHandled: true,
        optionsModule: state.optionsModule == event.module
            ? null
            : state.optionsModule,
      ),
    );
    _applyToSelectedBar((bar) {
      final modules = List<String>.of(bar.modules)..remove(event.module);
      return bar.copyWith(modules: modules);
    });
  }

  void _onReset(ModulesReset event, Emitter<ModulesState> emit) {
    final bar = _selectedBar();
    if (bar == null) {
      return;
    }
    _pruneOptionsFor(
      bar.copyWith(
        modules: BarSettings.knownModules,
        modulePlacement: const <String, ModuleZone>{},
        moduleGroups: const <List<String>>[],
      ),
      emit,
    );
    _applyToSelectedBar(
      (bar) => bar.copyWith(
        modules: BarSettings.knownModules,
        modulePlacement: const <String, ModuleZone>{},
        moduleGroups: const <List<String>>[],
      ),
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
