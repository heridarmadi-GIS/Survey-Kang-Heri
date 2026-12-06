import 'dart:typed_data';

String two(int v) => v.toString().padLeft(2, '0');

/// Format waktu lokal: 2026-12-06 21:35:00
String formatWaktu(DateTime t) =>
    '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';

/// Format untuk nama file: 20261206_2135
String formatStamp(DateTime t) =>
    '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}';

/// Format EXIF: 2026:12:06 21:35:00
String formatExif(DateTime t) =>
    '${t.year}:${two(t.month)}:${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';

/// Prefix ID dari nama surveyor: huruf/angka saja, kapital, maksimal 10 karakter.
String idPrefixFrom(String name) {
  final cleaned = name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (cleaned.isEmpty) return 'SURVEY';
  return cleaned.length > 10 ? cleaned.substring(0, 10) : cleaned;
}

String formatMeter(double m) {
  if (m >= 1000) return '${(m / 1000).toStringAsFixed(2)} km';
  return '${m.toStringAsFixed(1)} m';
}

String formatLuas(double m2) {
  if (m2 >= 10000) return '${(m2 / 10000).toStringAsFixed(3)} ha';
  return '${m2.toStringAsFixed(1)} m²';
}

/// Penulis byte sederhana dengan pilihan endian.
class ByteWriter {
  final BytesBuilder _b = BytesBuilder(copy: false);
  int get length => _b.length;

  void bytes(List<int> v) => _b.add(v);
  void u8(int v) => _b.addByte(v & 0xFF);

  void u16(int v, Endian e) {
    final d = ByteData(2)..setUint16(0, v, e);
    _b.add(d.buffer.asUint8List());
  }

  void u32(int v, Endian e) {
    final d = ByteData(4)..setUint32(0, v, e);
    _b.add(d.buffer.asUint8List());
  }

  void i32(int v, Endian e) {
    final d = ByteData(4)..setInt32(0, v, e);
    _b.add(d.buffer.asUint8List());
  }

  void f64(double v, Endian e) {
    final d = ByteData(8)..setFloat64(0, v, e);
    _b.add(d.buffer.asUint8List());
  }

  Uint8List take() => _b.takeBytes();
}
