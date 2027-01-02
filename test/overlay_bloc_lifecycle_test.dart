import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/layout/system_bar.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/services/status_notifier.dart';
import 'package:trickster/src/services/workspaces.dart';
import 'package:trickster/src/state/apps_menu.dart';
import 'package:trickster/src/state/bar_menu_bloc.dart';
import 'package:trickster/src/state/calendar_bloc.dart';
import 'package:trickster/src/state/overlay_tooltip.dart';
import 'package:trickster/src/state/tray_menu.dart';
import 'package:trickster/src/state/volume_slider_bloc.dart';
import 'package:trickster/src/state/weather_forecast_bloc.dart';
import 'package:trickster/src/theme/accent.dart';

const _accent = WallpaperAccent(Color(0xffd0bcff));
const _click = Offset(120, 10);

const _window = WindowInfo(
  id: 'w1',
  title: 'Inbox',
  appId: 'firefox',
  workspaceId: '1',
  workspaceName: '1',
);

const _item = SystemTrayItem(
  id: 'item',
  title: 'Test Tray',
  status: SystemTrayStatus.active,
  iconName: 'icon',
  iconThemePath: '',
  iconPixmap: null,
  menuAvailable: true,
  primaryOpensMenu: false,
  menuPath: '/Menu',
);

class _FakeLayerShell extends LayerShell {
  _FakeLayerShell({this.throwOnClose = false})
    : super(channel: const MethodChannel('test/trickster/overlay-lifecycle'));

  final bool throwOnClose;
  final List<int> closedMenus = <int>[];
  final List<int> closedTooltips = <int>[];
  final List<MenuSurfaceKind> openedKinds = <MenuSurfaceKind>[];
  final Map<MenuSurfaceKind, int> _menuViews = <MenuSurfaceKind, int>{};
  var _nextViewId = 100;

  @override
  Future<int?> openMenuSurface({
    required int barViewId,
    required String side,
    required MenuSurfaceKind kind,
  }) async {
    // Mirrors the native contract: one retained surface per kind, so the same
    // kind always gets the same view id back.
    openedKinds.add(kind);
    return _menuViews.putIfAbsent(kind, () => _nextViewId++);
  }

  @override
  Future<void> showMenuSurface({required int viewId}) async {}

  @override
  Future<void> closeMenuSurface({required int viewId}) async {
    closedMenus.add(viewId);
    if (throwOnClose) {
      throw StateError('surface already destroyed');
    }
  }

  @override
  Future<int?> openTooltipSurface({
    required int barViewId,
    required String side,
  }) async {
    return _nextViewId++;
  }

  @override
  Future<void> showTooltipSurface({required int viewId}) async {}

  @override
  Future<void> closeTooltipSurface({required int viewId}) async {
    closedTooltips.add(viewId);
    if (throwOnClose) {
      throw StateError('surface already destroyed');
    }
  }
}

void _requestMenu(TrayMenuBloc bloc) {
  bloc.add(
    const TrayMenuRequested(
      barViewId: 0,
      item: _item,
      entries: <SystemTrayMenuEntry>[],
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

void _requestCalendar(CalendarBloc bloc) {
  bloc.add(
    CalendarRequested(
      barViewId: 0,
      month: DateTime(2026, 11),
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

void _requestForecast(WeatherForecastBloc bloc) {
  bloc.add(
    const WeatherForecastRequested(
      barViewId: 0,
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

void _requestSlider(VolumeSliderBloc bloc) {
  bloc.add(
    const VolumeSliderRequested(
      barViewId: 0,
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

void _requestTooltip(OverlayTooltipBloc bloc) {
  bloc.add(
    const OverlayTooltipRequested(
      barViewId: 0,
      itemId: 'item',
      label: 'Tooltip',
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    ),
  );
}

Future<void> _settle() => pumpEventQueue();

void main() {
  test('each menu kind keeps its own stable reused view id', () async {
    final shell = _FakeLayerShell();
    final tray = TrayMenuBloc(layerShell: shell);
    final bar = BarMenuBloc(layerShell: shell);
    final apps = AppsMenuBloc(layerShell: shell);
    final calendar = CalendarBloc(layerShell: shell);
    final forecast = WeatherForecastBloc(layerShell: shell);
    final slider = VolumeSliderBloc(layerShell: shell);
    addTearDown(tray.close);
    addTearDown(bar.close);
    addTearDown(apps.close);
    addTearDown(calendar.close);
    addTearDown(forecast.close);
    addTearDown(slider.close);

    _requestMenu(tray);
    await _settle();
    final trayView = tray.state.session!.viewId;
    tray.add(const TrayMenuDismissed());
    await _settle();
    expect(
      tray.state.isMenuView(trayView),
      isTrue,
      reason: 'a dismissed menu keeps its view id until the engine drops it',
    );
    _requestMenu(tray);
    await _settle();
    expect(tray.state.session?.viewId, trayView);

    const barRequest = BarMenuRequested(
      barViewId: 0,
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    );
    bar.add(barRequest);
    await _settle();
    final barView = bar.state.session!.viewId;
    bar.add(const BarMenuDismissed());
    await _settle();
    bar.add(barRequest);
    await _settle();
    expect(bar.state.session?.viewId, barView);

    const appsRequest = AppsMenuRequested(
      barViewId: 0,
      target: AppsMenuWindowTarget(_window),
      accent: _accent,
      click: _click,
      side: SystemBarSide.top,
      thickness: 32,
    );
    apps.add(appsRequest);
    await _settle();
    final appsView = apps.state.session!.viewId;
    apps.add(const AppsMenuDismissed());
    await _settle();
    apps.add(appsRequest);
    await _settle();
    expect(apps.state.session?.viewId, appsView);

    _requestCalendar(calendar);
    await _settle();
    final calendarView = calendar.state.session!.viewId;
    calendar.add(const CalendarDismissed());
    await _settle();
    _requestCalendar(calendar);
    await _settle();
    expect(calendar.state.session?.viewId, calendarView);

    _requestForecast(forecast);
    await _settle();
    final forecastView = forecast.state.session!.viewId;
    forecast.add(const WeatherForecastDismissed());
    await _settle();
    _requestForecast(forecast);
    await _settle();
    expect(forecast.state.session?.viewId, forecastView);

    _requestSlider(slider);
    await _settle();
    final sliderView = slider.state.session!.viewId;
    slider.add(const VolumeSliderDismissed());
    await _settle();
    _requestSlider(slider);
    await _settle();
    expect(slider.state.session?.viewId, sliderView);

    expect(
      <int>{
        trayView,
        barView,
        appsView,
        calendarView,
        forecastView,
        sliderView,
      },
      hasLength(6),
      reason: 'no view id is ever shared between overlay blocs',
    );
    expect(shell.openedKinds, <MenuSurfaceKind>[
      MenuSurfaceKind.trayMenu,
      MenuSurfaceKind.trayMenu,
      MenuSurfaceKind.barMenu,
      MenuSurfaceKind.barMenu,
      MenuSurfaceKind.appsMenu,
      MenuSurfaceKind.appsMenu,
      MenuSurfaceKind.calendar,
      MenuSurfaceKind.calendar,
      MenuSurfaceKind.weatherForecast,
      MenuSurfaceKind.weatherForecast,
      MenuSurfaceKind.volumeSlider,
      MenuSurfaceKind.volumeSlider,
    ], reason: 'each bloc names its own retained surface kind');
  });

  test('closing the tray menu closes its native overlay', () async {
    final shell = _FakeLayerShell();
    final bloc = TrayMenuBloc(layerShell: shell);
    _requestMenu(bloc);
    await _settle();
    final viewId = bloc.state.session!.viewId;

    await bloc.close();

    expect(shell.closedMenus, <int>[viewId]);
  });

  test('closing the calendar closes its native overlay', () async {
    final shell = _FakeLayerShell();
    final bloc = CalendarBloc(layerShell: shell);
    _requestCalendar(bloc);
    await _settle();
    final viewId = bloc.state.session!.viewId;

    await bloc.close();

    expect(shell.closedMenus, <int>[viewId]);
  });

  test('closing the weather forecast closes its native overlay', () async {
    final shell = _FakeLayerShell();
    final bloc = WeatherForecastBloc(layerShell: shell);
    _requestForecast(bloc);
    await _settle();
    final viewId = bloc.state.session!.viewId;

    await bloc.close();

    expect(shell.closedMenus, <int>[viewId]);
  });

  test('closing the volume slider closes its native overlay', () async {
    final shell = _FakeLayerShell();
    final bloc = VolumeSliderBloc(layerShell: shell);
    _requestSlider(bloc);
    await _settle();
    final viewId = bloc.state.session!.viewId;

    await bloc.close();

    expect(shell.closedMenus, <int>[viewId]);
  });

  test('closing the tooltip closes its native overlay', () async {
    final shell = _FakeLayerShell();
    final bloc = OverlayTooltipBloc(layerShell: shell);
    _requestTooltip(bloc);
    await _settle();
    final viewId = bloc.state.session!.viewId;

    await bloc.close();

    expect(shell.closedTooltips, <int>[viewId]);
  });

  test('a missing retained tray menu view clears the session', () async {
    final shell = _FakeLayerShell();
    final bloc = TrayMenuBloc(layerShell: shell);
    addTearDown(bloc.close);
    _requestMenu(bloc);
    await _settle();

    bloc.add(const TrayMenuViewsRetained(<int>{999}));
    await _settle();

    expect(bloc.state.session, isNull);
    expect(bloc.state.menuViewIds, isEmpty);
  });

  test('a missing retained calendar view clears the session', () async {
    final shell = _FakeLayerShell();
    final bloc = CalendarBloc(layerShell: shell);
    addTearDown(bloc.close);
    _requestCalendar(bloc);
    await _settle();

    bloc.add(const CalendarViewsRetained(<int>{999}));
    await _settle();

    expect(bloc.state.session, isNull);
    expect(bloc.state.calendarViewIds, isEmpty);
  });

  test('a missing retained forecast view clears the session', () async {
    final shell = _FakeLayerShell();
    final bloc = WeatherForecastBloc(layerShell: shell);
    addTearDown(bloc.close);
    _requestForecast(bloc);
    await _settle();

    bloc.add(const WeatherForecastViewsRetained(<int>{999}));
    await _settle();

    expect(bloc.state.session, isNull);
    expect(bloc.state.forecastViewIds, isEmpty);
  });

  test('a missing retained slider view clears the session', () async {
    final shell = _FakeLayerShell();
    final bloc = VolumeSliderBloc(layerShell: shell);
    addTearDown(bloc.close);
    _requestSlider(bloc);
    await _settle();

    bloc.add(const VolumeSliderViewsRetained(<int>{999}));
    await _settle();

    expect(bloc.state.session, isNull);
    expect(bloc.state.sliderViewIds, isEmpty);
  });

  test('a missing retained tooltip view clears the session', () async {
    final shell = _FakeLayerShell();
    final bloc = OverlayTooltipBloc(layerShell: shell);
    addTearDown(bloc.close);
    _requestTooltip(bloc);
    await _settle();

    bloc.add(const OverlayTooltipViewsRetained(<int>{999}));
    await _settle();

    expect(bloc.state.session, isNull);
    expect(bloc.state.tooltipViewIds, isEmpty);
  });

  test(
    'closing a bloc tolerates an already-destroyed native surface',
    () async {
      final menuShell = _FakeLayerShell(throwOnClose: true);
      final menu = TrayMenuBloc(layerShell: menuShell);
      _requestMenu(menu);
      await _settle();

      final calendarShell = _FakeLayerShell(throwOnClose: true);
      final calendar = CalendarBloc(layerShell: calendarShell);
      _requestCalendar(calendar);
      await _settle();

      final forecastShell = _FakeLayerShell(throwOnClose: true);
      final forecast = WeatherForecastBloc(layerShell: forecastShell);
      _requestForecast(forecast);
      await _settle();

      final sliderShell = _FakeLayerShell(throwOnClose: true);
      final slider = VolumeSliderBloc(layerShell: sliderShell);
      _requestSlider(slider);
      await _settle();

      final tooltipShell = _FakeLayerShell(throwOnClose: true);
      final tooltip = OverlayTooltipBloc(layerShell: tooltipShell);
      _requestTooltip(tooltip);
      await _settle();

      await expectLater(menu.close(), completes);
      await expectLater(calendar.close(), completes);
      await expectLater(forecast.close(), completes);
      await expectLater(slider.close(), completes);
      await expectLater(tooltip.close(), completes);
    },
  );
}
