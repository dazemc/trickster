import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/overlay_panel.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));

Future<BoxDecoration> _decoration(
  WidgetTester tester, {
  required bool hostBlur,
  required bool documentBlur,
  required double opacity,
}) async {
  late BoxDecoration decoration;
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => SettingsBloc(
            BarSettings(appearance: AppearanceOptions(blur: documentBlur)),
          ),
        ),
        BlocProvider(
          create: (_) =>
              CapabilitiesBloc(initial: Capabilities(blur: hostBlur)),
        ),
      ],
      child: Builder(
        builder: (context) {
          decoration = overlayPanelDecoration(
            context,
            _accent,
            opacity: opacity,
          );
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return decoration;
}

void main() {
  testWidgets('glass gradient alpha scales with opacity and clamps', (
    tester,
  ) async {
    final full = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 1,
    );
    expect(full.color, isNull);
    final fullGradient = full.gradient! as LinearGradient;
    expect(fullGradient.colors[0].a, closeTo(0.30, 1e-3));
    expect(fullGradient.colors[1].a, closeTo(0.26, 1e-3));

    final half = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 0.5,
    );
    final halfGradient = half.gradient! as LinearGradient;
    expect(halfGradient.colors[0].a, closeTo(0.15, 1e-3));
    expect(halfGradient.colors[1].a, closeTo(0.13, 1e-3));
    expect(half.border, full.border);
    expect(half.borderRadius, full.borderRadius);
    expect(half.boxShadow, full.boxShadow);

    final hidden = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 0,
    );
    final hiddenGradient = hidden.gradient! as LinearGradient;
    expect(hiddenGradient.colors[0].a, 0);
    expect(hiddenGradient.colors[1].a, 0);

    final over = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 2,
    );
    expect((over.gradient! as LinearGradient).colors[0].a, closeTo(0.30, 1e-3));

    final under = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: -1,
    );
    expect((under.gradient! as LinearGradient).colors[0].a, 0);
  });

  testWidgets('opaque fallback alpha scales with opacity and clamps', (
    tester,
  ) async {
    final full = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: false,
      opacity: 1,
    );
    expect(full.color, _accent.cardFill());
    expect(full.gradient, isNull);
    expect(full.color!.a, 1);

    final half = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: false,
      opacity: 0.5,
    );
    expect(half.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(half.gradient, isNull);

    final hidden = await _decoration(
      tester,
      hostBlur: false,
      documentBlur: true,
      opacity: 0,
    );
    expect(hidden.color!.a, 0);
    expect(hidden.gradient, isNull);

    final over = await _decoration(
      tester,
      hostBlur: false,
      documentBlur: true,
      opacity: 2,
    );
    expect(over.color, _accent.cardFill());
    expect(over.border!.top.color, ShellMediaColors.glassSurface);
  });
}
