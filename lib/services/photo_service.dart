import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/util.dart';
import '../export/exif_writer.dart';
import 'db.dart';
import 'location.dart';
import 'storage.dart';

class PhotoService {
  static final _picker = ImagePicker();

  /// Membuka kamera, menyimpan foto bergeotag untuk [f], lalu mencatatnya.
  /// Koordinat foto memakai posisi GPS saat foto diambil; jika GPS belum
  /// tersedia, dipakai koordinat titik.
  static Future<Photo?> take(Feature f) async {
    final x = await _picker.pickImage(
      source: ImageSource.camera,
      requestFullMetadata: true,
    );
    if (x == null) return null;

    final now = DateTime.now();
    final gps = LocationService.I.fresh(const Duration(seconds: 60));
    final lat = gps?.latitude ?? f.first.latitude;
    final lon = gps?.longitude ?? f.first.longitude;
    final alt = gps?.altitude ?? f.alt;

    final name = nextPhotoName(f.id, f.photos.map((e) => e.filename));
    await Directory(Storage.photoDir).create(recursive: true);
    final dest = File(p.join(Storage.photoDir, name));
    final raw = await File(x.path).readAsBytes();
    try {
      final tagged = geotagJpeg(
        raw,
        GeoTag(
          lat: lat,
          lon: lon,
          alt: alt,
          accuracy: gps?.accuracy,
          time: now,
          description: f.id,
        ),
      );
      await dest.writeAsBytes(tagged, flush: true);
    } catch (_) {
      // Jika format tidak dikenali, simpan apa adanya.
      await dest.writeAsBytes(raw, flush: true);
    }
    try {
      await File(x.path).delete();
    } catch (_) {}

    final ph = Photo(
      featureId: f.id,
      filename: name,
      lat: lat,
      lon: lon,
      alt: alt,
      waktu: formatWaktu(now),
    );
    await Db.addPhoto(ph);
    return ph;
  }

  static Future<void> deleteFiles(List<String> names) async {
    for (final n in names) {
      try {
        await File(p.join(Storage.photoDir, n)).delete();
      } catch (_) {}
    }
  }
}
