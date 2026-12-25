import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'paths.dart';

/// SingleFile, by Gildas Lormeau (AGPL-3.0): keeps a whole page, pictures and
/// all, as one HTML file any browser can open. Its licence means it isn't
/// shipped with Alcove; it's fetched once, after asking, into `Models`.
class SingleFile {
  SingleFile._();
  static final SingleFile I = SingleFile._();

  static const version = '2.39.0';
  static const url = 'https://registry.npmjs.org/single-file-cli/-/single-file-cli-$version.tgz';

  /// The fingerprint npm publishes for exactly this version.
  static const sha512b64 = 'SY6gElcdbrCDtXGtJbN6+eRjrAieExhmwRMl2nBabucakTjH3VzeEFcCeqyuqMkGkPocMYrpyD6F1eCNpqxM8g==';

  String get dir => p.join(AppPaths.I.models, 'SingleFile');
  File get _script => File(p.join(dir, 'single-file-$version.js'));
  File get _hook => File(p.join(dir, 'hook-$version.js'));
  bool get installed => _script.existsSync() && _hook.existsSync();

  String? _text, _hookText;
  String get script => _text ??= _script.readAsStringSync();
  String get hook => _hookText ??= _hook.readAsStringSync();

  Future<void> install({void Function(int got, int total)? onProgress, bool Function()? stop}) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final res = await (await c.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) throw HttpException('The download answered ${res.statusCode}. Try again in a moment.');
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 40))) {
        if (stop?.call() ?? false) return;
        bytes.addAll(chunk);
        onProgress?.call(bytes.length, res.contentLength);
      }
      if (base64Encode(sha512.convert(bytes).bytes) != sha512b64) {
        throw const FormatException('The download didn\'t match SingleFile\'s fingerprint, so it wasn\'t used. Try again.');
      }
      unpack(bytes);
    } finally {
      c.close(force: true);
    }
  }

  void unpack(List<int> tgz) {
    final tar = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(tgz));
    final f = tar.files.firstWhere((f) => f.name.endsWith('lib/single-file-bundle.js'));
    final src = utf8.decode(f.content as List<int>);
    Directory(dir).createSync(recursive: true);
    writeStringSafelySync(_hook.path, constant(src, 'hookScript'));
    writeStringSafelySync(_script.path, constant(src, 'script'));
    _text = _hookText = null;
    File(p.join(dir, 'LICENCE.txt')).writeAsStringSync(
      'SingleFile $version, Copyright 2010-2024 Gildas Lormeau, GNU Affero General Public License v3 or later.\n'
      'Source: https://github.com/gildas-lormeau/single-file-cli and https://github.com/gildas-lormeau/single-file-core\n'
      'Licence: https://www.gnu.org/licenses/agpl-3.0.html\n',
    );
  }

  /// Reads `const name = "…";` out of the bundle.
  static String constant(String src, String name) {
    final at = src.indexOf('const $name = "');
    if (at < 0) throw FormatException('SingleFile\'s $name wasn\'t where it was expected.');
    final from = at + 'const $name = '.length;
    var i = from + 1;
    while (i < src.length && src.codeUnitAt(i) != 0x22) {
      i += src.codeUnitAt(i) == 0x5c ? 2 : 1;
    }
    return jsonDecode(src.substring(from, i + 1)) as String;
  }
}
