import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:survey_kang_heri/core/geo.dart';
import 'package:survey_kang_heri/import/prj.dart';
import 'package:survey_kang_heri/import/shp_reader.dart';
import 'package:survey_kang_heri/import/unzip.dart';
import 'package:survey_kang_heri/export/zip_writer.dart';

void main() {
  test('Inverse TM / UTM / Web Mercator cocok dengan pyproj', () {
    final utm = TransverseMercator(
        lon0: 111, k0: 0.9996, falseEasting: 500000, falseNorthing: 10000000);
    final r = utm.inverse(429940.9096163656, 9137623.198726278);
    expect(r[0], closeTo(-7.801234, 1e-7));
    expect(r[1], closeTo(110.364567, 1e-7));

    final tm3 = TransverseMercator(
        lon0: 109.5, k0: 0.9999, falseEasting: 200000, falseNorthing: 1500000);
    final r3 = tm3.inverse(255143.3364443327, 637520.9376124667);
    expect(r3[0], closeTo(-7.80, 1e-7));
    expect(r3[1], closeTo(110.00, 1e-7));

    final w = WebMercatorCrs().toLatLon(12285727.400060123, -871125.1714074429);
    expect(w[0], closeTo(-7.801234, 1e-7));
    expect(w[1], closeTo(110.364567, 1e-7));
  });

  test('Baca PRJ UTM format OGC dari QGIS', () {
    const wkt =
        'PROJCS["WGS 84 / UTM zone 49S",GEOGCS["WGS 84",DATUM["WGS_1984",SPHEROID["WGS 84",6378137,298.257223563]],'
        'PRIMEM["Greenwich",0],UNIT["degree",0.0174532925199433]],PROJECTION["Transverse_Mercator"],'
        'PARAMETER["latitude_of_origin",0],PARAMETER["central_meridian",111],PARAMETER["scale_factor",0.9996],'
        'PARAMETER["false_easting",500000],PARAMETER["false_northing",10000000],UNIT["metre",1],'
        'AXIS["Easting",EAST],AXIS["Northing",NORTH]]';
    final c = parsePrj(wkt);
    final r = c.toLatLon(429940.9096163656, 9137623.198726278);
    expect(r[0], closeTo(-7.801234, 1e-7));
    expect(r[1], closeTo(110.364567, 1e-7));
  });

  test('Import ZIP berisi SHP TM-3 (poligon berlubang, multi-part, UTF-8)', () async {
    final bytes = await File('test/fixtures/tm3_layers.zip').readAsBytes();
    final res = readShapefileSet({'tm3_layers.zip': bytes});
    expect(res.errors, isEmpty);
    expect(res.layers.length, 3);
    final poly = res.layers.firstWhere((l) => l.name == 'zona_tm3');
    expect(poly.geomType, 5);
    expect(poly.fields, ['NAMA', 'LUAS']);
    final f = poly.features.first;
    expect(f['a'], ['Kawasan Lindung – é', 123.45]);
    final parts = f['g'] as List;
    expect(parts.length, 2);
    expect((parts[0]['h'] as List).length, 1);
    expect((parts[1]['h'] as List).length, 0);
    final o = (parts[0]['o'] as List).cast<List<double>>();
    final lats = o.map((q) => q[0]);
    final lons = o.map((q) => q[1]);
    expect(lats.reduce((a, b) => a > b ? a : b), closeTo(-7.80, 1e-6));
    expect(lons.reduce((a, b) => a < b ? a : b), closeTo(110.00, 1e-6));

    final line = res.layers.firstWhere((l) => l.name == 'jalan');
    expect(line.geomType, 3);
    expect((line.features.first['g'] as List).length, 2);

    final pts = res.layers.firstWhere((l) => l.name == 'titik');
    expect(pts.geomType, 1);
    expect(pts.features.length, 2);
    final p1 = (pts.features.first['g'] as List).first as List<double>;
    expect(p1[0], closeTo(-7.801, 1e-6));
    expect(p1[1], closeTo(110.001, 1e-6));
    expect(pts.features.first['a'], [1]);
  });

  test('Unzip file buatan ZipWriter', () async {
    final dir = Directory('build/test_out')..createSync(recursive: true);
    final path = '${dir.path}/rt.zip';
    final w = await ZipWriter.create(path);
    await w.addBytes('a/b.txt', 'halo'.codeUnits);
    await w.close();
    final m = unzip(Uint8List.fromList(await File(path).readAsBytes()));
    expect(String.fromCharCodes(m['a/b.txt']!), 'halo');
  });
}
