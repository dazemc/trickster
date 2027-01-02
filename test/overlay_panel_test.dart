import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/bar/overlay_panel.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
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
  test('default placement keeps the 8 px margin with zero offset', () {
    const delegate = OverlayPanelLayoutDelegate(
      anchor: Offset(400, 32),
      side: SystemBarSide.top,
    );
    final position = delegate.getPositionForChild(
      const Size(800, 600),
      const Size(200, 100),
    );

    expect(delegate.margin, OverlayPanelLayoutDelegate.defaultMargin);
    expect(delegate.offset, 0);
    expect(position, const Offset(300, 40));
  });

  test('offset places the panel away from the strip along every side', () {
    const size = Size(800, 600);
    const child = Size(200, 100);
    Offset position({
      required Offset anchor,
      required SystemBarSide side,
      required double offset,
    }) {
      return OverlayPanelLayoutDelegate(
        anchor: anchor,
        side: side,
        margin: 0,
        offset: offset,
      ).getPositionForChild(size, child);
    }

    // Top strip thickness 34: panel top edge = 2 * 34.
    expect(
      position(
        anchor: const Offset(400, 34),
        side: SystemBarSide.top,
        offset: 34,
      ),
      const Offset(300, 68),
    );
    // Bottom strip thickness 32: panel bottom edge = 600 - 2 * 32.
    expect(
      position(
        anchor: const Offset(400, 568),
        side: SystemBarSide.bottom,
        offset: 32,
      ),
      const Offset(300, 436),
    );
    // Left strip thickness 30: panel left edge = 2 * 30.
    expect(
      position(
        anchor: const Offset(30, 300),
        side: SystemBarSide.left,
        offset: 30,
      ),
      const Offset(60, 250),
    );
    // Right strip thickness 32: panel right edge = 800 - 2 * 32.
    expect(
      position(
        anchor: const Offset(768, 300),
        side: SystemBarSide.right,
        offset: 32,
      ),
      const Offset(536, 250),
    );
  });

  test('offset positions still clamp inside the output with margin', () {
    const size = Size(800, 600);
    const child = Size(200, 100);
    Offset position({
      required Offset anchor,
      required SystemBarSide side,
      required double offset,
      required double margin,
    }) {
      return OverlayPanelLayoutDelegate(
        anchor: anchor,
        side: side,
        margin: margin,
        offset: offset,
      ).getPositionForChild(size, child);
    }

    expect(
      position(
        anchor: const Offset(10, 32),
        side: SystemBarSide.top,
        offset: 32,
        margin: 0,
      ),
      const Offset(0, 64),
    );
    expect(
      position(
        anchor: const Offset(10, 32),
        side: SystemBarSide.top,
        offset: 32,
        margin: 8,
      ),
      const Offset(8, 72),
    );
    expect(
      position(
        anchor: const Offset(790, 568),
        side: SystemBarSide.bottom,
        offset: 32,
        margin: 8,
      ),
      const Offset(592, 428),
    );
  });

  test('shouldRelayout reacts to offset changes', () {
    const base = OverlayPanelLayoutDelegate(
      anchor: Offset.zero,
      side: SystemBarSide.top,
    );

    expect(
      base.shouldRelayout(
        const OverlayPanelLayoutDelegate(
          anchor: Offset.zero,
          side: SystemBarSide.top,
          offset: 32,
        ),
      ),
      isTrue,
    );
    expect(
      base.shouldRelayout(
        const OverlayPanelLayoutDelegate(
          anchor: Offset.zero,
          side: SystemBarSide.top,
        ),
      ),
      isFalse,
    );
  });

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
