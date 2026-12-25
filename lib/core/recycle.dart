import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'platform.dart';

final class _FileOp extends Struct {
  @IntPtr()
  external int hwnd;
  @Uint32()
  external int wFunc;
  external Pointer<Utf16> pFrom;
  external Pointer<Utf16> pTo;
  @Uint16()
  external int fFlags;
  @Int32()
  external int fAnyOperationsAborted;
  external Pointer<Void> hNameMappings;
  external Pointer<Utf16> lpszProgressTitle;
}

/// Sends a file or folder to the Recycle Bin. If the bin can't take it, this
/// throws and nothing is deleted: there's never a permanent delete instead.
///
/// The phone has no Recycle Bin, so its copy is simply removed (the PC's stays).
Future<void> toRecycleBin(String path) async {
  if (!FileSystemEntity.isDirectorySync(path) && !File(path).existsSync()) return;
  if (Platform.isWindows && !isPhone) {
    final shell = DynamicLibrary.open('shell32.dll');
    final op = shell.lookupFunction<Int32 Function(Pointer<_FileOp>), int Function(Pointer<_FileOp>)>('SHFileOperationW');
    // The list of paths ends with two nulls.
    final from = '${p.windows.normalize(p.absolute(path))}\u0000'.toNativeUtf16();
    final s = calloc<_FileOp>();
    try {
      s.ref
        ..wFunc = 3 // FO_DELETE
        ..pFrom = from
        // ALLOWUNDO | NOCONFIRMATION | SILENT | NOERRORUI | WANTNUKEWARNING
        ..fFlags = 0x40 | 0x10 | 0x4 | 0x400 | 0x4000;
      final r = op(s);
      if (r != 0 || s.ref.fAnyOperationsAborted != 0) {
        throw FileSystemException('The Recycle Bin couldn\'t take it (code $r), so nothing was deleted', path);
      }
    } finally {
      calloc.free(from);
      calloc.free(s);
    }
    return;
  }
  if (isPhone) {
    await FileSystemEntity.isDirectory(path) ? await Directory(path).delete(recursive: true) : await File(path).delete();
    return;
  }
  // Running from source on Linux (tests): moved aside, never deleted.
  final bin = Directory(p.join(Directory.systemTemp.path, 'alcove-bin'))..createSync(recursive: true);
  await FileSystemEntity.isDirectory(path)
      ? await Directory(path).rename(p.join(bin.path, '${DateTime.now().microsecondsSinceEpoch}-${p.basename(path)}'))
      : await File(path).rename(p.join(bin.path, '${DateTime.now().microsecondsSinceEpoch}-${p.basename(path)}'));
}
