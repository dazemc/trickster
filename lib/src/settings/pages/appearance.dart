import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/color_format.dart';
import 'package:trickster/src/settings/color_wheel.dart';
import 'package:trickster/src/settings/saver.dart';
import 'package:trickster/src/settings/settings_theme.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';
import 'package:trickster/src/theme/motion.dart';
import 'package:trickster/src/theme/tokens.dart';
import 'package:trickster/src/theme/wallpaper_accent.dart';

/// Denial's accent presets, starting from the shell's default.
const List<Color> accentPresets = <Color>[
  ShellBrandColors.defaultAccent,
  Color(0xff8ab4ff),
  Color(0xff78dce8),
  Color(0xff8ee6c1),
  Color(0xffffd166),
  Color(0xffff9f6b),
  Color(0xffff6b6b),
  Color(0xffff8ad8),
];

/// Appearance page: preset swatches plus the HSV wheel, writing `accent`.
/// Saves are debounced so dragging the wheel writes once per gesture.
class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  DebouncedSaver? _saver;

  /// null edits the global appearance keys; a connector edits that display's
  /// override, falling back field by field.
  String? _target;

  @override
  void dispose() {
    _saver?.dispose();
    super.dispose();
  }

  DebouncedSaver _saverFor(SettingsAppBloc controller) =>
      _saver ??= DebouncedSaver(controller);

  void _apply(
    SettingsAppBloc controller,
    Color? accent, {
    bool coalesce = false,
  }) {
    final target = _target;
    final key = coalesce
        ? (target == null ? 'appearance-accent' : 'display-accent-$target')
        : null;
    if (target == null) {
      _saverFor(controller)
          .apply((settings) => settings.withAccent(accent), coalesceKey: key);
      return;
    }
    _applyAppearance(
      controller,
      (current) => DisplayAppearance(
        accent: accent,
        accentSource: current.accentSource,
        accentWallpaperPick: current.accentWallpaperPick,
      ),
      coalesceKey: key,
    );
  }

  void _applySource(SettingsAppBloc controller, AccentSource source) {
    final target = _target;
    if (target == null) {
      _saverFor(controller)
          .apply((settings) => settings.copyWith(accentSource: source));
      return;
    }
    _applyAppearance(
      controller,
      (current) => DisplayAppearance(
        accent: current.accent,
        accentSource: source,
        accentWallpaperPick: current.accentWallpaperPick,
      ),
    );
  }

  void _applyPick(SettingsAppBloc controller, String? pick) {
    final target = _target;
    if (target == null) {
      _saverFor(controller)
          .apply((settings) => settings.withAccentWallpaperPick(pick));
      return;
    }
    _applyAppearance(
      controller,
      (current) => DisplayAppearance(
        accent: current.accent,
        accentSource: current.accentSource,
        accentWallpaperPick: pick,
      ),
    );
  }

  /// Samples the chosen image instead of the wallpaper/screenshot. Global:
  /// every output uses the same candidates.
  void _applyAccentImage(SettingsAppBloc controller, String? path) {
    final trimmed = path?.trim();
    final next = trimmed == null || trimmed.isEmpty ? null : trimmed;
    _saverFor(controller).apply(
      (settings) => settings.copyWith(
        appearance: settings.appearance.copyWith(accentImage: next),
      ),
    );
  }

  void _applyPopupOpacity(
    SettingsAppBloc controller,
    double percent, {
    bool immediate = false,
  }) {
    final clamped = percent.clamp(0.0, 100.0).toDouble();
    final opacity = (clamped / 5).round() * 5 / 100;
    BarSettings change(BarSettings settings) => settings.copyWith(
      appearance: settings.appearance.copyWith(popupOpacity: opacity),
    );
    final saver = _saverFor(controller);
    if (immediate) {
      saver.applyNow(change, coalesceKey: 'appearance-popup-opacity');
    } else {
      saver.apply(change, coalesceKey: 'appearance-popup-opacity');
    }
  }

  Future<void> _chooseAccentImage(SettingsAppBloc controller) async {
    final path = await LayerShell().pickImageFile();
    if (!mounted || path == null) {
      return;
    }
    _applyAccentImage(controller, path);
  }

  /// Drops the selected display's source override, falling back to global.
  void _resetSource(SettingsAppBloc controller) {
    _applyAppearance(
      controller,
      (current) => DisplayAppearance(
        accent: current.accent,
        accentWallpaperPick: current.accentWallpaperPick,
      ),
    );
  }

  /// Removes every override for the selected display.
  void _resetDisplay(SettingsAppBloc controller, String display) {
    _saverFor(controller).apply((settings) {
      final overrides = Map<String, DisplayAppearance>.of(
        settings.displayAppearance,
      )..remove(display);
      return settings.copyWith(displayAppearance: overrides);
    });
  }

  void _applyAppearance(
    SettingsAppBloc controller,
    DisplayAppearance Function(DisplayAppearance current) change, {
    Object? coalesceKey,
  }) {
    final target = _target!;
    _saverFor(controller).apply((settings) {
      final overrides = Map<String, DisplayAppearance>.of(
        settings.displayAppearance,
      );
      final next = change(overrides[target] ?? const DisplayAppearance());
      if (next.isEmpty) {
        overrides.remove(target);
      } else {
        overrides[target] = next;
      }
      return settings.copyWith(displayAppearance: overrides);
    }, coalesceKey: coalesceKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final target = _target;
    if (target == null) {
      return;
    }
    final bloc = context.read<SettingsAppBloc>();
    final available = bloc.state.availableOutputs.any(
      (output) => output.name == target,
    );
    // A connector that unplugged without an override leaves nothing to
    // edit; fall back to the all-displays target. An unplugged connector
    // that still owns an override keeps its selection so the page can show
    // and clear it.
    if (!available &&
        !bloc.state.settings.displayAppearance.containsKey(target)) {
      _target = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = context.read<SettingsAppBloc>();
    final (
      globalAccent,
      globalSource,
      globalPick,
      overrides,
      blur,
      accentImage,
      popupOpacity,
      outputs,
    ) = context.select(
      (SettingsAppBloc bloc) => (
        bloc.state.settings.accent,
        bloc.state.settings.accentSource,
        bloc.state.settings.accentWallpaperPick,
        bloc.state.settings.displayAppearance,
        bloc.state.settings.appearance.blur,
        bloc.state.settings.appearance.accentImage,
        bloc.state.settings.appearance.popupOpacity,
        bloc.state.availableOutputs,
      ),
    );
    final target = _target;
    final wallpaper = context.watch<WallpaperAccentBloc>().state;
    final override = target == null ? null : overrides[target];
    final source = override?.accentSource ?? globalSource;
    final accent =
        override?.accent ?? globalAccent ?? ShellBrandColors.defaultAccent;
    final picked = colorFromHex(override?.accentWallpaperPick ?? globalPick);
    final candidates = target == null
        ? wallpaper.topCandidates
        : wallpaper.candidatesFor(target);
    final availableNames = {for (final output in outputs) output.name};
    // Every override whose display is unplugged gets a chip, not only the one
    // currently selected: a stale override must be reachable so it can be
    // cleared or retargeted without the monitor attached. The selected one is
    // kept even in the transient frame where its override already vanished.
    final orphanTargets = <String>{
      for (final connector in overrides.keys)
        if (!availableNames.contains(connector)) connector,
      if (target != null && !availableNames.contains(target)) target,
    }.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsHeading(
          title: l10n.settingsAppearanceTitle,
          caption: l10n.settingsAppearanceCaption,
        ),
        const SizedBox(height: 20),
        if (outputs.isNotEmpty || orphanTargets.isNotEmpty) ...[
          SettingsCard(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.settingsAppearancePerDisplay,
                        style: ShellText.systemBarCaption.copyWith(
                          color: ShellMediaColors.lightForegroundSecondary,
                        ),
                      ),
                    ),
                    if (target != null)
                      SettingsResetButton(
                        key: ValueKey<String>('reset-appearance-$target'),
                        label: l10n.settingsResetOption(target),
                        enabled: override != null,
                        onPressed: () => _resetDisplay(controller, target),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SettingsChoiceChip(
                      key: const ValueKey<String>('appearance-target-all'),
                      label: l10n.settingsAppearanceAllDisplays,
                      selected: target == null,
                      onPressed: () => setState(() => _target = null),
                    ),
                    for (final output in outputs)
                      SettingsChoiceChip(
                        key: ValueKey<String>(
                          'appearance-target-${output.name}',
                        ),
                        label: output.name,
                        selected: target == output.name,
                        onPressed: () => setState(() => _target = output.name),
                      ),
                    // Unplugged connectors that still own an override: show
                    // each one so a stale entry can be selected and cleared.
                    for (final connector in orphanTargets)
                      SettingsChoiceChip(
                        key: ValueKey<String>('appearance-target-$connector'),
                        label: connector,
                        selected: target == connector,
                        onPressed: () => setState(() => _target = connector),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.settingsAccentSource,
                      style: ShellText.systemBarCaption.copyWith(
                        color: ShellMediaColors.lightForegroundSecondary,
                      ),
                    ),
                  ),
                  SettingsResetButton(
                    key: const ValueKey<String>('reset-accent-source'),
                    label: l10n.settingsResetOption(l10n.settingsAccentSource),
                    enabled: target == null
                        ? globalSource != AccentSource.custom
                        : override?.accentSource != null,
                    onPressed: target == null
                        ? () => _applySource(controller, AccentSource.custom)
                        : () => _resetSource(controller),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SettingsChoiceChip(
                    key: const ValueKey<String>('accent-source-custom'),
                    label: l10n.settingsAccentSourceCustom,
                    selected: source == AccentSource.custom,
                    onPressed: () =>
                        _applySource(controller, AccentSource.custom),
                  ),
                  SettingsChoiceChip(
                    key: const ValueKey<String>('accent-source-wallpaper'),
                    label: l10n.settingsAccentSourceWallpaper,
                    selected: source == AccentSource.wallpaper,
                    onPressed: () =>
                        _applySource(controller, AccentSource.wallpaper),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              if (source == AccentSource.wallpaper)
                _WallpaperAccents(
                  candidates: candidates,
                  picked: picked,
                  accentImage: accentImage,
                  onPick: (color) =>
                      _applyPick(controller, formatOpaqueColorHex(color)),
                  onReset: () => _applyPick(controller, null),
                  onChoose: () => unawaited(_chooseAccentImage(controller)),
                  onClear: () => _applyAccentImage(controller, null),
                )
              else ...[
                Text(
                  l10n.settingsAccentPresets,
                  style: ShellText.systemBarCaption.copyWith(
                    color: ShellMediaColors.lightForegroundSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final preset in accentPresets)
                      _SwatchButton(
                        key: ValueKey<String>(
                          'accent-preset-${formatOpaqueColorHex(preset)}',
                        ),
                        color: preset,
                        selected: preset.toARGB32() == accent.toARGB32(),
                        onPressed: () => _apply(controller, preset),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 176,
                      child: HsvColorWheel(
                        color: accent,
                        onChanged: (color) =>
                            _apply(controller, color, coalesce: true),
                      ),
                    ),
                    const SizedBox(width: 28),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          formatOpaqueColorHex(accent),
                          style: ShellText.systemBarValue.copyWith(
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SettingsResetButton(
                          key: const ValueKey<String>('reset-accent'),
                          label: l10n.settingsResetOption(
                            l10n.settingsAccentColor,
                          ),
                          enabled: target == null
                              ? globalAccent != null
                              : override?.accent != null,
                          onPressed: () => _apply(controller, null),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        SettingsCard(
          child: SettingsToggleRow(
            toggleKey: const ValueKey<String>('appearance-blur'),
            label: l10n.settingsAppearanceBlur,
            value: blur,
            resetKey: const ValueKey<String>('reset-appearance-blur'),
            resetLabel: l10n.settingsResetOption(l10n.settingsAppearanceBlur),
            resetEnabled: !blur,
            onChanged: (value) => _saverFor(controller).apply(
              (settings) => settings.copyWith(
                appearance: settings.appearance.copyWith(blur: value),
              ),
            ),
            onReset: () => _saverFor(controller).apply(
              (settings) => settings.copyWith(
                appearance: settings.appearance.copyWith(blur: true),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.settingsAppearancePopupOpacity,
                      style: ShellText.systemBarCaption.copyWith(
                        color: ShellMediaColors.lightForegroundSecondary,
                      ),
                    ),
                  ),
                  Text(
                    '${(popupOpacity * 100).round()}%',
                    key: const ValueKey<String>(
                      'appearance-popup-opacity-value',
                    ),
                    style: ShellText.systemBarValue,
                  ),
                  const SizedBox(width: 12),
                  SettingsResetButton(
                    key: const ValueKey<String>(
                      'reset-appearance-popup-opacity',
                    ),
                    label: l10n.settingsResetOption(
                      l10n.settingsAppearancePopupOpacity,
                    ),
                    enabled:
                        popupOpacity < AppearanceOptions.defaultPopupOpacity,
                    onPressed: () => _saverFor(controller).applyNow(
                      (settings) => settings.copyWith(
                        appearance: settings.appearance.copyWith(
                          popupOpacity: AppearanceOptions.defaultPopupOpacity,
                        ),
                      ),
                      coalesceKey: 'appearance-popup-opacity',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SettingsSlider(
                key: const ValueKey<String>('appearance-popup-opacity'),
                value: popupOpacity * 100,
                min: 0,
                max: 100,
                label: l10n.settingsAppearancePopupOpacity,
                semanticsValueBuilder: (value) => '${value.round()}%',
                semanticsStep: 5,
                onChanged: (value) => _applyPopupOpacity(controller, value),
                onChangeEnd: (value) =>
                    _applyPopupOpacity(controller, value, immediate: true),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.settingsAppearancePopupOpacityCaption,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary.withValues(
                    alpha: 0.7,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// With the wallpaper as the accent source the wheel and presets would
/// fight the sampler; the page lists the wallpaper's candidate accents and
/// the picked one feeds the bar.
class _WallpaperAccents extends StatelessWidget {
  const _WallpaperAccents({
    required this.candidates,
    required this.picked,
    required this.accentImage,
    required this.onPick,
    required this.onReset,
    required this.onChoose,
    required this.onClear,
  });

  final List<Color> candidates;
  final Color? picked;
  final String? accentImage;
  final ValueChanged<Color> onPick;
  final VoidCallback onReset;
  final VoidCallback onChoose;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = picked == null
        ? (candidates.isEmpty ? null : candidates.first)
        : closestAccentCandidate(candidates, picked!) ??
              (candidates.isEmpty ? null : candidates.first);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.settingsAccentWallpaperTitle,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
            ),
            SettingsResetButton(
              key: const ValueKey<String>('reset-wallpaper-pick'),
              label: l10n.settingsResetOption(
                l10n.settingsAccentWallpaperTitle,
              ),
              enabled: picked != null,
              onPressed: onReset,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          l10n.settingsAccentImage,
          style: ShellText.systemBarCaption.copyWith(
            color: ShellMediaColors.lightForegroundSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          key: const ValueKey<String>('accent-image-row'),
          children: [
            Expanded(
              child: Text(
                accentImage ?? l10n.settingsAccentImageNone,
                key: const ValueKey<String>('accent-image-value'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ShellText.systemBarValue.copyWith(
                  color: accentImage == null
                      ? ShellMediaColors.lightForegroundSecondary.withValues(
                          alpha: 0.6,
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 12),
            SettingsButton(
              key: const ValueKey<String>('accent-image-choose'),
              label: l10n.settingsAccentImageChoose,
              onPressed: onChoose,
            ),
            const SizedBox(width: 8),
            SettingsResetButton(
              key: const ValueKey<String>('accent-image-clear'),
              label: l10n.settingsAccentImageClear,
              enabled: accentImage != null,
              onPressed: onClear,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          l10n.settingsAccentImageCaption,
          style: ShellText.systemBarCaption.copyWith(
            color: ShellMediaColors.lightForegroundSecondary.withValues(
              alpha: 0.7,
            ),
          ),
        ),
        const SizedBox(height: 18),
        if (candidates.isEmpty) ...[
          Text(
            l10n.settingsAccentWallpaperEmpty,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellMediaColors.lightForegroundSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            l10n.settingsAccentWallpaperGrim,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellMediaColors.lightForegroundSecondary.withValues(
                alpha: 0.7,
              ),
            ),
          ),
        ] else
          Wrap(
            spacing: 18,
            runSpacing: 12,
            children: [
              for (final candidate in candidates)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SwatchButton(
                      key: ValueKey<String>(
                        'wallpaper-accent-${formatOpaqueColorHex(candidate)}',
                      ),
                      color: candidate,
                      selected: candidate.toARGB32() == active?.toARGB32(),
                      onPressed: () => onPick(candidate),
                    ),
                    const SizedBox(width: 8),
                    _CopyHexButton(hex: formatOpaqueColorHex(candidate)),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}

/// The hex caption next to a candidate: tap to copy it.
class _CopyHexButton extends StatefulWidget {
  const _CopyHexButton({required this.hex});

  final String hex;

  @override
  State<_CopyHexButton> createState() => _CopyHexButtonState();
}

class _CopyHexButtonState extends State<_CopyHexButton> {
  Timer? _reset;
  var _copied = false;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.hex)));
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 1), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: l10n.settingsCopyHex(widget.hex),
      onTap: _copy,
      child: ExcludeSemantics(
        child: SettingsActivatable(
          onPressed: _copy,
          builder: (context, focus) => Text(
            _copied ? l10n.settingsCopied : widget.hex,
            style: ShellText.systemBarValue.copyWith(
              color: _copied
                  ? ShellTelemetryColors.nominal
                  : focus.focused
                  ? ShellBrandColors.defaultAccent
                  : ShellMediaColors.lightForegroundSecondary,
              decoration: focus.focused ? TextDecoration.underline : null,
              decorationColor: ShellBrandColors.defaultAccent,
            ),
          ),
        ),
      ),
    );
  }
}

class _SwatchButton extends StatelessWidget {
  const _SwatchButton({
    required this.color,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final Color color;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: formatOpaqueColorHex(color),
      onTap: onPressed,
      child: ExcludeSemantics(
        child: SettingsActivatable(
          onPressed: onPressed,
          builder: (context, focus) => AnimatedScale(
            duration: Motion.duration(context, Motion.pill),
            curve: Motion.standard,
            scale: focus.hovered ? 1.12 : 1.0,
            child: AnimatedContainer(
              duration: Motion.duration(context, Motion.pill),
              width: 40,
              height: 40,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: focus.focused
                      ? ShellBrandColors.defaultAccent
                      : ShellMediaColors.transparentDark,
                  width: 1.5,
                ),
              ),
              child: AnimatedContainer(
                duration: Motion.duration(context, Motion.pill),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  border: Border.all(
                    color: selected
                        ? ShellMediaColors.lightForeground
                        : SettingsColors.outline,
                    width: selected ? 2.0 : 1.0,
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
