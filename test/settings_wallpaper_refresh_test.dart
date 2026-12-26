import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/settings/app.dart';
import 'package:trickster/src/settings/bloc.dart';
import 'package:trickster/src/state/wallpaper_accent.dart';

void main() {
  const custom = BarSettings(revision: 1);
  const wallpaper = BarSettings(
    revision: 1,
    accentSource: AccentSource.wallpaper,
  );

  test('a source transition enables or disables the sampler', () {
    final enable = wallpaperAccentEventFor(
      const SettingsAppState(settings: custom),
      const SettingsAppState(settings: wallpaper),
    );
    expect(enable, isA<WallpaperAccentEnabled>());
    expect((enable! as WallpaperAccentEnabled).enabled, isTrue);

    final disable = wallpaperAccentEventFor(
      const SettingsAppState(settings: wallpaper),
      const SettingsAppState(settings: custom),
    );
    expect(disable, isA<WallpaperAccentEnabled>());
    expect((disable! as WallpaperAccentEnabled).enabled, isFalse);
  });

  test('a wallpaper save revision refreshes without a new enable', () {
    final refresh = wallpaperAccentEventFor(
      const SettingsAppState(settings: wallpaper),
      const SettingsAppState(
        settings: BarSettings(
          revision: 2,
          accentSource: AccentSource.wallpaper,
        ),
      ),
    );
    expect(refresh, isA<WallpaperAccentRefreshRequested>());
  });

  test('preview and busy emissions do not refresh', () {
    final state = SettingsAppState(settings: wallpaper);
    expect(wallpaperAccentEventFor(state, state.copyWith(busy: true)), isNull);
    expect(
      wallpaperAccentEventFor(
        state,
        state.copyWith(
          settings: wallpaper.copyWith(accent: const Color(0xFF000001)),
        ),
      ),
      isNull,
    );
  });

  test('a custom-source revision change does not refresh', () {
    expect(
      wallpaperAccentEventFor(
        const SettingsAppState(settings: custom),
        const SettingsAppState(settings: BarSettings(revision: 2)),
      ),
      isNull,
    );
  });

  test('an accent image change resamples and carries the path', () {
    const withImage = BarSettings(
      revision: 1,
      accentSource: AccentSource.wallpaper,
      appearance: AppearanceOptions(accentImage: '/tmp/accent.gif'),
    );
    final preview = wallpaperAccentEventFor(
      const SettingsAppState(settings: wallpaper),
      const SettingsAppState(settings: withImage),
    );
    expect(preview, isA<WallpaperAccentEnabled>());
    final previewEvent = preview! as WallpaperAccentEnabled;
    expect(previewEvent.enabled, isTrue);
    expect(previewEvent.accentImage, '/tmp/accent.gif');

    final cleared = wallpaperAccentEventFor(
      const SettingsAppState(settings: withImage),
      const SettingsAppState(
        settings: BarSettings(
          revision: 2,
          accentSource: AccentSource.wallpaper,
        ),
      ),
    );
    expect(cleared, isA<WallpaperAccentEnabled>());
    expect((cleared! as WallpaperAccentEnabled).accentImage, isNull);

    final enabled = wallpaperAccentEventFor(
      const SettingsAppState(settings: custom),
      const SettingsAppState(settings: withImage),
    );
    expect(enabled, isA<WallpaperAccentEnabled>());
    expect((enabled! as WallpaperAccentEnabled).accentImage, '/tmp/accent.gif');
  });

  test('an accent image change while custom stays idle', () {
    expect(
      wallpaperAccentEventFor(
        const SettingsAppState(settings: custom),
        const SettingsAppState(
          settings: BarSettings(
            revision: 2,
            appearance: AppearanceOptions(accentImage: '/tmp/accent.gif'),
          ),
        ),
      ),
      isNull,
    );
  });
}
