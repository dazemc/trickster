import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart'
    show
        ButtonStyle,
        MenuAnchor,
        MenuController,
        MenuItemButton,
        MenuStyle,
        RoundedRectangleBorder,
        SubmenuButton,
        WidgetStatePropertyAll;

import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/locale.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_bloc.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/settings_bloc.dart';
import 'package:trickster/src/state/windows_bloc.dart';
import 'package:trickster/src/state/workspaces_bloc.dart';
import 'package:trickster/src/theme/accent.dart';
import 'package:trickster/src/theme/tokens.dart';

/// The contents of one apps menu surface: a fullscreen transparent overlay
/// with a small glass panel anchored at the strip's inner edge. Material's
/// tap-region dismissal covers the whole output because the surface does.
class AppsMenuSurface extends StatefulWidget {
  const AppsMenuSurface({required this.session, super.key});

  final AppsMenuSession session;

  @override
  State<AppsMenuSurface> createState() => _AppsMenuSurfaceState();
}

class _AppsMenuSurfaceState extends State<AppsMenuSurface> {
  final MenuController _menuController = MenuController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'apps-menu');
  var _selected = false;

  @override
  void initState() {
    super.initState();
    // The anchor needs one layout pass before the panel can be positioned.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _menuController.open(position: Offset.zero);
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _dismiss() =>
      context.read<AppsMenuBloc>().add(const AppsMenuDismissed());

  /// Runs [action] before asking the bloc to close the surface, so the
  /// selection cannot be lost to an unmounted widget.
  void _select(VoidCallback action) {
    if (_selected) {
      return;
    }
    _selected = true;
    action();
    _dismiss();
  }

  /// The strip's inner edge at the click's cross position, in output
  /// coordinates; mirrors the bar and tray menus.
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
    final anchor = _anchor(MediaQuery.sizeOf(context));
    // Opaque so presses in the empty area reach the tap-region surface and
    // dismiss the panel.
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: anchor.dx,
            top: anchor.dy,
            child: Focus(
              key: const ValueKey<String>('apps-menu-focus'),
              focusNode: _focusNode,
              onKeyEvent: _handleKeyEvent,
              child: MenuAnchor(
                controller: _menuController,
                consumeOutsideTap: true,
                style: _menuStyle(context, session.accent),
                onClose: _dismiss,
                menuChildren: switch (session.target) {
                  AppsMenuPinTarget(:final pin) => _pinChildren(
                    context,
                    session.accent,
                    pin,
                  ),
                  AppsMenuWindowTarget(:final window) => _windowChildren(
                    context,
                    session.accent,
                    window,
                  ),
                },
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _pinChildren(
    BuildContext context,
    WallpaperAccent accent,
    AppPin pin,
  ) {
    final l10n = context.l10n;
    final style = _menuButtonStyle(accent);
    return <Widget>[
      MenuItemButton(
        key: const ValueKey<String>('apps-menu-launch'),
        style: style,
        closeOnActivate: false,
        leadingIcon: const Icon(
          LucideIcons.play,
          size: 13,
          color: ShellMediaColors.lightForeground,
        ),
        onPressed: () => _select(
          () => context.read<AppsBloc>().add(AppsLaunchRequested(pin)),
        ),
        child: Text(
          l10n.appsMenuLaunch,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      MenuItemButton(
        key: const ValueKey<String>('apps-menu-unpin'),
        style: style,
        closeOnActivate: false,
        leadingIcon: const Icon(
          LucideIcons.pinOff,
          size: 13,
          color: ShellMediaColors.lightForeground,
        ),
        onPressed: () => _select(() {
          final settings = context.read<SettingsBloc>().state;
          context.read<SettingsBloc>().add(
            SettingsAppsPinsChanged([
              for (final candidate in settings.apps.pins)
                if (candidate.desktopId != pin.desktopId) candidate,
            ]),
          );
        }),
        child: Text(
          l10n.appsMenuUnpin,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ];
  }

  List<Widget> _windowChildren(
    BuildContext context,
    WallpaperAccent accent,
    WindowInfo window,
  ) {
    final l10n = context.l10n;
    final style = _menuButtonStyle(accent);
    final workspaces = context.select(
      (WorkspacesBloc bloc) => bloc.state.workspaces,
    );
    final apps = context.read<AppsBloc>();
    final appsState = context.select((AppsBloc bloc) => bloc.state);
    final settings = context.select((SettingsBloc bloc) => bloc.state);
    final desktop = apps.desktopForWindow(window);
    final pinned =
        desktop != null &&
        appsState.pins.any((pin) => pin.desktopId == desktop.desktopId);
    final targets = <Workspace>[
      for (final workspace in workspaces)
        if (workspace.id != window.workspaceId &&
            workspace.name != window.workspaceName)
          workspace,
    ];
    return <Widget>[
      MenuItemButton(
        key: const ValueKey<String>('apps-menu-close'),
        style: style,
        closeOnActivate: false,
        leadingIcon: const Icon(
          LucideIcons.x,
          size: 13,
          color: ShellMediaColors.lightForeground,
        ),
        onPressed: () => _select(
          () => context.read<WindowsBloc>().add(WindowsCloseRequested(window)),
        ),
        child: Text(
          l10n.appsMenuClose,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (targets.isNotEmpty)
        SubmenuButton(
          key: const ValueKey<String>('apps-menu-move'),
          style: style,
          menuStyle: _menuStyle(context, accent),
          leadingIcon: const Icon(
            LucideIcons.send,
            size: 13,
            color: ShellMediaColors.lightForeground,
          ),
          menuChildren: <Widget>[
            for (final workspace in targets)
              MenuItemButton(
                key: ValueKey<String>('apps-menu-workspace-${workspace.id}'),
                style: style,
                closeOnActivate: false,
                onPressed: () => _select(
                  () => context.read<WindowsBloc>().add(
                    WindowsMoveRequested(window, workspace),
                  ),
                ),
                child: Text(
                  l10n.workspaceLabel(workspace.name),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          child: Text(
            l10n.appsMenuSendToWorkspace,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      if (!pinned && desktop != null)
        MenuItemButton(
          key: const ValueKey<String>('apps-menu-pin'),
          style: style,
          closeOnActivate: false,
          leadingIcon: const Icon(
            LucideIcons.pin,
            size: 13,
            color: ShellMediaColors.lightForeground,
          ),
          onPressed: () => _select(() {
            final pin = AppPin(
              desktopId: desktop.desktopId,
              name: desktop.name,
              icon: desktop.icon ?? '',
              wmClass: desktop.wmClass ?? '',
            );
            context.read<SettingsBloc>().add(
              SettingsAppsPinsChanged([...settings.apps.pins, pin]),
            );
          }),
          child: Text(
            l10n.appsMenuPin,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
  }

  /// The tray menu's panel language: compact, rounded, accent-tinted card
  /// fill with a soft shadow, clamped inside the output.
  MenuStyle _menuStyle(BuildContext context, WallpaperAccent accent) {
    final viewHeight = MediaQuery.sizeOf(context).height;
    return MenuStyle(
      backgroundColor: WidgetStatePropertyAll<Color>(accent.cardFill()),
      surfaceTintColor: const WidgetStatePropertyAll<Color>(
        ShellMediaColors.transparentDark,
      ),
      shadowColor: const WidgetStatePropertyAll<Color>(Color(0x88000000)),
      elevation: const WidgetStatePropertyAll<double>(10),
      shape: const WidgetStatePropertyAll<OutlinedBorder>(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      ),
      minimumSize: const WidgetStatePropertyAll<Size>(Size(164, 0)),
      maximumSize: WidgetStatePropertyAll<Size>(
        Size(320, (viewHeight - 16).clamp(120, 560).toDouble()),
      ),
    );
  }

  ButtonStyle _menuButtonStyle(WallpaperAccent accent) {
    return ButtonStyle(
      foregroundColor: const WidgetStatePropertyAll<Color>(
        ShellMediaColors.lightForeground,
      ),
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        ShellText.systemBarValue,
      ),
      overlayColor: WidgetStatePropertyAll<Color>(
        accent.color.withValues(alpha: 0.10),
      ),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),
      minimumSize: const WidgetStatePropertyAll<Size>(Size(160, 28)),
    );
  }
}

/// Opens the apps menu with the accent the strip resolved, so the panel glass
/// matches the pills on that output.
void openAppsMenu({
  required BuildContext context,
  required AppsMenuTarget target,
  required WallpaperAccent accent,
  required Offset click,
  required SystemBarSide side,
  required double thickness,
}) {
  final menu = context.read<AppsMenuBloc>();
  // A fullscreen overlay already owns the pointer; ignore duplicate events
  // instead of stacking a second native surface.
  if (menu.state.isOpen) {
    return;
  }
  menu.add(
    AppsMenuRequested(
      barViewId: View.of(context).viewId,
      target: target,
      accent: accent,
      click: click,
      side: side,
      thickness: thickness,
    ),
  );
}
