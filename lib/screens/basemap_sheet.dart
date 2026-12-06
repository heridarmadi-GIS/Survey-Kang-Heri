import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path/path.dart' as p;

import '../map/tiles.dart';
import '../services/settings.dart';
import '../services/storage.dart';

/// Lembar pilihan basemap dan peta offline MBTiles.
/// Mengembalikan batas area jika pengguna memilih "zoom ke area".
Future<LatLngBounds?> showBasemapSheet(BuildContext context) =>
    showModalBottomSheet<LatLngBounds>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const BasemapSheet(),
    );

class BasemapSheet extends StatefulWidget {
  const BasemapSheet({super.key});

  @override
  State<BasemapSheet> createState() => _BasemapSheetState();
}

class _BasemapSheetState extends State<BasemapSheet> {
  final s = AppSettings.I;
  List<File> _files = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  void _scan() {
    final d = Directory(Storage.mbtilesDir);
    _files = d
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mbtiles'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    setState(() {});
  }

  void _msg(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _import() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = r?.files.single.path;
    if (path == null) return;
    if (!path.toLowerCase().endsWith('.mbtiles')) {
      _msg('Pilih file berakhiran .mbtiles');
      return;
    }
    setState(() => _busy = true);
    final dest = File(p.join(Storage.mbtilesDir, p.basename(path)));
    try {
      final src = File(path);
      try {
        await src.rename(dest.path);
      } catch (_) {
        await src.copy(dest.path);
        try {
          await src.delete();
        } catch (_) {}
      }
      final m = await MbtilesSource.open(dest.path);
      final vector = m.isVector;
      await m.close();
      if (vector) {
        await dest.delete();
        _msg('MBTiles vektor (pbf) belum didukung. Gunakan MBTiles raster (png/jpg).');
      } else {
        final name = p.basename(dest.path);
        s.activeMbtiles = {...s.activeMbtiles, name}.toList();
        _msg('Peta offline ditambahkan');
      }
    } catch (e) {
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      _msg('Gagal membuka MBTiles: $e');
    }
    if (mounted) {
      setState(() => _busy = false);
      _scan();
    }
  }

  Future<void> _zoomTo(File f) async {
    try {
      final m = await MbtilesSource.open(f.path);
      final b = m.bounds;
      await m.close();
      if (!mounted) return;
      if (b == null) {
        _msg('File ini tidak menyimpan batas area');
        return;
      }
      Navigator.pop(context, b);
    } catch (e) {
      _msg('Gagal membaca: $e');
    }
  }

  Future<void> _delete(File f) async {
    final name = p.basename(f.path);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus peta offline?'),
        content: Text(name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    s.activeMbtiles = s.activeMbtiles.where((n) => n != name).toList();
    await f.delete();
    _scan();
  }

  @override
  Widget build(BuildContext context) {
    final head = Theme.of(context).textTheme.titleMedium;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('Basemap online', style: head)),
          for (final b in basemaps)
            RadioListTile<String>(
              value: b.id,
              groupValue: s.basemapId,
              title: Text(b.name),
              dense: true,
              onChanged: (v) => setState(() => s.basemapId = v!),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Area yang pernah dibuka saat online tersimpan otomatis dan tetap tampil saat offline.',
              style: TextStyle(color: Colors.black54, fontSize: 12),
            ),
          ),
          const Divider(height: 24),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('Peta offline (MBTiles)', style: head)),
          if (_files.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada. Buat MBTiles raster di QGIS (Processing > "Generate XYZ tiles (MBTiles)"), salin ke HP, lalu import di sini.',
                style: TextStyle(color: Colors.black54),
              ),
            ),
          for (final f in _files)
            CheckboxListTile(
              value: s.activeMbtiles.contains(p.basename(f.path)),
              onChanged: (v) {
                final n = p.basename(f.path);
                setState(() {
                  s.activeMbtiles = v == true
                      ? {...s.activeMbtiles, n}.toList()
                      : s.activeMbtiles.where((e) => e != n).toList();
                });
              },
              title: Text(p.basenameWithoutExtension(f.path)),
              subtitle: Text(Storage.formatSize(f.lengthSync())),
              controlAffinity: ListTileControlAffinity.leading,
              secondary: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                      tooltip: 'Zoom ke area',
                      onPressed: () => _zoomTo(f),
                      icon: const Icon(Icons.zoom_in_map)),
                  IconButton(
                      tooltip: 'Hapus',
                      onPressed: () => _delete(f),
                      icon: const Icon(Icons.delete_outline)),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _import,
              icon: _busy
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.file_open),
              label: const Text('Import file MBTiles'),
            ),
          ),
        ],
      ),
    );
  }
}
