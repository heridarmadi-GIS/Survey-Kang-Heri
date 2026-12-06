import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/util.dart';
import '../services/db.dart';
import '../services/photo_service.dart';
import '../services/storage.dart';

/// Hasil dari lembar detail fitur.
enum SheetResult { editGeometry, deleted }

IconData typeIcon(FType t) => switch (t) {
      FType.point => Icons.place,
      FType.line => Icons.timeline,
      FType.polygon => Icons.pentagon_outlined,
    };

Future<SheetResult?> showFeatureSheet(BuildContext context, Feature f,
    {bool takePhotoNow = false}) {
  return showModalBottomSheet<SheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FeatureSheet(feature: f, takePhotoNow: takePhotoNow),
  );
}

class FeatureSheet extends StatefulWidget {
  final Feature feature;
  final bool takePhotoNow;
  const FeatureSheet({super.key, required this.feature, this.takePhotoNow = false});

  @override
  State<FeatureSheet> createState() => _FeatureSheetState();
}

class _FeatureSheetState extends State<FeatureSheet> {
  late final TextEditingController _ket;
  bool _busy = false;
  bool _deleted = false;

  Feature get f => widget.feature;

  @override
  void initState() {
    super.initState();
    _ket = TextEditingController(text: f.keterangan);
    if (widget.takePhotoNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _takePhoto());
    }
  }

  @override
  void dispose() {
    if (!_deleted && _ket.text != f.keterangan) {
      f.keterangan = _ket.text.trim();
      Db.save(f);
    }
    _ket.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    f.keterangan = _ket.text.trim();
    await Db.save(f);
  }

  Future<void> _takePhoto() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _save();
      final ph = await PhotoService.take(f);
      if (ph != null) {
        f.photos = await Db.photosOf(f.id);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengambil foto: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Hapus ${f.id}?'),
        content: Text(f.photos.isEmpty
            ? 'Fitur ini akan dihapus permanen.'
            : 'Fitur ini beserta ${f.photos.length} fotonya akan dihapus permanen.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final names = await Db.delete(f.id);
    await PhotoService.deleteFiles(names);
    _deleted = true;
    if (mounted) Navigator.pop(context, SheetResult.deleted);
  }

  void _openPhoto(int index) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PhotoViewer(feature: f, initial: index)),
    );
    f.photos = await Db.photosOf(f.id);
    if (mounted) setState(() {});
  }

  Widget _info(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 96,
                child: Text(label, style: const TextStyle(color: Colors.black54))),
            Expanded(child: Text(value)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Icon(typeIcon(f.type), color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(f.id,
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
              ),
              Text(f.type.label, style: theme.textTheme.labelLarge),
            ]),
            const SizedBox(height: 8),
            _info('Waktu', f.waktu),
            _info('Surveyor', f.surveyor),
            if (f.type == FType.point) ...[
              _info('Koordinat',
                  '${f.first.latitude.toStringAsFixed(7)}, ${f.first.longitude.toStringAsFixed(7)}'),
              if (f.accuracy != null)
                _info('Akurasi', '± ${f.accuracy!.toStringAsFixed(1)} m'),
              if (f.parentId != null) _info('id_garis', f.parentId!),
            ],
            if (f.type == FType.line) ...[
              _info('Panjang', formatMeter(f.lengthM)),
              _info('Vertex', '${f.coords.length}'),
            ],
            if (f.type == FType.polygon) ...[
              _info('Luas',
                  '${f.areaM2.toStringAsFixed(1)} m²  (${(f.areaM2 / 10000).toStringAsFixed(4)} ha)'),
              _info('Keliling', formatMeter(f.lengthM)),
              _info('Vertex', '${f.coords.length}'),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _ket,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Keterangan',
                border: OutlineInputBorder(),
              ),
            ),
            if (f.type == FType.point) ...[
              const SizedBox(height: 16),
              Text('Foto (${f.photos.length})', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SizedBox(
                height: 96,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < f.photos.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () => _openPhoto(i),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(p.join(Storage.photoDir, f.photos[i].filename)),
                              width: 96,
                              height: 96,
                              fit: BoxFit.cover,
                              cacheWidth: 240,
                              errorBuilder: (_, __, ___) => Container(
                                  width: 96,
                                  height: 96,
                                  color: Colors.black12,
                                  child: const Icon(Icons.broken_image)),
                            ),
                          ),
                        ),
                      ),
                    InkWell(
                      onTap: _busy ? null : _takePhoto,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          border: Border.all(color: theme.colorScheme.primary, width: 2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: _busy
                            ? const Center(child: CircularProgressIndicator())
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.photo_camera,
                                      color: theme.colorScheme.primary, size: 32),
                                  const Text('Ambil foto'),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () async {
                await _save();
                if (mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.check),
              label: const Text('Simpan'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              if (f.type != FType.point)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await _save();
                      if (mounted) Navigator.pop(context, SheetResult.editGeometry);
                    },
                    icon: const Icon(Icons.edit_location_alt),
                    label: const Text('Edit geometri'),
                  ),
                ),
              if (f.type != FType.point) const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Hapus'),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class PhotoViewer extends StatefulWidget {
  final Feature feature;
  final int initial;
  const PhotoViewer({super.key, required this.feature, required this.initial});

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController _pc = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  List<Photo> get photos => widget.feature.photos;

  Future<void> _delete() async {
    final ph = photos[_index];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus foto?'),
        content: Text(ph.filename),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    await Db.deletePhoto(ph);
    await PhotoService.deleteFiles([ph.filename]);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ph = photos[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(ph.filename, style: const TextStyle(fontSize: 16)),
        actions: [IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline))],
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pc,
            itemCount: photos.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) => InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Image.file(File(p.join(Storage.photoDir, photos[i].filename))),
              ),
            ),
          ),
        ),
        Container(
          width: double.infinity,
          color: Colors.black87,
          padding: const EdgeInsets.all(12),
          child: Text(
            '${ph.lat.toStringAsFixed(7)}, ${ph.lon.toStringAsFixed(7)}'
            '${ph.alt != null ? '  •  ${ph.alt!.toStringAsFixed(0)} m' : ''}\n${ph.waktu}',
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ]),
    );
  }
}
