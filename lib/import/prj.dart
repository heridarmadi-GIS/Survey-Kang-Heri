import 'dart:math' as math;

import '../core/geo.dart';

/// Sistem koordinat sumber SHP yang bisa dikonversi ke WGS84 lat/lon.
abstract class SourceCrs {
  String get label;

  /// Mengembalikan [lat, lon].
  List<double> toLatLon(double x, double y);
}

class GeographicCrs extends SourceCrs {
  @override
  final String label;
  GeographicCrs([this.label = 'Geografis (lat/lon)']);
  @override
  List<double> toLatLon(double x, double y) => [y, x];
}

class TmCrs extends SourceCrs {
  @override
  final String label;
  final TransverseMercator tm;
  final double unit;
  TmCrs(this.label, this.tm, this.unit);
  @override
  List<double> toLatLon(double x, double y) => tm.inverse(x * unit, y * unit);
}

class WebMercatorCrs extends SourceCrs {
  @override
  String get label => 'Web Mercator (EPSG:3857)';
  static const _r = 6378137.0;
  @override
  List<double> toLatLon(double x, double y) => [
        (2 * math.atan(math.exp(y / _r)) - math.pi / 2) * 180 / math.pi,
        x / _r * 180 / math.pi,
      ];
}

class MercatorCrs extends SourceCrs {
  @override
  final String label;
  final double lon0, k0, fe, fn, unit;
  MercatorCrs(this.label, this.lon0, this.k0, this.fe, this.fn, this.unit);

  static const _a = 6378137.0;
  static const _f = 1 / 298.257223563;
  static final double _e = math.sqrt(_f * (2 - _f));

  @override
  List<double> toLatLon(double x, double y) {
    final lon = lon0 + (x * unit - fe) / (_a * k0) * 180 / math.pi;
    final t = math.exp(-(y * unit - fn) / (_a * k0));
    var phi = math.pi / 2 - 2 * math.atan(t);
    for (var i = 0; i < 10; i++) {
      final es = _e * math.sin(phi);
      phi = math.pi / 2 - 2 * math.atan(t * math.pow((1 - es) / (1 + es), _e / 2));
    }
    return [phi * 180 / math.pi, lon];
  }
}

class UnsupportedCrs implements Exception {
  final String message;
  UnsupportedCrs(this.message);
  @override
  String toString() => message;
}

String? _projName(String wkt) {
  final m = RegExp(r'PROJCS\s*\[\s*"([^"]*)"', caseSensitive: false).firstMatch(wkt);
  return m?.group(1);
}

/// Membaca isi file .prj. Jika kosong, dianggap lat/lon.
SourceCrs parsePrj(String? wkt) {
  final w = (wkt ?? '').trim();
  if (w.isEmpty) return GeographicCrs('Tanpa .prj (dianggap lat/lon)');
  final upper = w.toUpperCase();
  if (!upper.startsWith('PROJCS') && !upper.startsWith('PROJCRS')) {
    if (upper.startsWith('GEOGCS') || upper.startsWith('GEOGCRS')) {
      final m = RegExp(r'^GEOG\w*\s*\[\s*"([^"]*)"', caseSensitive: false).firstMatch(w);
      return GeographicCrs('Geografis ${m?.group(1) ?? ''}'.trim());
    }
    throw UnsupportedCrs('Format .prj tidak dikenali');
  }

  final name = _projName(w) ?? 'Proyeksi';
  final proj = (RegExp(r'PROJECTION\s*\[\s*"([^"]+)"', caseSensitive: false)
              .firstMatch(w)
              ?.group(1) ??
          '')
      .toLowerCase();
  final params = <String, double>{};
  for (final m in RegExp(r'PARAMETER\s*\[\s*"([^"]+)"\s*,\s*([-+\d.eE]+)',
          caseSensitive: false)
      .allMatches(w)) {
    params[m.group(1)!.toLowerCase()] = double.parse(m.group(2)!);
  }
  // Satuan linear: UNIT terakhir yang bukan derajat
  var unit = 1.0;
  for (final m in RegExp(r'UNIT\s*\[\s*"([^"]+)"\s*,\s*([-+\d.eE]+)', caseSensitive: false)
      .allMatches(w)) {
    final n = m.group(1)!.toLowerCase();
    if (n.contains('degree') || n.contains('grad') || n.contains('radian')) continue;
    unit = double.parse(m.group(2)!);
  }
  double p(String k, [double def = 0]) => params[k] ?? def;

  if (proj.contains('mercator_auxiliary_sphere') ||
      proj.contains('pseudo_mercator') ||
      name.toLowerCase().contains('pseudo-mercator') ||
      name.toLowerCase().contains('web_mercator')) {
    return WebMercatorCrs();
  }
  if (proj.contains('transverse_mercator') || proj.contains('gauss_kruger')) {
    return TmCrs(
      name,
      TransverseMercator(
        lon0: p('central_meridian', p('longitude_of_center')),
        lat0: p('latitude_of_origin', p('latitude_of_center')),
        k0: p('scale_factor', 1),
        falseEasting: p('false_easting'),
        falseNorthing: p('false_northing'),
      ),
      unit,
    );
  }
  if (proj.startsWith('mercator')) {
    var k0 = p('scale_factor', 0);
    if (k0 == 0) {
      final phi1 = p('standard_parallel_1') * math.pi / 180;
      const e2 = 0.00669437999014;
      k0 = math.cos(phi1) / math.sqrt(1 - e2 * math.sin(phi1) * math.sin(phi1));
    }
    return MercatorCrs(name, p('central_meridian'), k0, p('false_easting'),
        p('false_northing'), unit);
  }
  throw UnsupportedCrs(
      'Proyeksi "$name" belum didukung. Simpan ulang SHP di QGIS ke WGS 84, UTM, atau TM-3.');
}
