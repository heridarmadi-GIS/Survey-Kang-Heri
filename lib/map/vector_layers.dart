import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/geo.dart';
import '../import/layers.dart';
import '../import/shp_reader.dart';

class LegendItem {
  final String value;
  final Color color;
  int count = 0;
  LegendItem(this.value, this.color);
}

/// Hitung warna kategori untuk sebuah kolom.
Map<String, LegendItem> buildLegend(LayerInfo info, ShpLayerData data) {
  final field = info.style.categoryField;
  final idx = field == null ? -1 : info.fields.indexOf(field);
  if (idx < 0) return {};
  final values = <String, int>{};
  for (final f in data.features) {
    final v = _str((f['a'] as List)[idx]);
    values[v] = (values[v] ?? 0) + 1;
  }
  final keys = values.keys.toList()..sort();
  final out = <String, LegendItem>{};
  for (var i = 0; i < keys.length; i++) {
    final c = i < 16 ? Color(layerPalette[i]) : const Color(0xFF9E9E9E);
    out[keys[i]] = LegendItem(keys[i], c)..count = values[keys[i]]!;
  }
  return out;
}

String _str(Object? v) {
  if (v == null) return '(kosong)';
  if (v is double && v == v.roundToDouble()) return v.toInt().toString();
  final s = v.toString();
  return s.isEmpty ? '(kosong)' : s;
}

class _Feat {
  final int index;
  final double minLat, minLon, maxLat, maxLon;
  final List<List<LatLng>> lines; // garis atau batas luar poligon
  final List<List<List<LatLng>>> holes;
  final List<LatLng> points;
  _Feat(this.index, this.minLat, this.minLon, this.maxLat, this.maxLon,
      this.lines, this.holes, this.points);
}

class RenderedLayer {
  final LayerInfo info;
  final ShpLayerData data;
  final List<Polygon> polygons = [];
  final List<Polyline> polylines = [];
  final List<CircleMarker> circles = [];
  final List<({LatLng at, String text})> labels = [];
  final List<_Feat> _feats = [];
  late final Map<String, LegendItem> legend;

  RenderedLayer(this.info, this.data) {
    final st = info.style;
    legend = buildLegend(info, data);
    final catIdx = st.categoryField == null ? -1 : info.fields.indexOf(st.categoryField!);
    final labIdx = st.labelField == null ? -1 : info.fields.indexOf(st.labelField!);
    final base = Color(st.color);

    for (var i = 0; i < data.features.length; i++) {
      final f = data.features[i];
      final attrs = f['a'] as List;
      final color = catIdx >= 0 ? (legend[_str(attrs[catIdx])]?.color ?? base) : base;
      final g = f['g'] as List;
      var minLat = 90.0, minLon = 180.0, maxLat = -90.0, maxLon = -180.0;
      List<LatLng> conv(List pts) {
        final out = <LatLng>[];
        for (final q in pts) {
          final la = (q[0] as num).toDouble(), lo = (q[1] as num).toDouble();
          if (la < minLat) minLat = la;
          if (la > maxLat) maxLat = la;
          if (lo < minLon) minLon = lo;
          if (lo > maxLon) maxLon = lo;
          out.add(LatLng(la, lo));
        }
        return out;
      }

      final lines = <List<LatLng>>[];
      final holes = <List<List<LatLng>>>[];
      var points = <LatLng>[];
      LatLng? anchor;
      switch (data.geomType) {
        case 1:
          points = conv(g);
          for (final pt in points) {
            circles.add(CircleMarker(
              point: pt,
              radius: st.pointSize,
              color: color,
              borderColor: Colors.white,
              borderStrokeWidth: 1.5,
            ));
          }
          anchor = points.isEmpty ? null : points.first;
        case 3:
          for (final part in g) {
            final l = conv(part as List);
            lines.add(l);
            polylines.add(Polyline(points: l, color: color, strokeWidth: st.width));
          }
          if (lines.isNotEmpty) {
            final longest = lines.reduce((a, b) => a.length >= b.length ? a : b);
            anchor = longest[longest.length ~/ 2];
          }
        default:
          var bestArea = -1.0;
          for (final part in g) {
            final m = part as Map;
            final outer = conv(m['o'] as List);
            final hs = [for (final h in (m['h'] as List)) conv(h as List)];
            lines.add(outer);
            holes.add(hs);
            polygons.add(Polygon(
              points: outer,
              holePointsList: hs.isEmpty ? null : hs,
              color: st.fillOpacity > 0 ? color.withValues(alpha: st.fillOpacity) : null,
              borderColor: color,
              borderStrokeWidth: st.width,
            ));
            final a = outer.length;
            if (a > bestArea) {
              bestArea = a.toDouble();
              var la = 0.0, lo = 0.0;
              for (final q in outer) {
                la += q.latitude;
                lo += q.longitude;
              }
              anchor = LatLng(la / outer.length, lo / outer.length);
            }
          }
      }
      _feats.add(_Feat(i, minLat, minLon, maxLat, maxLon, lines, holes, points));
      if (labIdx >= 0 && anchor != null) {
        final t = _str(attrs[labIdx]);
        if (t != '(kosong)') labels.add((at: anchor, text: t));
      }
    }
  }

  /// Mencari fitur di bawah titik tap. [tolDeg] toleransi dalam derajat.
  int? hitTest(LatLng ll, Offset tap, double tolDeg, Offset Function(LatLng) scr) {
    for (final f in _feats.reversed) {
      if (ll.latitude < f.minLat - tolDeg ||
          ll.latitude > f.maxLat + tolDeg ||
          ll.longitude < f.minLon - tolDeg ||
          ll.longitude > f.maxLon + tolDeg) {
        continue;
      }
      switch (data.geomType) {
        case 1:
          for (final pt in f.points) {
            if ((scr(pt) - tap).distance < info.style.pointSize + 14) return f.index;
          }
        case 3:
          for (final l in f.lines) {
            for (var i = 1; i < l.length; i++) {
              final a = scr(l[i - 1]), b = scr(l[i]);
              if (distToSegment(tap.dx, tap.dy, a.dx, a.dy, b.dx, b.dy) < 14) {
                return f.index;
              }
            }
          }
        default:
          for (var k = 0; k < f.lines.length; k++) {
            if (pointInPolygon(ll, f.lines[k]) &&
                !f.holes[k].any((h) => pointInPolygon(ll, h))) {
              return f.index;
            }
          }
      }
    }
    return null;
  }
}
