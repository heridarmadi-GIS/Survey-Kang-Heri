import 'package:flutter/material.dart';

import '../import/layers.dart';
import '../import/shp_reader.dart';
import '../map/vector_layers.dart';

/// Pengaturan simbol layer SHP.
Future<void> showLayerStyleSheet(BuildContext context, LayerInfo info) async {
  final data = await LayerStore.data(info.id);
  if (!context.mounted || data == null) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _StyleSheet(info: info, data: data),
  );
}

class _StyleSheet extends StatefulWidget {
  final LayerInfo info;
  final ShpLayerData data;
  const _StyleSheet({required this.info, required this.data});

  @override
  State<_StyleSheet> createState() => _StyleSheetState();
}

class _StyleSheetState extends State<_StyleSheet> {
  LayerInfo get info => widget.info;
  LayerStyle get st => info.style;

  void _set(void Function() f) {
    setState(f);
    LayerStore.save();
  }

  Widget _fieldDropdown(String label, String? value, String noneLabel,
      ValueChanged<String?> onChanged) {
    return DropdownButtonFormField<String?>(
      value: info.fields.contains(value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(noneLabel)),
        for (final f in info.fields) DropdownMenuItem<String?>(value: f, child: Text(f)),
      ],
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final legend = buildLegend(info, widget.data);
    final head = Theme.of(context).textTheme.titleSmall;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Simbol: ${info.name}', style: Theme.of(context).textTheme.titleLarge),
          Text('${info.typeLabel} • ${info.count} fitur • ${info.crsLabel}',
              style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 16),
          _fieldDropdown('Warna berdasarkan kolom', st.categoryField, 'Satu warna',
              (v) => _set(() => st.categoryField = v)),
          const SizedBox(height: 12),
          if (st.categoryField == null) ...[
            Text('Warna', style: head),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in layerPalette)
                GestureDetector(
                  onTap: () => _set(() => st.color = c),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: st.color == c ? Colors.black : Colors.black26,
                        width: st.color == c ? 3 : 1,
                      ),
                    ),
                  ),
                ),
            ]),
          ] else ...[
            Text('Legenda (${legend.length} nilai)', style: head),
            const SizedBox(height: 4),
            for (final it in legend.values.take(40))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: it.color,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: Colors.black26),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(it.value, overflow: TextOverflow.ellipsis)),
                  Text('${it.count}', style: const TextStyle(color: Colors.black54)),
                ]),
              ),
            if (legend.length > 16)
              const Text('Nilai ke-17 dan seterusnya berwarna abu-abu.',
                  style: TextStyle(color: Colors.black54, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          if (info.geomType == 1)
            _slider('Ukuran titik', st.pointSize, 3, 16, (v) => st.pointSize = v)
          else
            _slider('Ketebalan garis', st.width, 0.5, 8, (v) => st.width = v),
          if (info.geomType == 5)
            _slider('Transparansi isi', st.fillOpacity, 0, 1, (v) => st.fillOpacity = v,
                percent: true),
          const SizedBox(height: 12),
          _fieldDropdown('Label', st.labelField, 'Tanpa label',
              (v) => _set(() => st.labelField = v)),
          const SizedBox(height: 4),
          const Text('Label tampil saat peta di-zoom cukup dekat.',
              style: TextStyle(color: Colors.black54, fontSize: 12)),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Selesai')),
        ],
      ),
    );
  }

  Widget _slider(String label, double v, double min, double max, void Function(double) set,
      {bool percent = false}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$label: ${percent ? '${(v * 100).round()}%' : v.toStringAsFixed(1)}'),
      Slider(
        min: min,
        max: max,
        value: v.clamp(min, max),
        onChanged: (x) => setState(() => set(x)),
        onChangeEnd: (_) => LayerStore.save(),
      ),
    ]);
  }
}

/// Menampilkan atribut fitur layer SHP.
Future<void> showAttributeSheet(
    BuildContext context, LayerInfo info, ShpLayerData data, int index) {
  final attrs = data.features[index]['a'] as List;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.5,
      maxChildSize: 0.9,
      builder: (c, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text(info.name, style: Theme.of(c).textTheme.titleLarge),
          Text('${info.typeLabel} • fitur ke-${index + 1} dari ${info.count}',
              style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 12),
          if (info.fields.isEmpty) const Text('Layer ini tidak punya atribut (.dbf).'),
          for (var i = 0; i < info.fields.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Colors.black12))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 120,
                  child: Text(info.fields[i],
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, color: Colors.black54)),
                ),
                Expanded(
                  child: SelectableText(
                      i < attrs.length && attrs[i] != null ? '${attrs[i]}' : '-'),
                ),
              ]),
            ),
        ],
      ),
    ),
  );
}
