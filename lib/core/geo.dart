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
List<double> toUtm(double lat, double lon, UtmZone z) {
  const k0 = 0.9996;
  final e2 = _e2;
  final e4 = e2 * e2;
  final e6 = e4 * e2;
  final ep2 = e2 / (1 - e2);
  final phi = _rad(lat);
  final lam = _rad(lon);
  final lam0 = _rad(z.centralMeridian);
  final sinP = math.sin(phi);
  final cosP = math.cos(phi);
  final tanP = math.tan(phi);
  final n = _a / math.sqrt(1 - e2 * sinP * sinP);
  final t = tanP * tanP;
  final c = ep2 * cosP * cosP;
  final aa = cosP * (lam - lam0);
  final m = _a *
      ((1 - e2 / 4 - 3 * e4 / 64 - 5 * e6 / 256) * phi -
          (3 * e2 / 8 + 3 * e4 / 32 + 45 * e6 / 1024) * math.sin(2 * phi) +
          (15 * e4 / 256 + 45 * e6 / 1024) * math.sin(4 * phi) -
          (35 * e6 / 3072) * math.sin(6 * phi));
  final a2 = aa * aa;
  final a3 = a2 * aa;
  final a4 = a3 * aa;
  final a5 = a4 * aa;
  final a6 = a5 * aa;
  final x = k0 *
          n *
          (aa +
              (1 - t + c) * a3 / 6 +
              (5 - 18 * t + t * t + 72 * c - 58 * ep2) * a5 / 120) +
      500000.0;
  var y = k0 *
      (m +
          n *
              tanP *
              (a2 / 2 +
                  (5 - t + 9 * c + 4 * c * c) * a4 / 24 +
                  (61 - 58 * t + t * t + 600 * c - 330 * ep2) * a6 / 720));
  if (z.south) y += 10000000.0;
  return [x, y];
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
