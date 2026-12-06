import 'dart:convert';
import 'dart:io';

import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;

import '../core/geo.dart';
import '../core/models.dart';
import '../core/util.dart';
import 'shapefile.dart';
import 'zip_writer.dart';

class ExportResult {
  final String zipPath;
  final int points;
  final int lines;
  final int polygons;
  final int photos;
  final int missingPhotos;
  final String crsLabel;
  ExportResult(this.zipPath, this.points, this.lines, this.polygons,
      this.photos, this.missingPhotos, this.crsLabel);
}

class Exporter {
  /// Membuat ZIP berisi titik/garis/poligon (.shp), folder foto, foto.csv,
  /// survey.kml, dan BACA_SAYA.txt.
  static Future<ExportResult> run({
    required List<Feature> features,
    required String photoDir,
    required String outDir,
    required bool useUtm,
    required String surveyor,
    String? projectName,
    DateTime? now,
  }) async {
    final t = now ?? DateTime.now();
    final proj = (projectName ?? '').replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_').replaceAll(RegExp(r'_+'), '_');
    final folder = proj.isEmpty || proj == '_'
        ? 'SurveyKangHeri_${idPrefixFrom(surveyor)}_${formatStamp(t)}'
        : '${proj.length > 40 ? proj.substring(0, 40) : proj}_${idPrefixFrom(surveyor)}_${formatStamp(t)}';
    final zipPath = p.join(outDir, '$folder.zip');

    final allPts = features.expand((f) => f.coords).toList();
    UtmZone? zone;
    if (useUtm && allPts.isNotEmpty) {
      var la = 0.0, lo = 0.0;
      for (final q in allPts) {
        la += q.latitude;
        lo += q.longitude;
      }
      zone = UtmZone.of(la / allPts.length, lo / allPts.length);
    }
    final prj = zone?.prjWkt ?? wgs84Wkt;
    final crsLabel = zone?.label ?? 'WGS 84 geografis (EPSG:4326)';

    List<double> xy(LatLng q) =>
        zone == null ? [q.longitude, q.latitude] : toUtm(q.latitude, q.longitude, zone);

    final points = features.where((f) => f.type == FType.point).toList();
    final lines = features.where((f) => f.type == FType.line).toList();
    final polys = features.where((f) => f.type == FType.polygon).toList();

    const common = [
      ShpField.text('id', 30),
      ShpField.text('keterangan', 254),
      ShpField.text('surveyor', 50),
      ShpField.text('waktu', 19),
    ];

    final zip = await ZipWriter.create(zipPath);
    var photoCount = 0, missing = 0;
    try {
      Future<void> addLayer(String name, ShpType type, List<ShpField> fields,
          List<ShpRecord> recs) async {
        if (recs.isEmpty) return;
        final files = ShapefileWriter.write(
            baseName: name, type: type, fields: fields, records: recs, prjWkt: prj);
        for (final e in files.entries) {
          await zip.addBytes('$folder/${e.key}', e.value);
        }
      }

      // Titik
      final pointFields = [
        ...common,
        const ShpField.number('lat', 14, 8),
        const ShpField.number('lon', 14, 8),
        if (zone != null) const ShpField.number('x_utm', 14, 3),
        if (zone != null) const ShpField.number('y_utm', 14, 3),
        const ShpField.number('akurasi_m', 10, 2),
        const ShpField.number('elevasi_m', 10, 2),
        const ShpField.text('foto', 254),
        const ShpField.text('foto_semua', 254),
        const ShpField.number('jml_foto', 4, 0),
        const ShpField.text('id_garis', 30),
      ];
      await addLayer(
          'titik',
          ShpType.point,
          pointFields,
          points.map((f) {
            final c = xy(f.first);
            final names = f.photos.map((ph) => 'foto/${ph.filename}').toList();
            return ShpRecord([
              [c]
            ], {
              'id': f.id,
              'keterangan': f.keterangan,
              'surveyor': f.surveyor,
              'waktu': f.waktu,
              'lat': f.first.latitude,
              'lon': f.first.longitude,
              'x_utm': c[0],
              'y_utm': c[1],
              'akurasi_m': f.accuracy,
              'elevasi_m': f.alt,
              'foto': names.isEmpty ? '' : names.first,
              'foto_semua': names.join(';'),
              'jml_foto': names.length,
              'id_garis': f.parentId ?? '',
            });
          }).toList());

      // Garis
      await addLayer(
          'garis',
          ShpType.polyline,
          [
            ...common,
            const ShpField.number('panjang_m', 16, 2),
            const ShpField.number('jml_vertex', 6, 0),
          ],
          lines
              .where((f) => f.coords.length >= 2)
              .map((f) => ShpRecord([f.coords.map(xy).toList()], {
                    'id': f.id,
                    'keterangan': f.keterangan,
                    'surveyor': f.surveyor,
                    'waktu': f.waktu,
                    'panjang_m': f.lengthM,
                    'jml_vertex': f.coords.length,
                  }))
              .toList());

      // Poligon
      await addLayer(
          'poligon',
          ShpType.polygon,
          [
            ...common,
            const ShpField.number('luas_m2', 18, 2),
            const ShpField.number('luas_ha', 16, 4),
            const ShpField.number('keliling_m', 16, 2),
          ],
          polys
              .where((f) => f.coords.length >= 3)
              .map((f) => ShpRecord([f.coords.map(xy).toList()], {
                    'id': f.id,
                    'keterangan': f.keterangan,
                    'surveyor': f.surveyor,
                    'waktu': f.waktu,
                    'luas_m2': f.areaM2,
                    'luas_ha': f.areaM2 / 10000,
                    'keliling_m': f.lengthM,
                  }))
              .toList());

      // Foto + daftar foto
      final csv = StringBuffer();
      csv.writeln(zone == null
          ? 'nama_file,id_fitur,lat,lon,elevasi_m,waktu'
          : 'nama_file,id_fitur,lat,lon,x_utm,y_utm,elevasi_m,waktu');
      for (final f in features) {
        for (final ph in f.photos) {
          final file = File(p.join(photoDir, ph.filename));
          if (!await file.exists()) {
            missing++;
            continue;
          }
          await zip.addFile('$folder/foto/${ph.filename}', file);
          photoCount++;
          final u = zone == null ? null : toUtm(ph.lat, ph.lon, zone);
          csv.writeln([
            'foto/${ph.filename}',
            f.id,
            ph.lat.toStringAsFixed(8),
            ph.lon.toStringAsFixed(8),
            if (u != null) u[0].toStringAsFixed(3),
            if (u != null) u[1].toStringAsFixed(3),
            ph.alt?.toStringAsFixed(2) ?? '',
            ph.waktu,
          ].join(','));
        }
      }
      if (photoCount > 0) {
        await zip.addBytes('$folder/foto.csv', utf8.encode(csv.toString()));
      }

      await zip.addBytes('$folder/survey.kml', utf8.encode(_kml(features, folder)));
      await zip.addBytes(
          '$folder/BACA_SAYA.txt',
          utf8.encode(_readme(
              t, projectName ?? '-', surveyor, crsLabel, points.length, lines.length, polys.length, photoCount)));
    } finally {
      await zip.close();
    }

    return ExportResult(zipPath, points.length, lines.length, polys.length,
        photoCount, missing, crsLabel);
  }

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _kml(List<Feature> fs, String name) {
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<kml xmlns="http://www.opengis.net/kml/2.2"><Document>')
      ..writeln('<name>${_esc(name)}</name>')
      ..writeln('<Style id="titik"><IconStyle><color>ff0066ff</color></IconStyle></Style>')
      ..writeln('<Style id="garis"><LineStyle><color>ff0066ff</color><width>3</width></LineStyle></Style>')
      ..writeln('<Style id="poligon"><LineStyle><color>ff0066ff</color><width>2</width></LineStyle><PolyStyle><color>550066ff</color></PolyStyle></Style>');
    String coords(List<LatLng> c) =>
        c.map((q) => '${q.longitude},${q.latitude},0').join(' ');
    for (final type in FType.values) {
      final list = fs.where((f) => f.type == type).toList();
      if (list.isEmpty) continue;
      b.writeln('<Folder><name>${type.label}</name>');
      for (final f in list) {
        final desc = StringBuffer(_esc(f.keterangan));
        if (f.photos.isNotEmpty) {
          desc.write(' | Foto: ${f.photos.map((e) => e.filename).join(', ')}');
        }
        if (f.parentId != null) desc.write(' | id_garis: ${f.parentId}');
        b.write('<Placemark><name>${_esc(f.id)}</name>'
            '<description>$desc</description>');
        switch (type) {
          case FType.point:
            b.write('<styleUrl>#titik</styleUrl><Point><coordinates>'
                '${coords([f.first])}</coordinates></Point>');
          case FType.line:
            b.write('<styleUrl>#garis</styleUrl><LineString><coordinates>'
                '${coords(f.coords)}</coordinates></LineString>');
          case FType.polygon:
            b.write('<styleUrl>#poligon</styleUrl><Polygon><outerBoundaryIs>'
                '<LinearRing><coordinates>${coords([...f.coords, f.coords.first])}'
                '</coordinates></LinearRing></outerBoundaryIs></Polygon>');
        }
        b.writeln('</Placemark>');
      }
      b.writeln('</Folder>');
    }
    b.writeln('</Document></kml>');
    return b.toString();
  }

  static String _readme(DateTime t, String project, String surveyor, String crs, int np, int nl,
          int na, int nf) =>
      '''HASIL SURVEI - SURVEY KANG HERI
Proyek       : $project
Waktu export : ${formatWaktu(t)}
Surveyor     : $surveyor
Sistem koordinat SHP : $crs

Isi:
- titik.shp   : $np titik
- garis.shp   : $nl garis
- poligon.shp : $na poligon
- foto/       : $nf foto bergeotag (koordinat tersimpan di EXIF)
- foto.csv    : daftar foto beserta koordinat lokasi pengambilan
- survey.kml  : semua fitur untuk dibuka di Google Earth (WGS 84)

Atribut:
- id          : ID unik, format NAMA-P001 (P titik, L garis, A poligon)
- keterangan  : keterangan dari surveyor
- foto        : foto pertama titik (path relatif terhadap folder ini)
- foto_semua  : semua foto titik, dipisah titik koma
- id_garis    : jika titik dibuat dari kamera saat merekam garis/poligon,
                berisi ID garis/poligon tersebut
- akurasi_m   : akurasi GPS saat titik diambil (meter)

Tips QGIS: buka Properties layer titik > Attributes Form > kolom "foto"
> Widget Type "Attachment", lalu set path relatif ke folder ini agar foto
tampil saat titik diklik.
''';
}
