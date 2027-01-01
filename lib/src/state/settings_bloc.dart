import 'dart:async';
import 'dart:ui';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/logging.dart';

sealed class SettingsEvent extends Equatable {
  const SettingsEvent();

  @override
  List<Object?> get props => [];
}

class SettingsLoaded extends SettingsEvent {
  const SettingsLoaded(this.settings);

  final BarSettings settings;

  @override
  List<Object?> get props => [settings];
}

class SettingsModulesChanged extends SettingsEvent {
  const SettingsModulesChanged(this.modules);

  final List<String> modules;

  @override
  List<Object?> get props => [...modules];
}

class SettingsAccentChanged extends SettingsEvent {
  const SettingsAccentChanged(this.accent);

  final Color? accent;

  @override
  List<Object?> get props => [accent];
}

/// A bar-side edit (the media pill's mode cycle); unlike [SettingsLoaded] it
/// is persisted, so the document and the settings application follow it.
class SettingsMediaModeChanged extends SettingsEvent {
  const SettingsMediaModeChanged(this.mode);

  final MediaMode mode;

  @override
  List<Object?> get props => [mode];
}

/// A bar-side edit to the pinned launcher list. The settings application's
/// revision watcher sees the write exactly like a media-mode change.
class SettingsAppsPinsChanged extends SettingsEvent {
  const SettingsAppsPinsChanged(this.pins);

  final List<AppPin> pins;

  @override
  List<Object?> get props => [...pins];
}

/// A bar-side edit replacing the configured multi-bar list.
class SettingsBarsChanged extends SettingsEvent {
  const SettingsBarsChanged(this.bars);

  final List<BarDefinition> bars;

  @override
  List<Object?> get props => [...bars];
}

/// Persists the bar's one whole-document edit without replacing fields the
/// settings application wrote after the bar last loaded. The fresh read also
/// adopts the external revision into [store].
Future<void> persistMediaMode(NativeSettingsStore store, MediaMode mode) async {
  final current = await store.read();
  await store.write(
    current.copyWith(media: current.media.copyWith(mode: mode)),
  );
}

/// Persists only the pinned launcher list onto the document currently on
/// disk, preserving every other field the settings application wrote since the
/// bar loaded.
Future<void> persistAppsPins(
  NativeSettingsStore store,
  List<AppPin> pins,
) async {
  final current = await store.read();
  await store.write(
    current.copyWith(apps: AppsOptions(pins: List<AppPin>.unmodifiable(pins))),
  );
}

class SettingsBloc extends Bloc<SettingsEvent, BarSettings> {
  SettingsBloc([
    super.initialState = const BarSettings(),
    Future<void> Function(BarSettings settings)? onPersist,
    Future<void> Function(BarSettings settings)? onPersistAppsPins,
  ]) : _onPersist = onPersist,
       _onPersistAppsPins = onPersistAppsPins {
    on<SettingsLoaded>((event, emit) => emit(event.settings));
    on<SettingsModulesChanged>(
      (event, emit) => emit(state.copyWith(modules: event.modules)),
    );
    on<SettingsAccentChanged>(
      (event, emit) => emit(state.copyWith(accent: event.accent)),
    );
    on<SettingsBarsChanged>(
      (event, emit) =>
          emit(state.copyWith(bars: event.bars, barsDefined: true)),
    );
    on<SettingsMediaModeChanged>((event, emit) {
      final next = state.copyWith(
        media: state.media.copyWith(mode: event.mode),
      );
      emit(next);
      unawaited(_persist(next, 'the media mode'));
    });
    on<SettingsAppsPinsChanged>((event, emit) {
      final next = state.copyWith(
        apps: AppsOptions(pins: List<AppPin>.unmodifiable(event.pins)),
      );
      emit(next);
      unawaited(_persist(next, 'the pinned apps', apps: true));
    });
  }

  /// Writes the document after a bar-side edit; null in tests and in
  /// processes that only read settings. The pins callback is separate so each
  /// editor merges only its own fields onto the current document.
  final Future<void> Function(BarSettings settings)? _onPersist;
  final Future<void> Function(BarSettings settings)? _onPersistAppsPins;

  Future<void> _persist(
    BarSettings settings,
    String what, {
    bool apps = false,
  }) async {
    final persist = apps ? (_onPersistAppsPins ?? _onPersist) : _onPersist;
    if (persist == null) {
      return;
    }
    try {
      await persist(settings);
    } on Object catch (error) {
      logError('trickster: could not save $what: $error');
    }
  }
}
