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
  double? opacity,
}) async {
  late BoxDecoration decoration;
  // Dispose the previous providers so each call builds fresh bloc state.
  await tester.pumpWidget(const SizedBox.shrink());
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
          decoration = opacity == null
              ? overlayPanelDecoration(context, _accent)
              : overlayPanelDecoration(context, _accent, opacity: opacity);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return decoration;
}

void main() {
  testWidgets('explicit opacity scales the accent fill alpha and clamps', (
    tester,
  ) async {
    final full = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 1,
    );
    expect(full.color, _accent.cardFill());
    expect(full.color!.a, 1);
    expect(full.gradient, isNull);

    final half = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 0.5,
    );
    expect(half.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(half.color!.a, closeTo(0.5, 1e-3));
    expect(half.gradient, isNull);
    expect(half.border, full.border);
    expect(half.borderRadius, full.borderRadius);
    expect(half.boxShadow, full.boxShadow);

    final hidden = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 0,
    );
    expect(hidden.color!.a, 0);
    expect(hidden.gradient, isNull);

    final over = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 2,
    );
    expect(over.color, _accent.cardFill());
    expect(over.color!.a, 1);
    expect(over.gradient, isNull);

    final under = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: -1,
    );
    expect(under.color!.a, 0);
    expect(under.gradient, isNull);
  });

  testWidgets('explicit opacity ignores blur state', (tester) async {
    final noBlur = await _decoration(
      tester,
      hostBlur: false,
      documentBlur: false,
      opacity: 0.5,
    );
    expect(noBlur.color, _accent.cardFill().withValues(alpha: 0.5));
    expect(noBlur.gradient, isNull);
  });

  testWidgets('null opacity keeps the glass gradient and opaque fallback', (
    tester,
  ) async {
    final glass = await _decoration(tester, hostBlur: true, documentBlur: true);
    expect(glass.color, isNull);
    final gradient = glass.gradient! as LinearGradient;
    expect(gradient.colors[0].a, closeTo(0.30, 1e-3));
    expect(gradient.colors[1].a, closeTo(0.26, 1e-3));

    final full = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: true,
      opacity: 1,
    );
    expect(full.border, glass.border);
    expect(full.borderRadius, glass.borderRadius);
    expect(full.boxShadow, glass.boxShadow);

    final noDocumentBlur = await _decoration(
      tester,
      hostBlur: true,
      documentBlur: false,
    );
    expect(noDocumentBlur.color, _accent.cardFill());
    expect(noDocumentBlur.gradient, isNull);

    final noHostBlur = await _decoration(
      tester,
      hostBlur: false,
      documentBlur: true,
    );
    expect(noHostBlur.color, _accent.cardFill());
    expect(noHostBlur.gradient, isNull);
    expect(noHostBlur.border!.top.color, ShellMediaColors.glassSurface);
  });
}
