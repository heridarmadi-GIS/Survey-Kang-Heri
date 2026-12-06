import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

final Uint8List transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4XmNgYGBgAAAABQABGWkDzwAAAABJRU5ErkJggg==');

class Basemap {
  final String id;
  final String name;
  final String url;
  final int maxNativeZoom;
  final String attribution;
  const Basemap(this.id, this.name, this.url, this.maxNativeZoom, this.attribution);
}

const basemaps = <Basemap>[
  Basemap('osm', 'OpenStreetMap', 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      19, '© OpenStreetMap contributors'),
  Basemap(
      'esri_sat',
      'Citra Satelit (Esri)',
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
      19,
      'Citra © Esri, Maxar, Earthstar Geographics'),
  Basemap(
      'esri_topo',
      'Topografi (Esri)',
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Topo_Map/MapServer/tile/{z}/{y}/{x}',
      19,
      '© Esri'),
  Basemap('otm', 'OpenTopoMap (kontur)', 'https://tile.opentopomap.org/{z}/{x}/{y}.png',
      17, '© OpenStreetMap contributors, SRTM | © OpenTopoMap (CC-BY-SA)'),
  Basemap('none', 'Tanpa basemap', '', 0, ''),
];

Basemap basemapById(String id) =>
    basemaps.firstWhere((b) => b.id == id, orElse: () => basemaps.first);

// ---------------------------------------------------------------------------
// Basemap online dengan cache di penyimpanan HP (bisa dipakai offline untuk
// area yang pernah dibuka).

class CachedTileProvider extends TileProvider {
  final String sourceId;
  final String cacheRoot;
  static final http.Client _client = http.Client();

  CachedTileProvider(this.sourceId, this.cacheRoot)
      : super(headers: {'User-Agent': 'SurveyKangHeri/1.0 (Android)'});

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final url = getTileUrl(coordinates, options);
    final file = p.join(cacheRoot, sourceId, '${coordinates.z}',
        '${coordinates.x}', '${coordinates.y}.tile');
    return _CachedTileImage(url, file, headers);
  }
}

class _CachedTileImage extends ImageProvider<_CachedTileImage> {
  final String url;
  final String path;
  final Map<String, String> headers;
  _CachedTileImage(this.url, this.path, this.headers);

  @override
  Future<_CachedTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_CachedTileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List bytes;
    final f = File(path);
    try {
      if (await f.exists()) {
        bytes = await f.readAsBytes();
      } else {
        final r = await CachedTileProvider._client
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 15));
        if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
          bytes = r.bodyBytes;
          try {
            await f.parent.create(recursive: true);
            await f.writeAsBytes(bytes);
          } catch (_) {}
        } else {
          bytes = transparentPng;
        }
      }
    } catch (_) {
      bytes = transparentPng;
    }
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      return decode(await ui.ImmutableBuffer.fromUint8List(transparentPng));
    }
  }

  @override
  bool operator ==(Object other) => other is _CachedTileImage && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

// ---------------------------------------------------------------------------
// MBTiles (raster png/jpg/webp) untuk peta offline.

class MbtilesSource {
  final String file;
  final Database db;
  final String name;
  final String format;
  final int minZoom;
  final int maxZoom;
  final LatLngBounds? bounds;

  MbtilesSource._(this.file, this.db, this.name, this.format, this.minZoom,
      this.maxZoom, this.bounds);

  static Future<MbtilesSource> open(String path) async {
    final db = await openDatabase(path, readOnly: true, singleInstance: false);
    final meta = <String, String>{};
    try {
      for (final r in await db.query('metadata')) {
        meta[(r['name'] ?? '').toString()] = (r['value'] ?? '').toString();
      }
    } catch (_) {}
    var minZ = int.tryParse(meta['minzoom'] ?? '');
    var maxZ = int.tryParse(meta['maxzoom'] ?? '');
    if (minZ == null || maxZ == null) {
      final r = await db.rawQuery(
          'SELECT MIN(zoom_level) AS mn, MAX(zoom_level) AS mx FROM tiles');
      minZ ??= (r.first['mn'] as int?) ?? 0;
      maxZ ??= (r.first['mx'] as int?) ?? 18;
    }
    LatLngBounds? bounds;
    final b = (meta['bounds'] ?? '').split(',').map((s) => double.tryParse(s.trim())).toList();
    if (b.length == 4 && !b.contains(null)) {
      bounds = LatLngBounds(LatLng(b[1]!, b[0]!), LatLng(b[3]!, b[2]!));
    }
    return MbtilesSource._(
      path,
      db,
      meta['name']?.isNotEmpty == true ? meta['name']! : p.basenameWithoutExtension(path),
      (meta['format'] ?? 'png').toLowerCase(),
      minZ,
      maxZ,
      bounds,
    );
  }

  bool get isVector => format == 'pbf' || format == 'mvt';

  Future<Uint8List?> tile(int z, int x, int y) async {
    final row = (1 << z) - 1 - y; // skema TMS
    final r = await db.query('tiles',
        columns: ['tile_data'],
        where: 'zoom_level = ? AND tile_column = ? AND tile_row = ?',
        whereArgs: [z, x, row],
        limit: 1);
    if (r.isEmpty) return null;
    return r.first['tile_data'] as Uint8List?;
  }

  Future<void> close() => db.close();
}

class MbtilesTileProvider extends TileProvider {
  final MbtilesSource source;
  MbtilesTileProvider(this.source);

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _MbtilesImage(source, coordinates.z, coordinates.x, coordinates.y);
}

class _MbtilesImage extends ImageProvider<_MbtilesImage> {
  final MbtilesSource src;
  final int z, x, y;
  _MbtilesImage(this.src, this.z, this.x, this.y);

  @override
  Future<_MbtilesImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_MbtilesImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List? bytes;
    try {
      bytes = await src.tile(z, x, y);
    } catch (_) {}
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes ?? transparentPng));
    } catch (_) {
      return decode(await ui.ImmutableBuffer.fromUint8List(transparentPng));
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _MbtilesImage &&
      other.src.file == src.file &&
      other.z == z &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash(src.file, z, x, y);
}
