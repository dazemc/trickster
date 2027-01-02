// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// Accessible title for the battery pill.
  ///
  /// In en, this message translates to:
  /// **'Battery'**
  String get batteryTitle;

  /// Battery state while connected to power.
  ///
  /// In en, this message translates to:
  /// **'Charging'**
  String get batteryCharging;

  /// Battery state while running on battery.
  ///
  /// In en, this message translates to:
  /// **'Discharging'**
  String get batteryDischarging;

  /// Battery state followed by the charge level.
  ///
  /// In en, this message translates to:
  /// **'{state} {percent}%'**
  String batteryStateAndPercent(String state, int percent);

  /// Battery state while connected to power and fully charged.
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get batteryFull;

  /// Battery state while connected to power but not charging.
  ///
  /// In en, this message translates to:
  /// **'Not charging'**
  String get batteryNotCharging;

  /// Battery tooltip detail for time until empty.
  ///
  /// In en, this message translates to:
  /// **'{duration} remaining'**
  String batteryTimeRemaining(String duration);

  /// Battery tooltip detail for time until fully charged.
  ///
  /// In en, this message translates to:
  /// **'{duration} to full'**
  String batteryTimeToFull(String duration);

  /// Compact battery duration with hours and minutes.
  ///
  /// In en, this message translates to:
  /// **'{hours}h {minutes}m'**
  String batteryDurationHoursMinutes(int hours, int minutes);

  /// Compact battery duration with whole hours.
  ///
  /// In en, this message translates to:
  /// **'{hours}h'**
  String batteryDurationHours(int hours);

  /// Compact battery duration under one hour.
  ///
  /// In en, this message translates to:
  /// **'{minutes}m'**
  String batteryDurationMinutes(int minutes);

  /// Caption for the CPU meter.
  ///
  /// In en, this message translates to:
  /// **'CPU'**
  String get metricCpu;

  /// Caption for the RAM meter.
  ///
  /// In en, this message translates to:
  /// **'RAM'**
  String get metricRam;

  /// Caption for a temperature meter when no CPU sensor is selected.
  ///
  /// In en, this message translates to:
  /// **'TEMP'**
  String get metricTemperature;

  /// Caption for the disk meter.
  ///
  /// In en, this message translates to:
  /// **'DISK'**
  String get metricDisk;

  /// Caption for the keyboard-layout pill.
  ///
  /// In en, this message translates to:
  /// **'KB'**
  String get metricKeyboardLayout;

  /// Caption for the brightness meter.
  ///
  /// In en, this message translates to:
  /// **'BRI'**
  String get metricBrightness;

  /// Brightness pill tooltip without a device name.
  ///
  /// In en, this message translates to:
  /// **'Brightness {percent}%'**
  String brightnessTooltip(int percent);

  /// Brightness pill tooltip naming the backlight device.
  ///
  /// In en, this message translates to:
  /// **'Brightness {percent}% · {device}'**
  String brightnessTooltipWithDevice(int percent, String device);

  /// Keyboard-layout tooltip listing the available layouts.
  ///
  /// In en, this message translates to:
  /// **'Layouts: {layouts}'**
  String keyboardLayoutNames(String layouts);

  /// Disk tooltip detail with IEC byte values.
  ///
  /// In en, this message translates to:
  /// **'{used} used · {total} total · {free} free'**
  String diskUsageDetail(String used, String total, String free);

  /// RAM tooltip detail for swap usage with IEC byte values.
  ///
  /// In en, this message translates to:
  /// **'Swap {percent}% · {used} / {total}'**
  String swapUsageDetail(int percent, String used, String total);

  /// CPU tooltip detail with normalized load averages and online core count.
  ///
  /// In en, this message translates to:
  /// **'Load 1m {one}% · 5m {five}% · 15m {fifteen}% ({cores} cores)'**
  String cpuLoadDetail(int one, int five, int fifteen, int cores);

  /// Network pill label for a connected Wi-Fi link.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi'**
  String get networkWifi;

  /// Network pill label for a connected Ethernet link.
  ///
  /// In en, this message translates to:
  /// **'Ethernet'**
  String get networkEthernet;

  /// Network pill label when the medium is unknown.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get networkConnected;

  /// Network pill label when the link is up without a default route.
  ///
  /// In en, this message translates to:
  /// **'Linked'**
  String get networkLinked;

  /// Network pill label reserved for local-only connectivity metadata.
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get networkLocal;

  /// Network pill label reserved for limited connectivity metadata.
  ///
  /// In en, this message translates to:
  /// **'Limited'**
  String get networkLimited;

  /// Network pill label when the selected link is down.
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get networkDisconnected;

  /// Network pill label when the selected interface is administratively down.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get networkDisabled;

  /// Compact receive and transmit rates for the network pill.
  ///
  /// In en, this message translates to:
  /// **'↓{rx} ↑{tx}'**
  String networkRatesCompact(String rx, String tx);

  /// Network tooltip link state.
  ///
  /// In en, this message translates to:
  /// **'link {state}'**
  String networkLinkDetail(String state);

  /// Network link state when the carrier is up.
  ///
  /// In en, this message translates to:
  /// **'up'**
  String get networkLinkUp;

  /// Network link state when the carrier is down.
  ///
  /// In en, this message translates to:
  /// **'down'**
  String get networkLinkDown;

  /// Network link state when the kernel publishes no carrier or operstate.
  ///
  /// In en, this message translates to:
  /// **'unknown'**
  String get networkLinkUnknown;

  /// Network tooltip Wi-Fi signal strength.
  ///
  /// In en, this message translates to:
  /// **'{percent}% signal'**
  String networkSignal(int percent);

  /// Network tooltip Wi-Fi band label.
  ///
  /// In en, this message translates to:
  /// **'2.4 GHz'**
  String get networkBand24;

  /// Network tooltip Wi-Fi band label.
  ///
  /// In en, this message translates to:
  /// **'5 GHz'**
  String get networkBand5;

  /// Network tooltip Wi-Fi band label.
  ///
  /// In en, this message translates to:
  /// **'6 GHz'**
  String get networkBand6;

  /// Network tooltip Ethernet link speed.
  ///
  /// In en, this message translates to:
  /// **'speed {speed}'**
  String networkSpeedDetail(String speed);

  /// Network tooltip current rates.
  ///
  /// In en, this message translates to:
  /// **'received {rx} · sent {tx}'**
  String networkRateDetail(String rx, String tx);

  /// Network tooltip interface lifetime totals.
  ///
  /// In en, this message translates to:
  /// **'{rx} received · {tx} sent'**
  String networkTotalsDetail(String rx, String tx);

  /// Temperature value with its Celsius unit.
  ///
  /// In en, this message translates to:
  /// **'{value}°C'**
  String temperatureCelsius(String value);

  /// Caption for a GPU meter when no device name is known.
  ///
  /// In en, this message translates to:
  /// **'GPU'**
  String get desktopGpuLabel;

  /// Caption for a VRAM meter when no device name is known.
  ///
  /// In en, this message translates to:
  /// **'VRAM'**
  String get desktopVramLabel;

  /// Accessible label for the media pill.
  ///
  /// In en, this message translates to:
  /// **'Media controls'**
  String get mediaControls;

  /// Accessible label for the previous-track control.
  ///
  /// In en, this message translates to:
  /// **'Previous track'**
  String get mediaPrevious;

  /// Accessible label for the play control.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get mediaPlay;

  /// Accessible label for the pause control.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get mediaPause;

  /// Accessible label for the next-track control.
  ///
  /// In en, this message translates to:
  /// **'Next track'**
  String get mediaNext;

  /// Idle text shown in the media pill when nothing is playing or paused.
  ///
  /// In en, this message translates to:
  /// **'Nothing playing'**
  String get mediaNothingPlaying;

  /// Accessible label for one workspace pip.
  ///
  /// In en, this message translates to:
  /// **'Workspace {workspace}'**
  String workspaceLabel(String workspace);

  /// Workspace state suffix when the workspace is focused.
  ///
  /// In en, this message translates to:
  /// **'active'**
  String get workspaceActive;

  /// Workspace state suffix when windows are open on it.
  ///
  /// In en, this message translates to:
  /// **'occupied'**
  String get workspaceOccupied;

  /// Workspace state suffix when no windows are open on it.
  ///
  /// In en, this message translates to:
  /// **'empty'**
  String get workspaceEmpty;

  /// Workspace state suffix when a window needs attention.
  ///
  /// In en, this message translates to:
  /// **'urgent'**
  String get workspaceUrgent;

  /// Accessible label for a tray item with no title or icon name.
  ///
  /// In en, this message translates to:
  /// **'System tray'**
  String get trayItemFallbackLabel;

  /// Tray item status when the item is passive.
  ///
  /// In en, this message translates to:
  /// **'Passive'**
  String get trayStatusPassive;

  /// Tray item status when the item is active.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get trayStatusActive;

  /// Tray item status when the item asks for attention.
  ///
  /// In en, this message translates to:
  /// **'Needs attention'**
  String get trayStatusNeedsAttention;

  /// Tray menu entry label when the item publishes none.
  ///
  /// In en, this message translates to:
  /// **'Untitled item'**
  String get trayMenuUntitled;

  /// Accessible label for the clock pill.
  ///
  /// In en, this message translates to:
  /// **'Clock'**
  String get clockTitle;

  /// Accessible hint for the battery pill.
  ///
  /// In en, this message translates to:
  /// **'Opens power settings'**
  String get batteryHint;

  /// Accessible hint for the media pill.
  ///
  /// In en, this message translates to:
  /// **'Left click controls playback; right click cycles the display mode'**
  String get mediaHint;

  /// Accessible label for the media pill's sink volume percentage.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get mediaVolume;

  /// Accessible hint for a tray item button.
  ///
  /// In en, this message translates to:
  /// **'Activates the item'**
  String get trayItemHint;

  /// Window title and heading of the settings application.
  ///
  /// In en, this message translates to:
  /// **'Trickster Settings'**
  String get settingsTitle;

  /// Subtitle under the settings heading.
  ///
  /// In en, this message translates to:
  /// **'Configure the bar: appearance, modules, displays, and options.'**
  String get settingsCaption;

  /// Placeholder body while the settings pages are being built.
  ///
  /// In en, this message translates to:
  /// **'Settings pages arrive in the following steps.'**
  String get settingsPlaceholder;

  /// Accessible label for the settings close button.
  ///
  /// In en, this message translates to:
  /// **'Close settings'**
  String get settingsClose;

  /// Shown while the settings document loads.
  ///
  /// In en, this message translates to:
  /// **'Loading configuration…'**
  String get settingsLoading;

  /// Title of the appearance settings page.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearanceTitle;

  /// Caption under the appearance page title.
  ///
  /// In en, this message translates to:
  /// **'Accent used across the bar.'**
  String get settingsAppearanceCaption;

  /// Toggle that lets pills blur the desktop when the host supports it.
  ///
  /// In en, this message translates to:
  /// **'Hosted blur'**
  String get settingsAppearanceBlur;

  /// Label for the calendar and weather forecast popup opacity slider.
  ///
  /// In en, this message translates to:
  /// **'Popup opacity'**
  String get settingsAppearancePopupOpacity;

  /// Caption under the popup opacity slider.
  ///
  /// In en, this message translates to:
  /// **'Opacity of the calendar and weather forecast popups.'**
  String get settingsAppearancePopupOpacityCaption;

  /// Caption above the appearance target chips.
  ///
  /// In en, this message translates to:
  /// **'Per display'**
  String get settingsAppearancePerDisplay;

  /// Appearance target chip that edits the global keys.
  ///
  /// In en, this message translates to:
  /// **'All displays'**
  String get settingsAppearanceAllDisplays;

  /// Accessible label for the accent preset swatches.
  ///
  /// In en, this message translates to:
  /// **'Presets'**
  String get settingsAccentPresets;

  /// Name of the custom accent color option.
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get settingsAccentColor;

  /// Button that clears the custom accent.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get settingsAccentReset;

  /// Accessible label for the accent color wheel.
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get settingsColorWheelSemanticsLabel;

  /// Screen-reader value after increasing hue on the color wheel.
  ///
  /// In en, this message translates to:
  /// **'Next hue'**
  String get settingsColorWheelNextHue;

  /// Screen-reader value after decreasing hue on the color wheel.
  ///
  /// In en, this message translates to:
  /// **'Previous hue'**
  String get settingsColorWheelPreviousHue;

  /// Title of the modules settings page.
  ///
  /// In en, this message translates to:
  /// **'Modules'**
  String get settingsModulesTitle;

  /// Caption under the modules page title.
  ///
  /// In en, this message translates to:
  /// **'Choose which pills the bar shows and in what order.'**
  String get settingsModulesCaption;

  /// Heading above the bar selector on the Modules page.
  ///
  /// In en, this message translates to:
  /// **'Bar'**
  String get settingsModulesBarLabel;

  /// Shown on the Modules page when the document defines no bars.
  ///
  /// In en, this message translates to:
  /// **'No bars are configured. Add a bar on the Displays page to edit its modules.'**
  String get settingsModulesNoBars;

  /// Accessible label for a control that reverts one option.
  ///
  /// In en, this message translates to:
  /// **'Reset {option}'**
  String settingsResetOption(String option);

  /// Reason shown when no battery is detected.
  ///
  /// In en, this message translates to:
  /// **'No battery detected'**
  String get settingsUnavailableNoBattery;

  /// Reason shown when no GPU utilization source is detected.
  ///
  /// In en, this message translates to:
  /// **'No GPU usage source detected'**
  String get settingsUnavailableNoGpu;

  /// Reason shown when no dedicated GPU memory source is detected.
  ///
  /// In en, this message translates to:
  /// **'No dedicated GPU memory detected'**
  String get settingsUnavailableNoVram;

  /// Reason shown when no readable hwmon sensor is detected.
  ///
  /// In en, this message translates to:
  /// **'No temperature sensor detected'**
  String get settingsUnavailableNoTemperature;

  /// Reason shown when the configured disk mount is missing or unreadable.
  ///
  /// In en, this message translates to:
  /// **'Configured disk path is unavailable'**
  String get settingsUnavailableNoDisk;

  /// Reason shown when no physical or pinned network interface exists.
  ///
  /// In en, this message translates to:
  /// **'No network interface detected'**
  String get settingsUnavailableNoNetwork;

  /// Reason shown when no compositor keyboard backend is available.
  ///
  /// In en, this message translates to:
  /// **'No supported keyboard-layout backend detected'**
  String get settingsUnavailableNoKeyboardLayoutBackend;

  /// Reason shown when no readable backlight device is detected.
  ///
  /// In en, this message translates to:
  /// **'No backlight detected'**
  String get settingsUnavailableNoBacklight;

  /// Gear label revealing one module's typed options.
  ///
  /// In en, this message translates to:
  /// **'{module} options'**
  String settingsModuleOptions(String module);

  /// Accessible label for the close button of the module options inspector.
  ///
  /// In en, this message translates to:
  /// **'Close options'**
  String get settingsOptionsClose;

  /// Label above the workspace pip style choices.
  ///
  /// In en, this message translates to:
  /// **'Pip style'**
  String get settingsWorkspacesPipStyle;

  /// Pip style choice: the workspace's number.
  ///
  /// In en, this message translates to:
  /// **'Numbers'**
  String get settingsWorkspacesPipNumber;

  /// Pip style choice: one dot per workspace.
  ///
  /// In en, this message translates to:
  /// **'Dots'**
  String get settingsWorkspacesPipDot;

  /// Pip style choice: Roman numerals.
  ///
  /// In en, this message translates to:
  /// **'Roman'**
  String get settingsWorkspacesPipRoman;

  /// Label above the browsed image control for workspace pips.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get settingsWorkspacesImage;

  /// Placeholder when no pip image has been browsed.
  ///
  /// In en, this message translates to:
  /// **'No image chosen'**
  String get settingsWorkspacesImageNone;

  /// Button opening the host's image chooser.
  ///
  /// In en, this message translates to:
  /// **'Browse…'**
  String get settingsWorkspacesBrowse;

  /// Reset control dropping the browsed pip image.
  ///
  /// In en, this message translates to:
  /// **'Clear image'**
  String get settingsWorkspacesImageClear;

  /// Label for recoloring SVG pip artwork with the accent.
  ///
  /// In en, this message translates to:
  /// **'Color with accent'**
  String get settingsWorkspacesTintSvg;

  /// Button dropping a per-workspace mapping.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get settingsWorkspacesRemoveMapping;

  /// Caption clarifying the SVG recolor scope.
  ///
  /// In en, this message translates to:
  /// **'Only applies to SVG files.'**
  String get settingsWorkspacesTintSvgHint;

  /// Dropdown entry enabling manual workspace-name entry.
  ///
  /// In en, this message translates to:
  /// **'Custom…'**
  String get settingsWorkspacesCustom;

  /// Dropdown trigger for picking an existing workspace name.
  ///
  /// In en, this message translates to:
  /// **'Choose…'**
  String get settingsWorkspacesChoose;

  /// Button committing a new per-workspace mapping.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get settingsWorkspacesAddMapping;

  /// Placeholder naming the workspace to map.
  ///
  /// In en, this message translates to:
  /// **'Workspace name'**
  String get settingsWorkspacesNameHint;

  /// Section label for per-workspace artwork mappings.
  ///
  /// In en, this message translates to:
  /// **'Per workspace'**
  String get settingsWorkspacesPerWorkspace;

  /// Pip style choice: artwork from a browsed local image.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get settingsWorkspacesPipImage;

  /// Hint shown inside an empty placement segment.
  ///
  /// In en, this message translates to:
  /// **'Drop a module here'**
  String get settingsModulesEmptyZone;

  /// Hint for a control that reverts one option to its default.
  ///
  /// In en, this message translates to:
  /// **'Revert to the default value'**
  String get settingsResetHint;

  /// Placement chip for the strip's leading edge.
  ///
  /// In en, this message translates to:
  /// **'Leading'**
  String get settingsPlacementLeading;

  /// Placement chip for the strip's center.
  ///
  /// In en, this message translates to:
  /// **'Center'**
  String get settingsPlacementCenter;

  /// Placement chip for the strip's trailing edge.
  ///
  /// In en, this message translates to:
  /// **'Trailing'**
  String get settingsPlacementTrailing;

  /// Handle label for dragging a module row.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder'**
  String get settingsModuleDrag;

  /// Keyboard hint for an enabled module's drag handle.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder, or press Control and the arrow keys. Add Shift to move between zones.'**
  String get settingsModuleDragHint;

  /// Accessible hint for a settings toggle.
  ///
  /// In en, this message translates to:
  /// **'Toggles this setting'**
  String get settingsToggleHint;

  /// Note under the clock date and seconds toggles on left or right bars.
  ///
  /// In en, this message translates to:
  /// **'Date and seconds are hidden on vertical bars.'**
  String get settingsClockVerticalNote;

  /// Accessible label for moving a module earlier in the strip.
  ///
  /// In en, this message translates to:
  /// **'Move earlier'**
  String get settingsModuleMoveUp;

  /// Accessible label for moving a module later in the strip.
  ///
  /// In en, this message translates to:
  /// **'Move later'**
  String get settingsModuleMoveDown;

  /// Display name of the workspaces module.
  ///
  /// In en, this message translates to:
  /// **'Workspaces'**
  String get moduleWorkspaces;

  /// Display name of the media module.
  ///
  /// In en, this message translates to:
  /// **'Media'**
  String get moduleMedia;

  /// Display name of the CPU module.
  ///
  /// In en, this message translates to:
  /// **'CPU'**
  String get moduleCpu;

  /// Display name of the RAM module.
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get moduleRam;

  /// Display name of the temperature module.
  ///
  /// In en, this message translates to:
  /// **'Temperature'**
  String get moduleTemperature;

  /// Display name of the disk module.
  ///
  /// In en, this message translates to:
  /// **'Disk'**
  String get moduleDisk;

  /// Display name of the keyboard layout module.
  ///
  /// In en, this message translates to:
  /// **'Keyboard layout'**
  String get moduleKeyboardLayout;

  /// Display name of the brightness module.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get moduleBrightness;

  /// Display name of the GPU module.
  ///
  /// In en, this message translates to:
  /// **'GPU'**
  String get moduleGpu;

  /// Display name of the VRAM module.
  ///
  /// In en, this message translates to:
  /// **'Video memory'**
  String get moduleVram;

  /// Display name of the battery module.
  ///
  /// In en, this message translates to:
  /// **'Battery'**
  String get moduleBattery;

  /// Display name of the network module.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get moduleNetwork;

  /// Display name of the clock module.
  ///
  /// In en, this message translates to:
  /// **'Clock'**
  String get moduleClock;

  /// Title of the displays settings page.
  ///
  /// In en, this message translates to:
  /// **'Displays'**
  String get settingsDisplaysTitle;

  /// Caption under the displays page title.
  ///
  /// In en, this message translates to:
  /// **'Where the bar sits and how thick it is.'**
  String get settingsDisplaysCaption;

  /// Label above the bar edge choices.
  ///
  /// In en, this message translates to:
  /// **'Edge'**
  String get settingsSideLabel;

  /// Bar edge choice: top.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get settingsSideTop;

  /// Bar edge choice: bottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get settingsSideBottom;

  /// Bar edge choice: left.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get settingsSideLeft;

  /// Bar edge choice: right.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get settingsSideRight;

  /// Bar edge choice: hidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get settingsSideHidden;

  /// Label for the bar thickness slider.
  ///
  /// In en, this message translates to:
  /// **'Thickness'**
  String get settingsThicknessLabel;

  /// Label above the output selection list.
  ///
  /// In en, this message translates to:
  /// **'Outputs'**
  String get settingsOutputsLabel;

  /// Shown when the bar renders on every output.
  ///
  /// In en, this message translates to:
  /// **'All outputs'**
  String get settingsOutputAll;

  /// Accessible hint for an output toggle.
  ///
  /// In en, this message translates to:
  /// **'Shows the bar on this output'**
  String get settingsOutputToggleHint;

  /// Shown when the host lists no outputs.
  ///
  /// In en, this message translates to:
  /// **'No outputs reported by the host.'**
  String get settingsOutputsUnavailable;

  /// Explains why the last selected output's toggle is locked on.
  ///
  /// In en, this message translates to:
  /// **'The bar needs at least one output, so the last selected output stays on.'**
  String get settingsOutputsLastNote;

  /// Inline error banner when an outputs.conf write fails.
  ///
  /// In en, this message translates to:
  /// **'Could not save display settings; the bar keeps its previous placement.'**
  String get settingsOutputsSaveError;

  /// Heading above the list of independent bars on the Displays page.
  ///
  /// In en, this message translates to:
  /// **'Bars'**
  String get settingsBarsTitle;

  /// Caption describing independent bars.
  ///
  /// In en, this message translates to:
  /// **'Each bar has its own edge, thickness, outputs, and module layout.'**
  String get settingsBarsCaption;

  /// Shown on the Displays page when the document defines no bars.
  ///
  /// In en, this message translates to:
  /// **'No bars are configured. The bar renders nothing until you add one.'**
  String get settingsBarsEmpty;

  /// Button that appends a new bar definition.
  ///
  /// In en, this message translates to:
  /// **'Add bar'**
  String get settingsBarAdd;

  /// Button that removes one bar definition.
  ///
  /// In en, this message translates to:
  /// **'Remove bar'**
  String get settingsBarRemove;

  /// Button that moves a bar earlier in the list.
  ///
  /// In en, this message translates to:
  /// **'Move up'**
  String get settingsBarUp;

  /// Button that moves a bar later in the list.
  ///
  /// In en, this message translates to:
  /// **'Move down'**
  String get settingsBarDown;

  /// Label above the editable bar id.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get settingsBarRenameLabel;

  /// Button that commits a bar rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get settingsBarRename;

  /// Inline validation error when a bar rename is empty.
  ///
  /// In en, this message translates to:
  /// **'A bar name is required.'**
  String get settingsBarRenameEmpty;

  /// Inline validation error when a bar rename duplicates another bar id.
  ///
  /// In en, this message translates to:
  /// **'Another bar already uses this name.'**
  String get settingsBarRenameDuplicate;

  /// Shown on the Displays page while the bar is hidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden removes the bar; edge, thickness, and output selection are ignored.'**
  String get settingsHiddenNote;

  /// Title of the module options settings page.
  ///
  /// In en, this message translates to:
  /// **'Module options'**
  String get settingsOptionsTitle;

  /// Caption under the module options page title.
  ///
  /// In en, this message translates to:
  /// **'Tune the values each pill uses.'**
  String get settingsOptionsCaption;

  /// Accessible label for the calendar's previous-month control.
  ///
  /// In en, this message translates to:
  /// **'Previous month'**
  String get calendarPreviousMonth;

  /// Accessible label for the calendar's next-month control.
  ///
  /// In en, this message translates to:
  /// **'Next month'**
  String get calendarNextMonth;

  /// Section heading for clock options.
  ///
  /// In en, this message translates to:
  /// **'Clock'**
  String get settingsClockSection;

  /// Label above the clock format choices.
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get settingsClockFormat;

  /// Clock format choice: follow the locale.
  ///
  /// In en, this message translates to:
  /// **'Locale default'**
  String get settingsClockFormatLocale;

  /// Clock format choice: 24-hour.
  ///
  /// In en, this message translates to:
  /// **'24-hour'**
  String get settingsClockFormat24;

  /// Clock format choice: 12-hour.
  ///
  /// In en, this message translates to:
  /// **'12-hour'**
  String get settingsClockFormat12;

  /// Toggle for the clock's date caption.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get settingsClockShowDate;

  /// Date style choice: Mon Sep 15.
  ///
  /// In en, this message translates to:
  /// **'Weekday'**
  String get settingsClockDateWeekday;

  /// Date style choice: September 15.
  ///
  /// In en, this message translates to:
  /// **'Long'**
  String get settingsClockDateLong;

  /// Date style choice: Sep 15.
  ///
  /// In en, this message translates to:
  /// **'Short'**
  String get settingsClockDateShort;

  /// Label above the clock date caption styles.
  ///
  /// In en, this message translates to:
  /// **'Date style'**
  String get settingsClockDateStyle;

  /// Toggle showing seconds on the clock.
  ///
  /// In en, this message translates to:
  /// **'Seconds'**
  String get settingsClockShowSeconds;

  /// Section heading for CPU threshold options.
  ///
  /// In en, this message translates to:
  /// **'CPU thresholds'**
  String get settingsCpuSection;

  /// Toggle that appends load average to the CPU tooltip.
  ///
  /// In en, this message translates to:
  /// **'Load average'**
  String get settingsCpuLoadAverage;

  /// Section heading for battery threshold options.
  ///
  /// In en, this message translates to:
  /// **'Battery thresholds'**
  String get settingsBatterySection;

  /// Label for the warning threshold slider.
  ///
  /// In en, this message translates to:
  /// **'Warn'**
  String get settingsWarnLabel;

  /// Label for the critical threshold slider.
  ///
  /// In en, this message translates to:
  /// **'Critical'**
  String get settingsCriticalLabel;

  /// Label for the disk module's mount path option.
  ///
  /// In en, this message translates to:
  /// **'Mount path'**
  String get settingsDiskPath;

  /// Validation shown when the disk path is empty, relative, or malformed.
  ///
  /// In en, this message translates to:
  /// **'Use an absolute mount path'**
  String get settingsDiskPathInvalid;

  /// Label for the network module's interface name option.
  ///
  /// In en, this message translates to:
  /// **'Interface'**
  String get settingsNetworkInterface;

  /// Validation shown for an invalid network interface name.
  ///
  /// In en, this message translates to:
  /// **'Use a valid Linux interface name'**
  String get settingsNetworkInterfaceInvalid;

  /// Placeholder for the automatic network interface choice.
  ///
  /// In en, this message translates to:
  /// **'auto'**
  String get settingsNetworkInterfaceHint;

  /// Toggle for compact receive and transmit rates on the network pill.
  ///
  /// In en, this message translates to:
  /// **'Show rates'**
  String get settingsNetworkShowRates;

  /// Section heading for meter caption options.
  ///
  /// In en, this message translates to:
  /// **'Meter captions'**
  String get settingsMeterSection;

  /// Label above the meter caption choices.
  ///
  /// In en, this message translates to:
  /// **'Caption source'**
  String get settingsMeterCaption;

  /// Toggle for a meter's recent-history sparkline.
  ///
  /// In en, this message translates to:
  /// **'Sparkline'**
  String get settingsMeterSparkline;

  /// Media mode: title only.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get settingsMediaModeCompact;

  /// Media mode: text without controls.
  ///
  /// In en, this message translates to:
  /// **'Semi'**
  String get settingsMediaModeSemi;

  /// Media mode: artwork, text, and controls.
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get settingsMediaModeFull;

  /// Label above the media display mode choices.
  ///
  /// In en, this message translates to:
  /// **'Display mode'**
  String get settingsMediaMode;

  /// Label for the media equalizer bar-count slider.
  ///
  /// In en, this message translates to:
  /// **'Equalizer bars'**
  String get settingsMediaBars;

  /// Label for the per-notch sink volume step slider.
  ///
  /// In en, this message translates to:
  /// **'Volume step'**
  String get settingsVolumeStep;

  /// Toggle for the automatic volume overlay shown when the default sink level or mute changes.
  ///
  /// In en, this message translates to:
  /// **'Volume overlay'**
  String get settingsVolumeOsd;

  /// Toggle for hiding the media pill while no player is playing or paused.
  ///
  /// In en, this message translates to:
  /// **'Auto-hide when idle'**
  String get settingsMediaAutoHide;

  /// Description under the media auto-hide toggle.
  ///
  /// In en, this message translates to:
  /// **'Hide the media pill when no player is playing or paused.'**
  String get settingsMediaAutoHideHint;

  /// Muted state shown on the automatic volume overlay.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get mediaMuted;

  /// Placeholder for the custom meter caption input.
  ///
  /// In en, this message translates to:
  /// **'e.g. CPU'**
  String get settingsMeterPrefixHint;

  /// Reset control for a meter threshold color.
  ///
  /// In en, this message translates to:
  /// **'Reset color'**
  String get settingsThresholdColorReset;

  /// Label for the meter critical threshold color.
  ///
  /// In en, this message translates to:
  /// **'Critical color'**
  String get settingsCriticalColor;

  /// Label for the meter warning threshold color.
  ///
  /// In en, this message translates to:
  /// **'Warning color'**
  String get settingsWarnColor;

  /// Label above the custom meter caption input.
  ///
  /// In en, this message translates to:
  /// **'Prefix'**
  String get settingsMeterPrefix;

  /// Meter caption choice: a typed prefix.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get settingsMeterCaptionCustom;

  /// Meter caption choice: the meter's generic tag.
  ///
  /// In en, this message translates to:
  /// **'Generic'**
  String get settingsMeterCaptionGeneric;

  /// Meter caption choice: queried device names.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get settingsMeterCaptionDevice;

  /// Title of the language settings page.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguageTitle;

  /// Caption under the language page title.
  ///
  /// In en, this message translates to:
  /// **'Language for the bar and this window.'**
  String get settingsLanguageCaption;

  /// Language choice: follow the system locale.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsLanguageSystem;

  /// Language choice: English.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsLanguageEnglish;

  /// Language choice: Chinese.
  ///
  /// In en, this message translates to:
  /// **'中文'**
  String get settingsLanguageChinese;

  /// Title of the about settings page.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAboutTitle;

  /// Caption under the about page title.
  ///
  /// In en, this message translates to:
  /// **'Versions and project links.'**
  String get settingsAboutCaption;

  /// Label for the running binary version.
  ///
  /// In en, this message translates to:
  /// **'Trickster'**
  String get settingsAboutVersion;

  /// Label for the control protocol version.
  ///
  /// In en, this message translates to:
  /// **'Control protocol'**
  String get settingsAboutProtocol;

  /// Label for the running bar version.
  ///
  /// In en, this message translates to:
  /// **'Running bar'**
  String get settingsAboutBar;

  /// Shown when no bar answers the version query.
  ///
  /// In en, this message translates to:
  /// **'Not running'**
  String get settingsAboutNotRunning;

  /// Label for the project repository link.
  ///
  /// In en, this message translates to:
  /// **'Repository'**
  String get settingsAboutRepository;

  /// Label above the accent source choices.
  ///
  /// In en, this message translates to:
  /// **'Accent source'**
  String get settingsAccentSource;

  /// Accent source: the configured color.
  ///
  /// In en, this message translates to:
  /// **'Configured'**
  String get settingsAccentSourceCustom;

  /// Accent source: sampled from the host wallpaper.
  ///
  /// In en, this message translates to:
  /// **'Wallpaper'**
  String get settingsAccentSourceWallpaper;

  /// Heading for the per-output wallpaper accent list.
  ///
  /// In en, this message translates to:
  /// **'Sampled accents'**
  String get settingsAccentWallpaperTitle;

  /// Shown when the wallpaper sampler has produced no accent yet.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the wallpaper sample…'**
  String get settingsAccentWallpaperEmpty;

  /// Hint beside the waiting message when no wallpaper sample exists.
  ///
  /// In en, this message translates to:
  /// **'With grim installed, Trickster can sample the actual backdrop.'**
  String get settingsAccentWallpaperGrim;

  /// Label for the optional image sampled for the wallpaper accent source.
  ///
  /// In en, this message translates to:
  /// **'Accent image'**
  String get settingsAccentImage;

  /// Shown when no explicit accent image is selected.
  ///
  /// In en, this message translates to:
  /// **'Using wallpaper/screenshot'**
  String get settingsAccentImageNone;

  /// Button that opens the host image chooser for the accent image.
  ///
  /// In en, this message translates to:
  /// **'Choose image'**
  String get settingsAccentImageChoose;

  /// Accessible label for clearing the explicit accent image.
  ///
  /// In en, this message translates to:
  /// **'Clear image'**
  String get settingsAccentImageClear;

  /// Caption explaining the optional accent image and GIF support.
  ///
  /// In en, this message translates to:
  /// **'Sample colors from this image instead of the wallpaper or screenshot. GIF images are supported.'**
  String get settingsAccentImageCaption;

  /// Accessible label for copying an accent hex value.
  ///
  /// In en, this message translates to:
  /// **'Copy {hex}'**
  String settingsCopyHex(Object hex);

  /// Shown briefly after copying a hex value.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get settingsCopied;

  /// Display name of the OpenCode usage module.
  ///
  /// In en, this message translates to:
  /// **'OpenCode'**
  String get moduleOpencode;

  /// Accessible label for the OpenCode usage pill.
  ///
  /// In en, this message translates to:
  /// **'OpenCode, {window} {remaining}% left'**
  String opencodePill(String window, int remaining);

  /// Accessible hint for the OpenCode usage pill.
  ///
  /// In en, this message translates to:
  /// **'Opens the usage window'**
  String get opencodeHint;

  /// OpenCode Go allowance window name: the short rolling window.
  ///
  /// In en, this message translates to:
  /// **'Rolling'**
  String get opencodeWindowRolling;

  /// OpenCode Go allowance window name: the weekly window.
  ///
  /// In en, this message translates to:
  /// **'Weekly'**
  String get opencodeWindowWeekly;

  /// OpenCode Go allowance window name: the monthly window.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get opencodeWindowMonthly;

  /// One allowance window's used and remaining percentages.
  ///
  /// In en, this message translates to:
  /// **'{window} {used}% used, {remaining}% left'**
  String opencodeMeter(String window, int used, int remaining);

  /// Compact used percentage for a secondary allowance window.
  ///
  /// In en, this message translates to:
  /// **'{window} {used}%'**
  String opencodeShortMeter(String window, int used);

  /// When an allowance window refills.
  ///
  /// In en, this message translates to:
  /// **'resets {time}'**
  String opencodeResets(String time);

  /// Shown when an allowance window refuses requests until it resets.
  ///
  /// In en, this message translates to:
  /// **'limit reached'**
  String get opencodeLimited;

  /// Newest OpenCode session totals in the pill's hover label.
  ///
  /// In en, this message translates to:
  /// **'{tokens} tokens, {cost}'**
  String opencodeSession(String tokens, String cost);

  /// A US-dollar session cost; the amount is preformatted.
  ///
  /// In en, this message translates to:
  /// **'{cost} USD'**
  String opencodeCost(String cost);

  /// Label above the OpenCode Go allowance window choices.
  ///
  /// In en, this message translates to:
  /// **'Headline window'**
  String get settingsOpencodeMeter;

  /// Toggle that appends the newest OpenCode session's cost to the pill.
  ///
  /// In en, this message translates to:
  /// **'Session cost'**
  String get settingsOpencodeShowCost;

  /// Entry in the empty-bar context menu that opens the settings application.
  ///
  /// In en, this message translates to:
  /// **'Trickster Settings'**
  String get barMenuSettings;

  /// Display name of the apps module.
  ///
  /// In en, this message translates to:
  /// **'Apps'**
  String get moduleApps;

  /// Tooltip for a pinned launcher with at least one open window.
  ///
  /// In en, this message translates to:
  /// **'{name} — running'**
  String appsPinTooltipRunning(String name);

  /// Tooltip for a pinned launcher with no open window.
  ///
  /// In en, this message translates to:
  /// **'{name} — not running'**
  String appsPinTooltipIdle(String name);

  /// Tooltip for a running window icon: its title and workspace.
  ///
  /// In en, this message translates to:
  /// **'{title} — {workspace}'**
  String appsWindowTooltip(String title, String workspace);

  /// Apps menu entry that starts a pinned application.
  ///
  /// In en, this message translates to:
  /// **'Launch'**
  String get appsMenuLaunch;

  /// Apps menu entry that removes a pinned launcher.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get appsMenuUnpin;

  /// Apps menu entry that closes a running window.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get appsMenuClose;

  /// Apps menu submenu that moves a running window to another workspace.
  ///
  /// In en, this message translates to:
  /// **'Send to workspace'**
  String get appsMenuSendToWorkspace;

  /// Apps menu entry that pins a running window's desktop entry to the bar.
  ///
  /// In en, this message translates to:
  /// **'Pin to bar'**
  String get appsMenuPin;

  /// Heading above the ordered list of pinned launcher apps.
  ///
  /// In en, this message translates to:
  /// **'Pinned apps'**
  String get settingsAppsPinned;

  /// Caption shown while the Apps pin list is empty.
  ///
  /// In en, this message translates to:
  /// **'No pinned apps yet. Pin one from a running window\'\'s menu or add one below.'**
  String get settingsAppsPinnedEmpty;

  /// Heading above the installed-application search.
  ///
  /// In en, this message translates to:
  /// **'Add an application'**
  String get settingsAppsAdd;

  /// Accessible label for the installed-application search field.
  ///
  /// In en, this message translates to:
  /// **'Search applications'**
  String get settingsAppsSearch;

  /// Hint text inside the installed-application search field.
  ///
  /// In en, this message translates to:
  /// **'Filter by name or desktop id'**
  String get settingsAppsSearchHint;

  /// Caption shown while the installed-application catalog loads.
  ///
  /// In en, this message translates to:
  /// **'Loading installed applications…'**
  String get settingsAppsLoading;

  /// Caption shown when the desktop-application catalog is empty.
  ///
  /// In en, this message translates to:
  /// **'No installed applications found.'**
  String get settingsAppsNoApplications;

  /// Caption shown when the application search matches nothing.
  ///
  /// In en, this message translates to:
  /// **'No matching applications.'**
  String get settingsAppsNoMatches;

  /// Heading above the filtered installed-application candidates.
  ///
  /// In en, this message translates to:
  /// **'Installed applications'**
  String get settingsAppsInstalled;

  /// Accessible label for an installed-application candidate row.
  ///
  /// In en, this message translates to:
  /// **'Pin {name} to the bar'**
  String settingsAppsPin(String name);

  /// Accessible label for one pinned-application row.
  ///
  /// In en, this message translates to:
  /// **'Pinned: {name}'**
  String settingsAppsPinRow(String name);

  /// Accessible label for a pin's move-earlier button.
  ///
  /// In en, this message translates to:
  /// **'Move {name} earlier'**
  String settingsAppsMoveUp(String name);

  /// Accessible label for a pin's move-later button.
  ///
  /// In en, this message translates to:
  /// **'Move {name} later'**
  String settingsAppsMoveDown(String name);

  /// Accessible label for a pin's remove button.
  ///
  /// In en, this message translates to:
  /// **'Remove {name} from the bar'**
  String settingsAppsRemove(String name);

  /// Title of the always-visible drop target that starts a new module group.
  ///
  /// In en, this message translates to:
  /// **'New group'**
  String get settingsModuleGroupNew;

  /// Instruction inside the New group drop target.
  ///
  /// In en, this message translates to:
  /// **'Drag a module here to create a group'**
  String get settingsModuleGroupNewHint;

  /// Accessible hint on an existing module group drop target.
  ///
  /// In en, this message translates to:
  /// **'Drag a module here to add it to this group'**
  String get settingsModuleGroupJoinHint;

  /// Action that dissolves one module group.
  ///
  /// In en, this message translates to:
  /// **'Ungroup'**
  String get settingsModuleGroupUngroup;

  /// Accessible label for a group's ungroup action.
  ///
  /// In en, this message translates to:
  /// **'Ungroup {members}'**
  String settingsModuleGroupUngroupLabel(String members);

  /// Accessible label for removing one member from a module group.
  ///
  /// In en, this message translates to:
  /// **'Remove {name} from its group'**
  String settingsModuleGroupRemove(String name);

  /// Read-only summary under a bar name on the Modules page.
  ///
  /// In en, this message translates to:
  /// **'{side} · {thickness} px · {outputs}'**
  String settingsModulesBarSummary(String side, int thickness, String outputs);

  /// Accessible label for resetting one bar's module layout.
  ///
  /// In en, this message translates to:
  /// **'Reset {bar} modules'**
  String settingsModulesResetBar(String bar);

  /// Accessible label for one module row's actions button.
  ///
  /// In en, this message translates to:
  /// **'{module} actions'**
  String settingsModuleActionsLabel(String module);

  /// Action moving an enabled module to another lane.
  ///
  /// In en, this message translates to:
  /// **'Move to {zone}'**
  String settingsModuleMoveToZone(String zone);

  /// Action enabling an available module in a lane.
  ///
  /// In en, this message translates to:
  /// **'Add to {zone}'**
  String settingsModuleAddToZone(String zone);

  /// Action grouping one module with another module on the same bar.
  ///
  /// In en, this message translates to:
  /// **'Group with {module}'**
  String settingsModuleGroupWith(String module);

  /// Accessible hint on a placement lane drop target.
  ///
  /// In en, this message translates to:
  /// **'Drop modules in the {zone} zone'**
  String settingsModuleLaneHint(String zone);

  /// Tab label for the Modules drag workspace.
  ///
  /// In en, this message translates to:
  /// **'Modules'**
  String get settingsModulesTabModules;

  /// Tab label for the Groups workspace.
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get settingsModulesTabGroups;

  /// Heading above the shared module palette.
  ///
  /// In en, this message translates to:
  /// **'Module palette'**
  String get settingsModulesPalette;

  /// Hint for the shared module palette.
  ///
  /// In en, this message translates to:
  /// **'Drag a module into a zone'**
  String get settingsModulesPaletteHint;

  /// Hint on the palette when dragging an enabled module to remove it from a bar.
  ///
  /// In en, this message translates to:
  /// **'Drop here to remove from {bar}'**
  String settingsModulesPaletteRemoveHint(String bar);

  /// Accessible label for a row's remove control.
  ///
  /// In en, this message translates to:
  /// **'Remove {module} from {bar}'**
  String settingsModuleRemoveFromBar(String module, String bar);

  /// Overflow action that removes a module from the selected bar.
  ///
  /// In en, this message translates to:
  /// **'Remove from bar'**
  String get settingsModuleRemove;

  /// Accessible availability badge on a module or group member.
  ///
  /// In en, this message translates to:
  /// **'Unavailable: {reason}'**
  String settingsModuleUnavailableBadge(String reason);

  /// Badge on a configured group member that is disabled on the bar.
  ///
  /// In en, this message translates to:
  /// **'Off on this bar'**
  String get settingsModuleDisabledBadge;

  /// Accessible state of a palette chip already enabled on the selected bar.
  ///
  /// In en, this message translates to:
  /// **'On this bar'**
  String get settingsModulePaletteOnBar;

  /// Accessible label for adding a palette module to the selected bar.
  ///
  /// In en, this message translates to:
  /// **'Add {module} to {bar}'**
  String settingsModuleAddToBar(String module, String bar);

  /// Accessible label for an unavailable palette chip.
  ///
  /// In en, this message translates to:
  /// **'{module}: {reason}'**
  String settingsModulePaletteUnavailable(String module, String reason);

  /// Heading for the enabled modules not in a group on the Groups tab.
  ///
  /// In en, this message translates to:
  /// **'Not in a group'**
  String get settingsModuleGroupPalette;

  /// Hint on the ungrouped module drop area.
  ///
  /// In en, this message translates to:
  /// **'Drag a member here to remove it from its group'**
  String get settingsModuleGroupPaletteHint;

  /// Shown when the ungrouped module palette is empty.
  ///
  /// In en, this message translates to:
  /// **'Every enabled module is in a group'**
  String get settingsModuleGroupPaletteEmpty;

  /// Group action starting a new group with one module.
  ///
  /// In en, this message translates to:
  /// **'New group with {module}'**
  String settingsModuleGroupNewWith(String module);

  /// Group action adding a module to an existing group.
  ///
  /// In en, this message translates to:
  /// **'Add {module} to {group}'**
  String settingsModuleGroupAddChip(String module, String group);

  /// Group action moving a member earlier inside its group.
  ///
  /// In en, this message translates to:
  /// **'Move earlier in group'**
  String get settingsModuleGroupMoveEarlier;

  /// Group action moving a member later inside its group.
  ///
  /// In en, this message translates to:
  /// **'Move later in group'**
  String get settingsModuleGroupMoveLater;

  /// Group action moving a member to another group.
  ///
  /// In en, this message translates to:
  /// **'Move to {group}'**
  String settingsModuleGroupMoveTo(String group);

  /// Accessible label for a group member's overflow actions.
  ///
  /// In en, this message translates to:
  /// **'{member} group actions'**
  String settingsModuleGroupActionsLabel(String member);

  /// Temperature value with its Fahrenheit unit.
  ///
  /// In en, this message translates to:
  /// **'{value}°F'**
  String temperatureFahrenheit(String value);

  /// Display name of the weather module.
  ///
  /// In en, this message translates to:
  /// **'Weather'**
  String get moduleWeather;

  /// Accessible label for the weather pill.
  ///
  /// In en, this message translates to:
  /// **'Weather, {temperature}'**
  String weatherPill(String temperature);

  /// Hint for clicking the weather pill to open the forecast panel.
  ///
  /// In en, this message translates to:
  /// **'Opens the forecast'**
  String get weatherHint;

  /// Accessible label for the weather forecast panel.
  ///
  /// In en, this message translates to:
  /// **'Weather forecast'**
  String get weatherForecastTitle;

  /// Message shown in the forecast panel when no live weather sample is available.
  ///
  /// In en, this message translates to:
  /// **'Weather unavailable'**
  String get weatherUnavailable;

  /// Button text and accessible label for opening the wttr.in page from the forecast panel.
  ///
  /// In en, this message translates to:
  /// **'Open wttr.in'**
  String get weatherForecastOpenWttr;

  /// Chance of rain for one forecast day.
  ///
  /// In en, this message translates to:
  /// **'Rain {value}%'**
  String weatherChanceOfRain(int value);

  /// Forecast high temperature phrase.
  ///
  /// In en, this message translates to:
  /// **'High {temperature}'**
  String weatherHigh(String temperature);

  /// Forecast low temperature phrase.
  ///
  /// In en, this message translates to:
  /// **'Low {temperature}'**
  String weatherLow(String temperature);

  /// Forecast sunrise time phrase.
  ///
  /// In en, this message translates to:
  /// **'Sunrise {time}'**
  String weatherSunrise(String time);

  /// Forecast sunset time phrase.
  ///
  /// In en, this message translates to:
  /// **'Sunset {time}'**
  String weatherSunset(String time);

  /// Compact temperature value with the degree symbol only.
  ///
  /// In en, this message translates to:
  /// **'{value}°'**
  String weatherDegrees(String value);

  /// Weather tooltip feels-like phrase.
  ///
  /// In en, this message translates to:
  /// **'feels like {temperature}'**
  String weatherFeelsLike(String temperature);

  /// Weather tooltip humidity phrase.
  ///
  /// In en, this message translates to:
  /// **'humidity {value}%'**
  String weatherHumidity(int value);

  /// Wind speed in kilometres per hour.
  ///
  /// In en, this message translates to:
  /// **'{value} km/h'**
  String weatherKmph(String value);

  /// Wind speed in miles per hour.
  ///
  /// In en, this message translates to:
  /// **'{value} mph'**
  String weatherMph(String value);

  /// Weather tooltip wind phrase without a direction.
  ///
  /// In en, this message translates to:
  /// **'wind {speed}'**
  String weatherWind(String speed);

  /// Weather tooltip wind phrase with a compass direction.
  ///
  /// In en, this message translates to:
  /// **'wind {speed} {direction}'**
  String weatherWindDirection(String speed, String direction);

  /// Label for the weather module's city/place option.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get settingsWeatherLocation;

  /// Placeholder for the weather module's automatic IP location.
  ///
  /// In en, this message translates to:
  /// **'Auto (by IP)'**
  String get settingsWeatherLocationHint;

  /// Label above the weather module's temperature unit choices.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get settingsWeatherUnits;

  /// Weather unit choice for degrees Celsius.
  ///
  /// In en, this message translates to:
  /// **'°C'**
  String get settingsWeatherUnitsCelsius;

  /// Weather unit choice for degrees Fahrenheit.
  ///
  /// In en, this message translates to:
  /// **'°F'**
  String get settingsWeatherUnitsFahrenheit;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
