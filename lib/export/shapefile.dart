import 'dart:convert';
import 'dart:typed_data';

import '../core/geo.dart';
import '../core/util.dart';

enum ShpType {
  point(1),
  polyline(3),
  polygon(5);

  final int code;
  const ShpType(this.code);
}

class ShpField {
  final String name; // maksimal 10 karakter
  final String type; // 'C' teks, 'N' angka
  final int length;
  final int decimals;
  const ShpField.text(this.name, this.length)
      : type = 'C',
        decimals = 0;
  const ShpField.number(this.name, this.length, this.decimals) : type = 'N';
}

class ShpRecord {
  /// Daftar part; tiap part berisi titik [x, y].
  final List<List<List<double>>> parts;
  final Map<String, Object?> attrs;
  ShpRecord(this.parts, this.attrs);
}

/// Penulis Shapefile (SHP/SHX/DBF/PRJ/CPG) murni Dart.
class ShapefileWriter {
  static Map<String, Uint8List> write({
    required String baseName,
    required ShpType type,
    required List<ShpField> fields,
    required List<ShpRecord> records,
    required String prjWkt,
  }) {
    final prepared = records.map((r) => _prepare(type, r)).toList();

    // Konten setiap record (tanpa header record)
    final contents = <Uint8List>[];
    double? xmin, ymin, xmax, ymax;
    for (final parts in prepared) {
      for (final part in parts) {
        for (final p in part) {
          xmin = xmin == null || p[0] < xmin ? p[0] : xmin;
          ymin = ymin == null || p[1] < ymin ? p[1] : ymin;
          xmax = xmax == null || p[0] > xmax ? p[0] : xmax;
          ymax = ymax == null || p[1] > ymax ? p[1] : ymax;
        }
      }
      contents.add(_content(type, parts));
    }
    final box = [xmin ?? 0.0, ymin ?? 0.0, xmax ?? 0.0, ymax ?? 0.0];

    final shpLen = 100 + contents.fold<int>(0, (s, c) => s + 8 + c.length);
    final shxLen = 100 + 8 * contents.length;

    final shp = ByteWriter();
    _header(shp, shpLen, type, box);
    final shx = ByteWriter();
    _header(shx, shxLen, type, box);

    var offset = 100;
    for (var i = 0; i < contents.length; i++) {
      final c = contents[i];
      shp.i32(i + 1, Endian.big);
      shp.i32(c.length ~/ 2, Endian.big);
      shp.bytes(c);
      shx.i32(offset ~/ 2, Endian.big);
      shx.i32(c.length ~/ 2, Endian.big);
      offset += 8 + c.length;
    }

    return {
      '$baseName.shp': shp.take(),
      '$baseName.shx': shx.take(),
      '$baseName.dbf': _dbf(fields, records.map((r) => r.attrs).toList()),
      '$baseName.prj': Uint8List.fromList(utf8.encode(prjWkt)),
      '$baseName.cpg': Uint8List.fromList(utf8.encode('UTF-8')),
    };
  }

  static List<List<List<double>>> _prepare(ShpType type, ShpRecord r) {
    if (type != ShpType.polygon) return r.parts;
    final out = <List<List<double>>>[];
    for (final part in r.parts) {
      var ring = List<List<double>>.from(part);
      if (ring.length > 1 &&
          ring.first[0] == ring.last[0] &&
          ring.first[1] == ring.last[1]) {
        ring.removeLast();
      }
      // Cincin luar Shapefile harus searah jarum jam (luas bertanda negatif)
      if (signedArea(ring) > 0) ring = ring.reversed.toList();
      ring.add(ring.first);
      out.add(ring);
    }
    return out;
  }

  static void _header(ByteWriter w, int fileLenBytes, ShpType type,
      List<double> box) {
    w.i32(9994, Endian.big);
    for (var i = 0; i < 5; i++) {
      w.i32(0, Endian.big);
    }
    w.i32(fileLenBytes ~/ 2, Endian.big);
    w.i32(1000, Endian.little);
    w.i32(type.code, Endian.little);
    for (final v in box) {
      w.f64(v, Endian.little);
    }
    for (var i = 0; i < 4; i++) {
      w.f64(0.0, Endian.little);
    }
  }

  static Uint8List _content(ShpType type, List<List<List<double>>> parts) {
    final w = ByteWriter();
    w.i32(type.code, Endian.little);
    if (type == ShpType.point) {
      final p = parts.first.first;
      w.f64(p[0], Endian.little);
      w.f64(p[1], Endian.little);
      return w.take();
    }
    final all = parts.expand((p) => p).toList();
    var xmin = all.first[0], ymin = all.first[1];
    var xmax = xmin, ymax = ymin;
    for (final p in all) {
      if (p[0] < xmin) xmin = p[0];
      if (p[1] < ymin) ymin = p[1];
      if (p[0] > xmax) xmax = p[0];
      if (p[1] > ymax) ymax = p[1];
    }
    w.f64(xmin, Endian.little);
    w.f64(ymin, Endian.little);
    w.f64(xmax, Endian.little);
    w.f64(ymax, Endian.little);
    w.i32(parts.length, Endian.little);
    w.i32(all.length, Endian.little);
    var idx = 0;
    for (final p in parts) {
      w.i32(idx, Endian.little);
      idx += p.length;
    }
    for (final p in all) {
      w.f64(p[0], Endian.little);
      w.f64(p[1], Endian.little);
    }
    return w.take();
  }

  static Uint8List _dbf(List<ShpField> fields, List<Map<String, Object?>> rows) {
    final now = DateTime.now();
    final recLen = 1 + fields.fold<int>(0, (s, f) => s + f.length);
    final headLen = 32 + 32 * fields.length + 1;
    final w = ByteWriter();
    w.u8(0x03);
    w.u8(now.year - 1900);
    w.u8(now.month);
    w.u8(now.day);
    w.u32(rows.length, Endian.little);
    w.u16(headLen, Endian.little);
    w.u16(recLen, Endian.little);
    w.bytes(List.filled(20, 0));
    for (final f in fields) {
      final name = ascii.encode(f.name.length > 10 ? f.name.substring(0, 10) : f.name);
      w.bytes(name);
      w.bytes(List.filled(11 - name.length, 0));
      w.u8(f.type.codeUnitAt(0));
      w.bytes(List.filled(4, 0));
      w.u8(f.length);
      w.u8(f.decimals);
      w.bytes(List.filled(14, 0));
    }
    w.u8(0x0D);
    for (final row in rows) {
      w.u8(0x20);
      for (final f in fields) {
        w.bytes(_cell(f, row[f.name]));
      }
    }
    w.u8(0x1A);
    return w.take();
  }

  static List<int> _cell(ShpField f, Object? v) {
    if (f.type == 'N') {
      if (v == null) return List.filled(f.length, 0x20);
      final n = v is num ? v.toDouble() : double.tryParse(v.toString()) ?? 0;
      var s = f.decimals > 0 ? n.toStringAsFixed(f.decimals) : n.round().toString();
      if (s.length > f.length) s = s.substring(0, f.length);
      return ascii.encode(s.padLeft(f.length));
    }
    final text = (v ?? '').toString().replaceAll(RegExp(r'[\r\n]+'), ' ');
    final out = <int>[];
    for (final rune in text.runes) {
      final b = utf8.encode(String.fromCharCode(rune));
      if (out.length + b.length > f.length) break;
      out.addAll(b);
    }
    while (out.length < f.length) {
      out.add(0x20);
    }
    return out;
  }
}
