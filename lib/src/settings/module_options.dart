import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart'
    show
        Color,
        Divider,
        InputBorder,
        InputDecoration,
        Material,
        MaterialType,
        MenuAnchor,
        MenuItemButton,
        MenuStyle,
        TextField,
        WidgetStatePropertyAll;

import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/pip_artwork.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/color_format.dart';
import 'package:trickster/src/settings/color_wheel.dart';
import 'package:trickster/src/settings/saver.dart';
import 'package:trickster/src/settings/settings_theme.dart';
import 'package:trickster/src/settings/workspace_names.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Whether [module] owns any of the typed options the bar decodes.
bool moduleHasOptions(String module) {
  return switch (module) {
    'workspaces' ||
    'apps' ||
    'clock' ||
    'cpu' ||
    'ram' ||
    'temperature' ||
    'disk' ||
    'network' ||
    'gpu' ||
    'vram' ||
    'battery' ||
    'media' ||
    'opencode' ||
    'weather' => true,
    _ => false,
  };
}

/// Loads the installed desktop applications for the Apps pin editor; the
/// settings page injects a fake in tests and the real catalog otherwise.
typedef AppsCatalogLoader = Future<List<DesktopApp>> Function();

/// The typed options for one module, revealed by its row's gear. The page
/// used to split these into a separate tab; they live under their module
/// now.
class ModuleOptionsPanel extends StatefulWidget {
  const ModuleOptionsPanel({
    required this.module,
    this.workspaceNames,
    this.appsCatalog,
    super.key,
  });

  /// Source of live workspace names for the pip mapping editor; null asks
  /// the running bar over the control socket.
  final Future<List<String>> Function()? workspaceNames;

  /// Loads the installed desktop applications for the Apps pin editor; null
  /// scans the freedesktop application roots.
  final AppsCatalogLoader? appsCatalog;

  final String module;

  @override
  State<ModuleOptionsPanel> createState() => _ModuleOptionsPanelState();
}

class _ModuleOptionsPanelState extends State<ModuleOptionsPanel> {
  DebouncedSaver? _saver;

  @override
  void dispose() {
    _saver?.dispose();
    super.dispose();
  }

  void _apply(
    SettingsAppBloc controller,
    BarSettings Function(BarSettings) change, {
    Object? key,
  }) {
    (_saver ??= DebouncedSaver(controller)).apply(change, coalesceKey: key);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = context.read<SettingsAppBloc>();
    final settings = context.select(
      (SettingsAppBloc bloc) => bloc.state.settings,
    );
    final side = context.select(
      (SettingsAppBloc bloc) => bloc.state.outputs.side,
    );
    final vertical = side == SystemBarSide.left || side == SystemBarSide.right;
    return switch (widget.module) {
      'media' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChoiceHeader(
            label: l10n.settingsMediaMode,
            resetKey: const ValueKey<String>('reset-media-mode'),
            resetLabel: l10n.settingsResetOption(l10n.settingsMediaMode),
            resetEnabled: settings.media.mode != MediaMode.semi,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(mode: MediaMode.semi),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in MediaMode.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('media-mode-${mode.wire}'),
                  label: _mediaModeLabel(l10n, mode),
                  selected: settings.media.mode == mode,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      media: settings.media.copyWith(mode: mode),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _SliderRow(
            sliderKey: const ValueKey<String>('media-bars'),
            label: l10n.settingsMediaBars,
            value: settings.media.bars.toDouble(),
            min: MediaOptions.minBars.toDouble(),
            max: MediaOptions.maxBars.toDouble(),
            display: '${settings.media.bars}',
            resetKey: const ValueKey<String>('reset-media-bars'),
            resetLabel: l10n.settingsResetOption(l10n.settingsMediaBars),
            resetEnabled: settings.media.bars != MediaOptions.defaultBars,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(bars: value.round()),
              ),
              key: 'media-bars',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(bars: MediaOptions.defaultBars),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _SliderRow(
            sliderKey: const ValueKey<String>('media-volume-step'),
            label: l10n.settingsVolumeStep,
            value: settings.media.volumeStep.toDouble(),
            min: MediaOptions.minVolumeStep.toDouble(),
            max: MediaOptions.maxVolumeStep.toDouble(),
            display: '${settings.media.volumeStep}%',
            semanticsValueBuilder: (value) => '${value.round()}%',
            resetKey: const ValueKey<String>('reset-media-volume-step'),
            resetLabel: l10n.settingsResetOption(l10n.settingsVolumeStep),
            resetEnabled:
                settings.media.volumeStep != MediaOptions.defaultVolumeStep,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(volumeStep: value.round()),
              ),
              key: 'media-volume-step',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(
                  volumeStep: MediaOptions.defaultVolumeStep,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('media-volume-osd'),
            label: l10n.settingsVolumeOsd,
            value: settings.media.volumeOsd,
            resetKey: const ValueKey<String>('reset-media-volume-osd'),
            resetLabel: l10n.settingsResetOption(l10n.settingsVolumeOsd),
            resetEnabled:
                settings.media.volumeOsd != MediaOptions.defaultVolumeOsd,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(volumeOsd: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(
                  volumeOsd: MediaOptions.defaultVolumeOsd,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('media-auto-hide'),
            label: l10n.settingsMediaAutoHide,
            value: settings.media.autoHide,
            hint: l10n.settingsMediaAutoHideHint,
            note: l10n.settingsMediaAutoHideHint,
            resetKey: const ValueKey<String>('reset-media-auto-hide'),
            resetLabel: l10n.settingsResetOption(l10n.settingsMediaAutoHide),
            resetEnabled:
                settings.media.autoHide != MediaOptions.defaultAutoHide,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(autoHide: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                media: settings.media.copyWith(
                  autoHide: MediaOptions.defaultAutoHide,
                ),
              ),
            ),
          ),
        ],
      ),
      'workspaces' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChoiceHeader(
            label: l10n.settingsWorkspacesPipStyle,
            resetKey: const ValueKey<String>('reset-workspaces-pip-style'),
            resetLabel: l10n.settingsResetOption(
              l10n.settingsWorkspacesPipStyle,
            ),
            resetEnabled: settings.workspaces.pipStyle != PipStyle.number,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                workspaces: WorkspaceOptions(
                  imageSource: settings.workspaces.imageSource,
                  imageByWorkspace: settings.workspaces.imageByWorkspace,
                  tintSvg: settings.workspaces.tintSvg,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final style in PipStyle.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('workspaces-pip-${style.wire}'),
                  label: _pipStyleLabel(l10n, style),
                  selected: settings.workspaces.pipStyle == style,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      workspaces: WorkspaceOptions(
                        pipStyle: style,
                        imageSource: settings.workspaces.imageSource,
                        imageByWorkspace: settings.workspaces.imageByWorkspace,
                        tintSvg: settings.workspaces.tintSvg,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (settings.workspaces.pipStyle == PipStyle.image) ...[
            const SizedBox(height: 14),
            _ImageRow(
              value: settings.workspaces.imageSource,
              rowKey: const ValueKey<String>('workspaces-image-row'),
              browseKey: const ValueKey<String>('workspaces-image-browse'),
              clearKey: const ValueKey<String>('workspaces-image-clear'),
              label: l10n.settingsWorkspacesImage,
              emptyLabel: l10n.settingsWorkspacesImageNone,
              browseLabel: l10n.settingsWorkspacesBrowse,
              clearLabel: l10n.settingsWorkspacesImageClear,
              onBrowse: () async {
                final path = await LayerShell().pickImageFile();
                if (!mounted || path == null || path.isEmpty) {
                  return;
                }
                _apply(
                  controller,
                  (settings) => settings.copyWith(
                    workspaces: WorkspaceOptions(
                      pipStyle: PipStyle.image,
                      imageSource: path,
                      imageByWorkspace: settings.workspaces.imageByWorkspace,
                      tintSvg: settings.workspaces.tintSvg,
                    ),
                  ),
                );
              },
              onClear: () => _apply(
                controller,
                (settings) => settings.copyWith(
                  workspaces: WorkspaceOptions(
                    pipStyle: PipStyle.image,
                    imageByWorkspace: settings.workspaces.imageByWorkspace,
                    tintSvg: settings.workspaces.tintSvg,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _WorkspacePipMap(
              entries: settings.workspaces.imageByWorkspace,
              label: l10n.settingsWorkspacesPerWorkspace,
              nameHint: l10n.settingsWorkspacesNameHint,
              addLabel: l10n.settingsWorkspacesAddMapping,
              chooseLabel: l10n.settingsWorkspacesChoose,
              customLabel: l10n.settingsWorkspacesCustom,
              browseLabel: l10n.settingsWorkspacesBrowse,
              removeLabel: l10n.settingsWorkspacesRemoveMapping,
              pick: () => LayerShell().pickImageFile(),
              fetchNames: widget.workspaceNames,
              onAdd: (name, path) => _apply(
                controller,
                (settings) => settings.copyWith(
                  workspaces: WorkspaceOptions(
                    pipStyle: PipStyle.image,
                    imageSource: settings.workspaces.imageSource,
                    imageByWorkspace: {
                      ...settings.workspaces.imageByWorkspace,
                      name: path,
                    },
                    tintSvg: settings.workspaces.tintSvg,
                  ),
                ),
              ),
              onRemove: (name) => _apply(controller, (settings) {
                final mapping = Map<String, String>.of(
                  settings.workspaces.imageByWorkspace,
                )..remove(name);
                return settings.copyWith(
                  workspaces: WorkspaceOptions(
                    pipStyle: PipStyle.image,
                    imageSource: settings.workspaces.imageSource,
                    imageByWorkspace: mapping,
                    tintSvg: settings.workspaces.tintSvg,
                  ),
                );
              }),
            ),
            if (_hasSvgArtwork(settings.workspaces)) ...[
              const SizedBox(height: 14),
              SettingsToggleRow(
                toggleKey: const ValueKey<String>('workspaces-tint-svg'),
                label: l10n.settingsWorkspacesTintSvg,
                value: settings.workspaces.tintSvg,
                resetKey: const ValueKey<String>('reset-workspaces-tint-svg'),
                resetLabel: l10n.settingsResetOption(
                  l10n.settingsWorkspacesTintSvg,
                ),
                resetEnabled: settings.workspaces.tintSvg,
                onChanged: (value) => _apply(
                  controller,
                  (settings) => settings.copyWith(
                    workspaces: WorkspaceOptions(
                      pipStyle: PipStyle.image,
                      imageSource: settings.workspaces.imageSource,
                      imageByWorkspace: settings.workspaces.imageByWorkspace,
                      tintSvg: value,
                    ),
                  ),
                ),
                onReset: () => _apply(
                  controller,
                  (settings) => settings.copyWith(
                    workspaces: WorkspaceOptions(
                      pipStyle: PipStyle.image,
                      imageSource: settings.workspaces.imageSource,
                      imageByWorkspace: settings.workspaces.imageByWorkspace,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.settingsWorkspacesTintSvgHint,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary.withValues(
                    alpha: 0.7,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
      'clock' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChoiceHeader(
            label: l10n.settingsClockFormat,
            resetKey: const ValueKey<String>('reset-clock-format'),
            resetLabel: l10n.settingsResetOption(l10n.settingsClockFormat),
            resetEnabled: settings.clock.format != ClockFormat.locale,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(format: ClockFormat.locale),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final format in ClockFormat.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('clock-format-${format.wire}'),
                  label: _clockFormatLabel(l10n, format),
                  selected: settings.clock.format == format,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      clock: settings.clock.copyWith(format: format),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('clock-show-seconds'),
            label: l10n.settingsClockShowSeconds,
            value: settings.clock.showSeconds,
            enabled: !vertical,
            hint: vertical ? l10n.settingsClockVerticalNote : null,
            note: vertical ? l10n.settingsClockVerticalNote : null,
            resetKey: const ValueKey<String>('reset-clock-show-seconds'),
            resetLabel: l10n.settingsResetOption(l10n.settingsClockShowSeconds),
            resetEnabled: settings.clock.showSeconds,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(showSeconds: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(showSeconds: false),
              ),
            ),
          ),
          const SizedBox(height: 18),
          _ChoiceHeader(
            label: l10n.settingsClockDateStyle,
            resetKey: const ValueKey<String>('reset-clock-date-style'),
            resetLabel: l10n.settingsResetOption(l10n.settingsClockDateStyle),
            resetEnabled: settings.clock.dateStyle != ClockDateStyle.short,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(dateStyle: ClockDateStyle.short),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final style in ClockDateStyle.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('clock-date-style-${style.wire}'),
                  label: _dateStyleLabel(l10n, style),
                  selected: settings.clock.dateStyle == style,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      clock: settings.clock.copyWith(dateStyle: style),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('clock-show-date'),
            label: l10n.settingsClockShowDate,
            value: settings.clock.showDate,
            enabled: !vertical,
            hint: vertical ? l10n.settingsClockVerticalNote : null,
            note: vertical ? l10n.settingsClockVerticalNote : null,
            resetKey: const ValueKey<String>('reset-clock-show-date'),
            resetLabel: l10n.settingsResetOption(l10n.settingsClockShowDate),
            resetEnabled: !settings.clock.showDate,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(showDate: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                clock: settings.clock.copyWith(showDate: true),
              ),
            ),
          ),
        ],
      ),
      'cpu' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-cpu-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.cpu.warn,
            min: 0,
            max: 1,
            display: '${(settings.cpu.warn * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-cpu-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.cpu.warn != const CpuOptions().warn,
            onChanged: (value) {
              // Leave one step between the thresholds at the slider end.
              final warn = value.clamp(0.0, 0.99);
              _apply(controller, (settings) {
                final critical = settings.cpu.critical <= warn
                    ? math.min(1.0, warn + 0.01)
                    : settings.cpu.critical;
                return settings.copyWith(
                  cpu: settings.cpu.copyWith(warn: warn, critical: critical),
                );
              }, key: 'cpu-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(const CpuOptions().warn, settings.cpu.critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(cpu: settings.cpu.copyWith(warn: warn));
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('cpu-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.cpu.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(warnColor: color),
              ),
              key: 'cpu-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-cpu-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-cpu-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.cpu.critical,
            min: 0,
            max: 1,
            display: '${(settings.cpu.critical * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-cpu-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled: settings.cpu.critical != const CpuOptions().critical,
            onChanged: (value) {
              final critical = value.clamp(0.01, 1.0);
              _apply(controller, (settings) {
                final warn = settings.cpu.warn >= critical
                    ? math.max(0.0, critical - 0.01)
                    : settings.cpu.warn;
                return settings.copyWith(
                  cpu: settings.cpu.copyWith(warn: warn, critical: critical),
                );
              }, key: 'cpu-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(const CpuOptions().critical, settings.cpu.warn + 0.01)
                  .clamp(0.01, 1.0);
              final warn = math
                  .min(settings.cpu.warn, critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                cpu: settings.cpu.copyWith(warn: warn, critical: critical),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('cpu-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.cpu.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(criticalColor: color),
              ),
              key: 'cpu-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-cpu-critical-color'),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'cpu',
            captionSource: settings.cpu.captionSource,
            captionPrefix: settings.cpu.captionPrefix,
            sparkline: settings.cpu.sparkline,
            onCaption: (settings, source) => settings.copyWith(
              cpu: settings.cpu.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              cpu: settings.cpu.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) =>
                settings.copyWith(cpu: settings.cpu.copyWith(sparkline: value)),
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('cpu-load-average'),
            label: l10n.settingsCpuLoadAverage,
            value: settings.cpu.showLoadAverage,
            resetKey: const ValueKey<String>('reset-cpu-load-average'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCpuLoadAverage),
            resetEnabled: !settings.cpu.showLoadAverage,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(showLoadAverage: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                cpu: settings.cpu.copyWith(showLoadAverage: true),
              ),
            ),
          ),
        ],
      ),
      'ram' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-ram-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.ram.warn,
            min: 0,
            max: 1,
            display: '${(settings.ram.warn * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-ram-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.ram.warn != const RamOptions().warn,
            onChanged: (value) {
              // Leave one step between the thresholds at the slider end.
              final warn = value.clamp(0.0, 0.99);
              _apply(controller, (settings) {
                final critical = settings.ram.critical <= warn
                    ? math.min(1.0, warn + 0.01)
                    : settings.ram.critical;
                return settings.copyWith(
                  ram: settings.ram.copyWith(warn: warn, critical: critical),
                );
              }, key: 'ram-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(const RamOptions().warn, settings.ram.critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(ram: settings.ram.copyWith(warn: warn));
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('ram-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.ram.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                ram: settings.ram.copyWith(warnColor: color),
              ),
              key: 'ram-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                ram: settings.ram.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-ram-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-ram-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.ram.critical,
            min: 0,
            max: 1,
            display: '${(settings.ram.critical * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-ram-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled: settings.ram.critical != const RamOptions().critical,
            onChanged: (value) {
              final critical = value.clamp(0.01, 1.0);
              _apply(controller, (settings) {
                final warn = settings.ram.warn >= critical
                    ? math.max(0.0, critical - 0.01)
                    : settings.ram.warn;
                return settings.copyWith(
                  ram: settings.ram.copyWith(warn: warn, critical: critical),
                );
              }, key: 'ram-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(const RamOptions().critical, settings.ram.warn + 0.01)
                  .clamp(0.01, 1.0);
              final warn = math
                  .min(settings.ram.warn, critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                ram: settings.ram.copyWith(warn: warn, critical: critical),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('ram-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.ram.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                ram: settings.ram.copyWith(criticalColor: color),
              ),
              key: 'ram-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                ram: settings.ram.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-ram-critical-color'),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'ram',
            captionSource: settings.ram.captionSource,
            captionPrefix: settings.ram.captionPrefix,
            sparkline: settings.ram.sparkline,
            captionSources: const [
              MeterCaptionSource.generic,
              MeterCaptionSource.custom,
            ],
            onCaption: (settings, source) => settings.copyWith(
              ram: settings.ram.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              ram: settings.ram.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) =>
                settings.copyWith(ram: settings.ram.copyWith(sparkline: value)),
          ),
        ],
      ),
      'temperature' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-temperature-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.temperature.warn,
            min: 0,
            max: 150,
            display: l10n.temperatureCelsius(
              '${settings.temperature.warn.round()}',
            ),
            semanticsValueBuilder: (value) =>
                l10n.temperatureCelsius('${value.round()}'),
            resetKey: const ValueKey<String>('reset-temperature-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled:
                settings.temperature.warn != const TemperatureOptions().warn,
            onChanged: (value) {
              // The slider ends at 150; warning must stop one degree earlier.
              final warn = value.roundToDouble().clamp(0.0, 149.0);
              _apply(controller, (settings) {
                final critical = settings.temperature.critical <= warn
                    ? math.min(150.0, warn + 1)
                    : settings.temperature.critical;
                return settings.copyWith(
                  temperature: settings.temperature.copyWith(
                    warn: warn,
                    critical: critical,
                  ),
                );
              }, key: 'temperature-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(
                    const TemperatureOptions().warn,
                    settings.temperature.critical - 1,
                  )
                  .clamp(0, 149)
                  .toDouble();
              return settings.copyWith(
                temperature: settings.temperature.copyWith(warn: warn),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('temperature-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.temperature.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                temperature: settings.temperature.copyWith(warnColor: color),
              ),
              key: 'temperature-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                temperature: settings.temperature.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-temperature-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-temperature-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.temperature.critical,
            min: 0,
            max: 150,
            display: l10n.temperatureCelsius(
              '${settings.temperature.critical.round()}',
            ),
            semanticsValueBuilder: (value) =>
                l10n.temperatureCelsius('${value.round()}'),
            resetKey: const ValueKey<String>('reset-temperature-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled:
                settings.temperature.critical !=
                const TemperatureOptions().critical,
            onChanged: (value) {
              final critical = value.roundToDouble().clamp(1.0, 150.0);
              _apply(controller, (settings) {
                final warn = settings.temperature.warn >= critical
                    ? math.max(0.0, critical - 1)
                    : settings.temperature.warn;
                return settings.copyWith(
                  temperature: settings.temperature.copyWith(
                    warn: warn,
                    critical: critical,
                  ),
                );
              }, key: 'temperature-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(
                    const TemperatureOptions().critical,
                    settings.temperature.warn + 1,
                  )
                  .clamp(1, 150)
                  .toDouble();
              final warn = math
                  .min(settings.temperature.warn, critical - 1)
                  .clamp(0, 149)
                  .toDouble();
              return settings.copyWith(
                temperature: settings.temperature.copyWith(
                  warn: warn,
                  critical: critical,
                ),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('temperature-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.temperature.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                temperature: settings.temperature.copyWith(
                  criticalColor: color,
                ),
              ),
              key: 'temperature-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                temperature: settings.temperature.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>(
              'reset-temperature-critical-color',
            ),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'temperature',
            captionSource: settings.temperature.captionSource,
            captionPrefix: settings.temperature.captionPrefix,
            sparkline: settings.temperature.sparkline,
            captionSources: const [
              MeterCaptionSource.generic,
              MeterCaptionSource.custom,
            ],
            onCaption: (settings, source) => settings.copyWith(
              temperature: settings.temperature.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              temperature: settings.temperature.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) => settings.copyWith(
              temperature: settings.temperature.copyWith(sparkline: value),
            ),
          ),
        ],
      ),
      'disk' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _OptionTextField(
            fieldKey: const ValueKey<String>('disk-path'),
            label: l10n.settingsDiskPath,
            hint: '/',
            value: settings.disk.path,
            errorFor: (value) =>
                _isDiskPath(value.trim()) ? null : l10n.settingsDiskPathInvalid,
            onChanged: (value) {
              final path = value.trim();
              _apply(
                controller,
                (settings) =>
                    settings.copyWith(disk: settings.disk.copyWith(path: path)),
                key: 'disk-path',
              );
            },
            resetKey: const ValueKey<String>('reset-disk-path'),
            resetLabel: l10n.settingsResetOption(l10n.settingsDiskPath),
            resetValue: const DiskOptions().path,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                disk: settings.disk.copyWith(path: const DiskOptions().path),
              ),
            ),
          ),
          const SizedBox(height: 16),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-disk-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.disk.warn,
            min: 0,
            max: 1,
            display: '${(settings.disk.warn * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-disk-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.disk.warn != const DiskOptions().warn,
            onChanged: (value) {
              // Leave one step between the thresholds at the slider end.
              final warn = value.clamp(0.0, 0.99);
              _apply(controller, (settings) {
                final critical = settings.disk.critical <= warn
                    ? math.min(1.0, warn + 0.01)
                    : settings.disk.critical;
                return settings.copyWith(
                  disk: settings.disk.copyWith(warn: warn, critical: critical),
                );
              }, key: 'disk-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(const DiskOptions().warn, settings.disk.critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                disk: settings.disk.copyWith(warn: warn),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('disk-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.disk.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                disk: settings.disk.copyWith(warnColor: color),
              ),
              key: 'disk-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                disk: settings.disk.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-disk-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-disk-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.disk.critical,
            min: 0,
            max: 1,
            display: '${(settings.disk.critical * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-disk-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled:
                settings.disk.critical != const DiskOptions().critical,
            onChanged: (value) {
              final critical = value.clamp(0.01, 1.0);
              _apply(controller, (settings) {
                final warn = settings.disk.warn >= critical
                    ? math.max(0.0, critical - 0.01)
                    : settings.disk.warn;
                return settings.copyWith(
                  disk: settings.disk.copyWith(warn: warn, critical: critical),
                );
              }, key: 'disk-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(const DiskOptions().critical, settings.disk.warn + 0.01)
                  .clamp(0.01, 1.0);
              final warn = math
                  .min(settings.disk.warn, critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                disk: settings.disk.copyWith(warn: warn, critical: critical),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('disk-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.disk.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                disk: settings.disk.copyWith(criticalColor: color),
              ),
              key: 'disk-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                disk: settings.disk.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-disk-critical-color'),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'disk',
            captionSource: settings.disk.captionSource,
            captionPrefix: settings.disk.captionPrefix,
            sparkline: true,
            includeSparkline: false,
            captionSources: const [
              MeterCaptionSource.generic,
              MeterCaptionSource.custom,
            ],
            onCaption: (settings, source) => settings.copyWith(
              disk: settings.disk.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              disk: settings.disk.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) => settings,
          ),
        ],
      ),
      'network' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _OptionTextField(
            fieldKey: const ValueKey<String>('network-interface'),
            label: l10n.settingsNetworkInterface,
            hint: l10n.settingsNetworkInterfaceHint,
            value: settings.network.interface ?? '',
            errorFor: (value) {
              final name = value.trim();
              if (name.isEmpty || NetworkOptions.isValidInterface(name)) {
                return null;
              }
              return l10n.settingsNetworkInterfaceInvalid;
            },
            onChanged: (value) {
              final name = value.trim();
              _apply(
                controller,
                (settings) => settings.copyWith(
                  network: settings.network.copyWith(
                    interface: name.isEmpty ? null : name,
                  ),
                ),
                key: 'network-interface',
              );
            },
            resetKey: const ValueKey<String>('reset-network-interface'),
            resetLabel: l10n.settingsResetOption(l10n.settingsNetworkInterface),
            resetValue: '',
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                network: settings.network.copyWith(interface: null),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('network-show-rates'),
            label: l10n.settingsNetworkShowRates,
            value: settings.network.showRates,
            resetKey: const ValueKey<String>('reset-network-show-rates'),
            resetLabel: l10n.settingsResetOption(l10n.settingsNetworkShowRates),
            resetEnabled:
                settings.network.showRates != const NetworkOptions().showRates,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                network: settings.network.copyWith(showRates: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                network: settings.network.copyWith(showRates: true),
              ),
            ),
          ),
        ],
      ),
      'battery' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-battery-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.battery.warn.toDouble(),
            // Critical must stay strictly below warning; both values stay in
            // the document's 1..100 range.
            min: 2,
            max: 100,
            display: '${settings.battery.warn}%',
            semanticsValueBuilder: (value) => '${value.round()}%',
            resetKey: const ValueKey<String>('reset-battery-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.battery.warn != const BatteryOptions().warn,
            onChanged: (value) {
              final warn = value.round().clamp(2, 100);
              _apply(controller, (settings) {
                final critical = settings.battery.critical >= warn
                    ? warn - 1
                    : settings.battery.critical;
                return settings.copyWith(
                  battery: BatteryOptions(warn: warn, critical: critical),
                );
              }, key: 'battery-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .max(
                    const BatteryOptions().warn,
                    settings.battery.critical + 1,
                  )
                  .clamp(2, 100);
              return settings.copyWith(
                battery: BatteryOptions(
                  warn: warn,
                  critical: settings.battery.critical,
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-battery-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.battery.critical.toDouble(),
            min: 1,
            max: 99,
            display: '${settings.battery.critical}%',
            semanticsValueBuilder: (value) => '${value.round()}%',
            resetKey: const ValueKey<String>('reset-battery-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled:
                settings.battery.critical != const BatteryOptions().critical,
            onChanged: (value) {
              final critical = value.round().clamp(1, 99);
              _apply(controller, (settings) {
                final warn = settings.battery.warn <= critical
                    ? critical + 1
                    : settings.battery.warn;
                return settings.copyWith(
                  battery: BatteryOptions(warn: warn, critical: critical),
                );
              }, key: 'battery-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .min(
                    const BatteryOptions().critical,
                    settings.battery.warn - 1,
                  )
                  .clamp(1, 99);
              return settings.copyWith(
                battery: BatteryOptions(
                  warn: settings.battery.warn,
                  critical: critical,
                ),
              );
            }),
          ),
        ],
      ),
      'gpu' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-gpu-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.gpu.warn,
            min: 0,
            max: 1,
            display: '${(settings.gpu.warn * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-gpu-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.gpu.warn != const GpuOptions().warn,
            onChanged: (value) {
              // Leave one step between the thresholds at the slider end.
              final warn = value.clamp(0.0, 0.99);
              _apply(controller, (settings) {
                final critical = settings.gpu.critical <= warn
                    ? math.min(1.0, warn + 0.01)
                    : settings.gpu.critical;
                return settings.copyWith(
                  gpu: settings.gpu.copyWith(warn: warn, critical: critical),
                );
              }, key: 'gpu-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(const GpuOptions().warn, settings.gpu.critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(gpu: settings.gpu.copyWith(warn: warn));
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('gpu-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.gpu.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                gpu: settings.gpu.copyWith(warnColor: color),
              ),
              key: 'gpu-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                gpu: settings.gpu.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-gpu-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-gpu-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.gpu.critical,
            min: 0,
            max: 1,
            display: '${(settings.gpu.critical * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-gpu-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled: settings.gpu.critical != const GpuOptions().critical,
            onChanged: (value) {
              final critical = value.clamp(0.01, 1.0);
              _apply(controller, (settings) {
                final warn = settings.gpu.warn >= critical
                    ? math.max(0.0, critical - 0.01)
                    : settings.gpu.warn;
                return settings.copyWith(
                  gpu: settings.gpu.copyWith(warn: warn, critical: critical),
                );
              }, key: 'gpu-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(const GpuOptions().critical, settings.gpu.warn + 0.01)
                  .clamp(0.01, 1.0);
              final warn = math
                  .min(settings.gpu.warn, critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                gpu: settings.gpu.copyWith(warn: warn, critical: critical),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('gpu-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.gpu.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                gpu: settings.gpu.copyWith(criticalColor: color),
              ),
              key: 'gpu-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                gpu: settings.gpu.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-gpu-critical-color'),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'gpu',
            captionSource: settings.gpu.captionSource,
            captionPrefix: settings.gpu.captionPrefix,
            sparkline: settings.gpu.sparkline,
            onCaption: (settings, source) => settings.copyWith(
              gpu: settings.gpu.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              gpu: settings.gpu.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) =>
                settings.copyWith(gpu: settings.gpu.copyWith(sparkline: value)),
          ),
        ],
      ),
      'vram' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SliderRow(
            sliderKey: const ValueKey<String>('options-vram-warn'),
            label: l10n.settingsWarnLabel,
            value: settings.vram.warn,
            min: 0,
            max: 1,
            display: '${(settings.vram.warn * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-vram-warn'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWarnLabel),
            resetEnabled: settings.vram.warn != const VramOptions().warn,
            onChanged: (value) {
              // Leave one step between the thresholds at the slider end.
              final warn = value.clamp(0.0, 0.99);
              _apply(controller, (settings) {
                final critical = settings.vram.critical <= warn
                    ? math.min(1.0, warn + 0.01)
                    : settings.vram.critical;
                return settings.copyWith(
                  vram: settings.vram.copyWith(warn: warn, critical: critical),
                );
              }, key: 'vram-warn');
            },
            onReset: () => _apply(controller, (settings) {
              final warn = math
                  .min(const VramOptions().warn, settings.vram.critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                vram: settings.vram.copyWith(warn: warn),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('vram-warn-color'),
            label: l10n.settingsWarnColor,
            color: settings.vram.warnColor,
            fallback: ShellTelemetryColors.warning,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                vram: settings.vram.copyWith(warnColor: color),
              ),
              key: 'vram-warn-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                vram: settings.vram.copyWith(warnColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-vram-warn-color'),
          ),
          const SizedBox(height: 10),
          _SliderRow(
            sliderKey: const ValueKey<String>('options-vram-critical'),
            label: l10n.settingsCriticalLabel,
            value: settings.vram.critical,
            min: 0,
            max: 1,
            display: '${(settings.vram.critical * 100).round()}%',
            semanticsValueBuilder: _ratioSemantics,
            semanticsStep: 0.01,
            resetKey: const ValueKey<String>('reset-vram-critical'),
            resetLabel: l10n.settingsResetOption(l10n.settingsCriticalLabel),
            resetEnabled:
                settings.vram.critical != const VramOptions().critical,
            onChanged: (value) {
              final critical = value.clamp(0.01, 1.0);
              _apply(controller, (settings) {
                final warn = settings.vram.warn >= critical
                    ? math.max(0.0, critical - 0.01)
                    : settings.vram.warn;
                return settings.copyWith(
                  vram: settings.vram.copyWith(warn: warn, critical: critical),
                );
              }, key: 'vram-critical');
            },
            onReset: () => _apply(controller, (settings) {
              final critical = math
                  .max(const VramOptions().critical, settings.vram.warn + 0.01)
                  .clamp(0.01, 1.0);
              final warn = math
                  .min(settings.vram.warn, critical - 0.01)
                  .clamp(0.0, 0.99);
              return settings.copyWith(
                vram: settings.vram.copyWith(warn: warn, critical: critical),
              );
            }),
          ),
          const SizedBox(height: 8),
          _ColorRow(
            fieldKey: const ValueKey<String>('vram-critical-color'),
            label: l10n.settingsCriticalColor,
            color: settings.vram.criticalColor,
            fallback: ShellTelemetryColors.danger,
            onChanged: (color) => _apply(
              controller,
              (settings) => settings.copyWith(
                vram: settings.vram.copyWith(criticalColor: color),
              ),
              key: 'vram-critical-color',
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                vram: settings.vram.copyWith(criticalColor: null),
              ),
            ),
            resetKey: const ValueKey<String>('reset-vram-critical-color'),
          ),
          ..._meterControls(
            l10n: l10n,
            controller: controller,
            prefix: 'vram',
            captionSource: settings.vram.captionSource,
            captionPrefix: settings.vram.captionPrefix,
            sparkline: settings.vram.sparkline,
            onCaption: (settings, source) => settings.copyWith(
              vram: settings.vram.copyWith(captionSource: source),
            ),
            onCaptionPrefix: (settings, value) => settings.copyWith(
              vram: settings.vram.copyWith(
                captionPrefix: value.trim().isEmpty ? null : value.trim(),
              ),
            ),
            onSparkline: (settings, value) => settings.copyWith(
              vram: settings.vram.copyWith(sparkline: value),
            ),
          ),
        ],
      ),
      'apps' => _AppsOptionsPanel(
        pins: settings.apps.pins,
        catalog: widget.appsCatalog,
        onChanged: (pins) => _apply(
          controller,
          (settings) => settings.copyWith(apps: AppsOptions(pins: pins)),
        ),
      ),
      'opencode' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChoiceHeader(
            label: l10n.settingsOpencodeMeter,
            resetKey: const ValueKey<String>('reset-opencode-meter'),
            resetLabel: l10n.settingsResetOption(l10n.settingsOpencodeMeter),
            resetEnabled: settings.opencode.meter != OpencodeMeter.rolling,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                opencode: settings.opencode.copyWith(
                  meter: OpencodeMeter.rolling,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final meter in OpencodeMeter.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('opencode-meter-${meter.wire}'),
                  label: _opencodeMeterLabel(l10n, meter),
                  selected: settings.opencode.meter == meter,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      opencode: settings.opencode.copyWith(meter: meter),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsToggleRow(
            toggleKey: const ValueKey<String>('opencode-show-cost'),
            label: l10n.settingsOpencodeShowCost,
            value: settings.opencode.showCost,
            resetKey: const ValueKey<String>('reset-opencode-show-cost'),
            resetLabel: l10n.settingsResetOption(l10n.settingsOpencodeShowCost),
            resetEnabled: !settings.opencode.showCost,
            onChanged: (value) => _apply(
              controller,
              (settings) => settings.copyWith(
                opencode: settings.opencode.copyWith(showCost: value),
              ),
            ),
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                opencode: settings.opencode.copyWith(showCost: true),
              ),
            ),
          ),
        ],
      ),
      'weather' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _OptionTextField(
            fieldKey: const ValueKey<String>('weather-location'),
            label: l10n.settingsWeatherLocation,
            hint: l10n.settingsWeatherLocationHint,
            value: settings.weather.location ?? '',
            onChanged: (value) {
              final place = value.trim();
              _apply(
                controller,
                (settings) => settings.copyWith(
                  weather: settings.weather.copyWith(
                    location: place.isEmpty ? null : place,
                  ),
                ),
                key: 'weather-location',
              );
            },
            resetKey: const ValueKey<String>('reset-weather-location'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWeatherLocation),
            resetValue: '',
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                weather: settings.weather.copyWith(location: null),
              ),
            ),
          ),
          const SizedBox(height: 16),
          _ChoiceHeader(
            label: l10n.settingsWeatherUnits,
            resetKey: const ValueKey<String>('reset-weather-units'),
            resetLabel: l10n.settingsResetOption(l10n.settingsWeatherUnits),
            resetEnabled: settings.weather.units != WeatherUnits.celsius,
            onReset: () => _apply(
              controller,
              (settings) => settings.copyWith(
                weather: settings.weather.copyWith(units: WeatherUnits.celsius),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final units in WeatherUnits.values)
                SettingsChoiceChip(
                  key: ValueKey<String>('weather-units-${units.wire}'),
                  label: _weatherUnitsLabel(l10n, units),
                  selected: settings.weather.units == units,
                  onPressed: () => _apply(
                    controller,
                    (settings) => settings.copyWith(
                      weather: settings.weather.copyWith(units: units),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }

  /// The caption and sparkline controls one meter panel owns; CPU and GPU
  /// both carry an identical set. RAM has no device name, so it passes a
  /// narrowed source list.
  List<Widget> _meterControls({
    required AppLocalizations l10n,
    required SettingsAppBloc controller,
    required String prefix,
    required MeterCaptionSource captionSource,
    required String? captionPrefix,
    required bool sparkline,
    bool includeSparkline = true,
    List<MeterCaptionSource>? captionSources,
    required BarSettings Function(
      BarSettings settings,
      MeterCaptionSource source,
    )
    onCaption,
    required BarSettings Function(BarSettings settings, String value)
    onCaptionPrefix,
    required BarSettings Function(BarSettings settings, bool value) onSparkline,
  }) {
    return [
      const SizedBox(height: 18),
      _ChoiceHeader(
        label: l10n.settingsMeterCaption,
        resetKey: ValueKey<String>('reset-$prefix-meter-caption'),
        resetLabel: l10n.settingsResetOption(l10n.settingsMeterCaption),
        resetEnabled: captionSource != MeterCaptionSource.generic,
        onReset: () => _apply(
          controller,
          (settings) => onCaption(settings, MeterCaptionSource.generic),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final source in captionSources ?? MeterCaptionSource.values)
            SettingsChoiceChip(
              key: ValueKey<String>('$prefix-meter-caption-${source.name}'),
              label: _captionLabel(l10n, source),
              selected: captionSource == source,
              onPressed: () =>
                  _apply(controller, (settings) => onCaption(settings, source)),
            ),
        ],
      ),
      if (captionSource == MeterCaptionSource.custom) ...[
        const SizedBox(height: 12),
        _OptionTextField(
          fieldKey: ValueKey<String>('$prefix-meter-prefix'),
          label: l10n.settingsMeterPrefix,
          hint: l10n.settingsMeterPrefixHint,
          value: captionPrefix ?? '',
          onChanged: (value) => _apply(
            controller,
            (settings) => onCaptionPrefix(settings, value),
            key: '$prefix-meter-prefix',
          ),
        ),
      ],
      if (includeSparkline) ...[
        const SizedBox(height: 18),
        SettingsToggleRow(
          toggleKey: ValueKey<String>('$prefix-meter-sparkline'),
          label: l10n.settingsMeterSparkline,
          value: sparkline,
          resetKey: ValueKey<String>('reset-$prefix-meter-sparkline'),
          resetLabel: l10n.settingsResetOption(l10n.settingsMeterSparkline),
          resetEnabled: !sparkline,
          onChanged: (value) =>
              _apply(controller, (settings) => onSparkline(settings, value)),
          onReset: () =>
              _apply(controller, (settings) => onSparkline(settings, true)),
        ),
      ],
    ];
  }
}

/// The Apps module's pin editor: the ordered pin list with per-row icon and
/// move/remove controls, plus an installed-application search that appends a
/// pin. The catalog is loaded once when the panel opens; filtering is in
/// memory.
class _AppsOptionsPanel extends StatefulWidget {
  const _AppsOptionsPanel({
    required this.pins,
    required this.onChanged,
    this.catalog,
  });

  final List<AppPin> pins;
  final AppsCatalogLoader? catalog;
  final ValueChanged<List<AppPin>> onChanged;

  @override
  State<_AppsOptionsPanel> createState() => _AppsOptionsPanelState();
}

class _AppsOptionsPanelState extends State<_AppsOptionsPanel> {
  static const int _visibleLimit = 50;
  static const double _candidateHeight = 220;

  final TextEditingController _search = TextEditingController();
  final AppIconResolver _icons = AppIconResolver();
  List<DesktopApp> _apps = const <DesktopApp>[];
  var _loading = true;
  var _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<DesktopApp> apps;
    try {
      apps = await (widget.catalog?.call() ?? AppCatalog(icons: _icons).load());
    } on Object {
      apps = const <DesktopApp>[];
    }
    if (!mounted) {
      return;
    }
    final sorted = List<DesktopApp>.of(apps)
      ..sort(
        (left, right) =>
            left.name.toLowerCase().compareTo(right.name.toLowerCase()),
      );
    setState(() {
      _apps = List<DesktopApp>.unmodifiable(sorted);
      _loading = false;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _add(DesktopApp app) {
    if (widget.pins.any((pin) => pin.desktopId == app.desktopId)) {
      return;
    }
    widget.onChanged(<AppPin>[
      ...widget.pins,
      AppPin(
        desktopId: app.desktopId,
        name: app.name,
        icon: app.icon ?? '',
        wmClass: app.wmClass ?? '',
      ),
    ]);
    _search.clear();
    if (_query.isNotEmpty) {
      setState(() => _query = '');
    }
  }

  void _remove(AppPin pin) {
    widget.onChanged(<AppPin>[
      for (final candidate in widget.pins)
        if (candidate.desktopId != pin.desktopId) candidate,
    ]);
  }

  void _move(AppPin pin, int delta) {
    final pins = List<AppPin>.of(widget.pins);
    final index = pins.indexWhere(
      (candidate) => candidate.desktopId == pin.desktopId,
    );
    final target = index + delta;
    if (index < 0 || target < 0 || target >= pins.length) {
      return;
    }
    final moved = pins.removeAt(index);
    pins.insert(target, moved);
    widget.onChanged(pins);
  }

  List<DesktopApp> _candidates() {
    final pinned = <String>{for (final pin in widget.pins) pin.desktopId};
    final query = _query.trim().toLowerCase();
    final candidates = <DesktopApp>[];
    for (final app in _apps) {
      if (pinned.contains(app.desktopId)) {
        continue;
      }
      if (query.isNotEmpty &&
          !app.name.toLowerCase().contains(query) &&
          !app.desktopId.toLowerCase().contains(query)) {
        continue;
      }
      candidates.add(app);
      if (candidates.length >= _visibleLimit) {
        break;
      }
    }
    return candidates;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final caption = ShellText.systemBarCaption.copyWith(
      color: ShellMediaColors.lightForegroundSecondary,
    );
    final muted = ShellText.systemBarCaption.copyWith(
      color: ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.7),
    );
    final candidates = _candidates();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.settingsAppsPinned, style: caption),
        const SizedBox(height: 8),
        if (widget.pins.isEmpty)
          Text(l10n.settingsAppsPinnedEmpty, style: muted)
        else
          for (var index = 0; index < widget.pins.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _pinRow(l10n, index),
            ),
        const SizedBox(height: 18),
        Text(l10n.settingsAppsAdd, style: caption),
        const SizedBox(height: 8),
        _searchField(l10n),
        const SizedBox(height: 10),
        if (_loading)
          Text(l10n.settingsAppsLoading, style: muted)
        else if (_apps.isEmpty)
          Text(l10n.settingsAppsNoApplications, style: muted)
        else if (candidates.isEmpty)
          Text(l10n.settingsAppsNoMatches, style: muted)
        else ...[
          Text(l10n.settingsAppsInstalled, style: caption),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: _candidateHeight),
            child: ListView.builder(
              primary: false,
              shrinkWrap: true,
              itemCount: candidates.length,
              itemBuilder: (context, index) =>
                  _candidateRow(l10n, candidates[index]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _pinRow(AppLocalizations l10n, int index) {
    final pin = widget.pins[index];
    return Semantics(
      key: ValueKey<String>('apps-pin-${pin.desktopId}'),
      container: true,
      explicitChildNodes: true,
      label: l10n.settingsAppsPinRow(pin.name),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 22,
            child: _AppsIcon(
              token: pin.icon,
              resolve: () => _icons.resolve(pin.icon),
              cache: PipArtworkCache.shared,
              dimension: 22,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              pin.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ShellText.systemBarValue,
            ),
          ),
          _AppsPinButton(
            key: ValueKey<String>('apps-pin-up-${pin.desktopId}'),
            icon: LucideIcons.arrowUp,
            label: l10n.settingsAppsMoveUp(pin.name),
            enabled: index > 0,
            onPressed: () => _move(pin, -1),
          ),
          const SizedBox(width: 4),
          _AppsPinButton(
            key: ValueKey<String>('apps-pin-down-${pin.desktopId}'),
            icon: LucideIcons.arrowDown,
            label: l10n.settingsAppsMoveDown(pin.name),
            enabled: index < widget.pins.length - 1,
            onPressed: () => _move(pin, 1),
          ),
          const SizedBox(width: 4),
          _AppsPinButton(
            key: ValueKey<String>('apps-pin-remove-${pin.desktopId}'),
            icon: LucideIcons.x,
            label: l10n.settingsAppsRemove(pin.name),
            enabled: true,
            onPressed: () => _remove(pin),
          ),
        ],
      ),
    );
  }

  Widget _candidateRow(AppLocalizations l10n, DesktopApp app) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        button: true,
        label: l10n.settingsAppsPin(app.name),
        onTap: () => _add(app),
        child: ExcludeSemantics(
          child: SettingsButton(
            key: ValueKey<String>('apps-candidate-${app.desktopId}'),
            label: app.name,
            onPressed: () => _add(app),
          ),
        ),
      ),
    );
  }

  Widget _searchField(AppLocalizations l10n) {
    return Semantics(
      textField: true,
      label: l10n.settingsAppsSearch,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: SettingsGlass.control(context, SettingsColors.surfaceHigh),
          borderRadius: const BorderRadius.all(Radius.circular(10)),
          border: Border.all(color: SettingsColors.outline),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Material(
            type: MaterialType.transparency,
            child: TextField(
              key: const ValueKey<String>('apps-search'),
              controller: _search,
              style: ShellText.systemBarValue,
              cursorColor: ShellMediaColors.lightForeground,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: l10n.settingsAppsSearchHint,
                hintStyle: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary.withValues(
                    alpha: 0.5,
                  ),
                ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact icon button for one pin action. [enabled] false paints it inert
/// and removes its tap action, so the first row's up and the last row's down
/// are honestly disabled.
class _AppsPinButton extends StatefulWidget {
  const _AppsPinButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  State<_AppsPinButton> createState() => _AppsPinButtonState();
}

class _AppsPinButtonState extends State<_AppsPinButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'apps-pin-action');
  var _focused = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _activate() {
    if (widget.enabled) {
      widget.onPressed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.enabled
        ? ShellMediaColors.lightForegroundSecondary
        : ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.3);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      onTap: widget.enabled ? widget.onPressed : null,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          focusNode: _focus,
          enabled: widget.enabled,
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
            cursor: widget.enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.enabled ? widget.onPressed : null,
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
                      child: Icon(widget.icon, size: 14, color: color),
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

/// Loads a pinned app's artwork through [PipArtworkCache], resolving its
/// desktop icon on demand. The fallback glyph paints until the file lands and
/// whenever it fails.
class _AppsIcon extends StatefulWidget {
  const _AppsIcon({
    required this.token,
    required this.resolve,
    required this.cache,
    required this.dimension,
  });

  final Future<String?> Function() resolve;

  /// Identity for re-resolution: a pin's icon changes, a rebuild with the
  /// same token reuses the loaded image.
  final String token;
  final PipArtworkCache cache;
  final double dimension;

  @override
  State<_AppsIcon> createState() => _AppsIconState();
}

class _AppsIconState extends State<_AppsIcon> {
  PipArtwork? _artwork;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _AppsIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token) {
      _artwork = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    String? path;
    try {
      path = await widget.resolve();
    } on Object {
      path = null;
    }
    if (!mounted || generation != _generation) {
      return;
    }
    if (path == null) {
      return;
    }
    final artwork = await widget.cache.load(path);
    if (!mounted || generation != _generation) {
      return;
    }
    setState(() => _artwork = artwork);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final artwork = _artwork;
    if (artwork == null) {
      return Icon(
        LucideIcons.appWindow,
        size: widget.dimension,
        color: ShellMediaColors.lightForegroundSecondary,
      );
    }
    return RawImage(
      image: artwork.image,
      width: widget.dimension,
      height: widget.dimension,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Whether any chosen artwork file compiles through the vector pipeline, so
/// the recolor option is worth showing.
bool _hasSvgArtwork(WorkspaceOptions workspaces) {
  final shared = workspaces.imageSource?.toLowerCase();
  return (shared?.endsWith('.svg') ?? false) ||
      workspaces.imageByWorkspace.values.any(
        (path) => path.toLowerCase().endsWith('.svg'),
      );
}

String _mediaModeLabel(AppLocalizations l10n, MediaMode mode) {
  return switch (mode) {
    MediaMode.full => l10n.settingsMediaModeFull,
    MediaMode.semi => l10n.settingsMediaModeSemi,
    MediaMode.compact => l10n.settingsMediaModeCompact,
  };
}

String _dateStyleLabel(AppLocalizations l10n, ClockDateStyle style) {
  return switch (style) {
    ClockDateStyle.short => l10n.settingsClockDateShort,
    ClockDateStyle.long => l10n.settingsClockDateLong,
    ClockDateStyle.weekday => l10n.settingsClockDateWeekday,
  };
}

String _pipStyleLabel(AppLocalizations l10n, PipStyle style) {
  return switch (style) {
    PipStyle.number => l10n.settingsWorkspacesPipNumber,
    PipStyle.dot => l10n.settingsWorkspacesPipDot,
    PipStyle.roman => l10n.settingsWorkspacesPipRoman,
    PipStyle.image => l10n.settingsWorkspacesPipImage,
  };
}

String _clockFormatLabel(AppLocalizations l10n, ClockFormat format) {
  return switch (format) {
    ClockFormat.locale => l10n.settingsClockFormatLocale,
    ClockFormat.hour24 => l10n.settingsClockFormat24,
    ClockFormat.hour12 => l10n.settingsClockFormat12,
  };
}

String _opencodeMeterLabel(AppLocalizations l10n, OpencodeMeter meter) {
  return switch (meter) {
    OpencodeMeter.rolling => l10n.opencodeWindowRolling,
    OpencodeMeter.weekly => l10n.opencodeWindowWeekly,
    OpencodeMeter.monthly => l10n.opencodeWindowMonthly,
  };
}

String _weatherUnitsLabel(AppLocalizations l10n, WeatherUnits units) {
  return switch (units) {
    WeatherUnits.celsius => l10n.settingsWeatherUnitsCelsius,
    WeatherUnits.fahrenheit => l10n.settingsWeatherUnitsFahrenheit,
  };
}

String _ratioSemantics(double value) => '${(value * 100).round()}%';

/// Mirrors the disk worker's path contract: absolute, bounded, no controls.
bool _isDiskPath(String value) {
  return value.startsWith('/') &&
      value.length < 4096 &&
      !value.codeUnits.any((unit) => unit < 0x20);
}

String _captionLabel(AppLocalizations l10n, MeterCaptionSource source) {
  return switch (source) {
    MeterCaptionSource.generic => l10n.settingsMeterCaptionGeneric,
    MeterCaptionSource.device => l10n.settingsMeterCaptionDevice,
    MeterCaptionSource.custom => l10n.settingsMeterCaptionCustom,
  };
}

/// A caption row with the option's reset arrow at the trailing edge.
class _ChoiceHeader extends StatelessWidget {
  const _ChoiceHeader({
    required this.label,
    required this.resetKey,
    required this.resetLabel,
    required this.resetEnabled,
    required this.onReset,
  });

  final String label;
  final Key resetKey;
  final String resetLabel;
  final bool resetEnabled;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellMediaColors.lightForegroundSecondary,
            ),
          ),
        ),
        SettingsResetButton(
          key: resetKey,
          label: resetLabel,
          enabled: resetEnabled,
          onPressed: onReset,
        ),
      ],
    );
  }
}

/// One threshold tint, picked on the same wheel as the accent.
class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.fieldKey,
    required this.label,
    required this.color,
    required this.fallback,
    required this.resetKey,
    required this.onChanged,
    required this.onReset,
  });

  final Key fieldKey;
  final String label;

  /// The stored tint; null means the shell default ([fallback]).
  final Color? color;
  final Color fallback;
  final Key resetKey;
  final ValueChanged<Color> onChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final active = color ?? fallback;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: 88,
          child: HsvColorWheel(
            key: fieldKey,
            color: active,
            semanticsLabel: label,
            onChanged: onChanged,
          ),
        ),
        const SizedBox(width: 18),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Text(formatOpaqueColorHex(active), style: ShellText.systemBarValue),
            const SizedBox(height: 8),
            SettingsResetButton(
              key: resetKey,
              label: context.l10n.settingsThresholdColorReset,
              enabled: color != null,
              onPressed: onReset,
            ),
          ],
        ),
      ],
    );
  }
}

/// A debounced text input for one typed option.
///
/// [errorFor] validates the text before it reaches the document; invalid text
/// stays visible with a caption until the field loses focus, then reverts to
/// the stored value so the field can never silently disagree with the bar.
class _OptionTextField extends StatefulWidget {
  const _OptionTextField({
    required this.fieldKey,
    required this.label,
    required this.hint,
    required this.value,
    required this.onChanged,
    this.errorFor,
    this.resetKey,
    this.resetLabel,
    this.resetValue = '',
    this.onReset,
  });

  final Key fieldKey;
  final String label;
  final String hint;
  final String value;
  final ValueChanged<String> onChanged;
  final String? Function(String value)? errorFor;
  final Key? resetKey;
  final String? resetLabel;
  final String resetValue;
  final VoidCallback? onReset;

  @override
  State<_OptionTextField> createState() => _OptionTextFieldState();
}

class _OptionTextFieldState extends State<_OptionTextField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final FocusNode _focus = FocusNode();
  String? _error;

  bool get _canReset =>
      widget.onReset != null &&
      (_controller.text != widget.resetValue ||
          widget.value != widget.resetValue);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (_focus.hasFocus) {
      return;
    }
    // Invalid or half-typed text never outlives focus. Revert to the value the
    // document actually holds.
    if (_controller.text != widget.value || _error != null) {
      setState(() {
        _controller.text = widget.value;
        _error = null;
      });
    }
  }

  @override
  void didUpdateWidget(covariant _OptionTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // External edits land when the field is not being typed in.
    if (widget.value != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.value;
      _error = null;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String value) {
    final error = widget.errorFor?.call(value);
    setState(() => _error = error);
    if (error == null) {
      widget.onChanged(value);
    }
  }

  void _reset() {
    _focus.unfocus();
    setState(() {
      _controller.text = widget.resetValue;
      _error = null;
    });
    widget.onReset?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.label,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
            ),
            if (widget.onReset != null) ...[
              const SizedBox(width: 8),
              SettingsResetButton(
                key: widget.resetKey,
                label: widget.resetLabel ?? widget.label,
                enabled: _canReset,
                onPressed: _reset,
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        DecoratedBox(
          decoration: BoxDecoration(
            color: SettingsGlass.control(context, SettingsColors.surfaceHigh),
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            border: Border.all(
              color: _error == null
                  ? SettingsColors.outline
                  : ShellTelemetryColors.danger,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Material(
              type: MaterialType.transparency,
              child: TextField(
                key: widget.fieldKey,
                controller: _controller,
                focusNode: _focus,
                style: ShellText.systemBarValue,
                cursorColor: ShellMediaColors.lightForeground,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: widget.hint,
                  hintStyle: ShellText.systemBarCaption.copyWith(
                    color: ShellMediaColors.lightForegroundSecondary.withValues(
                      alpha: 0.5,
                    ),
                  ),
                ),
                onChanged: _changed,
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellTelemetryColors.danger,
            ),
          ),
        ],
      ],
    );
  }
}

/// The browsed-image row: the chosen file's name, a Browse button that opens
/// the host's chooser, and a clear control.
class _ImageRow extends StatelessWidget {
  const _ImageRow({
    required this.value,
    required this.rowKey,
    required this.browseKey,
    required this.clearKey,
    required this.label,
    required this.emptyLabel,
    required this.browseLabel,
    required this.clearLabel,
    required this.onBrowse,
    required this.onClear,
  });

  final String? value;
  final Key rowKey;
  final Key browseKey;
  final Key clearKey;
  final String label;
  final String emptyLabel;
  final String browseLabel;
  final String clearLabel;
  final VoidCallback onBrowse;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final chosen = value == null || value!.isEmpty
        ? emptyLabel
        : value!.split('/').last;
    return Row(
      key: rowKey,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                chosen,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ShellText.systemBarValue.copyWith(
                  color: value == null || value!.isEmpty
                      ? ShellMediaColors.lightForegroundSecondary.withValues(
                          alpha: 0.6,
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        SettingsButton(key: browseKey, label: browseLabel, onPressed: onBrowse),
        const SizedBox(width: 8),
        SettingsResetButton(
          key: clearKey,
          label: clearLabel,
          enabled: value != null && value!.isNotEmpty,
          onPressed: onClear,
        ),
      ],
    );
  }
}

/// Per-workspace artwork mapping: existing rows replace or drop, and one
/// name field plus Browse adds a new mapping.
class _WorkspacePipMap extends StatefulWidget {
  const _WorkspacePipMap({
    required this.entries,
    required this.label,
    required this.nameHint,
    required this.addLabel,
    required this.chooseLabel,
    required this.customLabel,
    required this.browseLabel,
    required this.removeLabel,
    required this.pick,
    required this.fetchNames,
    required this.onAdd,
    required this.onRemove,
  });

  final Map<String, String> entries;
  final String label;
  final String nameHint;
  final String addLabel;
  final String chooseLabel;
  final String customLabel;
  final String browseLabel;
  final String removeLabel;
  final Future<String?> Function() pick;

  /// Source of live workspace names; null asks the bar over the socket.
  final Future<List<String>> Function()? fetchNames;
  final void Function(String name, String path) onAdd;
  final void Function(String name) onRemove;

  @override
  State<_WorkspacePipMap> createState() => _WorkspacePipMapState();
}

class _WorkspacePipMapState extends State<_WorkspacePipMap> {
  final TextEditingController _name = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<String> _names = const <String>[];
  var _custom = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadNames());
  }

  Future<void> _loadNames() async {
    final fetcher = widget.fetchNames;
    final names = await (fetcher != null ? fetcher() : fetchWorkspaceNames());
    if (!mounted) {
      return;
    }
    setState(() => _names = names);
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      return;
    }
    final path = await widget.pick();
    if (!mounted || path == null || path.isEmpty) {
      return;
    }
    widget.onAdd(name, path);
    _name.clear();
  }

  @override
  Widget build(BuildContext context) {
    final names = widget.entries.keys.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: ShellText.systemBarCaption.copyWith(
            color: ShellMediaColors.lightForegroundSecondary,
          ),
        ),
        for (final name in names)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 90,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ShellText.systemBarValue,
                  ),
                ),
                Expanded(
                  child: Text(
                    widget.entries[name]!.split('/').last,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ShellText.systemBarCaption.copyWith(
                      color: ShellMediaColors.lightForegroundSecondary,
                    ),
                  ),
                ),
                SettingsButton(
                  key: ValueKey<String>('workspaces-map-$name-browse'),
                  label: widget.browseLabel,
                  onPressed: () async {
                    final path = await widget.pick();
                    if (!mounted || path == null || path.isEmpty) {
                      return;
                    }
                    widget.onAdd(name, path);
                  },
                ),
                const SizedBox(width: 8),
                SettingsResetButton(
                  key: ValueKey<String>('workspaces-map-$name-remove'),
                  label: widget.removeLabel,
                  enabled: true,
                  onPressed: () => widget.onRemove(name),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            MenuAnchor(
              style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll<Color>(
                  SettingsColors.surfaceHigh,
                ),
                surfaceTintColor: const WidgetStatePropertyAll<Color>(
                  ShellMediaColors.transparentDark,
                ),
                shadowColor: const WidgetStatePropertyAll<Color>(
                  Color(0x88000000),
                ),
                shape: const WidgetStatePropertyAll<OutlinedBorder>(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                  ),
                ),
                padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
                  EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                ),
              ),
              menuChildren: [
                for (final name in _names)
                  MenuItemButton(
                    key: ValueKey<String>('workspaces-map-pick-$name'),
                    onPressed: () {
                      setState(() {
                        _custom = false;
                        _name.text = name;
                      });
                      // Picking a workspace goes straight to the chooser.
                      unawaited(_add());
                    },
                    child: Text(
                      name,
                      style: ShellText.systemBarValue.copyWith(
                        color: ShellMediaColors.lightForeground,
                      ),
                    ),
                  ),
                if (_names.isNotEmpty)
                  const Divider(height: 1, color: SettingsColors.outline),
                MenuItemButton(
                  key: const ValueKey<String>('workspaces-map-pick-custom'),
                  onPressed: () {
                    setState(() {
                      _custom = true;
                      _name.clear();
                    });
                    _focus.requestFocus();
                  },
                  child: Text(
                    widget.customLabel,
                    style: ShellText.systemBarValue.copyWith(
                      color: ShellMediaColors.lightForeground,
                    ),
                  ),
                ),
              ],
              builder: (context, controller, child) => SettingsButton(
                key: const ValueKey<String>('workspaces-map-pick'),
                label: _name.text.isEmpty ? widget.chooseLabel : _name.text,
                onPressed: controller.isOpen
                    ? controller.close
                    : controller.open,
              ),
            ),
            if (_custom) ...[
              const SizedBox(width: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: SettingsGlass.control(
                      context,
                      SettingsColors.surfaceHigh,
                    ),
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                    border: Border.all(color: SettingsColors.outline),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: TextField(
                        key: const ValueKey<String>('workspaces-map-name'),
                        controller: _name,
                        focusNode: _focus,
                        style: ShellText.systemBarValue,
                        cursorColor: ShellMediaColors.lightForeground,
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: widget.nameHint,
                          hintStyle: ShellText.systemBarCaption.copyWith(
                            color: ShellMediaColors.lightForegroundSecondary
                                .withValues(alpha: 0.5),
                          ),
                        ),
                        onSubmitted: (_) => unawaited(_add()),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SettingsButton(
                key: const ValueKey<String>('workspaces-map-custom-browse'),
                label: widget.browseLabel,
                onPressed: () => unawaited(_add()),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.sliderKey,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.resetKey,
    required this.resetLabel,
    required this.resetEnabled,
    required this.onChanged,
    required this.onReset,
    this.semanticsValueBuilder,
    this.semanticsStep = 1,
  });

  final Key sliderKey;
  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final Key resetKey;
  final String resetLabel;
  final bool resetEnabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;
  final String Function(double value)? semanticsValueBuilder;
  final double semanticsStep;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellMediaColors.lightForegroundSecondary,
            ),
          ),
        ),
        Expanded(
          child: SettingsSlider(
            key: sliderKey,
            value: value.clamp(min, max),
            min: min,
            max: max,
            label: label,
            semanticsValueBuilder: semanticsValueBuilder,
            semanticsStep: semanticsStep,
            onChanged: onChanged,
            onChangeEnd: onChanged,
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52),
          child: Text(
            display,
            textAlign: TextAlign.right,
            maxLines: 1,
            style: ShellText.systemBarValue,
          ),
        ),
        const SizedBox(width: 4),
        SettingsResetButton(
          key: resetKey,
          label: resetLabel,
          enabled: resetEnabled,
          onPressed: onReset,
        ),
      ],
    );
  }
}
