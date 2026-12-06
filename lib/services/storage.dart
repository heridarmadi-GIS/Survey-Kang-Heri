import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'db.dart';

/// Lokasi folder penyimpanan aplikasi.
class Storage {
  static late Directory docs;
  static late Directory support;

  static Future<void> init() async {
    docs = await getApplicationDocumentsDirectory();
    support = await getApplicationSupportDirectory();
    for (final d in [photoRoot, mbtilesDir, exportDir, tileCacheDir]) {
      await Directory(d).create(recursive: true);
    }
  }

  static String get photoRoot => p.join(docs.path, 'foto');
  static String photoDirOf(int projectId) => p.join(photoRoot, '$projectId');

  /// Folder foto proyek aktif.
  static String get photoDir => photoDirOf(Db.project);

  /// Membersihkan file sementara (mis. foto mentah dari kamera).
  static Future<void> clearTemp() async {
    try {
      final t = await getTemporaryDirectory();
      await for (final e in t.list()) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
  static String get mbtilesDir => p.join(docs.path, 'mbtiles');
  static String get exportDir => p.join(docs.path, 'export');
  static String get tileCacheDir => p.join(support.path, 'tile_cache');

  static Future<int> dirSize(String path) async {
    final d = Directory(path);
    if (!await d.exists()) return 0;
    var total = 0;
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  static Future<void> clearDir(String path) async {
    final d = Directory(path);
    if (await d.exists()) await d.delete(recursive: true);
    await d.create(recursive: true);
  }

  static String formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }
}
