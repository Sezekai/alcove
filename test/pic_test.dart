import 'dart:io';

import 'package:alcove/core/paths.dart';
import 'package:alcove/ui/pic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a picture asked for once arrives, and a missing one says why', () async {
    final d = Directory.systemTemp.createTempSync('pic');
    AppPaths.I = AppPaths.phone('${d.path}/data', '${d.path}/root');
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) {
      if (r.uri.path == '/a.png') {
        r.response.headers.contentType = ContentType('image', 'png');
        r.response.add([0x89, 0x50, 0x4e, 0x47, ...List.filled(60, 1)]);
      } else {
        r.response.statusCode = 404;
      }
      r.response.close();
    });
    final u = 'http://127.0.0.1:${s.port}';
    final f = await Thumbs.get('$u/a.png').timeout(const Duration(seconds: 5));
    expect(f?.existsSync(), true);
    expect(await Thumbs.get('$u/b.png').timeout(const Duration(seconds: 5)), null);
    expect(Thumbs.why['$u/b.png']!.$1, contains('404'));
    await s.close(force: true);
    d.deleteSync(recursive: true);
  });
}
