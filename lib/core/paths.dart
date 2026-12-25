import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Where Alcove keeps things (STANDARDS.md section 3).
///
/// - Root (large things): the folder above `App` when the program sits in a
///   folder called `App`, otherwise the program's own folder.
/// - Data (small things): `%LOCALAPPDATA%\Alcove`, unless a pointer file there
///   says it was moved.
/// - `ALCOVE_ROOT` and `ALCOVE_DATA` override both, for tests and CI.
class AppPaths {
  AppPaths._(this.root, this.data, this.cache);

  final String root;
  final String data;
  String cache;

  static late AppPaths I;

  String get db => p.join(data, 'library.db');
  String get settingsFile => p.join(data, 'settings.json');
  String get appearanceFile => p.join(data, 'appearance.json');
  String get logs => p.join(data, 'logs');
  String get backups => p.join(data, 'backups');
  /// Small pictures for the library, the inbox and the news (safe to delete).
  String get thumbs => p.join(cache, 'thumbs');

  /// SingleFile (fetched on first run) and the ad-blocking lists.
  String get models => p.join(root, 'Models');

  /// The built-in browser's sign-ins and cookies.
  String get browser => p.join(data, 'browser');

  /// Where saved pages live. Movable in Settings → Storage.
  late String library = p.join(root, 'Library');

  static String pointerFileFor(String defaultData) => p.join(defaultData, 'location.json');

  static AppPaths resolve() {
    final env = Platform.environment;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    String root;
    if (env['ALCOVE_ROOT'] != null && env['ALCOVE_ROOT']!.isNotEmpty) {
      root = env['ALCOVE_ROOT']!;
    } else if (p.basename(exeDir).toLowerCase() == 'app') {
      root = p.dirname(exeDir);
    } else if (Platform.resolvedExecutable.contains('flutter_tester') || exeDir.contains('${p.separator}build${p.separator}')) {
      root = p.join(Directory.current.path, 'dev-root');
    } else {
      root = exeDir;
    }

    String data;
    if (env['ALCOVE_DATA'] != null && env['ALCOVE_DATA']!.isNotEmpty) {
      data = env['ALCOVE_DATA']!;
    } else {
      final base = env['LOCALAPPDATA'] ?? p.join(env['HOME'] ?? Directory.current.path, '.local', 'share');
      final defaultData = p.join(base, 'Alcove');
      data = defaultData;
      final pointer = File(pointerFileFor(defaultData));
      if (pointer.existsSync()) {
        try {
          final m = jsonDecode(pointer.readAsStringSync()) as Map;
          if (m['data'] is String && (m['data'] as String).isNotEmpty) {
            data = m['data'] as String;
          }
        } catch (_) {}
      }
    }

    var cache = p.join(root, 'Cache');
    final cachePointer = File(p.join(data, 'cache_location.json'));
    if (cachePointer.existsSync()) {
      try {
        final m = jsonDecode(cachePointer.readAsStringSync()) as Map;
        if (m['cache'] is String) cache = m['cache'] as String;
      } catch (_) {}
    }

    final paths = AppPaths._(root, data, cache);
    final libPointer = File(p.join(data, 'library_location.json'));
    if (libPointer.existsSync()) {
      try {
        final m = jsonDecode(libPointer.readAsStringSync()) as Map;
        if (m['library'] is String) paths.library = m['library'] as String;
      } catch (_) {}
    }
    for (final d in [data, paths.logs, paths.backups]) {
      try {
        Directory(d).createSync(recursive: true);
      } catch (_) {}
    }
    return paths;
  }

  /// The phone: [data] is the app's own storage, [big] its folder on the
  /// phone's shared storage (saved pages, thumbnails).
  static AppPaths phone(String data, String big) {
    final paths = AppPaths._(big, data, p.join(big, 'Cache'));
    for (final d in [data, paths.logs, paths.backups]) {
      try {
        Directory(d).createSync(recursive: true);
      } catch (_) {}
    }
    return paths;
  }

  /// Is the drive that holds saved pages connected? (Makes the folder when the drive is there.)
  bool ensureLibrary() {
    final driveRoot = p.rootPrefix(library);
    if (driveRoot.isNotEmpty && !Directory(driveRoot).existsSync()) return false;
    try {
      Directory(library).createSync(recursive: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Creates cache folders. Returns false when the cache drive is missing,
  /// so the caller can say so instead of quietly creating it elsewhere.
  bool ensureCache() {
    final driveRoot = p.rootPrefix(cache);
    if (driveRoot.isNotEmpty && !Directory(driveRoot).existsSync()) {
      return false;
    }
    try {
      Directory(thumbs).createSync(recursive: true);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Writes a file safely: a temporary file first, then a rename over the old
/// one, so a crash never leaves a half-written file.
Future<void> writeFileSafely(String path, List<int> bytes) async {
  // A unique temporary name, so two writers of the same file can't clash.
  final tmp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
  await tmp.parent.create(recursive: true);
  await tmp.writeAsBytes(bytes, flush: true);
  await tmp.rename(path);
}

void writeStringSafelySync(String path, String text) {
  final tmp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
  tmp.parent.createSync(recursive: true);
  tmp.writeAsStringSync(text, flush: true);
  tmp.renameSync(path);
}

/// A file name that doesn't overwrite anything: adds " (2)", " (3)"…
String uniquePath(String path) {
  if (!File(path).existsSync()) return path;
  final dir = p.dirname(path);
  final base = p.basenameWithoutExtension(path);
  final ext = p.extension(path);
  for (var i = 2; ; i++) {
    final candidate = p.join(dir, '$base ($i)$ext');
    if (!File(candidate).existsSync()) return candidate;
  }
}

String safeFileName(String s) {
  var out = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ');
  out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (out.length > 150) out = out.substring(0, 150).trim();
  return out.isEmpty ? 'page' : out;
}
