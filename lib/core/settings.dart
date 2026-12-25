import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'log.dart';
import 'paths.dart';
import 'platform.dart';

/// This device's own choices (settings.json). Not synced: the PC and the
/// phone each keep theirs.
class Settings extends ChangeNotifier {
  Settings._();
  static final Settings I = Settings._();
  Map<String, dynamic> m = {};
  Timer? _t;

  void load() {
    try {
      final f = File(AppPaths.I.settingsFile);
      if (f.existsSync()) m = (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (e) {
      AppLog.I.warn('Settings couldn\'t be read, so the defaults are used: $e');
    }
  }

  void set(String k, Object? v) {
    if (m[k] == v) return;
    v == null ? m.remove(k) : m[k] = v;
    notifyListeners();
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 400), flush);
  }

  void flush() {
    _t?.cancel();
    try {
      writeStringSafelySync(AppPaths.I.settingsFile, const JsonEncoder.withIndent('  ').convert(m));
    } catch (_) {}
  }

  bool b(String k, bool d) => m[k] is bool ? m[k] as bool : d;
  int i(String k, int d) => (m[k] as num?)?.toInt() ?? d;
  double d(String k, double d) => (m[k] as num?)?.toDouble() ?? d;
  String s(String k, [String d = '']) => m[k] as String? ?? d;

  /* saving */
  bool get fullPages => b('fullPages', true);
  bool get phoneVersion => b('phoneVersion', false);
  Set<String> get phoneSites => {...(m['phoneSites'] as List? ?? const []).cast<String>()};
  /// Replies and comments kept with posts on X and Instagram.
  bool get replies => b('replies', true);
  int get atOnce => i('atOnce', isPhone ? 1 : 3).clamp(1, 3);
  int get gapSeconds => i('gapSeconds', 4).clamp(3, 30);

  /* phone copies */
  bool get autoDownload => b('autoDownload', true);
  int get bigMb => i('bigMb', 50);

  /// What happens to anything bigger: 'ask', 'text' or 'all'.
  String get bigHow => s('bigHow', 'ask');

  /* news */
  bool get newsNotify => b('newsNotify', false);
  int get keepDays => i('keepDays', 30);

  /* reading */
  bool get sounds => b('sounds', false);

  /// The Raindrop token. On Windows it's locked to this Windows account, so
  /// the settings file alone is no use to anyone.
  String get raindropToken {
    final v = s('raindrop');
    if (v.isEmpty) return '';
    return v.startsWith('win:') ? _unprotect(v.substring(4)) : v;
  }

  set raindropToken(String t) => set('raindrop', t.isEmpty ? null : (Platform.isWindows ? 'win:${_protect(t)}' : t));
}

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _CryptC = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptD = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

List<int>? _crypt(String fn, List<int> bytes) {
  final f = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptC, _CryptD>(fn);
  final a = calloc<_Blob>(), b = calloc<_Blob>(), d = calloc<Uint8>(bytes.length);
  try {
    d.asTypedList(bytes.length).setAll(0, bytes);
    a.ref
      ..size = bytes.length
      ..data = d;
    if (f(a, nullptr, nullptr, nullptr, nullptr, 1, b) == 0) return null;
    final out = b.ref.data.asTypedList(b.ref.size).toList();
    DynamicLibrary.open('kernel32.dll').lookupFunction<Pointer Function(Pointer), Pointer Function(Pointer)>('LocalFree')(b.ref.data);
    return out;
  } finally {
    calloc.free(a);
    calloc.free(b);
    calloc.free(d);
  }
}

String _protect(String s) {
  final r = _crypt('CryptProtectData', utf8.encode(s));
  if (r == null) throw const FileSystemException('Windows couldn\'t protect the token');
  return base64Encode(r);
}

String _unprotect(String s) {
  try {
    final r = _crypt('CryptUnprotectData', base64Decode(s));
    return r == null ? '' : utf8.decode(r);
  } catch (_) {
    return '';
  }
}
