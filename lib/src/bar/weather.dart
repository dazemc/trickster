import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:trickster/l10n/generated/app_localizations.dart';
import 'package:trickster/src/bar/metric_icons.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/bar/stable_width.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/weather.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

/// The selected temperature scale's reading, or null when wttr.in did not
/// provide it.
double? weatherTemperatureFor(WeatherSample sample, WeatherUnits units) {
  return units == WeatherUnits.celsius ? sample.celsius : sample.fahrenheit;
}

/// The selected scale's feels-like reading.
double? weatherFeelsLikeFor(WeatherSample sample, WeatherUnits units) {
  return units == WeatherUnits.celsius
      ? sample.feelsLikeCelsius
      : sample.feelsLikeFahrenheit;
}

/// The selected scale's forecast high for one day.
double? weatherForecastHighFor(WeatherForecastDay day, WeatherUnits units) {
  return units == WeatherUnits.celsius ? day.maxCelsius : day.maxFahrenheit;
}

/// The selected scale's forecast low for one day.
double? weatherForecastLowFor(WeatherForecastDay day, WeatherUnits units) {
  return units == WeatherUnits.celsius ? day.minCelsius : day.minFahrenheit;
}

/// Full temperature with its unit, used by the tooltip and semantics.
String weatherTemperatureLabel(
  AppLocalizations l10n,
  double value,
  WeatherUnits units,
) {
  final rounded = '${value.round()}';
  return units == WeatherUnits.celsius
      ? l10n.temperatureCelsius(rounded)
      : l10n.temperatureFahrenheit(rounded);
}

/// The hover label: resolved place, condition, temperature, feels-like,
/// humidity, and wind. Missing fields are omitted, never synthesized.
String weatherTooltipLabel(
  AppLocalizations l10n,
  WeatherSample sample,
  WeatherUnits units,
) {
  final parts = <String>[
    if (sample.location case final location? when location.isNotEmpty) location,
    if (sample.condition case final condition? when condition.isNotEmpty)
      condition,
    if (weatherTemperatureFor(sample, units) case final temperature?)
      weatherTemperatureLabel(l10n, temperature, units),
    if (weatherFeelsLikeFor(sample, units) case final feels?)
      l10n.weatherFeelsLike(weatherTemperatureLabel(l10n, feels, units)),
    if (sample.humidity case final humidity?) l10n.weatherHumidity(humidity),
  ];
  final speed = units == WeatherUnits.celsius
      ? sample.windKmph
      : sample.windMph;
  if (speed != null) {
    final rounded = '${speed.round()}';
    final formatted = units == WeatherUnits.celsius
        ? l10n.weatherKmph(rounded)
        : l10n.weatherMph(rounded);
    final direction = sample.windDirection;
    parts.add(
      direction != null && direction.isNotEmpty
          ? l10n.weatherWindDirection(formatted, direction)
          : l10n.weatherWind(formatted),
    );
  }
  return parts.isEmpty ? l10n.moduleWeather : parts.join(' · ');
}

/// The weather pill: a condition glyph and the selected scale's rounded
/// temperature (`12°`; the unit lives in the tooltip and semantics). The pill
/// hides whenever the sample is unavailable or the selected temperature is
/// missing. Tapping invokes [onPressed] (the strip opens the forecast panel).
class WeatherPill extends StatelessWidget {
  const WeatherPill({
    required this.accent,
    required this.sample,
    required this.units,
    this.vertical = false,
    this.onPressed,
    super.key,
  });

  static const Key conditionIconKey = ValueKey<String>('weather-condition');

  final WallpaperAccent accent;
  final WeatherSample sample;
  final WeatherUnits units;
  final bool vertical;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final temperature = weatherTemperatureFor(sample, units);
    if (!sample.available || temperature == null) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final captionColor = accent.captionColor();
    final valueStyle = withTabularFigures(ShellText.systemBarValue);
    final unitStyle = withTabularFigures(
      ShellText.systemBarCaption.copyWith(color: captionColor),
    );
    // The degree sign shares the caption tint; `-99` and `100` bound any
    // reading the compact pill can paint so live data never resizes it.
    double readingWidth(String digits) => measureSpanWidth(
      context,
      TextSpan(
        text: digits,
        style: valueStyle,
        children: [TextSpan(text: '°', style: unitStyle)],
      ),
    );
    final width = math.max(readingWidth('-99'), readingWidth('100'));
    final reading = temperature.round();
    final temperatureText = SizedBox(
      width: width,
      child: Text.rich(
        TextSpan(
          text: '$reading',
          style: valueStyle,
          children: [TextSpan(text: '°', style: unitStyle)],
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
    final icon = metricGlyph(
      weatherCodeIcon(sample.code),
      key: conditionIconKey,
      color: captionColor,
    );
    final content = vertical
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [icon, const SizedBox(height: 2), temperatureText],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [icon, const SizedBox(width: 6), temperatureText],
          );
    final tooltip = weatherTooltipLabel(l10n, sample, units);
    final Widget card;
    if (onPressed == null) {
      card = SystemBarCard(
        accent: accent,
        child: Semantics(
          label: tooltip,
          child: ExcludeSemantics(child: content),
        ),
      );
    } else {
      card = TricksterActionCard(
        accent: accent,
        label: l10n.weatherPill(l10n.weatherDegrees('$reading')),
        hint: l10n.weatherHint,
        onPressed: onPressed!,
        child: content,
      );
    }
    return PillTooltip(accent: accent, label: tooltip, child: card);
  }
}
