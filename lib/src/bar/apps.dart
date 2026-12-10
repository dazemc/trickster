import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart'
    show InkWell, Material, MaterialType, NoSplash, SystemMouseCursors;

import 'package:trickster/src/bar/apps_menu.dart';
import 'package:trickster/src/bar/pill.dart';
import 'package:trickster/src/bar/pill_tooltip.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/app_launcher.dart';
import 'package:trickster/src/services/pip_artwork.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

/// The Apps pill: pinned launchers first, in config order, then every running
/// window whose desktop entry is not represented by a pin. Each icon keeps a
/// fixed cell so live window churn never resizes an icon.
class AppsPill extends StatelessWidget {
  const AppsPill({
    required this.accent,
    required this.apps,
    required this.windows,
    required this.side,
    required this.thickness,
    this.artwork,
    super.key,
  });

  static const double itemWidth = 20;
  static const double crossExtent = 18;
  static const double _iconExtent = 16;

  final WallpaperAccent accent;
  final AppsState apps;
  final WindowsState windows;
  final SystemBarSide side;
  final double thickness;

  /// Artwork cache; null uses the process-wide cache.
  final PipArtworkCache? artwork;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<AppsBloc>();
    final resolved = <String, DesktopApp>{
      for (final app in apps.resolved) app.desktopId: app,
    };
    final runningByPin = <String, WindowInfo>{};
    final openWindows = <WindowInfo>[];
    for (final window in windows.windows) {
      final pin = bloc.pinForWindow(window);
      if (pin == null) {
        openWindows.add(window);
        continue;
      }
      // Prefer the focused window when an app has several open windows.
      final previous = runningByPin[pin.desktopId];
      if (previous == null || (!previous.focused && window.focused)) {
        runningByPin[pin.desktopId] = window;
      }
    }
    if (apps.pins.isEmpty && openWindows.isEmpty) {
      return const SizedBox.shrink();
    }
    final cache = artwork ?? PipArtworkCache.shared;
    final l10n = context.l10n;
    final entries = <Widget>[
      for (final pin in apps.pins)
        _AppCell(
          key: ValueKey<String>('apps-pin-${pin.desktopId}'),
          accent: accent,
          label: runningByPin.containsKey(pin.desktopId)
              ? l10n.appsPinTooltipRunning(pin.name)
              : l10n.appsPinTooltipIdle(pin.name),
          running: runningByPin.containsKey(pin.desktopId),
          icon: _AppIcon(
            path: resolved[pin.desktopId]?.iconPath,
            resolve: () => bloc.iconPathForPin(pin),
            token: 'pin:${pin.desktopId}:${resolved[pin.desktopId]?.iconPath}',
            cache: cache,
            dimension: _iconExtent,
            fallback: _fallbackGlyph(),
          ),
          onTap: () {
            final running = runningByPin[pin.desktopId];
            if (running != null) {
              context.read<WindowsBloc>().add(WindowsFocusRequested(running));
            } else {
              context.read<AppsBloc>().add(AppsLaunchRequested(pin));
            }
          },
          onSecondaryTap: (position) => openAppsMenu(
            context: context,
            target: AppsMenuPinTarget(pin),
            accent: accent,
            click: position,
            side: side,
            thickness: thickness,
          ),
          runningKey: ValueKey<String>('apps-running-${pin.desktopId}'),
        ),
      for (final window in openWindows)
        Builder(
          builder: (context) {
            final desktop = bloc.desktopForWindow(window);
            final workspace = window.workspaceName.isEmpty
                ? window.workspaceId
                : window.workspaceName;
            final title = window.title.isEmpty ? window.appId : window.title;
            return _AppCell(
              key: ValueKey<String>('apps-window-${window.id}'),
              accent: accent,
              label: l10n.appsWindowTooltip(title, workspace),
              icon: _AppIcon(
                path: desktop?.iconPath,
                resolve: () => bloc.iconPathForWindow(window),
                token: 'window:${window.id}:${desktop?.desktopId ?? ''}',
                cache: cache,
                dimension: _iconExtent,
                fallback: _fallbackGlyph(),
              ),
              onTap: () => context.read<WindowsBloc>().add(
                WindowsFocusRequested(window),
              ),
              onSecondaryTap: (position) => openAppsMenu(
                context: context,
                target: AppsMenuWindowTarget(window),
                accent: accent,
                click: position,
                side: side,
                thickness: thickness,
              ),
            );
          },
        ),
    ];
    return SystemBarCard(
      accent: accent,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        width: itemWidth * entries.length,
        height: crossExtent,
        child: Flex(direction: Axis.horizontal, children: entries),
      ),
    );
  }

  Widget _fallbackGlyph() => Icon(
    LucideIcons.appWindow,
    size: 13,
    color: ShellMediaColors.lightForegroundSecondary,
  );
}

class _AppCell extends StatelessWidget {
  const _AppCell({
    required this.accent,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.onSecondaryTap,
    this.running = false,
    this.runningKey,
    super.key,
  });

  final WallpaperAccent accent;
  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTap;
  final bool running;
  final Key? runningKey;

  @override
  Widget build(BuildContext context) {
    return PillTooltip(
      accent: accent,
      label: label,
      child: Semantics(
        button: true,
        label: label,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: const BorderRadius.all(Radius.circular(999)),
              mouseCursor: SystemMouseCursors.click,
              splashFactory: NoSplash.splashFactory,
              overlayColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.focused)) {
                  return accent.color.withValues(alpha: 0.12);
                }
                if (states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.pressed)) {
                  return accent.color.withValues(alpha: 0.08);
                }
                return ShellMediaColors.transparentDark;
              }),
              onTap: onTap,
              onSecondaryTapUp: (details) =>
                  onSecondaryTap(details.globalPosition),
              child: SizedBox(
                width: AppsPill.itemWidth,
                height: AppsPill.crossExtent,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    icon,
                    if (running)
                      Positioned(
                        key: runningKey,
                        right: 3,
                        bottom: 2,
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent.color,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loads the resolved desktop icon through [PipArtworkCache], resolving the
/// path on demand for windows whose app was never pinned. The fallback glyph
/// paints until the file lands and whenever it fails.
class _AppIcon extends StatefulWidget {
  const _AppIcon({
    required this.path,
    required this.resolve,
    required this.token,
    required this.cache,
    required this.dimension,
    required this.fallback,
  });

  final String? path;
  final Future<String?> Function() resolve;

  /// Identity for re-resolution: a window's app match or a pin's artwork
  /// path changes; a rebuild with the same identity reuses the loaded image.
  final String token;
  final PipArtworkCache cache;
  final double dimension;
  final Widget fallback;

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  PipArtwork? _artwork;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant _AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token || oldWidget.path != widget.path) {
      _artwork = null;
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final generation = ++_generation;
    var path = widget.path;
    if (path == null) {
      try {
        path = await widget.resolve();
      } on Object {
        path = null;
      }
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
      return widget.fallback;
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
