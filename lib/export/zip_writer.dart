import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/util.dart';

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

class _Entry {
  final List<int> name;
  final int crc;
  final int size;
  final int offset;
  _Entry(this.name, this.crc, this.size, this.offset);
}

/// Penulis ZIP sederhana (tanpa kompresi) yang langsung menulis ke file,
/// sehingga foto berukuran besar tidak perlu ditampung di memori sekaligus.
class ZipWriter {
  final RandomAccessFile _raf;
  final List<_Entry> _entries = [];
  int _pos = 0;
  late final int _dosTime;
  late final int _dosDate;

  ZipWriter._(this._raf) {
    final t = DateTime.now();
    _dosTime = (t.hour << 11) | (t.minute << 5) | (t.second ~/ 2);
    _dosDate = ((t.year - 1980) << 9) | (t.month << 5) | t.day;
  }

  static Future<ZipWriter> create(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
    await f.parent.create(recursive: true);
    return ZipWriter._(await f.open(mode: FileMode.write));
  }

  Future<void> _write(List<int> b) async {
    await _raf.writeFrom(b);
    _pos += b.length;
  }

  Future<void> addBytes(String name, List<int> data) async {
    final nameBytes = utf8.encode(name);
    final crc = crc32(data);
    final h = ByteWriter();
    h.u32(0x04034b50, Endian.little);
    h.u16(20, Endian.little);
    h.u16(0x0800, Endian.little); // nama file UTF-8
    h.u16(0, Endian.little); // tanpa kompresi
    h.u16(_dosTime, Endian.little);
    h.u16(_dosDate, Endian.little);
    h.u32(crc, Endian.little);
    h.u32(data.length, Endian.little);
    h.u32(data.length, Endian.little);
    h.u16(nameBytes.length, Endian.little);
    h.u16(0, Endian.little);
    h.bytes(nameBytes);
    final offset = _pos;
    await _write(h.take());
    await _write(data);
    _entries.add(_Entry(nameBytes, crc, data.length, offset));
  }

  Future<void> addFile(String name, File file) async {
    await addBytes(name, await file.readAsBytes());
  }

  Future<void> close() async {
    final cdStart = _pos;
    final c = ByteWriter();
    for (final e in _entries) {
      c.u32(0x02014b50, Endian.little);
      c.u16(20, Endian.little);
      c.u16(20, Endian.little);
      c.u16(0x0800, Endian.little);
      c.u16(0, Endian.little);
      c.u16(_dosTime, Endian.little);
      c.u16(_dosDate, Endian.little);
      c.u32(e.crc, Endian.little);
      c.u32(e.size, Endian.little);
      c.u32(e.size, Endian.little);
      c.u16(e.name.length, Endian.little);
      c.u16(0, Endian.little);
      c.u16(0, Endian.little);
      c.u16(0, Endian.little);
      c.u16(0, Endian.little);
      c.u32(0, Endian.little);
      c.u32(e.offset, Endian.little);
      c.bytes(e.name);
    }
    final cd = c.take();
    await _write(cd);
    final end = ByteWriter();
    end.u32(0x06054b50, Endian.little);
    end.u16(0, Endian.little);
    end.u16(0, Endian.little);
    end.u16(_entries.length, Endian.little);
    end.u16(_entries.length, Endian.little);
    end.u32(cd.length, Endian.little);
    end.u32(cdStart, Endian.little);
    end.u16(0, Endian.little);
    await _write(end.take());
    await _raf.close();
  }
}
