import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/util.dart';
import 'feature_sheet.dart';

class FeatureListScreen extends StatelessWidget {
  final List<Feature> features;
  const FeatureListScreen({super.key, required this.features});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Daftar data'),
          bottom: TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [
              for (final t in FType.values)
                Tab(text: '${t.label} (${features.where((f) => f.type == t).length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final t in FType.values) _list(context, t),
          ],
        ),
      ),
    );
  }

  Widget _list(BuildContext context, FType t) {
    final list = features.where((f) => f.type == t).toList().reversed.toList();
    if (list.isEmpty) {
      return Center(child: Text('Belum ada ${t.label.toLowerCase()}'));
    }
    return ListView.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final f = list[i];
        final extra = switch (f.type) {
          FType.point => [
              if (f.photos.isNotEmpty) '${f.photos.length} foto',
              if (f.parentId != null) 'dari ${f.parentId}',
            ].join(' • '),
          FType.line => formatMeter(f.lengthM),
          FType.polygon => formatLuas(f.areaM2),
        };
        return ListTile(
          leading: Icon(typeIcon(f.type), color: Theme.of(context).colorScheme.primary),
          title: Text(f.id, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            [
              f.keterangan.isEmpty ? '(tanpa keterangan)' : f.keterangan,
              if (extra.isNotEmpty) extra,
            ].join('\n'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          isThreeLine: extra.isNotEmpty,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(context, f),
        );
      },
    );
  }
}
