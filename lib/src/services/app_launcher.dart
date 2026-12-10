import 'dart:collection';
import 'dart:io';

import 'package:equatable/equatable.dart';

/// The `applications` roots a freedesktop session searches, in precedence
/// order: `$XDG_DATA_HOME/applications` first, then each
/// `$XDG_DATA_DIRS/applications` entry.
List<String> applicationRootsFromEnvironment({
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  final home = env['HOME'] ?? '';
  final dataHome =
      env['XDG_DATA_HOME'] ?? (home.isEmpty ? '' : '$home/.local/share');
  final dataDirs = (env['XDG_DATA_DIRS'] ?? '/usr/local/share:/usr/share')
      .split(':');
  final roots = <String>[];
  void add(String path) {
    final root = _stripTrailingSlash(path);
    if (root.startsWith('/') && !roots.contains(root)) {
      roots.add(root);
    }
  }

  if (dataHome.isNotEmpty) {
    add('$dataHome/applications');
  }
  for (final directory in dataDirs) {
    if (directory.isNotEmpty) {
      add('$directory/applications');
    }
  }
  return List<String>.unmodifiable(roots);
}

/// The icon roots a freedesktop session searches, in precedence order:
/// `$XDG_DATA_HOME/icons`, `$HOME/.icons`, each `$XDG_DATA_DIRS/icons`, and
/// finally each `$XDG_DATA_DIRS/pixmaps`.
List<String> iconRootsFromEnvironment({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final home = env['HOME'] ?? '';
  final dataHome =
      env['XDG_DATA_HOME'] ?? (home.isEmpty ? '' : '$home/.local/share');
  final dataDirs = (env['XDG_DATA_DIRS'] ?? '/usr/local/share:/usr/share')
      .split(':');
  final roots = <String>[];
  void add(String path) {
    final root = _stripTrailingSlash(path);
    if (root.startsWith('/') && !roots.contains(root)) {
      roots.add(root);
    }
  }

  if (dataHome.isNotEmpty) {
    add('$dataHome/icons');
  }
  if (home.isNotEmpty) {
    add('$home/.icons');
  }
  for (final directory in dataDirs) {
    if (directory.isNotEmpty) {
      add('$directory/icons');
    }
  }
  for (final directory in dataDirs) {
    if (directory.isNotEmpty) {
      add('$directory/pixmaps');
    }
  }
  return List<String>.unmodifiable(roots);
}

/// One parsed `[Desktop Entry]`: the identity a pin stores, plus the exec
/// line and resolved artwork path the launcher and the pill need.
class DesktopApp extends Equatable {
  const DesktopApp({
    required this.desktopId,
    required this.name,
    this.icon,
    this.iconPath,
    this.exec = '',
    this.wmClass,
    this.comment,
    this.desktopFilePath,
  });

  /// The freedesktop desktop-file id: the path under the applications root
  /// with `/` replaced by `-`.
  final String desktopId;
  final String name;

  /// The `Icon` key, either a theme name or an absolute path.
  final String? icon;

  /// The file [icon] resolved to; null while unresolved or not found.
  final String? iconPath;

  /// The `Exec` key, field codes included.
  final String exec;

  /// The `StartupWMClass` key, when the desktop file declares one.
  final String? wmClass;
  final String? comment;

  /// The `.desktop` file this entry was parsed from, when discovered by a
  /// catalog. [launchDesktopApp] opens it with `gio launch`.
  final String? desktopFilePath;

  @override
  List<Object?> get props => [
    desktopId,
    name,
    icon,
    iconPath,
    exec,
    wmClass,
    comment,
    desktopFilePath,
  ];

  DesktopApp copyWith({
    String? desktopId,
    String? name,
    String? icon,
    String? iconPath,
    String? exec,
    String? wmClass,
    String? comment,
    String? desktopFilePath,
  }) {
    return DesktopApp(
      desktopId: desktopId ?? this.desktopId,
      name: name ?? this.name,
      icon: icon ?? this.icon,
      iconPath: iconPath ?? this.iconPath,
      exec: exec ?? this.exec,
      wmClass: wmClass ?? this.wmClass,
      comment: comment ?? this.comment,
      desktopFilePath: desktopFilePath ?? this.desktopFilePath,
    );
  }

  Map<String, Object?> toJson() => {
    'desktop_id': desktopId,
    'name': name,
    if (icon != null) 'icon': icon,
    if (iconPath != null) 'icon_path': iconPath,
    'exec': exec,
    if (wmClass != null) 'wm_class': wmClass,
    if (comment != null) 'comment': comment,
    if (desktopFilePath != null) 'desktop_file': desktopFilePath,
  };

  /// Lenient by design: the resolved catalog is derived state, so a malformed
  /// entry is dropped rather than failing the whole status document.
  static DesktopApp? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final desktopId = json['desktop_id'];
    final name = json['name'];
    if (desktopId is! String || desktopId.isEmpty) {
      return null;
    }
    if (name is! String || name.isEmpty) {
      return null;
    }
    String? optional(String key) {
      final value = json[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    return DesktopApp(
      desktopId: desktopId,
      name: name,
      icon: optional('icon'),
      iconPath: optional('icon_path'),
      exec: json['exec'] is String ? json['exec'] as String : '',
      wmClass: optional('wm_class'),
      comment: optional('comment'),
      desktopFilePath: optional('desktop_file'),
    );
  }
}

/// Resolves an `Icon` key to a file. Absolute paths are used directly; a
/// theme name is resolved by deterministic path probes through the layout the
/// freedesktop icon spec defines (`<theme>/scalable/apps`,
/// `<theme>/<size>x<size>/apps`, KDE's `<theme>/apps/<size>`, and flat pixmap
/// roots), then — only for a layout those probes do not cover — by a recursive
/// walk bounded by [maxDepth] and [maxFiles]. A vector or scalable file is
/// preferred over a raster, then the largest nominal size. Results are cached
/// per icon name, so a pill redraw never touches the icon tree.
class AppIconResolver {
  AppIconResolver({
    List<String>? roots,
    this.maxDepth = 4,
    this.maxFiles = 20000,
    this.maxCache = 256,
  }) : roots = List<String>.unmodifiable(roots ?? iconRootsFromEnvironment());

  static const List<String> _extensions = <String>['svg', 'png', 'xpm'];

  /// The nominal directories probed directly, largest first.
  static const List<String> _sizeLadder = <String>[
    '1024x1024',
    '512x512',
    '384x384',
    '256x256',
    '192x192',
    '128x128',
    '96x96',
    '72x72',
    '64x64',
    '48x48',
    '40x40',
    '36x36',
    '32x32',
    '24x24',
    '22x22',
    '20x20',
    '16x16',
  ];

  /// Themes preferred inside an icon-root container. `hicolor` is the theme
  /// every application installs into, so its artwork is the app's own icon;
  /// other themes only fill the gaps.
  static const List<String> _preferredThemes = <String>['hicolor'];

  /// Search roots in precedence order.
  final List<String> roots;
  final int maxDepth;
  final int maxFiles;
  final int maxCache;

  final LinkedHashMap<String, String?> _cache =
      LinkedHashMap<String, String?>();

  /// The number of cached lookups, for tests and diagnostics.
  int get cacheLength => _cache.length;

  /// The file [icon] resolves to, or null when it is missing or unreadable.
  Future<String?> resolve(String? icon) async {
    final requested = icon?.trim() ?? '';
    if (requested.isEmpty) {
      return null;
    }
    if (requested.startsWith('/')) {
      final direct = await _existingFile(requested);
      return direct;
    }
    if (requested.contains('/') || requested.contains(r'\')) {
      return null;
    }
    if (_cache.containsKey(requested)) {
      return _cache[requested];
    }
    var found = await _directLookup(requested);
    if (found == null) {
      for (final root in roots) {
        final candidate = await _searchRoot(root, requested);
        if (candidate != null) {
          found = candidate.path;
          break;
        }
      }
    }
    _store(requested, found);
    return found;
  }

  /// Probes the documented theme layouts under every root before any walk.
  /// These probes are exact paths, so a huge unrelated theme can never starve
  /// them the way it starves a shared file budget.
  Future<String?> _directLookup(String name) async {
    for (final root in roots) {
      final found = await _directLookupRoot(root, name);
      if (found != null) {
        return found;
      }
    }
    return null;
  }

  Future<String?> _directLookupRoot(String root, String name) async {
    final inRoot = await _directInTheme(root, name);
    if (inRoot != null) {
      return inRoot;
    }
    if (!await _isThemeDirectory(root)) {
      for (final theme in await _themeDirectories(root)) {
        final found = await _directInTheme(theme, name);
        if (found != null) {
          return found;
        }
      }
    }
    return _firstExisting(<String>[
      for (final extension in _extensions) '$root/$name.$extension',
    ]);
  }

  /// The exact paths inside one theme directory, in artwork-precedence order.
  Future<String?> _directInTheme(String directory, String name) async {
    for (final layout in const <String>['scalable/apps', 'apps/scalable']) {
      final found = await _firstExisting(<String>[
        for (final extension in _extensions)
          '$directory/$layout/$name.$extension',
      ]);
      if (found != null) {
        return found;
      }
    }
    for (final size in _sizeLadder) {
      // freedesktop: `128x128/apps`, KDE breeze: `apps/128`.
      final bare = size.substring(0, size.indexOf('x'));
      for (final layout in <String>['$size/apps', 'apps/$bare']) {
        final found = await _firstExisting(<String>[
          for (final extension in _extensions)
            '$directory/$layout/$name.$extension',
        ]);
        if (found != null) {
          return found;
        }
      }
    }
    return null;
  }

  /// True when [path] is itself a theme (it has an index or theme layout), so
  /// its subdirectories are size buckets, not themes.
  Future<bool> _isThemeDirectory(String path) async {
    for (final marker in const <String>['index.theme', 'apps', 'scalable']) {
      if (await _exists('$path/$marker')) {
        return true;
      }
    }
    return false;
  }

  /// Immediate subdirectories of an icon-root container, deterministic and
  /// with the preferred theme first.
  Future<List<String>> _themeDirectories(String root) async {
    final themes = <String>[];
    try {
      await for (final entity in Directory(root).list(followLinks: true)) {
        if (entity is Directory) {
          themes.add(entity.path);
        }
      }
    } on FileSystemException {
      return const <String>[];
    }
    themes.sort();
    return <String>[
      for (final theme in themes)
        if (_preferredThemes.contains(_basename(theme))) theme,
      for (final theme in themes)
        if (!_preferredThemes.contains(_basename(theme))) theme,
    ];
  }

  Future<String?> _firstExisting(List<String> candidates) async {
    for (final candidate in candidates) {
      if (await _existingFile(candidate) != null) {
        return candidate;
      }
    }
    return null;
  }

  Future<bool> _exists(String path) async {
    try {
      return await FileSystemEntity.type(path, followLinks: true) !=
          FileSystemEntityType.notFound;
    } on FileSystemException {
      return false;
    }
  }

  Future<String?> _existingFile(String path) async {
    try {
      final stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.file && stat.size > 0) {
        return path;
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  Future<_IconCandidate?> _searchRoot(String root, String name) async {
    final directory = Directory(root);
    try {
      if (!await directory.exists()) {
        return null;
      }
    } on FileSystemException {
      return null;
    }
    final budget = _FileBudget(maxFiles);
    final pending = <(String, int)>[(root, 0)];
    _IconCandidate? best;
    while (pending.isNotEmpty && !budget.exhausted) {
      final (path, depth) = pending.removeLast();
      try {
        await for (final entity in Directory(path).list(followLinks: false)) {
          if (budget.exhausted) {
            break;
          }
          budget.consume();
          final base = _basename(entity.path);
          if (entity is Directory) {
            if (depth < maxDepth && !base.startsWith('.')) {
              pending.add((entity.path, depth + 1));
            }
            continue;
          }
          if (entity is! File) {
            continue;
          }
          for (var index = 0; index < _extensions.length; index += 1) {
            final extension = _extensions[index];
            if (base != '$name.$extension') {
              continue;
            }
            final candidate = _IconCandidate(
              path: entity.path,
              rank: _rankFor(extension, entity.path),
              size: _nominalSize(entity.path),
            );
            if (best == null || candidate.betterThan(best)) {
              best = candidate;
            }
            // A vector icon beats every raster candidate in this root.
            if (candidate.rank == 0) {
              return candidate;
            }
            break;
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    return best;
  }

  void _store(String key, String? value) {
    _cache.remove(key);
    _cache[key] = value;
    while (_cache.length > maxCache) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// 0 for vector artwork, 1 for a scalable raster, 2 for PNG, 3 for XPM.
  int _rankFor(String extension, String path) {
    if (extension == 'svg') {
      return 0;
    }
    final scalable = path.split('/').any((segment) => segment == 'scalable');
    if (scalable) {
      return 1;
    }
    return extension == 'png' ? 2 : 3;
  }

  /// The largest `NNxNN` component under the icon root, so `128x128` beats
  /// `48x48` when both carry the same format.
  int _nominalSize(String path) {
    var size = 0;
    for (final segment in path.split('/')) {
      final match = _sizeSegment.firstMatch(segment);
      if (match == null) {
        continue;
      }
      final value = int.tryParse(match.group(1)!) ?? 0;
      if (value > size) {
        size = value;
      }
    }
    return size;
  }
}

class _IconCandidate {
  const _IconCandidate({
    required this.path,
    required this.rank,
    required this.size,
  });

  final String path;
  final int rank;
  final int size;

  bool betterThan(_IconCandidate other) =>
      rank < other.rank || (rank == other.rank && size > other.size);
}

/// Scans the freedesktop application roots for launchable desktop entries.
///
/// The scan runs once, bounded by [maxDepth] and [maxFiles], and keeps no
/// directory listings afterwards: only the parsed entries survive. Earlier
/// roots win on a duplicate desktop-file id, and the result is sorted by
/// display name.
class AppCatalog {
  AppCatalog({
    List<String>? applicationRoots,
    AppIconResolver? icons,
    this.maxDepth = 4,
    this.maxFiles = 20000,
    this.maxBytes = 1 << 20,
  }) : roots = List<String>.unmodifiable(
         applicationRoots ?? applicationRootsFromEnvironment(),
       ),
       icons = icons ?? AppIconResolver();

  /// Application roots in precedence order.
  final List<String> roots;

  /// Icon resolver shared with callers that show artwork.
  final AppIconResolver icons;
  final int maxDepth;
  final int maxFiles;

  /// Desktop files larger than this are ignored.
  final int maxBytes;

  /// Parses every application entry once; the caller caches the result.
  Future<List<DesktopApp>> load() async {
    final byId = <String, DesktopApp>{};
    final budget = _FileBudget(maxFiles);
    for (final root in roots) {
      if (budget.exhausted) {
        break;
      }
      await _collect(root, budget, byId);
    }
    final apps = byId.values.toList(growable: false)
      ..sort(
        (left, right) =>
            left.name.toLowerCase().compareTo(right.name.toLowerCase()),
      );
    return List<DesktopApp>.unmodifiable(apps);
  }

  /// The icon file for [app], cached by the resolver.
  Future<String?> resolveIcon(DesktopApp app) => icons.resolve(app.icon);

  Future<void> _collect(
    String root,
    _FileBudget budget,
    Map<String, DesktopApp> byId,
  ) async {
    final pending = <(String, int)>[(root, 0)];
    while (pending.isNotEmpty && !budget.exhausted) {
      final (path, depth) = pending.removeLast();
      try {
        if (!await Directory(path).exists()) {
          continue;
        }
        await for (final entity in Directory(path).list(followLinks: false)) {
          if (budget.exhausted) {
            break;
          }
          budget.consume();
          final base = _basename(entity.path);
          if (entity is Directory) {
            if (depth < maxDepth && !base.startsWith('.')) {
              pending.add((entity.path, depth + 1));
            }
            continue;
          }
          if (entity is! File || !base.endsWith('.desktop')) {
            continue;
          }
          final relative = entity.path.length > root.length
              ? entity.path.substring(root.length + 1)
              : base;
          final desktopId = relative.replaceAll('/', '-');
          if (byId.containsKey(desktopId)) {
            continue;
          }
          final app = await _parse(entity, desktopId);
          if (app != null) {
            byId[desktopId] = app;
          }
        }
      } on FileSystemException {
        continue;
      }
    }
  }

  Future<DesktopApp?> _parse(File file, String desktopId) async {
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          stat.size > maxBytes) {
        return null;
      }
      final lines = await file.readAsLines();
      var inEntry = false;
      final values = <String, String>{};
      for (final raw in lines) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) {
          continue;
        }
        if (line.startsWith('[')) {
          if (inEntry) {
            break;
          }
          inEntry = line == '[Desktop Entry]';
          continue;
        }
        if (!inEntry) {
          continue;
        }
        final equals = line.indexOf('=');
        if (equals <= 0) {
          continue;
        }
        final key = line.substring(0, equals).trim();
        // Localized keys (`Name[de]`) and repeated keys do not override the
        // untranslated value.
        if (key.contains('[') || values.containsKey(key)) {
          continue;
        }
        values[key] = line.substring(equals + 1).trim();
      }
      if (values['Type'] != 'Application') {
        return null;
      }
      if (_isTrue(values['Hidden']) || _isTrue(values['NoDisplay'])) {
        return null;
      }
      final name = values['Name'] ?? '';
      if (name.isEmpty) {
        return null;
      }
      String? optional(String key) {
        final value = values[key];
        return value == null || value.isEmpty ? null : value;
      }

      return DesktopApp(
        desktopId: desktopId,
        name: name,
        icon: optional('Icon'),
        exec: values['Exec'] ?? '',
        wmClass: optional('StartupWMClass'),
        comment: optional('Comment'),
        desktopFilePath: file.path,
      );
    } on Object {
      // An unreadable or malformed entry is not a catalog failure.
      return null;
    }
  }
}

/// Starts one detached process; true when the executable ran. Injected by
/// tests so no real application ever opens.
typedef AppStarter =
    Future<bool> Function(String executable, List<String> arguments);

/// Launches [app]: `gio launch <desktop file>` first, then
/// `gtk-launch <desktop id>`, both detached. Returns false when neither path
/// started.
Future<bool> launchDesktopApp(DesktopApp app, {AppStarter? starter}) async {
  final start = starter ?? _startDetached;
  final path = app.desktopFilePath;
  if (path != null && path.isNotEmpty) {
    if (await start('gio', <String>['launch', path])) {
      return true;
    }
  }
  if (app.desktopId.isEmpty) {
    return false;
  }
  return start('gtk-launch', <String>[app.desktopId]);
}

/// The best catalog entry for a compositor window: an exact normalized
/// `StartupWMClass` wins, then the desktop-id basename, then `Name`, and
/// finally a title containing the entry's name.
DesktopApp? matchDesktopApp(
  Iterable<DesktopApp> apps, {
  required String appId,
  String? title,
}) {
  final target = normalizeAppIdentity(appId);
  if (target.isEmpty) {
    return null;
  }
  DesktopApp? byWmClass;
  DesktopApp? byDesktopId;
  DesktopApp? byName;
  DesktopApp? byTitle;
  final normalizedTitle = title == null ? '' : normalizeAppIdentity(title);
  for (final app in apps) {
    final wmClass = app.wmClass;
    if (byWmClass == null &&
        wmClass != null &&
        normalizeAppIdentity(wmClass) == target) {
      byWmClass = app;
    }
    if (byDesktopId == null) {
      final id = _withoutDesktopSuffix(app.desktopId);
      final fileBase = app.desktopFilePath == null
          ? null
          : _withoutDesktopSuffix(_basename(app.desktopFilePath!));
      if (normalizeAppIdentity(id) == target ||
          (fileBase != null && normalizeAppIdentity(fileBase) == target)) {
        byDesktopId = app;
      }
    }
    final normalizedName = normalizeAppIdentity(app.name);
    if (normalizedName.isEmpty) {
      continue;
    }
    if (byName == null && normalizedName == target) {
      byName = app;
    }
    if (byTitle == null &&
        normalizedName.length >= 3 &&
        normalizedTitle.contains(normalizedName)) {
      byTitle = app;
    }
  }
  return byWmClass ?? byDesktopId ?? byName ?? byTitle;
}

/// Lowercases and drops everything but letters and digits, so
/// `org.gnome.Nautilus`, `nautilus` and `Nautilus` compare equal.
String normalizeAppIdentity(String value) =>
    value.toLowerCase().replaceAll(_identityNoise, '');

/// Candidate icon names for a compositor app id when no desktop entry matches:
/// the class itself, its last dotted segment, that segment lowercased, and the
/// normalized forms. Ordered most specific first and deduplicated, so a
/// Wayland id like `org.qbittorrent.qBittorrent` still finds `qbittorrent`.
List<String> iconNamesForAppId(String appId) {
  final value = appId.trim();
  if (value.isEmpty || value.contains('/') || value.contains(r'\')) {
    return const <String>[];
  }
  final names = <String>[];
  void add(String candidate) {
    if (candidate.isEmpty ||
        candidate.contains('/') ||
        candidate.contains(r'\') ||
        names.contains(candidate)) {
      return;
    }
    names.add(candidate);
  }

  add(value);
  final dot = value.lastIndexOf('.');
  final segment = dot < 0 ? value : value.substring(dot + 1);
  add(segment);
  add(segment.toLowerCase());
  add(normalizeAppIdentity(value));
  add(normalizeAppIdentity(segment));
  return List<String>.unmodifiable(names);
}

final RegExp _identityNoise = RegExp('[^a-z0-9]');
final RegExp _sizeSegment = RegExp(r'^(\d+)x(\d+)$');

Future<bool> _startDetached(String executable, List<String> arguments) async {
  try {
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
    return true;
  } on Object {
    // Missing binary: fall through to the next launcher.
    return false;
  }
}

bool _isTrue(String? value) => value != null && value.toLowerCase() == 'true';

String _withoutDesktopSuffix(String value) =>
    value.endsWith('.desktop') ? value.substring(0, value.length - 8) : value;

String _basename(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}

String _stripTrailingSlash(String path) {
  var value = path;
  while (value.length > 1 && value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

class _FileBudget {
  _FileBudget(this.maxFiles);

  final int maxFiles;
  var _used = 0;

  bool get exhausted => _used >= maxFiles;

  void consume() => _used += 1;
}
