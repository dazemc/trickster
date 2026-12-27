import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:trickster/src/bar/workspaces.dart';
import 'package:trickster/src/config/settings.dart' show PipStyle;
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/pip_artwork.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

import 'support/strip_harness.dart';

/// Serves one canned artwork to every load.
class _FakeArtworkCache extends PipArtworkCache {
  _FakeArtworkCache(this.image, {this.vector = true});

  final ui.Image? image;
  final bool vector;
  final List<String> paths = <String>[];

  @override
  Future<PipArtwork?> load(String path) async {
    paths.add(path);
    return image == null ? null : PipArtwork(image: image!, vector: vector);
  }
}

const _accent = WallpaperAccent(Color(0xffd0bcff));

const _three = [
  Workspace(id: '1', name: '1'),
  Workspace(id: '2', name: 'web'),
  Workspace(id: '3', name: '3'),
];

List<Workspace> _focused(String id) => [
  for (final workspace in _three)
    Workspace(
      id: workspace.id,
      name: workspace.name,
      focused: workspace.id == id,
    ),
];

Future<void> _pump(
  WidgetTester tester,
  List<Workspace> workspaces, {
  bool horizontal = true,
  bool reduceMotion = false,
  PipStyle style = PipStyle.number,
  String? imageSource,
  Map<String, String> imageByWorkspace = const {},
  bool tintSvg = false,
  PipArtworkCache? artwork,
  ValueChanged<Workspace>? onPressed,
}) {
  return tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: withOverlayBlocs(
        TricksterLocalizationScope(
          child: Center(
            child: WorkspacesPill(
              accent: _accent,
              workspaces: workspaces,
              horizontal: horizontal,
              style: style,
              imageSource: imageSource,
              imageByWorkspace: imageByWorkspace,
              tintSvg: tintSvg,
              artwork: artwork,
              onPressed: onPressed,
            ),
          ),
        ),
      ),
    ),
  );
}

Alignment _alignment(WidgetTester tester) =>
    tester.widget<AnimatedAlign>(find.byKey(WorkspacesPill.lensKey)).alignment
        as Alignment;

/// Three pips with the given occupied set; the focused one may be empty.
List<Workspace> _rail({
  required String focused,
  Set<String> occupied = const {'1', '2', '3'},
}) => [
  for (final workspace in _three)
    Workspace(
      id: workspace.id,
      name: workspace.name,
      focused: workspace.id == focused,
      occupied: occupied.contains(workspace.id),
    ),
];

/// One wheel notch (mouse or touchpad) over the rail's center.
Future<void> _scroll(WidgetTester tester, Offset delta) async {
  final pointer = TestPointer(1, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(pointer.hover(tester.getCenter(_pill)));
  await tester.sendEventToBinding(pointer.scroll(delta));
  await tester.pump();
}

Finder get _pill => find.byType(WorkspacesPill);

void main() {
  testWidgets('rail prints one label per workspace', (tester) async {
    await _pump(tester, _focused('2'));
    expect(find.byIcon(LucideIcons.layers), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('web'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('lens aligns with the focused id', (tester) async {
    await _pump(tester, _focused('1'));
    expect(_alignment(tester), Alignment.centerLeft);
    await _pump(tester, _focused('2'));
    expect(_alignment(tester), Alignment.center);
    await _pump(tester, _focused('3'));
    expect(_alignment(tester), Alignment.centerRight);
  });

  testWidgets('lens follows the bar axis', (tester) async {
    await _pump(tester, _focused('3'), horizontal: false);
    expect(_alignment(tester), Alignment.bottomCenter);
  });

  testWidgets('reduced motion zeroes the rail animations', (tester) async {
    await _pump(tester, const [
      Workspace(id: '1', name: '1'),
      Workspace(id: '2', name: '2', focused: true),
    ], reduceMotion: true);
    final lens = tester.widget<AnimatedAlign>(
      find.byKey(WorkspacesPill.lensKey),
    );
    expect(lens.duration, Duration.zero);
    final pip = tester.widget<AnimatedDefaultTextStyle>(
      find
          .descendant(
            of: find.byKey(const ValueKey<String>('workspace-pip-1')),
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .last,
    );
    expect(pip.duration, Duration.zero);
  });

  testWidgets('each pip fires the callback with its own workspace', (
    tester,
  ) async {
    final pressed = <Workspace>[];
    await _pump(tester, _focused('2'), onPressed: pressed.add);
    await tester.tap(find.byKey(const ValueKey<String>('workspace-pip-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('workspace-pip-3')));
    await tester.pump();
    expect(pressed, [_three[0], _three[2]]);
  });

  testWidgets('wheel down selects the next occupied workspace', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, ['2']);
  });

  testWidgets('wheel up selects the previous occupied workspace', (
    tester,
  ) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '3'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, ['2']);
  });

  testWidgets('wheel wraps past both ends', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '3'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, ['1']);

    pressed.clear();
    await _pump(
      tester,
      _rail(focused: '1'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, ['3']);
  });

  testWidgets('wheel skips empty pips in rail order', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1', occupied: {'1', '3'}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, ['3']);

    pressed.clear();
    await _pump(
      tester,
      _rail(focused: '3', occupied: {'1', '3'}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, ['1']);
  });

  testWidgets('an empty focused workspace anchors both scroll directions', (
    tester,
  ) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '2', occupied: {'1', '3'}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, ['3', '1']);

    pressed.clear();
    await _pump(
      tester,
      _rail(focused: '3', occupied: {'1', '2'}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, ['1', '2']);
  });

  testWidgets('a rail with fewer than two occupied workspaces consumes the '
      'scroll', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1', occupied: {'1'}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    await _scroll(tester, const Offset(0, -20));
    expect(pressed, isEmpty);

    await _pump(
      tester,
      _rail(focused: '1', occupied: const {}),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, isEmpty);
  });

  testWidgets('horizontal-only scroll is ignored', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(40, 0));
    expect(pressed, isEmpty);
  });

  testWidgets('the vertical rail scrolls the same way', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1'),
      horizontal: false,
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, ['2']);
  });

  testWidgets('scroll fires once and leaves clicks intact', (tester) async {
    final pressed = <String>[];
    await _pump(
      tester,
      _rail(focused: '1'),
      onPressed: (workspace) => pressed.add(workspace.id),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(pressed, ['2']);

    await tester.tap(find.byKey(const ValueKey<String>('workspace-pip-3')));
    await tester.pump();
    expect(pressed, ['2', '3']);
  });

  testWidgets('the rail claims the scroll from a parent handler', (
    tester,
  ) async {
    final parentHandled = <PointerScrollEvent>[];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: withOverlayBlocs(
          TricksterLocalizationScope(
            child: Center(
              child: Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (_) => parentHandled.add(event),
                    );
                  }
                },
                child: WorkspacesPill(
                  accent: _accent,
                  workspaces: _rail(focused: '1'),
                  horizontal: true,
                  onPressed: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _scroll(tester, const Offset(0, 20));
    expect(parentHandled, isEmpty);
  });

  testWidgets('pip semantics announce name, state, and selection', (
    tester,
  ) async {
    await _pump(tester, _focused('2'), onPressed: (_) {});
    expect(
      find.bySemanticsLabel('Workspace web, empty, active'),
      findsOneWidget,
    );
  });

  testWidgets('pip labels style active, occupied, and empty states', (
    tester,
  ) async {
    await _pump(tester, const [
      Workspace(id: '1', name: '1'),
      Workspace(id: '2', name: '2', occupied: true),
      Workspace(id: '3', name: '3', focused: true),
    ]);
    final empty = _pipStyle(tester, '1');
    final occupied = _pipStyle(tester, '2');
    final active = _pipStyle(tester, '3');
    expect(
      empty.color,
      ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.3),
    );
    expect(occupied.color, ShellMediaColors.lightForeground);
    expect(active.color, _accent.color);
    expect(active.fontSize, ShellText.systemBarValue.fontSize! + 1);
    expect(empty.fontSize, ShellText.systemBarCaption.fontSize! + 2);
  });

  testWidgets('active lens deforms on switch and settles', (tester) async {
    await _pump(tester, _focused('1'));
    await _pump(tester, _focused('2'));
    await tester.pump();
    final scales = <double>[];
    for (var step = 0; step < 50; step++) {
      await tester.pump(const Duration(milliseconds: 8));
      scales.add(_lensScale(tester).$1);
    }
    expect(scales.reduce((a, b) => a > b ? a : b), closeTo(1.34, 0.02));
    expect(scales.reduce((a, b) => a < b ? a : b), closeTo(0.94, 0.02));
    expect(scales.last, closeTo(1.0, 0.001));
  });

  testWidgets('vertical lens trades the deformation axes', (tester) async {
    await _pump(tester, _focused('1'), horizontal: false);
    await _pump(tester, _focused('3'), horizontal: false);
    await tester.pump();
    var peak = (scaleX: 1.0, scaleY: 1.0);
    for (var step = 0; step < 50; step++) {
      await tester.pump(const Duration(milliseconds: 8));
      final (scaleX, scaleY) = _lensScale(tester);
      if (scaleY > peak.scaleY) {
        peak = (scaleX: scaleX, scaleY: scaleY);
      }
    }
    expect(peak.scaleY, closeTo(1.34, 0.02));
    expect(peak.scaleX, closeTo(1 - 0.34 * 0.34, 0.02));
  });

  testWidgets(
    'dot style paints one tinted dot per workspace and keeps the lens',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _focused('2'), style: PipStyle.dot);

      // No name glyphs, one dot per workspace.
      expect(find.text('1'), findsNothing);
      expect(find.text('web'), findsNothing);
      for (final id in ['1', '2', '3']) {
        expect(
          find.byKey(ValueKey<String>('workspace-dot-$id')),
          findsOneWidget,
        );
      }
      // The focused dot wears the accent; the rest keep the label tints.
      expect(_dotColor(tester, '2'), _accent.color);
      expect(
        _dotColor(tester, '1'),
        ShellMediaColors.lightForegroundSecondary.withValues(alpha: 0.3),
      );
      // The active lens and the labels survive the style change.
      expect(find.byKey(WorkspacesPill.lensKey), findsOneWidget);
      final semantics = tester.widget<Semantics>(
        find
            .descendant(
              of: find.byKey(const ValueKey<String>('workspace-pip-2')),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(semantics.properties.label, 'Workspace web, empty, active');
      handle.dispose();
    },
  );

  testWidgets('roman style paints numerals and falls back to names', (
    tester,
  ) async {
    await _pump(tester, _focused('3'), style: PipStyle.roman);

    expect(find.text('I'), findsOneWidget);
    expect(find.text('III'), findsOneWidget);
    // A named workspace has no numeral and stays as it is.
    expect(find.text('web'), findsOneWidget);
    expect(find.text('3'), findsNothing);
  });

  testWidgets('long roman numerals share one uniform scale', (tester) async {
    await _pump(tester, const [
      Workspace(id: '1', name: '1', focused: true),
      Workspace(id: '8', name: '8'),
    ], style: PipStyle.roman);
    expect(find.text('I'), findsOneWidget);
    expect(find.text('VIII'), findsOneWidget);

    double scaleOf(String id) {
      final transform = tester.widget<Transform>(
        find
            .descendant(
              of: find.byKey(ValueKey<String>('workspace-pip-$id')),
              matching: find.byType(Transform),
            )
            .first,
      );
      return transform.transform.entry(0, 0);
    }

    // Both pips paint at the same, shrunk scale: the wide numeral fits and
    // the narrow one is not left visibly larger.
    expect(scaleOf('1'), scaleOf('8'));
    expect(scaleOf('1'), lessThan(1));
  });

  testWidgets('image style keeps its own colors and fades empty pips', (
    tester,
  ) async {
    final image = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4),
    ))!;
    addTearDown(image.dispose);
    await _pump(
      tester,
      _focused('2'),
      style: PipStyle.image,
      imageSource: '/tmp/pip.png',
      artwork: _FakeArtworkCache(image, vector: false),
    );
    await tester.pump();

    expect(find.text('web'), findsNothing);
    // Every pip draws the browsed artwork untouched.
    expect(find.byType(RawImage), findsNWidgets(3));
    expect(find.byType(ColorFiltered), findsNothing);

    double opacityOf(String id) => tester
        .widget<Opacity>(
          find.descendant(
            of: find.byKey(ValueKey<String>('workspace-pip-$id')),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    // Focused at full strength, empty pip faded behind the lens.
    expect(opacityOf('2'), 1.0);
    expect(opacityOf('1'), 0.35);
  });

  testWidgets('svg artwork recolors to the accent when asked', (tester) async {
    final image = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4),
    ))!;
    addTearDown(image.dispose);
    await _pump(
      tester,
      _focused('2'),
      style: PipStyle.image,
      imageSource: '/tmp/pip.svg',
      tintSvg: true,
      artwork: _FakeArtworkCache(image, vector: true),
    );
    await tester.pump();

    final filtered = tester.widget<ColorFiltered>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('workspace-pip-2')),
        matching: find.byType(ColorFiltered),
      ),
    );
    expect(
      filtered.colorFilter,
      ColorFilter.mode(_accent.color, BlendMode.srcIn),
    );
  });

  testWidgets('per-workspace mappings override the shared image', (
    tester,
  ) async {
    final image = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4),
    ))!;
    addTearDown(image.dispose);
    final cache = _FakeArtworkCache(image, vector: false);
    await _pump(
      tester,
      _focused('2'),
      style: PipStyle.image,
      imageSource: '/tmp/shared.png',
      imageByWorkspace: const {'web': '/tmp/web.png'},
      artwork: cache,
    );
    await tester.pump();

    // The mapped workspace asks for its own file; the others share.
    expect(cache.paths, contains('/tmp/web.png'));
    expect(
      cache.paths.where((path) => path == '/tmp/shared.png'),
      hasLength(2),
    );
  });

  testWidgets('raster artwork ignores the svg recolor', (tester) async {
    final image = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4),
    ))!;
    addTearDown(image.dispose);
    await _pump(
      tester,
      _focused('2'),
      style: PipStyle.image,
      imageSource: '/tmp/pip.png',
      tintSvg: true,
      artwork: _FakeArtworkCache(image, vector: false),
    );
    await tester.pump();

    expect(find.byType(ColorFiltered), findsNothing);
  });

  testWidgets('image style falls back to numbers while unloaded or failed', (
    tester,
  ) async {
    await _pump(
      tester,
      _focused('2'),
      style: PipStyle.image,
      imageSource: '/tmp/pip.png',
      artwork: _FakeArtworkCache(null),
    );
    await tester.pump();

    expect(find.byType(RawImage), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('web'), findsOneWidget);
  });

  test('roman numerals cover the compact range', () {
    expect(romanNumeral(1), 'I');
    expect(romanNumeral(4), 'IV');
    expect(romanNumeral(9), 'IX');
    expect(romanNumeral(40), 'XL');
    expect(romanNumeral(444), 'CDXLIV');
    expect(romanNumeral(3999), 'MMMCMXCIX');
    expect(romanNumeral(0), isNull);
    expect(romanNumeral(4000), isNull);
    expect(pipLabel('7', PipStyle.roman), 'VII');
    expect(pipLabel('web', PipStyle.roman), 'web');
    expect(pipLabel('7', PipStyle.number), '7');
  });

  testWidgets('reduced motion keeps the lens at rest', (tester) async {
    await _pump(tester, _focused('1'), reduceMotion: true);
    await _pump(tester, _focused('2'), reduceMotion: true);
    for (var step = 0; step < 50; step++) {
      await tester.pump(const Duration(milliseconds: 8));
      expect(_lensScale(tester).$1, 1);
    }
  });

  testWidgets('active lens uses the ported dark fill', (tester) async {
    await _pump(tester, _focused('2'));
    final lens = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byKey(WorkspacesPill.lensKey),
        matching: find.byType(DecoratedBox),
      ),
    );
    final decoration = lens.decoration as BoxDecoration;
    expect(decoration.color, ShellMediaColors.darkness.withValues(alpha: 0.36));
  });
}

(double, double) _lensScale(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.descendant(
      of: find.byKey(WorkspacesPill.lensKey),
      matching: find.byType(Transform),
    ),
  );
  return (transform.transform.entry(0, 0), transform.transform.entry(1, 1));
}

TextStyle _pipStyle(WidgetTester tester, String id) {
  final pip = tester.widget<AnimatedDefaultTextStyle>(
    find
        .descendant(
          of: find.byKey(ValueKey<String>('workspace-pip-$id')),
          matching: find.byType(AnimatedDefaultTextStyle),
        )
        .last,
  );
  return pip.style;
}

Color _dotColor(WidgetTester tester, String id) {
  final dot = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey<String>('workspace-dot-$id')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (dot.decoration! as BoxDecoration).color!;
}
