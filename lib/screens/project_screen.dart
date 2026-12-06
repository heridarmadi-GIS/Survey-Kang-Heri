import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../import/layers.dart';
import '../services/db.dart';
import '../services/settings.dart';
import '../services/storage.dart';

/// Mengaktifkan proyek.
void activateProject(int id) {
  Db.project = id;
  AppSettings.I.activeProject = id;
}

Future<({String nama, String lokasi})?> _projectDialog(BuildContext context,
    {String title = 'Proyek baru', String nama = '', String lokasi = ''}) {
  final n = TextEditingController(text: nama);
  final l = TextEditingController(text: lokasi);
  return showDialog<({String nama, String lokasi})>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: n,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Nama proyek',
            hintText: 'mis. Survei TPA Srabah',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: l,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Lokasi / keterangan (opsional)',
            border: OutlineInputBorder(),
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Batal')),
        FilledButton(
          onPressed: () {
            if (n.text.trim().isEmpty) return;
            Navigator.pop(c, (nama: n.text.trim(), lokasi: l.text.trim()));
          },
          child: const Text('Simpan'),
        ),
      ],
    ),
  );
}

/// Dialog hapus semua data. Mengembalikan true jika data dihapus.
Future<bool> clearAllData(BuildContext context) async {
  var exports = true, cache = false, refs = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('Hapus semua data?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
                'Yang PASTI dihapus: semua proyek, titik, garis/track, poligon, dan foto.\n\nPastikan sudah export dan hasilnya sudah tersimpan di tempat lain.'),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: exports,
              onChanged: (v) => setS(() => exports = v == true),
              title: const Text('File ZIP hasil export di HP'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: cache,
              onChanged: (v) => setS(() => cache = v == true),
              title: const Text('Cache basemap offline'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: refs,
              onChanged: (v) => setS(() => refs = v == true),
              title: const Text('Layer SHP & peta MBTiles yang di-import'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  final sure = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Yakin?'),
      content: const Text('Data yang dihapus tidak bisa dikembalikan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Ya, hapus semua'),
        ),
      ],
    ),
  );
  if (sure != true) return false;

  await Db.deleteEverything();
  await Storage.clearTemp();
  if (exports) await Storage.clearDir(Storage.exportDir);
  if (cache) await Storage.clearDir(Storage.tileCacheDir);
  if (refs) {
    for (final l in List.of(LayerStore.infos)) {
      await LayerStore.delete(l.id);
    }
    await Storage.clearDir(Storage.mbtilesDir);
    AppSettings.I.activeMbtiles = [];
  }
  Db.project = 0;
  AppSettings.I.activeProject = null;
  return true;
}

class ProjectScreen extends StatefulWidget {
  /// Jika true, pengguna harus memilih atau membuat proyek sebelum kembali.
  final bool force;
  const ProjectScreen({super.key, this.force = false});

  @override
  State<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends State<ProjectScreen> {
  List<Project>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Db.projects();
    if (mounted) setState(() => _list = l);
  }

  bool get _hasActive => _list?.any((p) => p.id == Db.project) ?? false;

  Future<void> _create() async {
    final r = await _projectDialog(context);
    if (r == null) return;
    final id = await Db.createProject(r.nama, r.lokasi);
    activateProject(id);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _edit(Project pr) async {
    final r = await _projectDialog(context,
        title: 'Ubah proyek', nama: pr.nama, lokasi: pr.lokasi);
    if (r == null) return;
    pr.nama = r.nama;
    pr.lokasi = r.lokasi;
    await Db.updateProject(pr);
    _load();
  }

  Future<void> _delete(Project pr) async {
    final total = pr.points + pr.lines + pr.polygons;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Hapus proyek "${pr.nama}"?'),
        content: Text(
            'Semua data proyek ini ($total fitur, ${pr.photos} foto) akan dihapus permanen. Pastikan sudah export.'),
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
    await Db.deleteProject(pr.id);
    if (pr.id == Db.project) {
      Db.project = 0;
      AppSettings.I.activeProject = null;
    }
    _load();
  }

  Future<int> _exportsSize() => Storage.dirSize(Storage.exportDir);

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return PopScope(
      canPop: !widget.force || _hasActive,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Proyek survei'),
          automaticallyImplyLeading: !widget.force || _hasActive,
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          icon: const Icon(Icons.create_new_folder),
          label: const Text('Proyek baru'),
        ),
        body: list == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Belum ada proyek.\n\nBuat proyek baru untuk memulai survei. Setiap proyek menyimpan titik, garis, poligon, dan fotonya sendiri, dan di-export terpisah.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final pr in list)
                    Card(
                      color: pr.id == Db.project
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                      child: ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                        leading: Icon(
                          pr.id == Db.project ? Icons.folder_open : Icons.folder,
                          color: Theme.of(context).colorScheme.primary,
                          size: 32,
                        ),
                        title: Text(pr.nama,
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text([
                          if (pr.lokasi.isNotEmpty) pr.lokasi,
                          'Dibuat ${pr.created}',
                          '${pr.points} titik • ${pr.lines} garis • ${pr.polygons} poligon • ${pr.photos} foto',
                          if (pr.id == Db.project) 'SEDANG AKTIF',
                        ].join('\n')),
                        isThreeLine: true,
                        onTap: () {
                          activateProject(pr.id);
                          Navigator.pop(context, true);
                        },
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) => v == 'edit' ? _edit(pr) : _delete(pr),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Ubah nama / lokasi')),
                            PopupMenuItem(value: 'del', child: Text('Hapus proyek')),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 24),
                  FutureBuilder<int>(
                    future: _exportsSize(),
                    builder: (_, s) => ListTile(
                      leading: const Icon(Icons.folder_zip_outlined),
                      title: const Text('File hasil export di HP'),
                      subtitle: Text(s.hasData
                          ? '${Storage.formatSize(s.data!)} • ${_exportCount()} file'
                          : '...'),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_forever, color: Colors.red),
                    title: const Text('Hapus semua data',
                        style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Semua proyek, titik, track, poligon, dan foto. Untuk memulai dari bersih.'),
                    onTap: () async {
                      if (await clearAllData(context)) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Semua data dihapus')));
                        _load();
                      }
                    },
                  ),
                ],
              ),
      ),
    );
  }

  int _exportCount() {
    final d = Directory(Storage.exportDir);
    if (!d.existsSync()) return 0;
    return d.listSync().where((e) => p.extension(e.path) == '.zip').length;
  }
}
