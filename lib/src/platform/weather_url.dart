import 'dart:io';

/// Starts one detached process; true when the executable ran.
typedef WeatherUrlStarter = Future<bool> Function(
  String executable,
  List<String> arguments,
);

/// Builds the human-facing wttr.in page for [location], or the auto-location
/// root when no city override is configured.
Uri weatherPageUri(String? location) {
  final trimmed = location?.trim() ?? '';
  final query = trimmed.isEmpty ? '' : Uri.encodeComponent(trimmed);
  return Uri.parse('https://wttr.in/$query');
}

/// Opens the wttr.in forecast page in the user's browser through `xdg-open`.
Future<bool> launchWeatherPage({
  String? location,
  WeatherUrlStarter? start,
}) async {
  final launcher = start ?? _startDetached;
  return launcher('xdg-open', <String>[weatherPageUri(location).toString()]);
}

Future<bool> _startDetached(String executable, List<String> arguments) async {
  try {
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
    return true;
  } on Object {
    // Missing binary or no display: the click is a harmless no-op.
    return false;
  }
}
