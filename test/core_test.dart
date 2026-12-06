import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:survey_kang_heri/core/geo.dart';
import 'package:survey_kang_heri/core/models.dart';
import 'package:survey_kang_heri/export/exif_writer.dart';
import 'package:survey_kang_heri/export/exporter.dart';
import 'package:survey_kang_heri/export/zip_writer.dart';

void main() {
  final out = Directory('build/test_out');

  setUpAll(() async {
    if (await out.exists()) await out.delete(recursive: true);
    await out.create(recursive: true);
  });

  test('ID berurutan', () {
    expect(nextId('HERI', FType.point, []), 'HERI-P001');
    expect(nextId('HERI', FType.point, ['HERI-P001', 'HERI-P009', 'HERI-L020']),
        'HERI-P010');
    expect(nextPhotoName('HERI-P001', ['HERI-P001_1.jpg', 'HERI-P001_2.jpg']),
        'HERI-P001_3.jpg');
  });

  test('CRC32', () {
    expect(crc32('123456789'.codeUnits), 0xCBF43926);
  });

  test('UTM', () async {
    final z = UtmZone.of(-6.175392, 106.827153);
    expect(z.zone, 48);
    expect(z.south, true);
    final u = toUtm(-6.175392, 106.827153, z);
    final u2 = toUtm(3.5952, 98.6722, UtmZone.of(3.5952, 98.6722));
    await File('${out.path}/utm.txt').writeAsString(
        '${u[0]} ${u[1]}\n${u2[0]} ${u2[1]}\n');
    expect(toUtm(0, 3, const UtmZone(31, false))[0], closeTo(500000, 1e-6));
  });

  test('Luas poligon 100 m x 100 m', () {
    // kotak ~100 m di dekat ekuator
    const d = 100 / 111320.0;
    final sq = [
      const LatLng(0, 0),
      const LatLng(0, d),
      const LatLng(d, d),
      const LatLng(d, 0),
    ];
    expect(polygonAreaM2(sq), closeTo(10000, 120));
  });

  test('Geotag JPEG + export ZIP', () async {
    final src = await File('test/fixtures/sample.jpg').readAsBytes();
    final tagged = geotagJpeg(
        Uint8List.fromList(src),
        GeoTag(
          lat: -7.801234,
          lon: 110.364567,
          alt: 112.5,
          accuracy: 4.2,
          time: DateTime(2026, 12, 6, 21, 35, 7),
          description: 'HERI-P001',
        ));
    await File('${out.path}/geotag.jpg').writeAsBytes(tagged);

    final photoDir = Directory('${out.path}/photos')..createSync();
    File('${photoDir.path}/HERI-P001_1.jpg').writeAsBytesSync(tagged);
    File('${photoDir.path}/HERI-P003_1.jpg').writeAsBytesSync(tagged);

    final features = [
      Feature(
        id: 'HERI-P001',
        type: FType.point,
        keterangan: 'Sumur warga, kondisi baik – ä',
        surveyor: 'Heri',
        waktu: '2026-12-06 21:35:00',
        coords: [const LatLng(-7.801234, 110.364567)],
        accuracy: 4.2,
        alt: 112.5,
        photos: [
          Photo(
              featureId: 'HERI-P001',
              filename: 'HERI-P001_1.jpg',
              lat: -7.801234,
              lon: 110.364567,
              alt: 112.5,
              waktu: '2026-12-06 21:35:07'),
        ],
      ),
      Feature(
        id: 'HERI-P003',
        type: FType.point,
        surveyor: 'Heri',
        waktu: '2026-12-06 21:40:00',
        coords: [const LatLng(-7.8020, 110.3650)],
        parentId: 'HERI-L001',
        photos: [
          Photo(
              featureId: 'HERI-P003',
              filename: 'HERI-P003_1.jpg',
              lat: -7.8020,
              lon: 110.3650,
              waktu: '2026-12-06 21:40:00'),
        ],
      ),
      Feature(
        id: 'HERI-L001',
        type: FType.line,
        keterangan: 'Jalan lingkungan',
        surveyor: 'Heri',
        waktu: '2026-12-06 21:45:00',
        coords: const [
          LatLng(-7.8010, 110.3640),
          LatLng(-7.8020, 110.3650),
          LatLng(-7.8030, 110.3655),
        ],
      ),
      Feature(
        id: 'HERI-A001',
        type: FType.polygon,
        keterangan: 'Lahan TPA',
        surveyor: 'Heri',
        waktu: '2026-12-06 21:50:00',
        // berlawanan jarum jam, harus dibalik oleh penulis SHP
        coords: const [
          LatLng(-7.8000, 110.3600),
          LatLng(-7.8000, 110.3610),
          LatLng(-7.7990, 110.3610),
          LatLng(-7.7990, 110.3600),
        ],
      ),
    ];

    for (final utm in [false, true]) {
      final dir = Directory('${out.path}/${utm ? 'utm' : 'wgs'}')..createSync();
      final r = await Exporter.run(
        features: features,
        photoDir: photoDir.path,
        outDir: dir.path,
        useUtm: utm,
        surveyor: 'Heri',
        now: DateTime(2026, 12, 6, 22, 0),
      );
      expect(r.points, 2);
      expect(r.photos, 2);
      expect(File(r.zipPath).existsSync(), true);
    }
  });
}
