import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/models.dart';
import '../core/util.dart';
import 'storage.dart';

class Project {
  final int id;
  String nama;
  String lokasi;
  final String created;
  int points = 0, lines = 0, polygons = 0, photos = 0;

  Project(this.id, this.nama, this.lokasi, this.created);

  factory Project.fromMap(Map<String, Object?> m) => Project(
        m['id'] as int,
        (m['nama'] as String?) ?? '',
        (m['lokasi'] as String?) ?? '',
        (m['created'] as String?) ?? '',
      );
}

/// Basis data lokal. Semua operasi fitur berlaku untuk proyek aktif [project].
class Db {
  static Database? _db;

  /// ID proyek yang sedang aktif.
  static int project = 0;

  static Future<Database> get db async {
    if (_db != null) return _db!;
    final path = p.join(await getDatabasesPath(), 'survey.db');
    int? migratedPid;
    _db = await openDatabase(
      path,
      version: 2,
      onCreate: (d, v) async {
        await _createV2(d);
      },
      onUpgrade: (d, oldV, newV) async {
        if (oldV < 2) migratedPid = await _upgradeTo2(d);
      },
    );
    if (migratedPid != null) await _moveOldPhotos(migratedPid!);
    return _db!;
  }

  static Future<void> _createV2(DatabaseExecutor d) async {
    await d.execute('''CREATE TABLE projects(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      nama TEXT NOT NULL,
      lokasi TEXT,
      created TEXT
    )''');
    await d.execute('''CREATE TABLE features(
      uid INTEGER PRIMARY KEY AUTOINCREMENT,
      project_id INTEGER NOT NULL,
      id TEXT NOT NULL,
      type TEXT NOT NULL,
      keterangan TEXT,
      surveyor TEXT,
      waktu TEXT,
      coords TEXT NOT NULL,
      accuracy REAL,
      alt REAL,
      parent_id TEXT,
      UNIQUE(project_id, id)
    )''');
    await d.execute('''CREATE TABLE photos(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      project_id INTEGER NOT NULL,
      feature_id TEXT NOT NULL,
      filename TEXT NOT NULL,
      lat REAL,
      lon REAL,
      alt REAL,
      waktu TEXT
    )''');
  }

  /// Versi 1 belum punya proyek: data lama dipindah ke "Proyek awal".
  static Future<int?> _upgradeTo2(Database d) async {
    final oldF = await d.query('features');
    final oldP = await d.query('photos');
    await d.execute('ALTER TABLE features RENAME TO features_v1');
    await d.execute('ALTER TABLE photos RENAME TO photos_v1');
    await _createV2(d);
    int? pid;
    if (oldF.isNotEmpty || oldP.isNotEmpty) {
      pid = await d.insert('projects', {
        'nama': 'Proyek awal',
        'lokasi': '',
        'created': formatWaktu(DateTime.now()),
      });
      for (final m in oldF) {
        await d.insert('features', {...m, 'project_id': pid},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final m in oldP) {
        final copy = Map<String, Object?>.from(m)..remove('id');
        await d.insert('photos', {...copy, 'project_id': pid});
      }
    }
    await d.execute('DROP TABLE features_v1');
    await d.execute('DROP TABLE photos_v1');
    return pid;
  }

  static Future<void> _moveOldPhotos(int pid) async {
    final root = Directory(Storage.photoRoot);
    final dest = Directory(Storage.photoDirOf(pid));
    await dest.create(recursive: true);
    await for (final e in root.list()) {
      if (e is File) {
        try {
          await e.rename(p.join(dest.path, p.basename(e.path)));
        } catch (_) {}
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Proyek

  static Future<List<Project>> projects() async {
    final d = await db;
    final list = (await d.query('projects', orderBy: 'id DESC')).map(Project.fromMap).toList();
    final counts = await d.rawQuery(
        'SELECT project_id, type, COUNT(*) AS n FROM features GROUP BY project_id, type');
    final photos = await d
        .rawQuery('SELECT project_id, COUNT(*) AS n FROM photos GROUP BY project_id');
    final byId = {for (final pr in list) pr.id: pr};
    for (final c in counts) {
      final pr = byId[c['project_id']];
      if (pr == null) continue;
      final n = c['n'] as int;
      switch (c['type']) {
        case 'P':
          pr.points = n;
        case 'L':
          pr.lines = n;
        case 'A':
          pr.polygons = n;
      }
    }
    for (final c in photos) {
      byId[c['project_id']]?.photos = c['n'] as int;
    }
    return list;
  }

  static Future<Project?> projectById(int id) async {
    final d = await db;
    final r = await d.query('projects', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : Project.fromMap(r.first);
  }

  static Future<int> createProject(String nama, String lokasi) async {
    final d = await db;
    final id = await d.insert('projects', {
      'nama': nama,
      'lokasi': lokasi,
      'created': formatWaktu(DateTime.now()),
    });
    await Directory(Storage.photoDirOf(id)).create(recursive: true);
    return id;
  }

  static Future<void> updateProject(Project pr) async {
    final d = await db;
    await d.update('projects', {'nama': pr.nama, 'lokasi': pr.lokasi},
        where: 'id = ?', whereArgs: [pr.id]);
  }

  /// Menghapus proyek beserta semua fitur dan fotonya.
  static Future<void> deleteProject(int id) async {
    final d = await db;
    await d.delete('photos', where: 'project_id = ?', whereArgs: [id]);
    await d.delete('features', where: 'project_id = ?', whereArgs: [id]);
    await d.delete('projects', where: 'id = ?', whereArgs: [id]);
    final dir = Directory(Storage.photoDirOf(id));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Menghapus semua proyek, fitur, dan foto.
  static Future<void> deleteEverything() async {
    final d = await db;
    await d.delete('photos');
    await d.delete('features');
    await d.delete('projects');
    await Storage.clearDir(Storage.photoRoot);
  }

  // ---------------------------------------------------------------------------
  // Fitur di proyek aktif

  static Future<List<Feature>> all() async {
    final d = await db;
    final fs = (await d.query('features',
            where: 'project_id = ?', whereArgs: [project], orderBy: 'waktu, id'))
        .map(Feature.fromMap)
        .toList();
    final photos = (await d.query('photos',
            where: 'project_id = ?', whereArgs: [project], orderBy: 'id'))
        .map(Photo.fromMap);
    final byId = {for (final f in fs) f.id: f};
    for (final ph in photos) {
      byId[ph.featureId]?.photos.add(ph);
    }
    return fs;
  }

  static Future<List<String>> allIds() async {
    final d = await db;
    return (await d.query('features',
            columns: ['id'], where: 'project_id = ?', whereArgs: [project]))
        .map((m) => m['id'] as String)
        .toList();
  }

  static Future<void> save(Feature f) async {
    final d = await db;
    await d.insert('features', {...f.toMap(), 'project_id': project},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> addPhoto(Photo ph) async {
    final d = await db;
    await d.insert('photos', {...ph.toMap(), 'project_id': project});
  }

  static Future<List<Photo>> photosOf(String featureId) async {
    final d = await db;
    return (await d.query('photos',
            where: 'project_id = ? AND feature_id = ?',
            whereArgs: [project, featureId],
            orderBy: 'id'))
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
    final w = 'project_id = ? AND feature_id = ?';
    final photos = await d.query('photos', where: w, whereArgs: [project, id]);
    await d.delete('photos', where: w, whereArgs: [project, id]);
    await d.delete('features',
        where: 'project_id = ? AND id = ?', whereArgs: [project, id]);
    await clearParent(id);
    return photos.map((m) => m['filename'] as String).toList();
  }

  static Future<void> clearParent(String parentId) async {
    final d = await db;
    await d.update('features', {'parent_id': null},
        where: 'project_id = ? AND parent_id = ?', whereArgs: [project, parentId]);
  }
}
