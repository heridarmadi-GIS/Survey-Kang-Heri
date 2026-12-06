import 'dart:convert';

import 'package:latlong2/latlong.dart';

import 'geo.dart';

/// Jenis fitur: P = titik, L = garis, A = poligon (area).
enum FType {
  point('P', 'Titik'),
  line('L', 'Garis'),
  polygon('A', 'Poligon');

  final String code;
  final String label;
  const FType(this.code, this.label);

  static FType fromCode(String c) =>
      FType.values.firstWhere((t) => t.code == c, orElse: () => FType.point);
}

class Photo {
  final int? dbId;
  final String featureId;
  final String filename;
  final double lat;
  final double lon;
  final double? alt;
  final String waktu;

  Photo({
    this.dbId,
    required this.featureId,
    required this.filename,
    required this.lat,
    required this.lon,
    this.alt,
    required this.waktu,
  });

  Map<String, Object?> toMap() => {
        if (dbId != null) 'id': dbId,
        'feature_id': featureId,
        'filename': filename,
        'lat': lat,
        'lon': lon,
        'alt': alt,
        'waktu': waktu,
      };

  factory Photo.fromMap(Map<String, Object?> m) => Photo(
        dbId: m['id'] as int?,
        featureId: m['feature_id'] as String,
        filename: m['filename'] as String,
        lat: (m['lat'] as num).toDouble(),
        lon: (m['lon'] as num).toDouble(),
        alt: (m['alt'] as num?)?.toDouble(),
        waktu: (m['waktu'] as String?) ?? '',
      );
}

class Feature {
  final String id;
  final FType type;
  String keterangan;
  final String surveyor;
  final String waktu;
  List<LatLng> coords;
  double? accuracy;
  double? alt;
  String? parentId;
  List<Photo> photos;

  Feature({
    required this.id,
    required this.type,
    this.keterangan = '',
    required this.surveyor,
    required this.waktu,
    required this.coords,
    this.accuracy,
    this.alt,
    this.parentId,
    List<Photo>? photos,
  }) : photos = photos ?? [];

  LatLng get first => coords.first;

  double get lengthM => type == FType.polygon
      ? polygonPerimeterM(coords)
      : lineLengthM(coords);

  double get areaM2 => type == FType.polygon ? polygonAreaM2(coords) : 0;

  static String encodeCoords(List<LatLng> c) =>
      jsonEncode(c.map((p) => [p.latitude, p.longitude]).toList());

  static List<LatLng> decodeCoords(String s) => (jsonDecode(s) as List)
      .map((e) => LatLng((e[0] as num).toDouble(), (e[1] as num).toDouble()))
      .toList();

  Map<String, Object?> toMap() => {
        'id': id,
        'type': type.code,
        'keterangan': keterangan,
        'surveyor': surveyor,
        'waktu': waktu,
        'coords': encodeCoords(coords),
        'accuracy': accuracy,
        'alt': alt,
        'parent_id': parentId,
      };

  factory Feature.fromMap(Map<String, Object?> m) => Feature(
        id: m['id'] as String,
        type: FType.fromCode(m['type'] as String),
        keterangan: (m['keterangan'] as String?) ?? '',
        surveyor: (m['surveyor'] as String?) ?? '',
        waktu: (m['waktu'] as String?) ?? '',
        coords: decodeCoords(m['coords'] as String),
        accuracy: (m['accuracy'] as num?)?.toDouble(),
        alt: (m['alt'] as num?)?.toDouble(),
        parentId: m['parent_id'] as String?,
      );
}

/// Nomor urut berikutnya untuk ID seperti HERI-P007.
String nextId(String prefix, FType type, Iterable<String> existing) {
  final head = '$prefix-${type.code}';
  var maxN = 0;
  for (final id in existing) {
    if (!id.startsWith(head)) continue;
    final n = int.tryParse(id.substring(head.length));
    if (n != null && n > maxN) maxN = n;
  }
  return '$head${(maxN + 1).toString().padLeft(3, '0')}';
}

/// Nama file foto berikutnya untuk fitur: HERI-P001_3.jpg
String nextPhotoName(String featureId, Iterable<String> existing) {
  var maxN = 0;
  final re = RegExp('^${RegExp.escape(featureId)}_(\\d+)\\.jpg\$');
  for (final f in existing) {
    final m = re.firstMatch(f);
    if (m != null) {
      final n = int.parse(m.group(1)!);
      if (n > maxN) maxN = n;
    }
  }
  return '${featureId}_${maxN + 1}.jpg';
}
