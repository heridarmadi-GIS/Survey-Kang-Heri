import 'package:flutter/material.dart';

import '../services/db.dart';
import '../services/settings.dart';
import '../services/storage.dart';

Future<String?> askSurveyorName(BuildContext context, {bool force = false}) {
  final c = TextEditingController(text: AppSettings.I.surveyor);
  return showDialog<String>(
    context: context,
    barrierDismissible: !force,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final prefix = AppSettings.I.surveyor.isEmpty && c.text.trim().isEmpty
          ? '-'
          : _prefix(c.text);
      return PopScope(
        canPop: !force,
        child: AlertDialog(
          title: const Text('Nama surveyor'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Nama dipakai sebagai awalan ID data, supaya data dari tiap anggota tim tidak bentrok saat digabung.'),
              const SizedBox(height: 12),
              TextField(
                controller: c,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    labelText: 'Nama', border: OutlineInputBorder()),
                onChanged: (_) => setS(() {}),
              ),
              const SizedBox(height: 8),
              Text('Contoh ID: $prefix-P001',
                  style: const TextStyle(color: Colors.black54)),
            ],
          ),
          actions: [
            if (!force)
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            FilledButton(
              onPressed: () {
                if (c.text.trim().isEmpty) return;
                Navigator.pop(ctx, c.text.trim());
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      );
    }),
  );
}

String _prefix(String s) {
  final cleaned = s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (cleaned.isEmpty) return 'SURVEY';
  return cleaned.length > 10 ? cleaned.substring(0, 10) : cleaned;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final s = AppSettings.I;
  int? _cacheSize;
  int? _exportSize;

  @override
  void initState() {
    super.initState();
    _sizes();
  }

  Future<void> _sizes() async {
    final c = await Storage.dirSize(Storage.tileCacheDir);
    final e = await Storage.dirSize(Storage.exportDir);
    if (mounted) {
      setState(() {
        _cacheSize = c;
        _exportSize = e;
      });
    }
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Ya, hapus'),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final head = Theme.of(context)
        .textTheme
        .titleSmall
        ?.copyWith(color: Theme.of(context).colorScheme.primary);
    Widget section(String t) =>
        Padding(padding: const EdgeInsets.fromLTRB(16, 20, 16, 4), child: Text(t, style: head));

    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: ListView(children: [
        section('Surveyor'),
        ListTile(
          leading: const Icon(Icons.person),
          title: Text(s.surveyor.isEmpty ? '(belum diisi)' : s.surveyor),
          subtitle: Text('Awalan ID: ${s.idPrefix}'),
          trailing: const Icon(Icons.edit),
          onTap: () async {
            final n = await askSurveyorName(context);
            if (n != null) setState(() => s.surveyor = n);
          },
        ),
        section('Sistem koordinat export SHP'),
        RadioListTile<bool>(
          value: false,
          groupValue: s.useUtm,
          onChanged: (v) => setState(() => s.useUtm = false),
          title: const Text('WGS 84 geografis (EPSG:4326)'),
          subtitle: const Text('Lintang/bujur derajat, paling umum'),
        ),
        RadioListTile<bool>(
          value: true,
          groupValue: s.useUtm,
          onChanged: (v) => setState(() => s.useUtm = true),
          title: const Text('WGS 84 / UTM (zona otomatis)'),
          subtitle: const Text('Meter; zona ditentukan dari lokasi data'),
        ),
        section('Rekam jejak GPS'),
        ListTile(
          title: Text('Jarak antar vertex: ${s.trackMinDist.toStringAsFixed(0)} m'),
          subtitle: Slider(
            min: 1,
            max: 30,
            divisions: 29,
            value: s.trackMinDist.clamp(1, 30),
            onChanged: (v) => setState(() => s.trackMinDist = v),
          ),
        ),
        ListTile(
          title: Text('Abaikan posisi dengan akurasi > ${s.trackMaxAcc.toStringAsFixed(0)} m'),
          subtitle: Slider(
            min: 5,
            max: 100,
            divisions: 19,
            value: s.trackMaxAcc.clamp(5, 100),
            onChanged: (v) => setState(() => s.trackMaxAcc = v),
          ),
        ),
        section('Tampilan'),
        SwitchListTile(
          value: s.showLabels,
          onChanged: (v) => setState(() => s.showLabels = v),
          title: const Text('Tampilkan label ID di peta'),
        ),
        section('Penyimpanan'),
        ListTile(
          leading: const Icon(Icons.layers_clear),
          title: const Text('Hapus cache basemap'),
          subtitle: Text(_cacheSize == null
              ? 'Menghitung...'
              : '${Storage.formatSize(_cacheSize!)} — area peta yang pernah dibuka'),
          onTap: () async {
            if (!await _confirm('Hapus cache basemap?',
                'Peta online yang tersimpan akan dihapus. Area tersebut tidak bisa dilihat offline lagi sampai dibuka ulang saat online.')) {
              return;
            }
            await Storage.clearDir(Storage.tileCacheDir);
            _sizes();
          },
        ),
        ListTile(
          leading: const Icon(Icons.folder_delete_outlined),
          title: const Text('Hapus file export lama'),
          subtitle: Text(_exportSize == null ? 'Menghitung...' : Storage.formatSize(_exportSize!)),
          onTap: () async {
            if (!await _confirm('Hapus file export?',
                'File ZIP hasil export di HP akan dihapus. Data survei tidak terpengaruh.')) {
              return;
            }
            await Storage.clearDir(Storage.exportDir);
            _sizes();
          },
        ),
        ListTile(
          leading: const Icon(Icons.delete_forever, color: Colors.red),
          title: const Text('Hapus semua data survei', style: TextStyle(color: Colors.red)),
          subtitle: const Text('Semua titik, garis, poligon, dan foto. Export dulu sebelum menghapus!'),
          onTap: () async {
            if (!await _confirm('Hapus SEMUA data?',
                'Semua titik, garis, poligon, dan foto akan dihapus permanen. Pastikan sudah export.')) {
              return;
            }
            if (!await _confirm('Yakin?', 'Tindakan ini tidak bisa dibatalkan.')) return;
            await Db.deleteAll();
            await Storage.clearDir(Storage.photoDir);
            if (mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Semua data survei dihapus')));
            }
          },
        ),
        section('Tentang'),
        const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('Survey Kang Heri'),
          subtitle: Text(
              'Survei lapangan: titik, garis, poligon, foto geotag, export SHP/KML.'),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
