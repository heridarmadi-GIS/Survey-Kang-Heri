import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;

import '../import/layers.dart';
import '../map/tiles.dart';
import '../services/settings.dart';
import '../services/storage.dart';
import 'layer_sheets.dart';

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

  Future<void> _importShp() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any, allowMultiple: true);
    final paths = r?.files.map((f) => f.path).whereType<String>().toList() ?? [];
    if (paths.isEmpty) return;
    setState(() => _busy = true);
    try {
      final res = await LayerStore.importFiles(paths);
      if (!mounted) return;
      if (res.errors.isNotEmpty) {
        await showDialog(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(res.added > 0
                ? '${res.added} layer ditambahkan, ada catatan'
                : 'Import gagal'),
            content: Text(res.errors.join('\n\n')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
            ],
          ),
        );
      } else {
        _msg('${res.added} layer SHP ditambahkan');
      }
    } catch (e) {
      _msg('Gagal import: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _deleteLayer(LayerInfo l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus layer?'),
        content: Text('${l.name}\n(file SHP asli di HP tidak ikut terhapus)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    await LayerStore.delete(l.id);
    setState(() {});
  }

  Widget _shpSection(TextStyle? head) {
    final layers = LayerStore.infos;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('Layer SHP', style: head)),
      if (layers.isEmpty)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Belum ada. Import file .zip berisi SHP, atau pilih sekaligus file .shp, .dbf, .prj (dan .cpg) dari HP.',
            style: TextStyle(color: Colors.black54),
          ),
        ),
      if (layers.isNotEmpty)
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: (a, b) => setState(() => LayerStore.move(a, b > a ? b - 1 : b)),
          children: [
            for (var i = 0; i < layers.length; i++)
              ListTile(
                key: ValueKey(layers[i].id),
                contentPadding: const EdgeInsets.only(left: 4, right: 0),
                leading: Row(mainAxisSize: MainAxisSize.min, children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.drag_indicator, color: Colors.black38),
                    ),
                  ),
                  Checkbox(
                    value: layers[i].visible,
                    onChanged: (v) {
                      setState(() => layers[i].visible = v == true);
                      LayerStore.save();
                    },
                  ),
                ]),
                title: Text(layers[i].name, overflow: TextOverflow.ellipsis),
                subtitle: Text('${layers[i].typeLabel} • ${layers[i].count} fitur',
                    style: const TextStyle(fontSize: 12)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: 'Simbol',
                    onPressed: () async {
                      await showLayerStyleSheet(context, layers[i]);
                      setState(() {});
                    },
                    icon: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: layers[i].style.categoryField != null
                            ? null
                            : Color(layers[i].style.color),
                        gradient: layers[i].style.categoryField != null
                            ? const SweepGradient(colors: [
                                Colors.red, Colors.yellow, Colors.green, Colors.blue, Colors.red
                              ])
                            : null,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black26),
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      final l = layers[i];
                      if (v == 'zoom') {
                        Navigator.pop(
                            context,
                            LatLngBounds(LatLng(l.bbox[0], l.bbox[1]),
                                LatLng(l.bbox[2], l.bbox[3])));
                      } else if (v == 'del') {
                        _deleteLayer(l);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'zoom', child: Text('Zoom ke layer')),
                      PopupMenuItem(value: 'del', child: Text('Hapus layer')),
                    ],
                  ),
                ]),
              ),
          ],
        ),
      Padding(
        padding: const EdgeInsets.all(12),
        child: OutlinedButton.icon(
          onPressed: _busy ? null : _importShp,
          icon: const Icon(Icons.upload_file),
          label: const Text('Import SHP (.zip / .shp)'),
        ),
      ),
    ]);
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
          _shpSection(head),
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
