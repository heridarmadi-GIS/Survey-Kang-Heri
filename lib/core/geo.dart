import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

const double _a = 6378137.0;
const double _f = 1 / 298.257223563;
final double _e2 = _f * (2 - _f);

double _rad(double d) => d * math.pi / 180.0;

/// Zona UTM untuk sebuah koordinat.
class UtmZone {
  final int zone;
  final bool south;
  const UtmZone(this.zone, this.south);

  factory UtmZone.of(double lat, double lon) {
    var z = ((lon + 180) / 6).floor() + 1;
    if (z < 1) z = 1;
    if (z > 60) z = 60;
    return UtmZone(z, lat < 0);
  }

  double get centralMeridian => (zone - 1) * 6 - 180 + 3.0;
  int get epsg => (south ? 32700 : 32600) + zone;
  String get label => 'WGS 84 / UTM zona $zone${south ? 'S' : 'N'} (EPSG:$epsg)';

  String get prjWkt =>
      'PROJCS["WGS_1984_UTM_Zone_$zone${south ? 'S' : 'N'}",$wgs84Wkt,'
      'PROJECTION["Transverse_Mercator"],PARAMETER["False_Easting",500000.0],'
      'PARAMETER["False_Northing",${south ? '10000000.0' : '0.0'}],'
      'PARAMETER["Central_Meridian",${centralMeridian.toStringAsFixed(1)}],'
      'PARAMETER["Scale_Factor",0.9996],PARAMETER["Latitude_Of_Origin",0.0],'
      'UNIT["Meter",1.0]]';
}

const String wgs84Wkt =
    'GEOGCS["GCS_WGS_1984",DATUM["D_WGS_1984",SPHEROID["WGS_1984",6378137.0,298.257223563]],'
    'PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]';

/// Konversi lat/lon WGS84 ke koordinat UTM (easting, northing) pada zona tertentu.
List<double> toUtm(double lat, double lon, UtmZone z) => TransverseMercator(
      lon0: z.centralMeridian,
      k0: 0.9996,
      falseEasting: 500000,
      falseNorthing: z.south ? 10000000 : 0,
    ).forward(lat, lon);

/// Proyeksi Transverse Mercator umum pada elipsoid WGS84
/// (dipakai untuk UTM dan TM-3).
class TransverseMercator {
  final double lon0;
  final double lat0;
  final double k0;
  final double falseEasting;
  final double falseNorthing;

  TransverseMercator({
    required this.lon0,
    this.lat0 = 0,
    required this.k0,
    required this.falseEasting,
    required this.falseNorthing,
  });

  static double _m(double phi) {
    final e2 = _e2, e4 = e2 * e2, e6 = e4 * e2;
    return _a *
        ((1 - e2 / 4 - 3 * e4 / 64 - 5 * e6 / 256) * phi -
            (3 * e2 / 8 + 3 * e4 / 32 + 45 * e6 / 1024) * math.sin(2 * phi) +
            (15 * e4 / 256 + 45 * e6 / 1024) * math.sin(4 * phi) -
            (35 * e6 / 3072) * math.sin(6 * phi));
  }

  List<double> forward(double lat, double lon) {
    final e2 = _e2;
    final ep2 = e2 / (1 - e2);
    final phi = _rad(lat);
    final sinP = math.sin(phi), cosP = math.cos(phi), tanP = math.tan(phi);
    final n = _a / math.sqrt(1 - e2 * sinP * sinP);
    final t = tanP * tanP;
    final c = ep2 * cosP * cosP;
    final aa = cosP * _rad(lon - lon0);
    final a2 = aa * aa, a3 = a2 * aa, a4 = a3 * aa, a5 = a4 * aa, a6 = a5 * aa;
    final x = k0 *
            n *
            (aa +
                (1 - t + c) * a3 / 6 +
                (5 - 18 * t + t * t + 72 * c - 58 * ep2) * a5 / 120) +
        falseEasting;
    final y = k0 *
            (_m(phi) -
                _m(_rad(lat0)) +
                n *
                    tanP *
                    (a2 / 2 +
                        (5 - t + 9 * c + 4 * c * c) * a4 / 24 +
                        (61 - 58 * t + t * t + 600 * c - 330 * ep2) * a6 / 720)) +
        falseNorthing;
    return [x, y];
  }

  /// Mengembalikan [lat, lon] dalam derajat.
  List<double> inverse(double x, double y) {
    final e2 = _e2, e4 = e2 * e2, e6 = e4 * e2;
    final ep2 = e2 / (1 - e2);
    final m = _m(_rad(lat0)) + (y - falseNorthing) / k0;
    final mu = m / (_a * (1 - e2 / 4 - 3 * e4 / 64 - 5 * e6 / 256));
    final se = math.sqrt(1 - e2);
    final e1 = (1 - se) / (1 + se);
    final phi1 = mu +
        (3 * e1 / 2 - 27 * math.pow(e1, 3) / 32) * math.sin(2 * mu) +
        (21 * e1 * e1 / 16 - 55 * math.pow(e1, 4) / 32) * math.sin(4 * mu) +
        (151 * math.pow(e1, 3) / 96) * math.sin(6 * mu) +
        (1097 * math.pow(e1, 4) / 512) * math.sin(8 * mu);
    final sin1 = math.sin(phi1), cos1 = math.cos(phi1), tan1 = math.tan(phi1);
    final c1 = ep2 * cos1 * cos1;
    final t1 = tan1 * tan1;
    final w = 1 - e2 * sin1 * sin1;
    final n1 = _a / math.sqrt(w);
    final r1 = _a * (1 - e2) / (w * math.sqrt(w));
    final d = (x - falseEasting) / (n1 * k0);
    final d2 = d * d, d3 = d2 * d, d4 = d3 * d, d5 = d4 * d, d6 = d5 * d;
    final lat = phi1 -
        (n1 * tan1 / r1) *
            (d2 / 2 -
                (5 + 3 * t1 + 10 * c1 - 4 * c1 * c1 - 9 * ep2) * d4 / 24 +
                (61 + 90 * t1 + 298 * c1 + 45 * t1 * t1 - 252 * ep2 - 3 * c1 * c1) *
                    d6 /
                    720);
    final lon = (d -
            (1 + 2 * t1 + c1) * d3 / 6 +
            (5 - 2 * c1 + 28 * t1 - 3 * c1 * c1 + 8 * ep2 + 24 * t1 * t1) * d5 / 120) /
        cos1;
    return [lat * 180 / math.pi, lon0 + lon * 180 / math.pi];
  }
}

/// Proyeksi lokal (meter) di sekitar titik acuan, akurat untuk area survei.
class LocalProjection {
  final double lat0;
  final double lon0;
  late final double _mx;
  late final double _my;

  LocalProjection(this.lat0, this.lon0) {
    final s = math.sin(_rad(lat0));
    final w = math.sqrt(1 - _e2 * s * s);
    final nRad = _a / w; // jari-jari vertikal utama
    final mRad = _a * (1 - _e2) / (w * w * w); // jari-jari meridian
    _mx = nRad * math.cos(_rad(lat0)) * math.pi / 180.0;
    _my = mRad * math.pi / 180.0;
  }

  factory LocalProjection.around(List<LatLng> pts) {
    var la = 0.0, lo = 0.0;
    for (final p in pts) {
      la += p.latitude;
      lo += p.longitude;
    }
    return LocalProjection(la / pts.length, lo / pts.length);
  }

  List<double> xy(LatLng p) =>
      [(p.longitude - lon0) * _mx, (p.latitude - lat0) * _my];
}

double distanceM(LatLng a, LatLng b) {
  final pr = LocalProjection((a.latitude + b.latitude) / 2,
      (a.longitude + b.longitude) / 2);
  final pa = pr.xy(a), pb = pr.xy(b);
  final dx = pa[0] - pb[0], dy = pa[1] - pb[1];
  return math.sqrt(dx * dx + dy * dy);
}

double lineLengthM(List<LatLng> pts) {
  var s = 0.0;
  for (var i = 1; i < pts.length; i++) {
    s += distanceM(pts[i - 1], pts[i]);
  }
  return s;
}

double polygonPerimeterM(List<LatLng> pts) {
  if (pts.length < 2) return 0;
  return lineLengthM(pts) + (pts.length > 2 ? distanceM(pts.last, pts.first) : 0);
}

double polygonAreaM2(List<LatLng> pts) {
  if (pts.length < 3) return 0;
  final pr = LocalProjection.around(pts);
  final xy = pts.map(pr.xy).toList();
  var s = 0.0;
  for (var i = 0; i < xy.length; i++) {
    final j = (i + 1) % xy.length;
    s += xy[i][0] * xy[j][1] - xy[j][0] * xy[i][1];
  }
  return (s / 2).abs();
}

/// Luas bertanda pada bidang x/y (positif = berlawanan jarum jam).
double signedArea(List<List<double>> xy) {
  var s = 0.0;
  for (var i = 0; i < xy.length; i++) {
    final j = (i + 1) % xy.length;
    s += xy[i][0] * xy[j][1] - xy[j][0] * xy[i][1];
  }
  return s / 2;
}

bool pointInPolygon(LatLng p, List<LatLng> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final xi = poly[i].longitude, yi = poly[i].latitude;
    final xj = poly[j].longitude, yj = poly[j].latitude;
    final intersect = ((yi > p.latitude) != (yj > p.latitude)) &&
        (p.longitude < (xj - xi) * (p.latitude - yi) / (yj - yi) + xi);
    if (intersect) inside = !inside;
  }
  return inside;
}

/// Jarak titik ke segmen pada bidang layar.
double distToSegment(double px, double py, double ax, double ay, double bx,
    double by) {
  final dx = bx - ax, dy = by - ay;
  final len2 = dx * dx + dy * dy;
  var t = len2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  final cx = ax + t * dx, cy = ay + t * dy;
  return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
}
