import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/geo.dart';
import 'prj.dart';
import 'unzip.dart';

/// Jenis geometri layer impor: 1 titik, 3 garis, 5 poligon.
class ShpLayerData {
  final String name;
  final int geomType;
  final String crsLabel;
  final List<String> fields;

  /// Tiap fitur: {'g': geometri, 'a': [atribut]}.
  /// - titik  : [[lat, lon], ...]
  /// - garis  : [[[lat, lon], ...], ...]
  /// - poligon: [{'o': ring, 'h': [ring, ...]}, ...]
  final List<Map<String, dynamic>> features;
  final List<double> bbox; // minLat, minLon, maxLat, maxLon

  ShpLayerData(this.name, this.geomType, this.crsLabel, this.fields,
      this.features, this.bbox);

  Map<String, dynamic> toJson() => {
        'name': name,
        'geomType': geomType,
        'crs': crsLabel,
        'fields': fields,
        'features': features,
        'bbox': bbox,
      };

  factory ShpLayerData.fromJson(Map<String, dynamic> j) => ShpLayerData(
        j['name'] as String,
        j['geomType'] as int,
        j['crs'] as String,
        (j['fields'] as List).cast<String>(),
        (j['features'] as List).cast<Map<String, dynamic>>(),
        (j['bbox'] as List).map((e) => (e as num).toDouble()).toList(),
      );
}

/// Mengelompokkan file (dari ZIP atau pilihan langsung) per shapefile,
/// lalu membaca semuanya. Mengembalikan daftar layer dan pesan galat.
({List<ShpLayerData> layers, List<String> errors}) readShapefileSet(
    Map<String, Uint8List> files) {
  final expanded = <String, Uint8List>{};
  files.forEach((name, bytes) {
    if (name.toLowerCase().endsWith('.zip')) {
      expanded.addAll(unzip(bytes));
    } else {
      expanded[name] = bytes;
    }
  });
  final groups = <String, Map<String, Uint8List>>{};
  expanded.forEach((name, bytes) {
    final ext = p.extension(name).toLowerCase();
    final base = name.substring(0, name.length - ext.length);
    (groups[base.toLowerCase()] ??= {})[ext] = bytes;
    (groups[base.toLowerCase()] ??= {})['__name'] =
        Uint8List.fromList(utf8.encode(p.basename(base)));
  });
  final layers = <ShpLayerData>[];
  final errors = <String>[];
  for (final g in groups.values) {
    final shp = g['.shp'];
    if (shp == null) continue;
    final name = utf8.decode(g['__name']!);
    try {
      layers.add(readShapefile(
        name: name,
        shp: shp,
        dbf: g['.dbf'],
        prj: g['.prj'] == null ? null : latin1.decode(g['.prj']!),
        cpg: g['.cpg'] == null ? null : latin1.decode(g['.cpg']!),
      ));
    } catch (e) {
      errors.add('$name: $e');
    }
  }
  if (layers.isEmpty && errors.isEmpty) {
    errors.add('Tidak ditemukan file .shp');
  }
  return (layers: layers, errors: errors);
}

ShpLayerData readShapefile({
  required String name,
  required Uint8List shp,
  Uint8List? dbf,
  String? prj,
  String? cpg,
}) {
  final crs = parsePrj(prj);
  final bd = ByteData.sublistView(shp);
  if (shp.length < 100 || bd.getInt32(0, Endian.big) != 9994) {
    throw const FormatException('File .shp tidak valid');
  }
  final fileType = bd.getInt32(32, Endian.little);
  final base = fileType % 10;
  final geomType = switch (base) {
    1 || 8 => 1,
    3 => 3,
    5 => 5,
    _ => throw const FormatException('Jenis geometri SHP tidak didukung'),
  };

  // Cek apakah koordinat "lat/lon" memang masuk akal
  if (crs is GeographicCrs) {
    final xmin = bd.getFloat64(36, Endian.little), ymin = bd.getFloat64(44, Endian.little);
    final xmax = bd.getFloat64(52, Endian.little), ymax = bd.getFloat64(60, Endian.little);
    if (xmin < -180.5 || xmax > 360.5 || ymin < -90.5 || ymax > 90.5) {
      throw UnsupportedCrs(
          'Koordinat bukan lat/lon dan file .prj tidak ada. Sertakan file .prj.');
    }
  }

  final dbfData = dbf == null ? null : _readDbf(dbf, cpg);
  final fields = dbfData?.fields ?? <String>[];

  final features = <Map<String, dynamic>>[];
  var minLat = double.infinity, minLon = double.infinity;
  var maxLat = -double.infinity, maxLon = -double.infinity;
  List<double> ll(double x, double y) {
    final r = crs.toLatLon(x, y);
    final la = (r[0] * 1e7).round() / 1e7, lo = (r[1] * 1e7).round() / 1e7;
    if (la < minLat) minLat = la;
    if (la > maxLat) maxLat = la;
    if (lo < minLon) minLon = lo;
    if (lo > maxLon) maxLon = lo;
    return [la, lo];
  }

  var off = 100;
  var index = 0;
  while (off + 12 <= shp.length) {
    final len = bd.getInt32(off + 4, Endian.big) * 2;
    final c = off + 8;
    off = c + len;
    if (off > shp.length) break;
    final rec = index++;
    if (dbfData != null && rec < dbfData.deleted.length && dbfData.deleted[rec]) continue;
    final attrs = dbfData != null && rec < dbfData.rows.length
        ? dbfData.rows[rec]
        : List<Object?>.filled(fields.length, null);
    final type = bd.getInt32(c, Endian.little);
    if (type == 0 || len < 12) continue;
    Object? geom;
    final t = type % 10;
    if (t == 1) {
      geom = [ll(bd.getFloat64(c + 4, Endian.little), bd.getFloat64(c + 12, Endian.little))];
    } else if (t == 8) {
      final n = bd.getInt32(c + 36, Endian.little);
      geom = [
        for (var i = 0; i < n; i++)
          ll(bd.getFloat64(c + 40 + i * 16, Endian.little),
              bd.getFloat64(c + 48 + i * 16, Endian.little))
      ];
    } else if (t == 3 || t == 5) {
      final nParts = bd.getInt32(c + 36, Endian.little);
      final nPts = bd.getInt32(c + 40, Endian.little);
      final starts = [
        for (var i = 0; i < nParts; i++) bd.getInt32(c + 44 + i * 4, Endian.little)
      ];
      final ptBase = c + 44 + nParts * 4;
      final rawParts = <List<List<double>>>[];
      for (var i = 0; i < nParts; i++) {
        final s = starts[i];
        final e = i + 1 < nParts ? starts[i + 1] : nPts;
        rawParts.add([
          for (var k = s; k < e; k++)
            [
              bd.getFloat64(ptBase + k * 16, Endian.little),
              bd.getFloat64(ptBase + k * 16 + 8, Endian.little)
            ]
        ]);
      }
      if (t == 3) {
        geom = [
          for (final part in rawParts)
            if (part.length >= 2) [for (final q in part) ll(q[0], q[1])]
        ];
      } else {
        geom = _groupRings(rawParts, ll);
      }
    }
    if (geom == null || (geom as List).isEmpty) continue;
    features.add({'g': geom, 'a': attrs});
  }

  return ShpLayerData(
    name,
    geomType,
    crs.label,
    fields,
    features,
    features.isEmpty ? [0, 0, 0, 0] : [minLat, minLon, maxLat, maxLon],
  );
}

/// Cincin searah jarum jam = batas luar; berlawanan = lubang.
List<Map<String, dynamic>> _groupRings(
    List<List<List<double>>> rings, List<double> Function(double, double) ll) {
  final outers = <List<List<double>>>[];
  final holes = <List<List<double>>>[];
  for (final r in rings) {
    if (r.length < 3) continue;
    (signedArea(r) <= 0 ? outers : holes).add(r);
  }
  if (outers.isEmpty) {
    outers.addAll(holes);
    holes.clear();
  }
  final holeOf = List.generate(outers.length, (_) => <List<List<double>>>[]);
  for (final h in holes) {
    var target = outers.length - 1;
    for (var i = 0; i < outers.length; i++) {
      if (_inRing(h.first, outers[i])) {
        target = i;
        break;
      }
    }
    holeOf[target].add(h);
  }
  List<List<double>> conv(List<List<double>> r) => [for (final q in r) ll(q[0], q[1])];
  return [
    for (var i = 0; i < outers.length; i++)
      {
        'o': conv(outers[i]),
        'h': [for (final h in holeOf[i]) conv(h)],
      }
  ];
}

bool _inRing(List<double> pt, List<List<double>> ring) {
  var inside = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final xi = ring[i][0], yi = ring[i][1], xj = ring[j][0], yj = ring[j][1];
    if (((yi > pt[1]) != (yj > pt[1])) &&
        (pt[0] < (xj - xi) * (pt[1] - yi) / (yj - yi) + xi)) {
      inside = !inside;
    }
  }
  return inside;
}

class _Dbf {
  final List<String> fields;
  final List<List<Object?>> rows;
  final List<bool> deleted;
  _Dbf(this.fields, this.rows, this.deleted);
}

_Dbf _readDbf(Uint8List b, String? cpg) {
  final bd = ByteData.sublistView(b);
  final n = bd.getUint32(4, Endian.little);
  final headLen = bd.getUint16(8, Endian.little);
  final recLen = bd.getUint16(10, Endian.little);
  final preferLatin = cpg != null && !cpg.toUpperCase().contains('UTF');
  String dec(List<int> bytes) {
    if (!preferLatin) {
      try {
        return utf8.decode(bytes);
      } catch (_) {}
    }
    return latin1.decode(bytes);
  }

  final names = <String>[];
  final types = <String>[];
  final lens = <int>[];
  var pos = 32;
  while (pos + 32 <= headLen && b[pos] != 0x0D) {
    final raw = b.sublist(pos, pos + 11);
    final z = raw.indexOf(0);
    names.add(dec(z < 0 ? raw : raw.sublist(0, z)).trim());
    types.add(String.fromCharCode(b[pos + 11]));
    lens.add(b[pos + 16]);
    pos += 32;
  }
  final rows = <List<Object?>>[];
  final deleted = <bool>[];
  for (var r = 0; r < n; r++) {
    var o = headLen + r * recLen;
    if (o + recLen > b.length) break;
    deleted.add(b[o] == 0x2A);
    o++;
    final row = <Object?>[];
    for (var f = 0; f < names.length; f++) {
      final raw = b.sublist(o, o + lens[f]);
      o += lens[f];
      final s = dec(raw).trim();
      switch (types[f]) {
        case 'N' || 'F':
          row.add(s.isEmpty ? null : (num.tryParse(s) ?? s));
        case 'L':
          row.add(s.isEmpty || s == '?' ? null : 'TtYy'.contains(s[0]));
        case 'D':
          row.add(s.length == 8
              ? '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6)}'
              : s);
        default:
          row.add(s);
      }
    }
    rows.add(row);
  }
  return _Dbf(names, rows, deleted);
}
