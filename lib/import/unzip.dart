import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Membaca isi file ZIP (metode simpan & deflate) menjadi peta nama → isi.
Map<String, Uint8List> unzip(Uint8List z) {
  final bd = ByteData.sublistView(z);
  var eocd = -1;
  final minPos = z.length - 65557 < 0 ? 0 : z.length - 65557;
  for (var i = z.length - 22; i >= minPos; i--) {
    if (bd.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('File ZIP rusak atau bukan ZIP');
  final count = bd.getUint16(eocd + 10, Endian.little);
  var p = bd.getUint32(eocd + 16, Endian.little);
  final out = <String, Uint8List>{};
  for (var i = 0; i < count; i++) {
    if (bd.getUint32(p, Endian.little) != 0x02014b50) break;
    final flags = bd.getUint16(p + 8, Endian.little);
    final method = bd.getUint16(p + 10, Endian.little);
    final csize = bd.getUint32(p + 20, Endian.little);
    final nlen = bd.getUint16(p + 28, Endian.little);
    final elen = bd.getUint16(p + 30, Endian.little);
    final clen = bd.getUint16(p + 32, Endian.little);
    final local = bd.getUint32(p + 42, Endian.little);
    final nameBytes = z.sublist(p + 46, p + 46 + nlen);
    final name = (flags & 0x0800) != 0
        ? utf8.decode(nameBytes, allowMalformed: true)
        : latin1.decode(nameBytes);
    p += 46 + nlen + elen + clen;
    if (name.endsWith('/') || name.contains('__MACOSX')) continue;
    final lnlen = bd.getUint16(local + 26, Endian.little);
    final lelen = bd.getUint16(local + 28, Endian.little);
    final start = local + 30 + lnlen + lelen;
    final data = Uint8List.sublistView(z, start, start + csize);
    if (method == 0) {
      out[name] = Uint8List.fromList(data);
    } else if (method == 8) {
      out[name] = Uint8List.fromList(ZLibDecoder(raw: true).convert(data));
    }
  }
  return out;
}
