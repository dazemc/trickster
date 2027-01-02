import 'dart:convert';
import 'dart:ui';

import 'package:equatable/equatable.dart';

import 'package:trickster/src/layout/system_bar.dart';

/// Where the bar's accent comes from.
enum AccentSource {
  custom('custom'),
  wallpaper('wallpaper');

  const AccentSource(this.wire);

  final String wire;

  static AccentSource parse(Object? value) {
    if (value == null) {
      return AccentSource.custom;
    }
    for (final source in AccentSource.values) {
      if (source.wire == value) {
        return source;
      }
    }
    throw FormatException(
      'settings.accent_source must be one of '
      '${AccentSource.values.map((source) => source.wire).join(', ')}',
    );
  }
}

/// Per-display appearance overrides keyed by connector; absent keys fall
/// back to the global appearance settings on [BarSettings].
class DisplayAppearance extends Equatable {
  const DisplayAppearance({
    this.accent,
    this.accentSource,
    this.accentWallpaperPick,
  });

  final Color? accent;
  final AccentSource? accentSource;
  final String? accentWallpaperPick;

  bool get isEmpty =>
      accent == null && accentSource == null && accentWallpaperPick == null;

  @override
  List<Object?> get props => [accent, accentSource, accentWallpaperPick];

  Map<String, Object?> toJson() => {
    if (accent != null)
      'accent':
          '#${accent!.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
    if (accentSource != null) 'accent_source': accentSource!.wire,
    if (accentWallpaperPick != null)
      'accent_wallpaper_pick': accentWallpaperPick,
  };

  static DisplayAppearance fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException(
        'settings.display_appearance values must be objects',
      );
    }
    final accent = json['accent'];
    final parsedAccent = colorFromHex(accent);
    if (accent != null && parsedAccent == null) {
      throw FormatException(
        'display appearance accent must be #RRGGBB: $accent',
      );
    }
    final pick = json['accent_wallpaper_pick'];
    if (pick != null && (pick is! String || colorFromHex(pick) == null)) {
      throw const FormatException('display appearance pick must be #RRGGBB');
    }
    return DisplayAppearance(
      accent: parsedAccent,
      accentSource: json['accent_source'] == null
          ? null
          : AccentSource.parse(json['accent_source']),
      accentWallpaperPick: pick as String?,
    );
  }
}

/// Where a module sits along the strip's main axis.
enum ModuleZone {
  leading('leading'),
  center('center'),
  trailing('trailing');

  const ModuleZone(this.wire);

  final String wire;

  static ModuleZone parse(Object? value) {
    for (final zone in ModuleZone.values) {
      if (zone.wire == value) {
        return zone;
      }
    }
    throw FormatException(
      'settings.module_placement values must be one of '
      '${ModuleZone.values.map((zone) => zone.wire).join(', ')}',
    );
  }
}

/// The zone a module takes when `module_placement` does not name it,
/// mirroring Denial's bar: Apps leading, workspaces centered, rest trailing.
ModuleZone defaultModuleZone(String module) {
  return switch (module) {
    'apps' => ModuleZone.leading,
    'workspaces' => ModuleZone.center,
    _ => ModuleZone.trailing,
  };
}

const _unset = Object();

/// Typed options for the CPU meter.
class CpuOptions extends Equatable {
  const CpuOptions({
    this.warn = 0.85,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
    this.showLoadAverage = true,
  });

  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  /// Whether the tooltip appends normalized 1/5/15-minute load averages.
  final bool showLoadAverage;

  @override
  List<Object?> get props => [
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
    sparkline,
    showLoadAverage,
  ];

  Map<String, Object?> toJson() => {
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
    'sparkline': sparkline,
    'show_load_average': showLoadAverage,
  };

  CpuOptions copyWith({
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
    bool? sparkline,
    bool? showLoadAverage,
  }) {
    return CpuOptions(
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
      sparkline: sparkline ?? this.sparkline,
      showLoadAverage: showLoadAverage ?? this.showLoadAverage,
    );
  }

  /// [legacy] is the retired shared `meter` object, consulted when this
  /// document predates per-meter options.
  static CpuOptions fromJson(Object? json, {Object? legacy}) {
    if (json == null && legacy == null) {
      return const CpuOptions();
    }
    if (json != null && json is! Map<String, dynamic>) {
      throw const FormatException('settings.cpu must be an object');
    }
    final decoded = json is Map<String, dynamic>
        ? json
        : const <String, dynamic>{};
    final warn = _ratio(decoded['warn'], 'settings.cpu.warn') ?? 0.85;
    final critical =
        _ratio(decoded['critical'], 'settings.cpu.critical') ?? 0.95;
    if (warn >= critical) {
      throw const FormatException('settings.cpu.warn must be below critical');
    }
    return CpuOptions(
      warn: warn,
      critical: critical,
      captionSource: _captionSource(decoded, legacy),
      captionPrefix: _prefix(decoded['caption_prefix']),
      warnColor: _meterColor(decoded['warn_color'], 'settings.cpu.warn_color'),
      criticalColor: _meterColor(
        decoded['critical_color'],
        'settings.cpu.critical_color',
      ),
      sparkline: _sparkline(decoded, legacy),
      showLoadAverage: decoded['show_load_average'] as bool? ?? true,
    );
  }
}

/// Typed options for the RAM meter. The metric has no device name, so the
/// caption source is limited to the generic tag or a custom prefix.
class RamOptions extends Equatable {
  const RamOptions({
    this.warn = 0.85,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
  });

  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  @override
  List<Object?> get props => [
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
    sparkline,
  ];

  Map<String, Object?> toJson() => {
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
    'sparkline': sparkline,
  };

  RamOptions copyWith({
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
    bool? sparkline,
  }) {
    return RamOptions(
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
      sparkline: sparkline ?? this.sparkline,
    );
  }

  static RamOptions fromJson(Object? json) {
    if (json == null) {
      return const RamOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.ram must be an object');
    }
    final warn = _ratio(json['warn'], 'settings.ram.warn') ?? 0.85;
    final critical = _ratio(json['critical'], 'settings.ram.critical') ?? 0.95;
    if (warn >= critical) {
      throw const FormatException('settings.ram.warn must be below critical');
    }
    final captionSource = MeterCaptionSource.parse(json['caption_source']);
    if (captionSource == MeterCaptionSource.device) {
      throw const FormatException(
        'settings.ram.caption_source must be generic or custom',
      );
    }
    return RamOptions(
      warn: warn,
      critical: critical,
      captionSource: captionSource,
      captionPrefix: _prefix(json['caption_prefix']),
      warnColor: _meterColor(json['warn_color'], 'settings.ram.warn_color'),
      criticalColor: _meterColor(
        json['critical_color'],
        'settings.ram.critical_color',
      ),
      sparkline: json['sparkline'] as bool? ?? true,
    );
  }
}

/// Typed options for the temperature meter. Thresholds are Celsius, not
/// fractions, and the metric has no device-name caption source.
class TemperatureOptions extends Equatable {
  const TemperatureOptions({
    this.warn = 80,
    this.critical = 95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
  });

  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  @override
  List<Object?> get props => [
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
    sparkline,
  ];

  Map<String, Object?> toJson() => {
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
    'sparkline': sparkline,
  };

  TemperatureOptions copyWith({
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
    bool? sparkline,
  }) {
    return TemperatureOptions(
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
      sparkline: sparkline ?? this.sparkline,
    );
  }

  static TemperatureOptions fromJson(Object? json) {
    if (json == null) {
      return const TemperatureOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.temperature must be an object');
    }
    final warn = _celsius(json['warn'], 'settings.temperature.warn') ?? 80;
    final critical =
        _celsius(json['critical'], 'settings.temperature.critical') ?? 95;
    if (warn >= critical) {
      throw const FormatException(
        'settings.temperature.warn must be below critical',
      );
    }
    final captionSource = MeterCaptionSource.parse(json['caption_source']);
    if (captionSource == MeterCaptionSource.device) {
      throw const FormatException(
        'settings.temperature.caption_source must be generic or custom',
      );
    }
    return TemperatureOptions(
      warn: warn,
      critical: critical,
      captionSource: captionSource,
      captionPrefix: _prefix(json['caption_prefix']),
      warnColor: _meterColor(
        json['warn_color'],
        'settings.temperature.warn_color',
      ),
      criticalColor: _meterColor(
        json['critical_color'],
        'settings.temperature.critical_color',
      ),
      sparkline: json['sparkline'] as bool? ?? true,
    );
  }
}

/// Typed options for the disk meter.
class DiskOptions extends Equatable {
  const DiskOptions({
    this.path = '/',
    this.warn = 0.80,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
  });

  final String path;
  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  @override
  List<Object?> get props => [
    path,
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
  ];

  Map<String, Object?> toJson() => {
    'path': path,
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
  };

  DiskOptions copyWith({
    String? path,
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
  }) {
    return DiskOptions(
      path: path ?? this.path,
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
    );
  }

  static DiskOptions fromJson(Object? json) {
    if (json == null) {
      return const DiskOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.disk must be an object');
    }
    final warn = _ratio(json['warn'], 'settings.disk.warn') ?? 0.80;
    final critical = _ratio(json['critical'], 'settings.disk.critical') ?? 0.95;
    if (warn >= critical) {
      throw const FormatException('settings.disk.warn must be below critical');
    }
    final captionSource = MeterCaptionSource.parse(json['caption_source']);
    if (captionSource == MeterCaptionSource.device) {
      throw const FormatException(
        'settings.disk.caption_source must be generic or custom',
      );
    }
    return DiskOptions(
      path: _diskPath(json['path']) ?? '/',
      warn: warn,
      critical: critical,
      captionSource: captionSource,
      captionPrefix: _prefix(json['caption_prefix']),
      warnColor: _meterColor(json['warn_color'], 'settings.disk.warn_color'),
      criticalColor: _meterColor(
        json['critical_color'],
        'settings.disk.critical_color',
      ),
    );
  }
}

/// Typed options for the network pill. `interface` null means auto: the
/// active physical interface. A pinned name may be virtual (a bond, bridge, or
/// tunnel) because pinning is explicit.
class NetworkOptions extends Equatable {
  const NetworkOptions({this.interface, this.showRates = true});

  /// Linux imposes IFNAMSIZ (16) including the terminating NUL.
  static const int maxInterfaceLength = 15;
  static final RegExp _interfacePattern = RegExp(r'^[A-Za-z0-9_.@-]+$');

  static bool isValidInterface(String value) {
    return value.isNotEmpty &&
        value.length <= maxInterfaceLength &&
        value != '.' &&
        value != '..' &&
        _interfacePattern.hasMatch(value);
  }

  final String? interface;
  final bool showRates;

  @override
  List<Object?> get props => [interface, showRates];

  Map<String, Object?> toJson() => {
    if (interface != null) 'interface': interface,
    'show_rates': showRates,
  };

  NetworkOptions copyWith({Object? interface = _unset, bool? showRates}) {
    return NetworkOptions(
      interface: identical(interface, _unset)
          ? this.interface
          : interface as String?,
      showRates: showRates ?? this.showRates,
    );
  }

  static NetworkOptions fromJson(Object? json) {
    if (json == null) {
      return const NetworkOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.network must be an object');
    }
    final interface = json['interface'];
    if (interface != null && interface is! String) {
      throw const FormatException(
        'settings.network.interface must be an interface name',
      );
    }
    final name = interface is String ? interface.trim() : null;
    if (name != null && name.isNotEmpty && !isValidInterface(name)) {
      throw const FormatException(
        'settings.network.interface must be a Linux interface name',
      );
    }
    final showRates = json['show_rates'];
    if (showRates != null && showRates is! bool) {
      throw const FormatException('settings.network.show_rates must be a bool');
    }
    return NetworkOptions(
      interface: name == null || name.isEmpty ? null : name,
      showRates: showRates as bool? ?? true,
    );
  }
}

/// Typed options for the GPU meter; the same shape as the CPU's meter keys.
class GpuOptions extends Equatable {
  const GpuOptions({
    this.warn = 0.85,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
  });

  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  @override
  List<Object?> get props => [
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
    sparkline,
  ];

  Map<String, Object?> toJson() => {
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
    'sparkline': sparkline,
  };

  GpuOptions copyWith({
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
    bool? sparkline,
  }) {
    return GpuOptions(
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
      sparkline: sparkline ?? this.sparkline,
    );
  }

  /// [legacy] is the retired shared `meter` object, consulted when this
  /// document predates per-meter options.
  static GpuOptions fromJson(Object? json, {Object? legacy}) {
    if (json == null && legacy == null) {
      return const GpuOptions();
    }
    if (json != null && json is! Map<String, dynamic>) {
      throw const FormatException('settings.gpu must be an object');
    }
    final decoded = json is Map<String, dynamic>
        ? json
        : const <String, dynamic>{};
    final warn = _ratio(decoded['warn'], 'settings.gpu.warn') ?? 0.85;
    final critical =
        _ratio(decoded['critical'], 'settings.gpu.critical') ?? 0.95;
    if (warn >= critical) {
      throw const FormatException('settings.gpu.warn must be below critical');
    }
    return GpuOptions(
      warn: warn,
      critical: critical,
      captionSource: _captionSource(decoded, legacy),
      captionPrefix: _prefix(decoded['caption_prefix']),
      warnColor: _meterColor(decoded['warn_color'], 'settings.gpu.warn_color'),
      criticalColor: _meterColor(
        decoded['critical_color'],
        'settings.gpu.critical_color',
      ),
      sparkline: _sparkline(decoded, legacy),
    );
  }
}

/// Typed options for the per-GPU VRAM meter.
class VramOptions extends Equatable {
  const VramOptions({
    this.warn = 0.85,
    this.critical = 0.95,
    this.captionSource = MeterCaptionSource.generic,
    this.captionPrefix,
    this.warnColor,
    this.criticalColor,
    this.sparkline = true,
  });

  final double warn;
  final double critical;
  final MeterCaptionSource captionSource;

  /// Caption text when [captionSource] is custom.
  final String? captionPrefix;

  /// Threshold tints; null keeps the shell defaults.
  final Color? warnColor;
  final Color? criticalColor;

  /// Whether the recent-history sparkline renders.
  final bool sparkline;

  @override
  List<Object?> get props => [
    warn,
    critical,
    captionSource,
    captionPrefix,
    warnColor,
    criticalColor,
    sparkline,
  ];

  Map<String, Object?> toJson() => {
    'warn': warn,
    'critical': critical,
    'caption_source': captionSource.name,
    if (captionPrefix != null) 'caption_prefix': captionPrefix,
    if (warnColor != null) 'warn_color': _hex(warnColor!),
    if (criticalColor != null) 'critical_color': _hex(criticalColor!),
    'sparkline': sparkline,
  };

  VramOptions copyWith({
    double? warn,
    double? critical,
    MeterCaptionSource? captionSource,
    Object? captionPrefix = _unset,
    Object? warnColor = _unset,
    Object? criticalColor = _unset,
    bool? sparkline,
  }) {
    return VramOptions(
      warn: warn ?? this.warn,
      critical: critical ?? this.critical,
      captionSource: captionSource ?? this.captionSource,
      captionPrefix: identical(captionPrefix, _unset)
          ? this.captionPrefix
          : captionPrefix as String?,
      warnColor: identical(warnColor, _unset)
          ? this.warnColor
          : warnColor as Color?,
      criticalColor: identical(criticalColor, _unset)
          ? this.criticalColor
          : criticalColor as Color?,
      sparkline: sparkline ?? this.sparkline,
    );
  }

  static VramOptions fromJson(Object? json) {
    if (json == null) {
      return const VramOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.vram must be an object');
    }
    final warn = _ratio(json['warn'], 'settings.vram.warn') ?? 0.85;
    final critical = _ratio(json['critical'], 'settings.vram.critical') ?? 0.95;
    if (warn >= critical) {
      throw const FormatException('settings.vram.warn must be below critical');
    }
    return VramOptions(
      warn: warn,
      critical: critical,
      captionSource: MeterCaptionSource.parse(json['caption_source']),
      captionPrefix: _prefix(json['caption_prefix']),
      warnColor: _meterColor(json['warn_color'], 'settings.vram.warn_color'),
      criticalColor: _meterColor(
        json['critical_color'],
        'settings.vram.critical_color',
      ),
      sparkline: json['sparkline'] as bool? ?? true,
    );
  }
}

/// Typed options for the clock pill.
enum ClockFormat {
  locale('locale'),
  hour24('24h'),
  hour12('12h');

  const ClockFormat(this.wire);

  final String wire;

  static ClockFormat parse(Object? value) {
    if (value == null) {
      return ClockFormat.locale;
    }
    for (final format in ClockFormat.values) {
      if (format.wire == value) {
        return format;
      }
    }
    throw FormatException(
      'settings.clock.format must be one of '
      '${ClockFormat.values.map((format) => format.wire).join(', ')}',
    );
  }
}

/// How much of the date the clock's caption shows.
enum ClockDateStyle {
  short('short'),
  long('long'),
  weekday('weekday');

  const ClockDateStyle(this.wire);

  final String wire;

  static ClockDateStyle parse(Object? value) {
    if (value == null) {
      return ClockDateStyle.short;
    }
    for (final style in ClockDateStyle.values) {
      if (style.wire == value) {
        return style;
      }
    }
    throw FormatException(
      'settings.clock.date_style must be one of '
      '${ClockDateStyle.values.map((style) => style.wire).join(', ')}',
    );
  }
}

class ClockOptions extends Equatable {
  const ClockOptions({
    this.format = ClockFormat.locale,
    this.showDate = true,
    this.showSeconds = false,
    this.dateStyle = ClockDateStyle.short,
  });

  final ClockFormat format;

  /// Whether the date caption renders beside the time. Vertical strips drop
  /// it regardless.
  final bool showDate;

  /// Whether seconds join the time; the clock then ticks every second.
  final bool showSeconds;

  /// How much of the date the caption shows.
  final ClockDateStyle dateStyle;

  @override
  List<Object?> get props => [format, showDate, showSeconds, dateStyle];

  ClockOptions copyWith({
    ClockFormat? format,
    bool? showDate,
    bool? showSeconds,
    ClockDateStyle? dateStyle,
  }) {
    return ClockOptions(
      format: format ?? this.format,
      showDate: showDate ?? this.showDate,
      showSeconds: showSeconds ?? this.showSeconds,
      dateStyle: dateStyle ?? this.dateStyle,
    );
  }

  Map<String, Object?> toJson() => {
    'format': format.wire,
    'show_date': showDate,
    'show_seconds': showSeconds,
    'date_style': dateStyle.wire,
  };

  static ClockOptions fromJson(Object? json) {
    if (json == null) {
      return const ClockOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.clock must be an object');
    }
    return ClockOptions(
      format: ClockFormat.parse(json['format']),
      showDate: (json['show_date'] as bool?) ?? true,
      showSeconds: (json['show_seconds'] as bool?) ?? false,
      dateStyle: ClockDateStyle.parse(json['date_style']),
    );
  }
}

/// Typed options for the strip's material.
class AppearanceOptions extends Equatable {
  const AppearanceOptions({
    this.blur = true,
    this.accentImage,
    this.popupOpacity = defaultPopupOpacity,
  });

  /// Whether the pills may sit on the compositor's blur when the host
  /// advertises it; false forces the opaque fill.
  final bool blur;

  /// Local image sampled for the accent when the wallpaper source is active;
  /// null samples the host wallpaper or the grim screenshot fallback.
  final String? accentImage;

  /// Opacity of the calendar and weather forecast popup fills; `1` is the
  /// shipped full look.
  final double popupOpacity;

  static const double defaultPopupOpacity = 1;

  @override
  List<Object?> get props => [blur, accentImage, popupOpacity];

  AppearanceOptions copyWith({
    bool? blur,
    Object? accentImage = _unset,
    double? popupOpacity,
  }) {
    return AppearanceOptions(
      blur: blur ?? this.blur,
      accentImage: identical(accentImage, _unset)
          ? this.accentImage
          : accentImage as String?,
      popupOpacity: (popupOpacity ?? this.popupOpacity)
          .clamp(0.0, 1.0)
          .toDouble(),
    );
  }

  Map<String, Object?> toJson() => {
    'blur': blur,
    if (accentImage != null) 'accent_image': accentImage,
    'popup_opacity': popupOpacity,
  };

  static AppearanceOptions fromJson(Object? json) {
    if (json == null) {
      return const AppearanceOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.appearance must be an object');
    }
    final accentImage = json['accent_image'];
    if (accentImage != null && accentImage is! String) {
      throw const FormatException(
        'settings.appearance.accent_image must be a string or null',
      );
    }
    final popupOpacity = json['popup_opacity'];
    if (popupOpacity != null && popupOpacity is! num) {
      throw const FormatException(
        'settings.appearance.popup_opacity must be a number',
      );
    }
    final trimmed = accentImage is String ? accentImage.trim() : null;
    return AppearanceOptions(
      blur: (json['blur'] as bool?) ?? true,
      accentImage: trimmed == null || trimmed.isEmpty ? null : trimmed,
      popupOpacity: popupOpacity is num
          ? popupOpacity.toDouble().clamp(0.0, 1.0).toDouble()
          : defaultPopupOpacity,
    );
  }
}

/// How much of the media pill the bar shows.
enum MediaMode {
  full('full'),
  semi('semi'),
  compact('compact');

  const MediaMode(this.wire);

  final String wire;

  static MediaMode parse(Object? value) {
    if (value == null) {
      return MediaMode.semi;
    }
    for (final mode in MediaMode.values) {
      if (mode.wire == value) {
        return mode;
      }
    }
    throw FormatException(
      'settings.media.mode must be one of '
      '${MediaMode.values.map((mode) => mode.wire).join(', ')}',
    );
  }
}

/// Typed options for the media pill.
class MediaOptions extends Equatable {
  const MediaOptions({
    this.mode = MediaMode.semi,
    this.bars = defaultBars,
    this.volumeStep = defaultVolumeStep,
    this.volumeOsd = defaultVolumeOsd,
    this.autoHide = defaultAutoHide,
  });

  /// The display mode the pill shows; right-clicking cycles it and saves the
  /// new mode to the document.
  final MediaMode mode;

  /// Bars the equalizer mark paints; the analyzer's bands fold into them.
  final int bars;

  /// Percent the sink moves per wheel notch over the volume readout.
  final int volumeStep;

  /// Whether sink volume and mute changes show the automatic volume overlay.
  final bool volumeOsd;

  /// Whether the pill hides while no player is playing or paused.
  final bool autoHide;

  static const int defaultBars = 4;
  static const int minBars = 3;
  static const int maxBars = 12;
  static const int defaultVolumeStep = 5;
  static const int minVolumeStep = 1;
  static const int maxVolumeStep = 25;
  static const bool defaultVolumeOsd = true;
  static const bool defaultAutoHide = true;

  @override
  List<Object?> get props => [mode, bars, volumeStep, volumeOsd, autoHide];

  MediaOptions copyWith({
    MediaMode? mode,
    int? bars,
    int? volumeStep,
    bool? volumeOsd,
    bool? autoHide,
  }) => MediaOptions(
    mode: mode ?? this.mode,
    bars: bars ?? this.bars,
    volumeStep: volumeStep ?? this.volumeStep,
    volumeOsd: volumeOsd ?? this.volumeOsd,
    autoHide: autoHide ?? this.autoHide,
  );

  Map<String, Object?> toJson() => {
    'mode': mode.wire,
    'bars': bars,
    'volume_step': volumeStep,
    'volume_osd': volumeOsd,
    'auto_hide': autoHide,
  };

  static MediaOptions fromJson(Object? json) {
    if (json == null) {
      return const MediaOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.media must be an object');
    }
    final bars = json['bars'];
    final volumeStep = json['volume_step'];
    final volumeOsd = json['volume_osd'];
    final autoHide = json['auto_hide'];
    if (bars != null && bars is! num) {
      throw const FormatException('settings.media.bars must be a number');
    }
    if (volumeStep != null && volumeStep is! num) {
      throw const FormatException(
        'settings.media.volume_step must be a number',
      );
    }
    if (volumeOsd != null && volumeOsd is! bool) {
      throw const FormatException(
        'settings.media.volume_osd must be a boolean',
      );
    }
    if (autoHide != null && autoHide is! bool) {
      throw const FormatException('settings.media.auto_hide must be a boolean');
    }
    return MediaOptions(
      mode: MediaMode.parse(json['mode']),
      bars: bars is num
          ? bars.toInt().clamp(MediaOptions.minBars, MediaOptions.maxBars)
          : MediaOptions.defaultBars,
      volumeStep: volumeStep is num
          ? volumeStep.toInt().clamp(
              MediaOptions.minVolumeStep,
              MediaOptions.maxVolumeStep,
            )
          : MediaOptions.defaultVolumeStep,
      volumeOsd: volumeOsd is bool ? volumeOsd : MediaOptions.defaultVolumeOsd,
      autoHide: autoHide is bool ? autoHide : MediaOptions.defaultAutoHide,
    );
  }
}

/// Which OpenCode Go allowance window the pill headlines.
enum OpencodeMeter {
  rolling('rolling'),
  weekly('weekly'),
  monthly('monthly');

  const OpencodeMeter(this.wire);

  final String wire;

  static OpencodeMeter parse(Object? value) {
    if (value == null) {
      return OpencodeMeter.rolling;
    }
    for (final meter in OpencodeMeter.values) {
      if (meter.wire == value) {
        return meter;
      }
    }
    throw FormatException(
      'settings.opencode.meter must be one of '
      '${OpencodeMeter.values.map((meter) => meter.wire).join(', ')}',
    );
  }
}

/// Typed options for the OpenCode usage pill.
class OpencodeOptions extends Equatable {
  const OpencodeOptions({
    this.meter = OpencodeMeter.rolling,
    this.showCost = true,
  });

  /// The Go allowance window the pill headlines; the tooltip always carries
  /// all three.
  final OpencodeMeter meter;

  /// Whether the newest session's cost joins the headline.
  final bool showCost;

  @override
  List<Object?> get props => [meter, showCost];

  Map<String, Object?> toJson() => {'meter': meter.wire, 'show_cost': showCost};

  OpencodeOptions copyWith({OpencodeMeter? meter, bool? showCost}) {
    return OpencodeOptions(
      meter: meter ?? this.meter,
      showCost: showCost ?? this.showCost,
    );
  }

  static OpencodeOptions fromJson(Object? json) {
    if (json == null) {
      return const OpencodeOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.opencode must be an object');
    }
    final showCost = json['show_cost'];
    if (showCost != null && showCost is! bool) {
      throw const FormatException('settings.opencode.show_cost must be a bool');
    }
    return OpencodeOptions(
      meter: OpencodeMeter.parse(json['meter']),
      showCost: showCost as bool? ?? true,
    );
  }
}

/// Temperature and wind scale for the weather pill.
enum WeatherUnits {
  celsius('celsius'),
  fahrenheit('fahrenheit');

  const WeatherUnits(this.wire);

  final String wire;

  static WeatherUnits parse(Object? value) {
    if (value == null) {
      return WeatherUnits.celsius;
    }
    for (final units in WeatherUnits.values) {
      if (units.wire == value) {
        return units;
      }
    }
    throw FormatException(
      'settings.weather.units must be one of '
      '${WeatherUnits.values.map((units) => units.wire).join(', ')}',
    );
  }
}

/// Typed options for the weather pill. [location] is an optional city/place
/// override; null or empty uses wttr.in's automatic IP-based location.
class WeatherOptions extends Equatable {
  const WeatherOptions({this.location, this.units = WeatherUnits.celsius});

  final String? location;
  final WeatherUnits units;

  @override
  List<Object?> get props => [location, units];

  /// Absent defaults are omitted so a default weather block adds no noise.
  Map<String, Object?> toJson() => {
    if (location != null && location!.isNotEmpty) 'location': location,
    if (units != WeatherUnits.celsius) 'units': units.wire,
  };

  WeatherOptions copyWith({Object? location = _unset, WeatherUnits? units}) {
    final nextLocation = identical(location, _unset)
        ? this.location
        : (location is String ? location.trim() : null);
    return WeatherOptions(
      location: nextLocation == null || nextLocation.isEmpty
          ? null
          : nextLocation,
      units: units ?? this.units,
    );
  }

  static WeatherOptions fromJson(Object? json) {
    if (json == null) {
      return const WeatherOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.weather must be an object');
    }
    final rawLocation = json['location'];
    if (rawLocation != null && rawLocation is! String) {
      throw const FormatException('settings.weather.location must be a string');
    }
    final trimmed = rawLocation is String ? rawLocation.trim() : '';
    return WeatherOptions(
      location: trimmed.isEmpty ? null : trimmed,
      units: WeatherUnits.parse(json['units']),
    );
  }
}

/// Typed options for the battery pill.
class BatteryOptions extends Equatable {
  const BatteryOptions({this.warn = 20, this.critical = 10});

  final int warn;
  final int critical;

  @override
  List<Object?> get props => [warn, critical];

  Map<String, Object?> toJson() => {'warn': warn, 'critical': critical};

  static BatteryOptions fromJson(Object? json) {
    if (json == null) {
      return const BatteryOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.battery must be an object');
    }
    final warn = _percent(json['warn'], 'settings.battery.warn') ?? 20;
    final critical =
        _percent(json['critical'], 'settings.battery.critical') ?? 10;
    if (critical >= warn) {
      throw const FormatException(
        'settings.battery.critical must be below warn',
      );
    }
    return BatteryOptions(warn: warn, critical: critical);
  }
}

/// Where meter captions come from.
enum MeterCaptionSource {
  generic,
  device,
  custom;

  static MeterCaptionSource parse(Object? value) {
    if (value == null) {
      return MeterCaptionSource.generic;
    }
    for (final source in MeterCaptionSource.values) {
      if (source.name == value) {
        return source;
      }
    }
    throw FormatException(
      'caption_source must be one of '
      '${MeterCaptionSource.values.map((source) => source.name).join(', ')}',
    );
  }
}

/// Caption source for one meter, falling back to the retired shared `meter`
/// object when the document predates per-meter options.
MeterCaptionSource _captionSource(
  Map<String, dynamic> decoded,
  Object? legacy,
) {
  final legacyMap = legacy is Map<String, dynamic> ? legacy : null;
  return MeterCaptionSource.parse(
    decoded['caption_source'] ?? legacyMap?['caption_source'],
  );
}

/// `#RRGGBB` for a meter threshold tint.
String _hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A threshold tint: `#RRGGBB`, rejected with [key] in the message otherwise.
Color? _meterColor(Object? value, String key) {
  if (value == null) {
    return null;
  }
  final color = colorFromHex(value);
  if (color == null) {
    throw FormatException('$key must be #RRGGBB: $value');
  }
  return color;
}

/// The custom caption text: strings only, empty values clear the key.
String? _prefix(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw const FormatException('caption_prefix must be a string');
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Sparkline switch for one meter, falling back to the retired shared `meter`
/// object when the document predates per-meter options.
bool _sparkline(Map<String, dynamic> decoded, Object? legacy) {
  final legacyMap = legacy is Map<String, dynamic> ? legacy : null;
  return (decoded['sparkline'] as bool?) ??
      (legacyMap?['sparkline'] as bool?) ??
      true;
}

double? _ratio(Object? value, String key) {
  if (value == null) {
    return null;
  }
  if (value is! num || value < 0 || value > 1) {
    throw FormatException('$key must be between 0 and 1');
  }
  return value.toDouble();
}

double? _celsius(Object? value, String key) {
  if (value == null) {
    return null;
  }
  if (value is! num || value < 0 || value > 150) {
    throw FormatException('$key must be between 0 and 150 Celsius');
  }
  return value.toDouble();
}

String? _diskPath(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! String || value.isEmpty || !value.startsWith('/')) {
    throw const FormatException(
      'settings.disk.path must be an absolute mount path',
    );
  }
  if (value.length >= 4096 || value.codeUnits.any((unit) => unit < 0x20)) {
    throw const FormatException('settings.disk.path is too long or invalid');
  }
  return value;
}

int? _percent(Object? value, String key) {
  if (value == null) {
    return null;
  }
  if (value is! int || value < 1 || value > 100) {
    throw FormatException('$key must be between 1 and 100');
  }
  return value;
}

/// `#RRGGBB` (with or without the hash) to an opaque [Color].
Color? colorFromHex(Object? value) {
  if (value is! String || value.isEmpty) {
    return null;
  }
  var hex = value;
  if (hex.startsWith('#')) {
    hex = hex.substring(1);
  }
  if (hex.length != 6) {
    return null;
  }
  final parsed = int.tryParse(hex, radix: 16);
  return parsed == null ? null : Color(0xff000000 | parsed);
}

/// How the workspace rail paints each pip.
enum PipStyle {
  number('number'),
  dot('dot'),
  roman('roman'),
  image('image');

  const PipStyle(this.wire);

  final String wire;

  static PipStyle parse(Object? value) {
    if (value == null) {
      return PipStyle.number;
    }
    for (final style in PipStyle.values) {
      if (style.wire == value) {
        return style;
      }
    }
    throw FormatException(
      'settings.workspaces.pip_style must be one of '
      '${PipStyle.values.map((style) => style.wire).join(', ')}',
    );
  }
}

/// Typed options for the workspace rail. The retired counts, per-output
/// overrides, and display order stay ignored: placement belongs to the
/// compositor, only the look is configurable.
class WorkspaceOptions extends Equatable {
  const WorkspaceOptions({
    this.pipStyle = PipStyle.number,
    this.imageSource,
    this.imageByWorkspace = const {},
    this.tintSvg = false,
  });

  final PipStyle pipStyle;

  /// Local file the `image` style loads its artwork from when the workspace
  /// has no mapping of its own.
  final String? imageSource;

  /// Per-workspace artwork files, keyed by the workspace name the rail
  /// paints.
  final Map<String, String> imageByWorkspace;

  /// Whether vector artwork recolors to the accent.
  final bool tintSvg;

  @override
  List<Object?> get props => [pipStyle, imageSource, imageByWorkspace, tintSvg];

  Map<String, Object?> toJson() => {
    'pip_style': pipStyle.wire,
    if (imageSource != null) 'image_source': imageSource,
    if (imageByWorkspace.isNotEmpty)
      'image_by_workspace': Map<String, String>.of(imageByWorkspace),
    if (tintSvg) 'tint_svg': true,
  };

  static WorkspaceOptions fromJson(Object? json) {
    if (json == null) {
      return const WorkspaceOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.workspaces must be an object');
    }
    return WorkspaceOptions(
      pipStyle: PipStyle.parse(json['pip_style']),
      imageSource: _pipSource(json['image_source']),
      imageByWorkspace: _pipSources(json['image_by_workspace']),
      tintSvg: (json['tint_svg'] as bool?) ?? false,
    );
  }
}

/// Per-workspace artwork paths: name to file, empty values dropped.
Map<String, String> _pipSources(Object? value) {
  if (value == null) {
    return const {};
  }
  if (value is! Map<String, dynamic>) {
    throw const FormatException(
      'settings.workspaces.image_by_workspace must be an object',
    );
  }
  return {
    for (final entry in value.entries)
      if (_pipSource(entry.value) case final path?)
        if (entry.key.isNotEmpty) entry.key: path,
  };
}

/// The browsed image path is a string; an empty value clears the key.
String? _pipSource(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw const FormatException(
      'settings.workspaces.image_source must be a string',
    );
  }
  return value.isEmpty ? null : value;
}

/// One pinned launcher: the desktop-file id plus the cached identity that
/// keeps the pin readable when the desktop file disappears.
class AppPin extends Equatable {
  const AppPin({
    required this.desktopId,
    required this.name,
    required this.icon,
    required this.wmClass,
  });

  final String desktopId;
  final String name;

  /// The `Icon` key (theme name or absolute path); empty when none.
  final String icon;

  /// The cached `StartupWMClass`; empty when the entry has none.
  final String wmClass;

  @override
  List<Object?> get props => [desktopId, name, icon, wmClass];

  Map<String, Object?> toJson() => {
    'desktop_id': desktopId,
    'name': name,
    'icon': icon,
    'wm_class': wmClass,
  };

  static AppPin fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.apps.pins entries must be objects');
    }
    final desktopId = json['desktop_id'];
    final name = json['name'];
    final icon = json['icon'];
    final wmClass = json['wm_class'];
    if (desktopId is! String || desktopId.isEmpty) {
      throw const FormatException(
        'settings.apps.pins[].desktop_id must be a non-empty string',
      );
    }
    if (name is! String || name.isEmpty) {
      throw const FormatException(
        'settings.apps.pins[].name must be a non-empty string',
      );
    }
    if (icon is! String) {
      throw const FormatException('settings.apps.pins[].icon must be a string');
    }
    if (wmClass is! String) {
      throw const FormatException(
        'settings.apps.pins[].wm_class must be a string',
      );
    }
    return AppPin(
      desktopId: desktopId,
      name: name,
      icon: icon,
      wmClass: wmClass,
    );
  }
}

/// Typed options for the Apps module: the pinned launcher list, in strip
/// order.
class AppsOptions extends Equatable {
  const AppsOptions({this.pins = const <AppPin>[]});

  final List<AppPin> pins;

  bool get isEmpty => pins.isEmpty;

  @override
  List<Object?> get props => [...pins];

  Map<String, Object?> toJson() => {
    'pins': [for (final pin in pins) pin.toJson()],
  };

  /// Absent or null means no pins. Duplicate desktop ids keep their first
  /// occurrence so a hand-edited list cannot render duplicate widget keys.
  static AppsOptions fromJson(Object? json) {
    if (json == null) {
      return const AppsOptions();
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('settings.apps must be an object');
    }
    final value = json['pins'];
    if (value == null) {
      return const AppsOptions();
    }
    if (value is! List) {
      throw const FormatException('settings.apps.pins must be a list');
    }
    final seen = <String>{};
    final pins = <AppPin>[];
    for (final entry in value) {
      final pin = AppPin.fromJson(entry);
      if (seen.add(pin.desktopId)) {
        pins.add(pin);
      }
    }
    return AppsOptions(pins: List<AppPin>.unmodifiable(pins));
  }
}

/// One station rendered on the strip: either a single module or an active
/// module group painted in one shared pill. [position] is the station's slot
/// in strip order (for a group, its earliest enabled member in
/// [BarSettings.modules]). [zone] is the module's zone, or for a group the
/// zone of its first enabled member in stored group order.
class ModuleStation extends Equatable {
  const ModuleStation({
    required this.modules,
    required this.zone,
    required this.position,
  });

  final List<String> modules;
  final ModuleZone zone;
  final int position;

  bool get isGroup => modules.length > 1;
  String get module => modules.first;

  @override
  List<Object?> get props => [...modules, zone, position];
}

List<List<String>> _enabledModuleGroups({
  required List<String> modules,
  required List<List<String>> moduleGroups,
}) {
  final enabled = BarSettings.renderableModules(modules).toSet();
  final claimed = <String>{};
  final groups = <List<String>>[];
  for (final group in moduleGroups) {
    final members = <String>[];
    final seen = <String>{};
    for (final module in group) {
      if (enabled.contains(module) &&
          !claimed.contains(module) &&
          seen.add(module)) {
        members.add(module);
      }
    }
    if (members.length >= 2) {
      claimed.addAll(members);
      groups.add(List<String>.unmodifiable(members));
    }
  }
  return List<List<String>>.unmodifiable(groups);
}

List<ModuleStation> _moduleStations({
  required List<String> modules,
  required Map<String, ModuleZone> modulePlacement,
  required List<List<String>> moduleGroups,
}) {
  ModuleZone zoneFor(String module) =>
      modulePlacement[module] ?? defaultModuleZone(module);
  final ordered = List<String>.unmodifiable(
    BarSettings.renderableModules(modules),
  );
  final enabled = ordered.toSet();
  final claimed = <String>{};
  final groupFor = <String, List<String>>{};
  for (final raw in moduleGroups) {
    final members = <String>[];
    final seen = <String>{};
    for (final module in raw) {
      if (enabled.contains(module) &&
          !claimed.contains(module) &&
          seen.add(module)) {
        members.add(module);
      }
    }
    if (members.length < 2) {
      continue;
    }
    final group = List<String>.unmodifiable(members);
    claimed.addAll(group);
    for (final module in group) {
      groupFor[module] = group;
    }
  }
  final emitted = <List<String>>{};
  final stations = <ModuleStation>[];
  for (var index = 0; index < ordered.length; index += 1) {
    final module = ordered[index];
    final group = groupFor[module];
    if (group == null) {
      stations.add(
        ModuleStation(
          modules: List<String>.unmodifiable([module]),
          zone: zoneFor(module),
          position: index,
        ),
      );
    } else if (emitted.add(group)) {
      stations.add(
        ModuleStation(
          modules: group,
          zone: zoneFor(group.first),
          position: index,
        ),
      );
    }
  }
  return List<ModuleStation>.unmodifiable(stations);
}

String _barId(String value) {
  final id = value.trim();
  if (id.isEmpty) {
    throw const FormatException('settings.bars ids must not be empty');
  }
  return id;
}

Map<String, ModuleZone> _normalizeBarPlacement(
  Map<String, ModuleZone> placement,
) {
  final copy = Map<String, ModuleZone>.of(placement)..remove('tray');
  final legacyTray = placement['tray'];
  if (legacyTray != null && !copy.containsKey('apps')) {
    copy['apps'] = legacyTray;
  }
  return copy;
}

/// One independent bar: its own edge, thickness, output selection, and module
/// layout. Module options remain global on [BarSettings]. Several bars may
/// share an edge or an output; [id] distinguishes their surfaces.
class BarDefinition extends Equatable {
  BarDefinition({
    required String id,
    this.side = SystemBarSide.top,
    double thickness = OutputsConfig.defaultThickness,
    List<String> connectors = const <String>[],
    List<String> modules = BarSettings.knownModules,
    Map<String, ModuleZone> modulePlacement = const {},
    List<List<String>> moduleGroups = const [],
  }) : id = _barId(id),
       thickness = OutputsConfig.normalizeThickness(thickness),
       connectors = OutputsConfig.normalizeConnectors(connectors),
       modules = List<String>.unmodifiable(
         BarSettings._configuredModules(modules),
       ),
       modulePlacement = Map<String, ModuleZone>.unmodifiable(
         _normalizeBarPlacement(modulePlacement),
       ),
       moduleGroups = BarSettings._canonicalModuleGroups(moduleGroups);

  final String id;
  final SystemBarSide side;
  final double thickness;
  final List<String> connectors;
  final List<String> modules;
  final Map<String, ModuleZone> modulePlacement;
  final List<List<String>> moduleGroups;

  // Spread: deep equality over the connector, module, placement, and group
  // collections.
  @override
  List<Object?> get props => [
    id,
    side,
    thickness,
    ...connectors,
    ...modules,
    ...modulePlacement.entries.map(
      (entry) => Object.hash(entry.key, entry.value),
    ),
    ...moduleGroups.map(Object.hashAll),
  ];

  bool hosts(String connector) =>
      connectors.isEmpty || connectors.contains(connector);

  bool get active =>
      side != SystemBarSide.hidden && thickness.isFinite && thickness > 0;

  bool includes(String module) => modules.contains(module);

  /// The zone [module] renders in: the explicit placement or the default.
  ModuleZone zoneFor(String module) =>
      modulePlacement[module] ?? defaultModuleZone(module);

  /// Active groups (at least two enabled members) with only enabled members,
  /// in stored member order.
  List<List<String>> get enabledModuleGroups =>
      _enabledModuleGroups(modules: modules, moduleGroups: moduleGroups);

  /// The strip's render stations in configured order: ordinary modules plus
  /// one station per active group.
  List<ModuleStation> get moduleStations => _moduleStations(
    modules: modules,
    modulePlacement: modulePlacement,
    moduleGroups: moduleGroups,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'side': side.name,
    'thickness': thickness,
    'connectors': connectors,
    'modules': modules,
    if (modulePlacement.isNotEmpty)
      'module_placement': {
        for (final entry in modulePlacement.entries)
          entry.key: entry.value.wire,
      },
    if (moduleGroups.isNotEmpty)
      'module_groups': [for (final group in moduleGroups) group],
  };

  static BarDefinition fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    if (rawId is! String) {
      throw const FormatException('settings.bars[].id must be a string');
    }
    final rawSide = json['side'];
    final SystemBarSide side;
    if (rawSide == null) {
      side = SystemBarSide.top;
    } else if (rawSide is String) {
      side = SystemBarSideGeometry.parse(rawSide);
    } else {
      throw const FormatException('settings.bars[].side must be a string');
    }
    final rawThickness = json['thickness'];
    final double thickness;
    if (rawThickness == null) {
      thickness = OutputsConfig.defaultThickness;
    } else if (rawThickness is num) {
      thickness = OutputsConfig.normalizeThickness(rawThickness.toDouble());
    } else {
      throw const FormatException('settings.bars[].thickness must be a number');
    }
    final rawConnectors = json['connectors'];
    final connectors = <String>[];
    if (rawConnectors != null) {
      if (rawConnectors is! List) {
        throw const FormatException(
          'settings.bars[].connectors must be a list of strings',
        );
      }
      for (var i = 0; i < rawConnectors.length; i += 1) {
        final name = rawConnectors[i];
        if (name is! String) {
          throw FormatException(
            'settings.bars[].connectors[$i] must be a string',
          );
        }
        connectors.add(name);
      }
    }
    final modules = json.containsKey('modules')
        ? BarSettings._configuredModules(json['modules'])
        : BarSettings.knownModules;
    return BarDefinition(
      id: rawId,
      side: side,
      thickness: thickness,
      connectors: connectors,
      modules: modules,
      modulePlacement: BarSettings._modulePlacement(json['module_placement']),
      moduleGroups: BarSettings._moduleGroups(json['module_groups']),
    );
  }

  BarDefinition copyWith({
    String? id,
    SystemBarSide? side,
    double? thickness,
    List<String>? connectors,
    List<String>? modules,
    Map<String, ModuleZone>? modulePlacement,
    List<List<String>>? moduleGroups,
  }) {
    return BarDefinition(
      id: id ?? this.id,
      side: side ?? this.side,
      thickness: thickness ?? this.thickness,
      connectors: connectors ?? this.connectors,
      modules: modules ?? this.modules,
      modulePlacement: modulePlacement ?? this.modulePlacement,
      moduleGroups: moduleGroups ?? this.moduleGroups,
    );
  }
}

/// The versioned settings document. The retired `workspaces` counts,
/// per-output overrides, and display order are ignored on decode: workspace
/// placement belongs to the compositor.
class BarSettings extends Equatable {
  /// Every module the bar can run, in the default strip order.
  static const List<String> knownModules = [
    'workspaces',
    'apps',
    'media',
    'cpu',
    'gpu',
    'vram',
    'ram',
    'temperature',
    'disk',
    'keyboard_layout',
    'brightness',
    'battery',
    'network',
    'clock',
    'opencode',
    'weather',
  ];

  static final Set<String> _knownModuleSet = knownModules.toSet();

  const BarSettings({
    this.revision = 1,
    this.accent,
    this.modules = knownModules,
    this.modulePlacement = const {},
    this.moduleGroups = const [],
    this.bars = const [],
    this.barsDefined = false,
    this.locale,
    this.accentSource = AccentSource.custom,
    this.accentWallpaperPick,
    this.displayAppearance = const {},
    this.appearance = const AppearanceOptions(),
    this.workspaces = const WorkspaceOptions(),
    this.apps = const AppsOptions(),
    this.cpu = const CpuOptions(),
    this.ram = const RamOptions(),
    this.temperature = const TemperatureOptions(),
    this.disk = const DiskOptions(),
    this.clock = const ClockOptions(),
    this.battery = const BatteryOptions(),
    this.network = const NetworkOptions(),
    this.gpu = const GpuOptions(),
    this.vram = const VramOptions(),
    this.media = const MediaOptions(),
    this.opencode = const OpencodeOptions(),
    this.weather = const WeatherOptions(),
  });

  /// Supported UI language tag (`en`, `zh`); null follows the system.
  static const List<String> knownLocales = ['en', 'zh'];

  final int revision;
  final Color? accent;
  final List<String> modules;

  /// Explicit zone per module; absent names fall back to
  /// [defaultModuleZone].
  final Map<String, ModuleZone> modulePlacement;

  /// Groups of known modules that share one pill, in stored member order.
  /// Each module belongs to at most one group and every stored group has at
  /// least one member after normalization; a one-member group is allowed so
  /// the settings page can hold a newly created group open for its next drop,
  /// while the bar renders it as an ordinary ungrouped module. A group's
  /// placement is the zone of its first enabled member and its station sits at
  /// the earliest enabled member in [modules]. Members that are disabled are
  /// omitted; a group with fewer than two enabled members renders as ordinary
  /// ungrouped modules.
  final List<List<String>> moduleGroups;

  /// Configured independent bars. When [barsDefined] is false (a legacy
  /// document with no `bars` key), the bar synthesizes one bar from the
  /// top-level module keys and the `outputs.conf` placement.
  final List<BarDefinition> bars;

  /// Whether the decoded document carried a `bars` key. Kept separately so an
  /// explicit empty list (`bars: []`, no strips) is distinct from a legacy
  /// document.
  final bool barsDefined;
  final String? locale;
  final AccentSource accentSource;

  /// Hex accent chosen from the wallpaper's candidates; null uses the
  /// dominant one.
  final String? accentWallpaperPick;

  /// Per-display appearance overrides by connector.
  final Map<String, DisplayAppearance> displayAppearance;

  /// Material options for the strip's pills.
  final AppearanceOptions appearance;

  /// Look of the workspace rail's pips.
  final WorkspaceOptions workspaces;

  /// Pinned launchers for the Apps module.
  final AppsOptions apps;
  final CpuOptions cpu;
  final RamOptions ram;
  final TemperatureOptions temperature;
  final DiskOptions disk;
  final ClockOptions clock;
  final BatteryOptions battery;
  final NetworkOptions network;
  final GpuOptions gpu;
  final VramOptions vram;
  final MediaOptions media;
  final OpencodeOptions opencode;
  final WeatherOptions weather;

  // Spread: Equatable compares props element-wise, so spreading gives deep
  // equality over the module list.
  @override
  List<Object?> get props => [
    revision,
    accent,
    locale,
    accentSource,
    accentWallpaperPick,
    ...displayAppearance.entries.map(
      (entry) => Object.hash(entry.key, entry.value),
    ),
    ...modulePlacement.entries.map(
      (entry) => Object.hash(entry.key, entry.value),
    ),
    ...moduleGroups.map(Object.hashAll),
    ...bars,
    barsDefined,
    appearance,
    workspaces,
    apps,
    ...modules,
    cpu,
    ram,
    temperature,
    disk,
    clock,
    battery,
    network,
    gpu,
    vram,
    media,
    opencode,
    weather,
  ];

  bool includes(String module) => modules.contains(module);

  /// The zone [module] renders in: the explicit placement or the default.
  ModuleZone zoneFor(String module) =>
      modulePlacement[module] ?? defaultModuleZone(module);

  /// Active groups (at least two enabled members) with only enabled members,
  /// in stored member order.
  List<List<String>> get enabledModuleGroups =>
      _enabledModuleGroups(modules: modules, moduleGroups: moduleGroups);

  /// The strip's render stations in configured order: ordinary modules plus
  /// one station per active group. A group renders in the zone of its first
  /// enabled member and takes the slot of its earliest enabled member in
  /// [modules]; its members render in stored group order.
  List<ModuleStation> get moduleStations => _moduleStations(
    modules: modules,
    modulePlacement: modulePlacement,
    moduleGroups: moduleGroups,
  );

  /// The bars the runtime renders: [bars] when the document defines them, or
  /// one synthesized `default` bar from [legacyOutputs] and the top-level
  /// module keys when it does not.
  List<BarDefinition> effectiveBars(OutputsConfig legacyOutputs) {
    if (barsDefined || bars.isNotEmpty) {
      return List<BarDefinition>.unmodifiable(bars);
    }
    return List<BarDefinition>.unmodifiable([
      BarDefinition(
        id: 'default',
        side: legacyOutputs.side,
        thickness: legacyOutputs.thickness,
        connectors: legacyOutputs.connectors,
        modules: modules,
        modulePlacement: modulePlacement,
        moduleGroups: moduleGroups,
      ),
    ]);
  }

  /// The accent source [output] resolves: its override, else the global key.
  AccentSource accentSourceFor(String? output) =>
      displayAppearance[output]?.accentSource ?? accentSource;

  /// The configured accent [output] resolves: its override, else global.
  Color? accentFor(String? output) =>
      displayAppearance[output]?.accent ?? accent;

  /// The wallpaper pick [output] resolves: its override, else global.
  String? accentWallpaperPickFor(String? output) =>
      displayAppearance[output]?.accentWallpaperPick ?? accentWallpaperPick;

  /// Whether any display samples the wallpaper; the sampler starts for this.
  bool get usesWallpaperAccent =>
      accentSource == AccentSource.wallpaper ||
      displayAppearance.values.any(
        (appearance) => appearance.accentSource == AccentSource.wallpaper,
      );

  Map<String, Object?> toJson() => {
    'revision': revision,
    if (accent != null)
      'accent':
          '#${accent!.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
    'modules': modules,
    if (barsDefined || bars.isNotEmpty)
      'bars': [for (final bar in bars) bar.toJson()],
    if (modulePlacement.isNotEmpty)
      'module_placement': {
        for (final entry in modulePlacement.entries)
          entry.key: entry.value.wire,
      },
    if (moduleGroups.isNotEmpty)
      'module_groups': [
        for (final group in _canonicalModuleGroups(moduleGroups)) group,
      ],
    if (locale != null) 'locale': locale,
    'accent_source': accentSource.wire,
    if (accentWallpaperPick != null)
      'accent_wallpaper_pick': accentWallpaperPick,
    if (displayAppearance.isNotEmpty)
      'display_appearance': {
        for (final entry in displayAppearance.entries)
          if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
      },
    'cpu': cpu.toJson(),
    'ram': ram.toJson(),
    'temperature': temperature.toJson(),
    'disk': disk.toJson(),
    'clock': clock.toJson(),
    'battery': battery.toJson(),
    'network': network.toJson(),
    'gpu': gpu.toJson(),
    'vram': vram.toJson(),
    'media': media.toJson(),
    'opencode': opencode.toJson(),
    'weather': weather.toJson(),
    'appearance': appearance.toJson(),
    'workspaces': workspaces.toJson(),
    'apps': apps.toJson(),
  };

  String encode() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';

  /// Same settings with the accent replaced, clearing it when [accent] is
  /// null (the default accent applies again).
  BarSettings withAccent(Color? accent) {
    return BarSettings(
      revision: revision,
      accent: accent,
      locale: locale,
      accentSource: accentSource,
      accentWallpaperPick: accentWallpaperPick,
      displayAppearance: displayAppearance,
      appearance: appearance,
      workspaces: workspaces,
      apps: apps,
      modules: modules,
      modulePlacement: modulePlacement,
      moduleGroups: moduleGroups,
      bars: bars,
      barsDefined: barsDefined,
      cpu: cpu,
      ram: ram,
      temperature: temperature,
      disk: disk,
      clock: clock,
      battery: battery,
      network: network,
      gpu: gpu,
      vram: vram,
      media: media,
      opencode: opencode,
      weather: weather,
    );
  }

  /// Same settings with the UI language replaced, clearing it when [locale]
  /// is null (the system locale applies again).
  BarSettings withLocale(String? locale) {
    return BarSettings(
      revision: revision,
      accent: accent,
      locale: locale,
      accentSource: accentSource,
      accentWallpaperPick: accentWallpaperPick,
      displayAppearance: displayAppearance,
      appearance: appearance,
      workspaces: workspaces,
      apps: apps,
      modules: modules,
      modulePlacement: modulePlacement,
      moduleGroups: moduleGroups,
      bars: bars,
      barsDefined: barsDefined,
      cpu: cpu,
      ram: ram,
      temperature: temperature,
      disk: disk,
      clock: clock,
      battery: battery,
      network: network,
      gpu: gpu,
      vram: vram,
      media: media,
      opencode: opencode,
      weather: weather,
    );
  }

  /// Same settings with the wallpaper pick replaced; null clears it so the
  /// dominant candidate applies again.
  BarSettings withAccentWallpaperPick(String? pick) {
    return BarSettings(
      revision: revision,
      accent: accent,
      locale: locale,
      accentSource: accentSource,
      accentWallpaperPick: pick,
      displayAppearance: displayAppearance,
      appearance: appearance,
      workspaces: workspaces,
      apps: apps,
      modules: modules,
      modulePlacement: modulePlacement,
      moduleGroups: moduleGroups,
      bars: bars,
      barsDefined: barsDefined,
      cpu: cpu,
      ram: ram,
      temperature: temperature,
      disk: disk,
      clock: clock,
      battery: battery,
      network: network,
      gpu: gpu,
      vram: vram,
      media: media,
      opencode: opencode,
      weather: weather,
    );
  }

  BarSettings copyWith({
    int? revision,
    Color? accent,
    List<String>? modules,
    Map<String, ModuleZone>? modulePlacement,
    List<List<String>>? moduleGroups,
    List<BarDefinition>? bars,
    bool? barsDefined,
    CpuOptions? cpu,
    RamOptions? ram,
    TemperatureOptions? temperature,
    DiskOptions? disk,
    ClockOptions? clock,
    BatteryOptions? battery,
    NetworkOptions? network,
    GpuOptions? gpu,
    VramOptions? vram,
    MediaOptions? media,
    OpencodeOptions? opencode,
    WeatherOptions? weather,
    String? locale,
    AccentSource? accentSource,
    String? accentWallpaperPick,
    Map<String, DisplayAppearance>? displayAppearance,
    AppearanceOptions? appearance,
    WorkspaceOptions? workspaces,
    AppsOptions? apps,
  }) {
    return BarSettings(
      revision: revision ?? this.revision,
      accent: accent ?? this.accent,
      // copyWith cannot clear the locale; use withLocale(null).
      locale: locale ?? this.locale,
      accentSource: accentSource ?? this.accentSource,
      accentWallpaperPick: accentWallpaperPick ?? this.accentWallpaperPick,
      displayAppearance: displayAppearance ?? this.displayAppearance,
      appearance: appearance ?? this.appearance,
      workspaces: workspaces ?? this.workspaces,
      apps: apps ?? this.apps,
      modules: modules ?? this.modules,
      modulePlacement: modulePlacement ?? this.modulePlacement,
      moduleGroups: moduleGroups ?? this.moduleGroups,
      bars: bars ?? this.bars,
      barsDefined: barsDefined ?? (bars != null ? true : this.barsDefined),
      cpu: cpu ?? this.cpu,
      ram: ram ?? this.ram,
      temperature: temperature ?? this.temperature,
      disk: disk ?? this.disk,
      clock: clock ?? this.clock,
      battery: battery ?? this.battery,
      network: network ?? this.network,
      gpu: gpu ?? this.gpu,
      vram: vram ?? this.vram,
      media: media ?? this.media,
      opencode: opencode ?? this.opencode,
      weather: weather ?? this.weather,
    );
  }

  static BarSettings decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('settings.json must be an object');
    }
    return BarSettings.fromJson(decoded);
  }

  static BarSettings fromJson(Map<String, dynamic> decoded) {
    final revision = decoded['revision'];
    if (revision is! int || revision <= 0) {
      throw const FormatException(
        'settings.json revision must be a positive integer',
      );
    }
    final modules = decoded.containsKey('modules')
        ? _configuredModules(decoded['modules'])
        : knownModules;
    final List<BarDefinition> bars;
    final bool barsDefined;
    if (decoded.containsKey('bars')) {
      bars = _bars(decoded['bars']);
      barsDefined = true;
    } else {
      bars = const <BarDefinition>[];
      barsDefined = false;
    }
    final locale = decoded['locale'];
    final legacyMeter = decoded['meter'];
    if (locale != null && !knownLocales.contains(locale)) {
      throw FormatException(
        'settings.locale must be one of ${knownLocales.join(', ')}',
      );
    }
    return BarSettings(
      revision: revision,
      accent: _color(decoded['accent']),
      locale: locale is String ? locale : null,
      accentSource: AccentSource.parse(decoded['accent_source']),
      accentWallpaperPick: _accentPick(decoded['accent_wallpaper_pick']),
      modules: modules,
      modulePlacement: _modulePlacement(decoded['module_placement']),
      moduleGroups: _moduleGroups(decoded['module_groups']),
      bars: bars,
      barsDefined: barsDefined,
      displayAppearance: _displayAppearance(decoded['display_appearance']),
      appearance: AppearanceOptions.fromJson(decoded['appearance']),
      workspaces: WorkspaceOptions.fromJson(decoded['workspaces']),
      apps: AppsOptions.fromJson(decoded['apps']),
      cpu: CpuOptions.fromJson(decoded['cpu'], legacy: legacyMeter),
      ram: RamOptions.fromJson(decoded['ram']),
      temperature: TemperatureOptions.fromJson(decoded['temperature']),
      disk: DiskOptions.fromJson(decoded['disk']),
      clock: ClockOptions.fromJson(decoded['clock']),
      battery: BatteryOptions.fromJson(decoded['battery']),
      network: NetworkOptions.fromJson(decoded['network']),
      gpu: GpuOptions.fromJson(decoded['gpu'], legacy: legacyMeter),
      vram: VramOptions.fromJson(decoded['vram']),
      media: MediaOptions.fromJson(decoded['media']),
      opencode: OpencodeOptions.fromJson(decoded['opencode']),
      weather: WeatherOptions.fromJson(decoded['weather']),
    );
  }

  static List<BarDefinition> _bars(Object? value) {
    if (value is! List) {
      throw const FormatException(
        'settings.bars must be a list of bar definitions',
      );
    }
    final bars = <BarDefinition>[];
    final ids = <String>{};
    for (var i = 0; i < value.length; i += 1) {
      final raw = value[i];
      if (raw is! Map<String, dynamic>) {
        throw FormatException('settings.bars[$i] must be an object');
      }
      final bar = BarDefinition.fromJson(raw);
      if (!ids.add(bar.id)) {
        throw FormatException('settings.bars[$i].id must be unique: ${bar.id}');
      }
      bars.add(bar);
    }
    return List<BarDefinition>.unmodifiable(bars);
  }

  /// Configured module names, first occurrence only. A hand-edited duplicate
  /// otherwise becomes duplicate widget keys in both the bar and settings
  /// page; order is the strip order, so the first occurrence wins. A missing
  /// key defaults to [knownModules]; a non-list value or a non-string entry is
  /// invalid and rejected instead of silently enabling every module.
  ///
  /// The retired `tray` module is folded into `apps`: a legacy document with
  /// only `tray` gets `apps` at the tray position, while a document listing
  /// both keeps `apps` once and drops `tray`.
  static List<String> _configuredModules(Object? value) {
    if (value is! List) {
      throw const FormatException(
        'settings.modules must be a list of module names',
      );
    }
    final seen = <String>{};
    final configured = <String>[];
    for (var index = 0; index < value.length; index += 1) {
      final module = value[index];
      if (module is! String) {
        throw FormatException('settings.modules[$index] must be a string');
      }
      if (seen.add(module)) {
        configured.add(module);
      }
    }
    if (!configured.contains('tray')) {
      return configured;
    }
    final hasApps = configured.contains('apps');
    final modules = <String>[];
    final migrated = <String>{};
    for (final module in configured) {
      final target = module == 'tray' ? (hasApps ? null : 'apps') : module;
      if (target != null && migrated.add(target)) {
        modules.add(target);
      }
    }
    return modules;
  }

  /// Known modules in [modules], deduplicated first occurrence. Unknown names
  /// stay in the document for forward compatibility but render nowhere.
  static Iterable<String> renderableModules(Iterable<String> modules) sync* {
    final seen = <String>{};
    for (final module in modules) {
      if (_knownModuleSet.contains(module) && seen.add(module)) {
        yield module;
      }
    }
  }

  /// Parses and normalizes `module_groups`: a list of module-name lists.
  /// Shapes are strict (non-list container/entry and non-string members
  /// throw). Unknown module names throw; duplicates and a module repeated in
  /// a later group collapse to their first occurrence; empty groups are
  /// dropped while one-member groups are kept for the settings page's New
  /// group drop target. Group and member order are kept.
  static List<List<String>> _moduleGroups(Object? value) {
    if (value == null) {
      return const <List<String>>[];
    }
    if (value is! List) {
      throw const FormatException(
        'settings.module_groups must be a list of module lists',
      );
    }
    final parsed = <List<String>>[];
    for (var i = 0; i < value.length; i += 1) {
      final raw = value[i];
      if (raw is! List) {
        throw FormatException(
          'settings.module_groups[$i] must be a list of module names',
        );
      }
      final group = <String>[];
      for (var j = 0; j < raw.length; j += 1) {
        final module = raw[j];
        if (module is! String) {
          throw FormatException(
            'settings.module_groups[$i][$j] must be a string',
          );
        }
        if (!_knownModuleSet.contains(module)) {
          throw FormatException(
            'settings.module_groups[$i][$j] must be a known module: $module',
          );
        }
        group.add(module);
      }
      parsed.add(group);
    }
    return _canonicalModuleGroups(parsed);
  }

  static List<List<String>> _canonicalModuleGroups(List<List<String>> groups) {
    final claimed = <String>{};
    final canonical = <List<String>>[];
    for (final group in groups) {
      final members = <String>[];
      final seen = <String>{};
      for (final module in group) {
        if (_knownModuleSet.contains(module) &&
            !claimed.contains(module) &&
            seen.add(module)) {
          members.add(module);
        }
      }
      if (members.isNotEmpty) {
        claimed.addAll(members);
        canonical.add(List<String>.unmodifiable(members));
      }
    }
    return List<List<String>>.unmodifiable(canonical);
  }

  static Map<String, ModuleZone> _modulePlacement(Object? value) {
    if (value == null) {
      return const {};
    }
    if (value is! Map<String, dynamic>) {
      throw const FormatException(
        'settings.module_placement must be an object',
      );
    }
    final parsed = {
      for (final entry in value.entries)
        entry.key: ModuleZone.parse(entry.value),
    };
    final placement = Map<String, ModuleZone>.of(parsed)..remove('tray');
    final legacyTray = parsed['tray'];
    if (legacyTray != null && !placement.containsKey('apps')) {
      placement['apps'] = legacyTray;
    }
    return placement;
  }

  static Map<String, DisplayAppearance> _displayAppearance(Object? value) {
    if (value == null) {
      return const {};
    }
    if (value is! Map<String, dynamic>) {
      throw const FormatException(
        'settings.display_appearance must be an object',
      );
    }
    return {
      for (final entry in value.entries)
        entry.key: DisplayAppearance.fromJson(entry.value),
    };
  }

  static Color? _color(Object? value) {
    final color = colorFromHex(value);
    if (value != null && color == null) {
      throw FormatException('accent must be #RRGGBB: $value');
    }
    return color;
  }

  static String? _accentPick(Object? value) {
    if (value == null) {
      return null;
    }
    if (value is! String || colorFromHex(value) == null) {
      throw const FormatException(
        'settings.accent_wallpaper_pick must be #RRGGBB',
      );
    }
    return value;
  }
}
