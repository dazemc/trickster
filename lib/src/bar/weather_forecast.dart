import 'dart:async';

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/overlay_panel.dart';
import 'package:trickster/src/bar/weather.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/platform/weather_url.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/weather_bloc.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

const double _panelWidth = 420;

/// The readable summary of one forecast day for screen readers.
String weatherForecastDaySemantics(
  AppLocalizations l10n,
  WeatherForecastDay day,
  WeatherUnits units,
  String locale,
) {
  final high = weatherForecastHighFor(day, units);
  final low = weatherForecastLowFor(day, units);
  return <String>[
    DateFormat.yMMMMEEEEd(locale).format(day.date),
    if (day.condition case final condition? when condition.isNotEmpty)
      condition,
    if (high != null)
      l10n.weatherHigh(weatherTemperatureLabel(l10n, high, units)),
    if (low != null) l10n.weatherLow(weatherTemperatureLabel(l10n, low, units)),
    if (day.chanceOfRain case final rain?) l10n.weatherChanceOfRain(rain),
    if (day.sunrise case final sunrise? when sunrise.isNotEmpty)
      l10n.weatherSunrise(sunrise),
    if (day.sunset case final sunset? when sunset.isNotEmpty)
      l10n.weatherSunset(sunset),
  ].join(' · ');
}

/// The contents of one weather forecast surface: a fullscreen transparent
/// overlay with the forecast panel offset from the strip's inner edge by the
/// strip's thickness. Tapping the empty area or pressing Escape dismisses it.
class WeatherForecastSurface extends StatefulWidget {
  const WeatherForecastSurface({required this.session, super.key});

  final WeatherForecastSession session;

  @override
  State<WeatherForecastSurface> createState() => _WeatherForecastSurfaceState();
}

class _WeatherForecastSurfaceState extends State<WeatherForecastSurface> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'weather-forecast');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _dismiss() =>
      context.read<WeatherForecastBloc>().add(const WeatherForecastDismissed());

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The strip's inner edge at the click's cross position, in output
  /// coordinates; mirrors the calendar's anchor.
  Offset _anchor(Size size) {
    final session = widget.session;
    return switch (session.side) {
      SystemBarSide.top => Offset(session.click.dx, session.thickness),
      SystemBarSide.bottom => Offset(
        session.click.dx,
        size.height - session.thickness,
      ),
      SystemBarSide.left => Offset(session.thickness, session.click.dy),
      SystemBarSide.right => Offset(
        size.width - session.thickness,
        session.click.dy,
      ),
      SystemBarSide.hidden => session.click,
    };
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final size = MediaQuery.sizeOf(context);
    final anchor = _anchor(size);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The empty area is the dismissal target; the panel below absorbs
        // its own taps.
        GestureDetector(behavior: HitTestBehavior.opaque, onTap: _dismiss),
        CustomSingleChildLayout(
          delegate: OverlayPanelLayoutDelegate(
            anchor: anchor,
            side: session.side,
            // Leave a gap the width of the strip so the panel never covers
            // the bar; margin stays 0 so clamping still reaches the output
            // edges.
            margin: 0,
            offset: session.thickness,
          ),
          child: Focus(
            key: const ValueKey<String>('weather-forecast-focus'),
            focusNode: _focusNode,
            onKeyEvent: _handleKeyEvent,
            child: GestureDetector(
              onTap: () {},
              child: _WeatherForecastPanel(
                key: const ValueKey<String>('weather-forecast-panel'),
                accent: session.accent,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WeatherForecastPanel extends StatelessWidget {
  const _WeatherForecastPanel({required this.accent, super.key});

  final WallpaperAccent accent;

  @override
  Widget build(BuildContext context) {
    final units = context.select(
      (SettingsBloc bloc) => bloc.state.weather.units,
    );
    final location = context.select(
      (SettingsBloc bloc) => bloc.state.weather.location,
    );
    final popupOpacity = context.select(
      (SettingsBloc bloc) => bloc.state.appearance.popupOpacity,
    );
    return DecoratedBox(
      decoration: overlayPanelDecoration(
        context,
        accent,
        opacity: popupOpacity,
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: _panelWidth,
          child: BlocBuilder<WeatherBloc, WeatherSample>(
            builder: (context, sample) => _ForecastBody(
              accent: accent,
              sample: sample,
              units: units,
              location: location,
            ),
          ),
        ),
      ),
    );
  }
}

class _ForecastBody extends StatelessWidget {
  const _ForecastBody({
    required this.accent,
    required this.sample,
    required this.units,
    required this.location,
  });

  final WallpaperAccent accent;
  final WeatherSample sample;
  final WeatherUnits units;
  final String? location;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final temperature = weatherTemperatureFor(sample, units);
    final hasCurrent = sample.available && temperature != null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.weatherForecastTitle,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasCurrent)
            _ForecastHeader(
              accent: accent,
              sample: sample,
              temperatureLabel: weatherTemperatureLabel(
                l10n,
                temperature,
                units,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Semantics(
                container: true,
                label: l10n.weatherUnavailable,
                child: ExcludeSemantics(
                  child: Text(
                    l10n.weatherUnavailable,
                    key: const ValueKey<String>('weather-forecast-unavailable'),
                    textAlign: TextAlign.center,
                    style: ShellText.systemBarCaption.copyWith(
                      color: ShellMediaColors.lightForegroundSecondary,
                    ),
                  ),
                ),
              ),
            ),
          if (hasCurrent && sample.forecast.isNotEmpty) ...[
            const SizedBox(height: 8),
            const _ForecastDivider(),
            _ForecastDays(
              days: sample.forecast.take(3).toList(growable: false),
              units: units,
              locale: locale,
            ),
          ],
          const SizedBox(height: 8),
          const _ForecastDivider(),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _ForecastAction(
              key: const ValueKey<String>('weather-forecast-open-wttr'),
              label: l10n.weatherForecastOpenWttr,
              accent: accent,
              onPressed: () => unawaited(launchWeatherPage(location: location)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ForecastDivider extends StatelessWidget {
  const _ForecastDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 1,
      child: ColoredBox(color: ShellMediaColors.glassSurface),
    );
  }
}

class _ForecastHeader extends StatelessWidget {
  const _ForecastHeader({
    required this.accent,
    required this.sample,
    required this.temperatureLabel,
  });

  final WallpaperAccent accent;
  final WeatherSample sample;
  final String temperatureLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final place = sample.location ?? l10n.moduleWeather;
    final condition = sample.condition;
    final summary = <String>[
      place,
      if (condition != null && condition.isNotEmpty) condition,
      temperatureLabel,
    ].join(' · ');
    return Semantics(
      container: true,
      label: summary,
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              weatherCodeIcon(sample.code),
              key: const ValueKey<String>('weather-forecast-current-icon'),
              size: 24,
              color: accent.captionColor(),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: ShellText.systemBarValue.copyWith(fontSize: 15),
                  ),
                  if (condition != null && condition.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        condition,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: ShellText.systemBarCaption.copyWith(
                          color: ShellMediaColors.lightForegroundSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              temperatureLabel,
              style: ShellText.systemBarValue.copyWith(fontSize: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _ForecastDays extends StatelessWidget {
  const _ForecastDays({
    required this.days,
    required this.units,
    required this.locale,
  });

  final List<WeatherForecastDay> days;
  final WeatherUnits units;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var index = 0; index < days.length; index++) {
      if (index > 0) {
        children.add(const _ForecastColumnDivider());
      }
      children.add(
        Expanded(
          child: _ForecastDayColumn(
            day: days[index],
            units: units,
            locale: locale,
          ),
        ),
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _ForecastColumnDivider extends StatelessWidget {
  const _ForecastColumnDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 1,
      child: ColoredBox(color: ShellMediaColors.glassSurface),
    );
  }
}

class _ForecastDayColumn extends StatelessWidget {
  const _ForecastDayColumn({
    required this.day,
    required this.units,
    required this.locale,
  });

  final WeatherForecastDay day;
  final WeatherUnits units;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final high = weatherForecastHighFor(day, units);
    final low = weatherForecastLowFor(day, units);
    final dateKey =
        '${day.date.year}-'
        '${day.date.month.toString().padLeft(2, '0')}-'
        '${day.date.day.toString().padLeft(2, '0')}';
    final condition = day.condition;
    final secondaryStyle = ShellText.systemBarCaption.copyWith(
      color: ShellMediaColors.lightForegroundSecondary,
    );
    final detailStyle = secondaryStyle.copyWith(
      color: ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.8),
    );
    return Semantics(
      container: true,
      label: weatherForecastDaySemantics(l10n, day, units, locale),
      child: ExcludeSemantics(
        child: Padding(
          key: ValueKey<String>('weather-forecast-day-$dateKey'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                DateFormat.MMMEd(locale).format(day.date),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: ShellText.systemBarValue,
              ),
              const SizedBox(height: 6),
              Icon(
                weatherCodeIcon(day.code),
                size: 22,
                color: ShellMediaColors.lightForeground,
              ),
              const SizedBox(height: 6),
              if (high != null || low != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (high != null)
                      Text(
                        l10n.weatherDegrees('${high.round()}'),
                        key: ValueKey<String>(
                          'weather-forecast-high-$dateKey',
                        ),
                        style: ShellText.systemBarValue,
                      ),
                    if (high != null && low != null)
                      Text(' / ', style: secondaryStyle),
                    if (low != null)
                      Text(
                        l10n.weatherDegrees('${low.round()}'),
                        key: ValueKey<String>('weather-forecast-low-$dateKey'),
                        style: ShellText.systemBarValue.copyWith(
                          color: ShellMediaColors.lightForegroundSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              if (condition != null && condition.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    condition,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: secondaryStyle,
                  ),
                ),
              if (day.chanceOfRain case final rain?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    l10n.weatherChanceOfRain(rain),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: detailStyle,
                  ),
                ),
              if (day.sunrise case final sunrise? when sunrise.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    l10n.weatherSunrise(sunrise),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: detailStyle,
                  ),
                ),
              if (day.sunset case final sunset? when sunset.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    l10n.weatherSunset(sunset),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: detailStyle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForecastAction extends StatelessWidget {
  const _ForecastAction({
    required this.label,
    required this.accent,
    required this.onPressed,
    super.key,
  });

  final String label;
  final WallpaperAccent accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Text(
                label,
                style: ShellText.systemBarCaption.copyWith(
                  color: accent.captionColor(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
