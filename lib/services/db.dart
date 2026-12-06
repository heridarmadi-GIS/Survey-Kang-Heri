import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/models.dart';

class Db {
  static Database? _db;

  static Future<Database> get db async {
    if (_db != null) return _db!;
    final path = p.join(await getDatabasesPath(), 'survey.db');
    _db = await openDatabase(path, version: 1, onCreate: (d, v) async {
      await d.execute('''CREATE TABLE features(
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        keterangan TEXT,
        surveyor TEXT,
        waktu TEXT,
        coords TEXT NOT NULL,
        accuracy REAL,
        alt REAL,
        parent_id TEXT
      )''');
      await d.execute('''CREATE TABLE photos(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        feature_id TEXT NOT NULL,
        filename TEXT NOT NULL,
        lat REAL,
        lon REAL,
        alt REAL,
        waktu TEXT
      )''');
    });
    return _db!;
  }

  static Future<List<Feature>> all() async {
    final d = await db;
    final fs = (await d.query('features', orderBy: 'waktu, id'))
        .map(Feature.fromMap)
        .toList();
    final photos = (await d.query('photos', orderBy: 'id')).map(Photo.fromMap);
    final byId = {for (final f in fs) f.id: f};
    for (final ph in photos) {
      byId[ph.featureId]?.photos.add(ph);
    }
    return fs;
  }

  static Future<List<String>> allIds() async {
    final d = await db;
    return (await d.query('features', columns: ['id']))
        .map((m) => m['id'] as String)
        .toList();
  }

  static Future<void> save(Feature f) async {
    final d = await db;
    await d.insert('features', f.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> addPhoto(Photo ph) async {
    final d = await db;
    await d.insert('photos', ph.toMap());
  }

  static Future<List<Photo>> photosOf(String featureId) async {
    final d = await db;
    return (await d.query('photos',
            where: 'feature_id = ?', whereArgs: [featureId], orderBy: 'id'))
        .map(Photo.fromMap)
        .toList();
  }

  static Future<void> deletePhoto(Photo ph) async {
    final d = await db;
    await d.delete('photos', where: 'id = ?', whereArgs: [ph.dbId]);
  }

  /// Menghapus fitur beserta data fotonya. Mengembalikan nama file foto.
  static Future<List<String>> delete(String id) async {
    final d = await db;
    final photos = await d.query('photos', where: 'feature_id = ?', whereArgs: [id]);
    await d.delete('photos', where: 'feature_id = ?', whereArgs: [id]);
    await d.delete('features', where: 'id = ?', whereArgs: [id]);
    await d.update('features', {'parent_id': null},
        where: 'parent_id = ?', whereArgs: [id]);
    return photos.map((m) => m['filename'] as String).toList();
  }

  static Future<void> clearParent(String parentId) async {
    final d = await db;
    await d.update('features', {'parent_id': null},
        where: 'parent_id = ?', whereArgs: [parentId]);
  }

  static Future<void> deleteAll() async {
    final d = await db;
    await d.delete('photos');
    await d.delete('features');
  }
}
