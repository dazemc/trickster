import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, MaterialType, TextField;
import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/settings/saver.dart';
import 'package:trickster/src/settings/settings_theme.dart';
import 'package:trickster/src/theme/motion.dart';
import 'package:trickster/src/theme/tokens.dart';

/// Displays page: the independent bars, their edge, thickness, output
/// selection, and name, saved as canonical `bars` in `settings.json`.
class DisplaysPage extends StatefulWidget {
  const DisplaysPage({super.key});

  @override
  State<DisplaysPage> createState() => _DisplaysPageState();
}

class _DisplaysPageState extends State<DisplaysPage> {
  DebouncedSaver? _saver;

  /// Horizontal and vertical strips keep their own thickness so switching
  /// edges never drags the other orientation's band along. Remembered per bar
  /// for this app session; the file stores only the current one.
  final Map<String, double> _horizontalThickness = <String, double>{};
  final Map<String, double> _verticalThickness = <String, double>{};

  /// Vertical strips need room for the inline caption and value or the
  /// media controls; below this the pills clip.
  static const double _verticalMinThickness = 72;
  static const double _horizontalDefault = 32;
  static const Duration _debounce = Duration(milliseconds: 250);

  DebouncedSaver _saverFor(SettingsAppBloc controller) {
    return _saver ??= DebouncedSaver(controller);
  }

  @override
  void dispose() {
    _saver?.dispose();
    _saver = null;
    super.dispose();
  }

  /// Live preview while a control moves, saved once the movement pauses.
  void _applyDebounced(
    SettingsAppBloc controller,
    BarSettings Function(BarSettings) change,
  ) {
    _saverFor(controller).apply(change, coalesceKey: 'bars', delay: _debounce);
  }

  /// Discrete choices save immediately.
  void _applyNow(
    SettingsAppBloc controller,
    BarSettings Function(BarSettings) change,
  ) {
    _saverFor(controller).applyNow(change, coalesceKey: 'bars');
  }

  /// Applies [update] to one bar in the current document, starting from the
  /// synthesized legacy bar when the document has no `bars` yet.
  BarSettings Function(BarSettings) _barUpdate(
    OutputsConfig outputs,
    String barId,
    BarDefinition Function(BarDefinition bar) update,
  ) {
    return (settings) {
      final bars = settings.effectiveBars(outputs);
      final index = bars.indexWhere((bar) => bar.id == barId);
      if (index < 0) {
        return settings;
      }
      final next = List<BarDefinition>.of(bars);
      next[index] = update(bars[index]);
      return settings.copyWith(bars: List<BarDefinition>.unmodifiable(next));
    };
  }

  BarSettings Function(BarSettings) _barsUpdate(
    OutputsConfig outputs,
    List<BarDefinition> Function(List<BarDefinition> bars) mutate,
  ) {
    return (settings) {
      final next = mutate(
        List<BarDefinition>.of(settings.effectiveBars(outputs)),
      );
      return settings.copyWith(bars: List<BarDefinition>.unmodifiable(next));
    };
  }

  String _nextBarId(Iterable<BarDefinition> bars) {
    final used = {for (final bar in bars) bar.id};
    var index = 2;
    while (used.contains('bar-$index')) {
      index += 1;
    }
    return 'bar-$index';
  }

  void _addBar(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    List<BarDefinition> bars,
  ) {
    final id = _nextBarId(bars);
    _applyNow(
      controller,
      _barsUpdate(outputs, (current) {
        return [...current, BarDefinition(id: id)];
      }),
    );
  }

  void _removeBar(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    BarDefinition bar,
  ) {
    _horizontalThickness.remove(bar.id);
    _verticalThickness.remove(bar.id);
    _applyNow(
      controller,
      _barsUpdate(outputs, (current) {
        return [
          for (final candidate in current)
            if (candidate.id != bar.id) candidate,
        ];
      }),
    );
  }

  void _moveBar(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    BarDefinition bar,
    int delta,
  ) {
    _applyNow(
      controller,
      _barsUpdate(outputs, (current) {
        final index = current.indexWhere((candidate) => candidate.id == bar.id);
        final target = index + delta;
        if (index < 0 || target < 0 || target >= current.length) {
          return current;
        }
        final moved = current.removeAt(index);
        current.insert(target, moved);
        return current;
      }),
    );
  }

  String? _renameBar(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    List<BarDefinition> bars,
    BarDefinition bar,
    String proposal,
    AppLocalizations l10n,
  ) {
    final id = proposal.trim();
    if (id.isEmpty) {
      return l10n.settingsBarRenameEmpty;
    }
    if (bars.any((candidate) => candidate.id != bar.id && candidate.id == id)) {
      return l10n.settingsBarRenameDuplicate;
    }
    if (id == bar.id) {
      return null;
    }
    final horizontal = _horizontalThickness.remove(bar.id);
    if (horizontal != null) {
      _horizontalThickness[id] = horizontal;
    }
    final vertical = _verticalThickness.remove(bar.id);
    if (vertical != null) {
      _verticalThickness[id] = vertical;
    }
    _applyNow(
      controller,
      _barUpdate(outputs, bar.id, (candidate) => candidate.copyWith(id: id)),
    );
    return null;
  }

  void _setSide(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    BarDefinition bar,
    SystemBarSide side,
  ) {
    final next = bar.copyWith(
      side: side,
      thickness: _thicknessForSide(bar.id, side, bar),
      // Hidden carries no connector selection; clear it here so switching
      // back to an edge starts from all outputs.
      connectors: side == SystemBarSide.hidden
          ? const <String>[]
          : bar.connectors,
    );
    _applyNow(controller, _barUpdate(outputs, bar.id, (_) => next));
  }

  void _resetSide(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    BarDefinition bar,
  ) {
    final hidden = bar.side == SystemBarSide.hidden;
    final next = bar.copyWith(
      side: SystemBarSide.top,
      thickness: _thicknessForSide(bar.id, SystemBarSide.top, bar),
      connectors: hidden ? const <String>[] : bar.connectors,
    );
    _applyNow(controller, _barUpdate(outputs, bar.id, (_) => next));
  }

  void _toggleOutput(
    SettingsAppBloc controller,
    OutputsConfig outputs,
    BarDefinition bar,
    List<LayerOutput> available,
    String name,
  ) {
    final all = available.map((output) => output.name).toList();
    final availableSet = all.toSet();
    final selected = bar.connectors.isEmpty
        ? all.toSet()
        : bar.connectors.toSet();
    if (selected.contains(name)) {
      selected.remove(name);
    } else {
      selected.add(name);
    }
    // An empty connector list means every output, so the last visible output
    // cannot be deselected here.
    if (selected.isEmpty) {
      return;
    }
    // A connector that is currently unplugged still belongs to the explicit
    // selection; dropping it would silently change what the bar hosts when
    // it returns. Only visible outputs drive the all-outputs shorthand.
    final visible = [
      for (final connector in all)
        if (selected.contains(connector)) connector,
    ];
    final stale = [
      for (final connector in bar.connectors)
        if (!availableSet.contains(connector) && selected.contains(connector))
          connector,
    ];
    final ordered = [...visible, ...stale];
    final allVisible = visible.length == all.length;
    final connectors = allVisible && stale.isEmpty ? const <String>[] : ordered;
    _applyNow(
      controller,
      _barUpdate(
        outputs,
        bar.id,
        (candidate) => candidate.copyWith(connectors: connectors),
      ),
    );
  }

  /// The thickness a newly selected edge should use: the current band is
  /// remembered for its own orientation per bar, and the target orientation
  /// gets the band it last had (or a safe default).
  ///
  /// The hidden grammar carries neither geometry nor connectors, so entering
  /// hidden forgets the remembered bands and leaving it starts from the
  /// documented default.
  double _thicknessForSide(
    String barId,
    SystemBarSide side,
    BarDefinition bar,
  ) {
    final current = bar.side;
    if (current.isHorizontal) {
      _horizontalThickness[barId] = bar.thickness;
    } else if (current != SystemBarSide.hidden) {
      _verticalThickness[barId] = bar.thickness;
    }
    if (side == SystemBarSide.hidden) {
      _horizontalThickness.remove(barId);
      _verticalThickness.remove(barId);
      return 0;
    }
    if (current == SystemBarSide.hidden) {
      return _defaultThickness(side);
    }
    if (side.isHorizontal) {
      final thickness = _horizontalThickness[barId] ?? _horizontalDefault;
      return thickness < 20 ? 20 : thickness;
    }
    final thickness = _verticalThickness[barId] ?? _verticalMinThickness;
    return thickness < _verticalMinThickness
        ? _verticalMinThickness
        : thickness;
  }

  /// The default bar keeps its historical control keys so existing single-bar
  /// documents and tests address the same widgets; additional bars suffix the
  /// key with their stable id.
  String _barKey(BarDefinition bar, String base) {
    return bar.id == 'default' ? base : '$base@${bar.id}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = context.read<SettingsAppBloc>();
    final (settings, outputs, available) = context.select(
      (SettingsAppBloc bloc) => (
        bloc.state.settings,
        bloc.state.outputs,
        bloc.state.availableOutputs,
      ),
    );
    final error = context.select(
      (SettingsAppBloc bloc) => bloc.state.outputsError ?? bloc.state.error,
    );
    final bars = settings.effectiveBars(outputs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsHeading(
          title: l10n.settingsDisplaysTitle,
          caption: l10n.settingsDisplaysCaption,
        ),
        if (error != null) ...[
          const SizedBox(height: 16),
          // A failed write must not look like a saved one: the page keeps
          // showing the attempted values, so the banner states plainly that
          // the bar still uses its previous placement.
          Semantics(
            container: true,
            liveRegion: true,
            child: SettingsCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsOutputsSaveError,
                    style: ShellText.systemBarCaption.copyWith(
                      color: ShellTelemetryColors.danger,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    error,
                    style: ShellText.systemBarCaption.copyWith(
                      color: ShellMediaColors.lightForegroundSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SettingsHeading(
                title: l10n.settingsBarsTitle,
                caption: l10n.settingsBarsCaption,
              ),
            ),
            const SizedBox(width: 12),
            _BarActionButton(
              key: const ValueKey<String>('bar-add'),
              label: l10n.settingsBarAdd,
              onPressed: () => _addBar(controller, outputs, bars),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (bars.isEmpty)
          SettingsCard(
            key: const ValueKey<String>('bars-empty'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text(
              l10n.settingsBarsEmpty,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          )
        else
          for (var index = 0; index < bars.length; index++) ...[
            _buildBarCard(
              context,
              l10n,
              controller,
              outputs,
              available,
              bars,
              index,
              bars[index],
            ),
            if (index != bars.length - 1) const SizedBox(height: 12),
          ],
      ],
    );
  }

  Widget _buildBarCard(
    BuildContext context,
    AppLocalizations l10n,
    SettingsAppBloc controller,
    OutputsConfig outputs,
    List<LayerOutput> available,
    List<BarDefinition> bars,
    int index,
    BarDefinition bar,
  ) {
    final selected = bar.connectors.isEmpty
        ? available.map((output) => output.name).toSet()
        : bar.connectors.toSet();
    final hidden = bar.side == SystemBarSide.hidden;
    // The grammar's empty connector list means "every output", so the last
    // selected visible output cannot be turned off. Locking that row and
    // explaining why keeps the blocked toggle from looking broken.
    final lockedOutput =
        selected.length == 1 &&
            available.any((output) => output.name == selected.single)
        ? selected.single
        : null;
    final minThickness = _minThickness(bar.side);
    return SettingsCard(
      key: ValueKey<String>('bar-card-${bar.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _BarRenameField(
            key: ValueKey<String>('bar-rename-${bar.id}'),
            fieldKey: ValueKey<String>('bar-rename-field-${bar.id}'),
            label: l10n.settingsBarRenameLabel,
            renameLabel: l10n.settingsBarRename,
            value: bar.id,
            onRename: (proposal) =>
                _renameBar(controller, outputs, bars, bar, proposal, l10n),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _BarActionButton(
                key: ValueKey<String>('bar-up-${bar.id}'),
                label: l10n.settingsBarUp,
                enabled: index > 0,
                onPressed: () => _moveBar(controller, outputs, bar, -1),
              ),
              _BarActionButton(
                key: ValueKey<String>('bar-down-${bar.id}'),
                label: l10n.settingsBarDown,
                enabled: index < bars.length - 1,
                onPressed: () => _moveBar(controller, outputs, bar, 1),
              ),
              _BarActionButton(
                key: ValueKey<String>('bar-remove-${bar.id}'),
                label: l10n.settingsBarRemove,
                onPressed: () => _removeBar(controller, outputs, bar),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            l10n.settingsSideLabel,
            style: ShellText.systemBarCaption.copyWith(
              color: ShellMediaColors.lightForegroundSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final side in const [
                      SystemBarSide.top,
                      SystemBarSide.bottom,
                      SystemBarSide.left,
                      SystemBarSide.right,
                      SystemBarSide.hidden,
                    ])
                      SettingsChoiceChip(
                        key: ValueKey<String>(
                          _barKey(bar, 'side-${side.name}'),
                        ),
                        label: _sideLabel(l10n, side),
                        selected: bar.side == side,
                        onPressed: () =>
                            _setSide(controller, outputs, bar, side),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SettingsResetButton(
                key: ValueKey<String>(_barKey(bar, 'reset-side')),
                label: l10n.settingsResetOption(l10n.settingsSideLabel),
                enabled: bar.side != SystemBarSide.top,
                onPressed: () => _resetSide(controller, outputs, bar),
              ),
            ],
          ),
          if (hidden) ...[
            const SizedBox(height: 14),
            Text(
              l10n.settingsHiddenNote,
              style: ShellText.systemBarCaption.copyWith(
                color: ShellMediaColors.lightForegroundSecondary,
              ),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            children: [
              Text(
                l10n.settingsThicknessLabel,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                hidden ? '0' : '${_shownThickness(bar)}',
                style: ShellText.systemBarValue,
              ),
              const Spacer(),
              SettingsResetButton(
                key: ValueKey<String>(_barKey(bar, 'reset-thickness')),
                label: l10n.settingsResetOption(l10n.settingsThicknessLabel),
                enabled:
                    !hidden &&
                    _shownThickness(bar) != _defaultThickness(bar.side).round(),
                onPressed: () => _applyNow(
                  controller,
                  _barUpdate(
                    outputs,
                    bar.id,
                    (candidate) => candidate.copyWith(
                      thickness: _defaultThickness(candidate.side),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SettingsSlider(
            key: ValueKey<String>(_barKey(bar, 'thickness-slider')),
            value: hidden
                ? minThickness
                : bar.thickness.clamp(minThickness, 80),
            min: minThickness,
            max: 80,
            onChanged: hidden
                ? null
                : (value) => _applyDebounced(
                    controller,
                    _barUpdate(
                      outputs,
                      bar.id,
                      (candidate) =>
                          candidate.copyWith(thickness: value.roundToDouble()),
                    ),
                  ),
            onChangeEnd: hidden
                ? null
                : (value) => _applyNow(
                    controller,
                    _barUpdate(
                      outputs,
                      bar.id,
                      (candidate) =>
                          candidate.copyWith(thickness: value.roundToDouble()),
                    ),
                  ),
          ),
          const SizedBox(height: 22),
          if (!hidden) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.settingsOutputsLabel,
                    style: ShellText.systemBarCaption.copyWith(
                      color: ShellMediaColors.lightForegroundSecondary,
                    ),
                  ),
                ),
                SettingsResetButton(
                  key: ValueKey<String>(_barKey(bar, 'reset-outputs')),
                  label: l10n.settingsResetOption(l10n.settingsOutputsLabel),
                  enabled: bar.connectors.isNotEmpty,
                  onPressed: () => _applyNow(
                    controller,
                    _barUpdate(
                      outputs,
                      bar.id,
                      (candidate) =>
                          candidate.copyWith(connectors: const <String>[]),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (available.isEmpty)
              Text(
                l10n.settingsOutputsUnavailable,
                style: ShellText.systemBarCaption.copyWith(
                  color: ShellMediaColors.lightForegroundSecondary,
                ),
              )
            else
              Column(
                children: [
                  for (final output in available)
                    _OutputRow(
                      key: ValueKey<String>(
                        _barKey(bar, 'output-${output.name}'),
                      ),
                      output: output,
                      selected: selected.contains(output.name),
                      locked: output.name == lockedOutput,
                      onToggle: () => _toggleOutput(
                        controller,
                        outputs,
                        bar,
                        available,
                        output.name,
                      ),
                    ),
                  if (lockedOutput != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      l10n.settingsOutputsLastNote,
                      style: ShellText.systemBarCaption.copyWith(
                        color: ShellMediaColors.lightForegroundSecondary
                            .withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  if (bar.connectors.isEmpty)
                    Text(
                      l10n.settingsOutputAll,
                      style: ShellText.systemBarCaption.copyWith(
                        color: ShellMediaColors.lightForegroundSecondary,
                      ),
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

int _shownThickness(BarDefinition bar) {
  return bar.thickness.isFinite ? bar.thickness.round() : 32;
}

/// The smallest band that does not clip that orientation's pills.
double _defaultThickness(SystemBarSide side) => side.isHorizontal ? 32 : 72;

double _minThickness(SystemBarSide side) {
  return side == SystemBarSide.hidden || side.isHorizontal
      ? 20
      : _DisplaysPageState._verticalMinThickness;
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

/// Compact pill button used for bar-level actions.
class _BarActionButton extends StatelessWidget {
  const _BarActionButton({
    required this.label,
    required this.onPressed,
    this.enabled = true,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: enabled ? onPressed : null,
      child: ExcludeSemantics(
        child: SettingsActivatable(
          enabled: enabled,
          onPressed: onPressed,
          builder: (context, focus) => AnimatedContainer(
            duration: Motion.duration(context, Motion.pill),
            curve: Motion.standard,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: SettingsGlass.control(
                context,
                focus.hovered && enabled
                    ? SettingsColors.surfaceHigh
                    : SettingsColors.surface,
              ),
              borderRadius: const BorderRadius.all(Radius.circular(999)),
              border: Border.all(
                color: focus.focused
                    ? ShellBrandColors.defaultAccent
                    : SettingsColors.outline,
              ),
            ),
            child: Text(
              label,
              style: ShellText.systemBarCaption.copyWith(
                color: enabled
                    ? ShellMediaColors.lightForeground
                    : ShellMediaColors.lightForegroundSecondary.withValues(
                        alpha: 0.4,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Editable bar id with inline validation. Submitting an invalid name shows
/// the error under the field and leaves the settings document untouched.
class _BarRenameField extends StatefulWidget {
  const _BarRenameField({
    required this.fieldKey,
    required this.label,
    required this.renameLabel,
    required this.value,
    required this.onRename,
    super.key,
  });

  final Key fieldKey;
  final String label;
  final String renameLabel;
  final String value;
  final String? Function(String value) onRename;

  @override
  State<_BarRenameField> createState() => _BarRenameFieldState();
}

class _BarRenameFieldState extends State<_BarRenameField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final FocusNode _focus = FocusNode();
  String? _error;

  @override
  void didUpdateWidget(covariant _BarRenameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.value;
      _error = null;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final proposal = _controller.text;
    final error = widget.onRename(proposal);
    if (!mounted) {
      return;
    }
    setState(() {
      _error = error;
      if (error == null) {
        _controller.text = proposal.trim();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: ShellText.systemBarCaption.copyWith(
            color: ShellMediaColors.lightForegroundSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: SettingsGlass.control(
                    context,
                    SettingsColors.surfaceHigh,
                  ),
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                  border: Border.all(
                    color: _error == null
                        ? SettingsColors.outline
                        : ShellTelemetryColors.danger,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: TextField(
                      key: widget.fieldKey,
                      controller: _controller,
                      focusNode: _focus,
                      style: ShellText.systemBarValue,
                      cursorColor: ShellMediaColors.lightForeground,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                      ),
                      onChanged: (_) {
                        if (_error != null) {
                          setState(() => _error = null);
                        }
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _BarActionButton(
              key: ValueKey<String>('bar-rename-apply-${widget.value}'),
              label: widget.renameLabel,
              onPressed: _submit,
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            key: ValueKey<String>('bar-rename-error-${widget.value}'),
            style: ShellText.systemBarCaption.copyWith(
              color: ShellTelemetryColors.danger,
            ),
          ),
        ],
      ],
    );
  }
}

class _OutputRow extends StatelessWidget {
  const _OutputRow({
    required this.output,
    required this.selected,
    required this.locked,
    required this.onToggle,
    super.key,
  });

  final LayerOutput output;
  final bool selected;

  /// Whether this is the last selected visible output: the grammar cannot
  /// express "no outputs", so its toggle stays on and disabled.
  final bool locked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = '${output.name} ${output.modeLabel}';
    return Semantics(
      button: true,
      toggled: selected,
      enabled: !locked,
      label: label,
      hint: locked
          ? l10n.settingsOutputsLastNote
          : l10n.settingsOutputToggleHint,
      onTap: locked ? null : onToggle,
      child: ExcludeSemantics(
        child: SettingsActivatable(
          enabled: !locked,
          onPressed: onToggle,
          builder: (context, focus) => AnimatedContainer(
            duration: Motion.duration(context, Motion.pill),
            curve: Motion.standard,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.all(Radius.circular(10)),
              color: focus.hovered && !locked
                  ? SettingsGlass.control(context, SettingsColors.surfaceHigh)
                  : null,
              border: Border.all(
                color: focus.focused
                    ? ShellBrandColors.defaultAccent
                    : ShellMediaColors.transparentDark,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${output.name}  ${output.modeLabel}',
                    style: ShellText.systemBarValue.copyWith(
                      color: selected
                          ? ShellMediaColors.lightForeground
                          : ShellMediaColors.lightForegroundSecondary,
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected
                        ? ShellBrandColors.defaultAccent
                        : SettingsColors.surfaceHigh,
                    border: Border.all(color: SettingsColors.outline),
                  ),
                  child: const SizedBox.square(dimension: 18),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
