import 'dart:convert';
import 'dart:typed_data';

import '../core/util.dart';

class GeoTag {
  final double lat;
  final double lon;
  final double? alt;
  final double? accuracy;
  final DateTime time;
  final String? description;
  const GeoTag({
    required this.lat,
    required this.lon,
    this.alt,
    this.accuracy,
    required this.time,
    this.description,
  });
}

const _le = Endian.little;

class _E {
  final int tag;
  final int type;
  final int count;
  final List<int> data;
  _E(this.tag, this.type, this.count, this.data);
}

List<int> _short(int v) => (ByteData(2)..setUint16(0, v, _le)).buffer.asUint8List();
List<int> _long(int v) => (ByteData(4)..setUint32(0, v, _le)).buffer.asUint8List();

_E _ascii(int tag, String s) {
  final b = [...ascii.encode(s.replaceAll(RegExp(r'[^\x20-\x7E]'), '?')), 0];
  return _E(tag, 2, b.length, b);
}

_E _rationals(int tag, List<List<int>> vals) {
  final b = <int>[];
  for (final v in vals) {
    b.addAll(_long(v[0]));
    b.addAll(_long(v[1]));
  }
  return _E(tag, 5, vals.length, b);
}

List<List<int>> _dms(double deg) {
  var v = deg.abs();
  var d = v.floor();
  var m = ((v - d) * 60).floor();
  var s = (((v - d) * 60 - m) * 60 * 10000).round();
  if (s >= 600000) {
    s -= 600000;
    m += 1;
  }
  if (m >= 60) {
    m -= 60;
    d += 1;
  }
  return [
    [d, 1],
    [m, 1],
    [s, 10000],
  ];
}

int _ifdSize(List<_E> es) {
  var s = 2 + 12 * es.length + 4;
  for (final e in es) {
    if (e.data.length > 4) s += e.data.length + (e.data.length.isOdd ? 1 : 0);
  }
  return s;
}

List<int> _ifd(List<_E> es, int start) {
  es.sort((a, b) => a.tag.compareTo(b.tag));
  final w = ByteWriter();
  final data = ByteWriter();
  var dataOff = start + 2 + 12 * es.length + 4;
  w.u16(es.length, _le);
  for (final e in es) {
    w.u16(e.tag, _le);
    w.u16(e.type, _le);
    w.u32(e.count, _le);
    if (e.data.length <= 4) {
      w.bytes(e.data);
      w.bytes(List.filled(4 - e.data.length, 0));
    } else {
      w.u32(dataOff, _le);
      data.bytes(e.data);
      var len = e.data.length;
      if (len.isOdd) {
        data.u8(0);
        len++;
      }
      dataOff += len;
    }
  }
  w.u32(0, _le);
  w.bytes(data.take());
  return w.take();
}

/// Membaca nilai Orientation dari segmen EXIF lama (default 1).
int _readOrientation(Uint8List seg, int tiffStart, int tiffEnd) {
  try {
    final bd = ByteData.sublistView(seg, tiffStart, tiffEnd);
    final e = (bd.getUint8(0) == 0x4D) ? Endian.big : Endian.little;
    final ifd0 = bd.getUint32(4, e);
    final n = bd.getUint16(ifd0, e);
    for (var i = 0; i < n; i++) {
      final p = ifd0 + 2 + i * 12;
      if (bd.getUint16(p, e) == 0x0112) {
        final v = bd.getUint16(p + 8, e);
        return (v >= 1 && v <= 8) ? v : 1;
      }
    }
  } catch (_) {}
  return 1;
}

Uint8List _buildApp1(GeoTag t, int orientation) {
  final dt = formatExif(t.time);
  final utc = t.time.toUtc();

  final gps = <_E>[
    _E(0x0000, 1, 4, [2, 3, 0, 0]),
    _ascii(0x0001, t.lat >= 0 ? 'N' : 'S'),
    _rationals(0x0002, _dms(t.lat)),
    _ascii(0x0003, t.lon >= 0 ? 'E' : 'W'),
    _rationals(0x0004, _dms(t.lon)),
    _rationals(0x0007, [
      [utc.hour, 1],
      [utc.minute, 1],
      [utc.second, 1],
    ]),
    _ascii(0x0012, 'WGS-84'),
    _ascii(0x001D, '${utc.year}:${two(utc.month)}:${two(utc.day)}'),
  ];
  if (t.alt != null) {
    gps.add(_E(0x0005, 1, 1, [t.alt! < 0 ? 1 : 0]));
    gps.add(_rationals(0x0006, [
      [(t.alt!.abs() * 100).round(), 100]
    ]));
  }
  if (t.accuracy != null) {
    gps.add(_rationals(0x001F, [
      [(t.accuracy! * 100).round(), 100]
    ]));
  }

  final exif = <_E>[
    _ascii(0x9003, dt),
    _ascii(0x9004, dt),
  ];

  List<_E> ifd0(int exifPtr, int gpsPtr) => [
        if (t.description != null && t.description!.isNotEmpty)
          _ascii(0x010E, t.description!),
        _E(0x0112, 3, 1, _short(orientation)),
        _ascii(0x0131, 'Survey Kang Heri'),
        _ascii(0x0132, dt),
        _E(0x8769, 4, 1, _long(exifPtr)),
        _E(0x8825, 4, 1, _long(gpsPtr)),
      ];

  final size0 = _ifdSize(ifd0(0, 0));
  final exifStart = 8 + size0;
  final gpsStart = exifStart + _ifdSize(exif);

  final tiff = ByteWriter();
  tiff.bytes([0x49, 0x49]);
  tiff.u16(42, _le);
  tiff.u32(8, _le);
  tiff.bytes(_ifd(ifd0(exifStart, gpsStart), 8));
  tiff.bytes(_ifd(exif, exifStart));
  tiff.bytes(_ifd(gps, gpsStart));
  final tiffBytes = tiff.take();

  final app1 = ByteWriter();
  app1.bytes([0xFF, 0xE1]);
  app1.u16(2 + 6 + tiffBytes.length, Endian.big);
  app1.bytes([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]);
  app1.bytes(tiffBytes);
  return app1.take();
}

bool _isExifApp1(Uint8List b, int i) =>
    b[i + 1] == 0xE1 &&
    i + 10 <= b.length &&
    b[i + 4] == 0x45 &&
    b[i + 5] == 0x78 &&
    b[i + 6] == 0x69 &&
    b[i + 7] == 0x66 &&
    b[i + 8] == 0 &&
    b[i + 9] == 0;

/// Menulis ulang segmen EXIF JPEG dengan koordinat GPS dan waktu.
/// Orientasi foto asli dipertahankan.
Uint8List geotagJpeg(Uint8List jpg, GeoTag tag) {
  if (jpg.length < 4 || jpg[0] != 0xFF || jpg[1] != 0xD8) {
    throw const FormatException('Bukan file JPEG');
  }
  final segs = <List<int>>[]; // [start, end)
  var orientation = 1;
  var i = 2;
  var tailStart = jpg.length;
  while (i + 4 <= jpg.length) {
    if (jpg[i] != 0xFF) break;
    final marker = jpg[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    if (marker == 0xDA || marker == 0xD9) {
      tailStart = i;
      break;
    }
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      segs.add([i, i + 2]);
      i += 2;
      continue;
    }
    final len = (jpg[i + 2] << 8) | jpg[i + 3];
    final end = i + 2 + len;
    if (end > jpg.length) break;
    segs.add([i, end]);
    if (_isExifApp1(jpg, i)) {
      orientation = _readOrientation(jpg, i + 10, end);
    }
    i = end;
  }
  if (tailStart == jpg.length && i < jpg.length) tailStart = i;

  final out = BytesBuilder(copy: false);
  out.add([0xFF, 0xD8]);
  var app1Written = false;
  for (final s in segs) {
    final st = s[0];
    if (_isExifApp1(jpg, st)) continue;
    final isApp0 = jpg[st + 1] == 0xE0;
    if (!app1Written && !isApp0) {
      out.add(_buildApp1(tag, orientation));
      app1Written = true;
    }
    out.add(Uint8List.sublistView(jpg, st, s[1]));
  }
  if (!app1Written) out.add(_buildApp1(tag, orientation));
  out.add(Uint8List.sublistView(jpg, tailStart));
  return out.takeBytes();
}
