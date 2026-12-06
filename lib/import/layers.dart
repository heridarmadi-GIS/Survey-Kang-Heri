import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/storage.dart';
import 'shp_reader.dart';

const layerPalette = <int>[
  0xFFE53935, 0xFF1E88E5, 0xFF43A047, 0xFFFDD835, 0xFF8E24AA, 0xFF00ACC1,
  0xFFFB8C00, 0xFF6D4C41, 0xFFD81B60, 0xFF3949AB, 0xFF7CB342, 0xFF546E7A,
  0xFF00897B, 0xFFC0CA33, 0xFF5E35B1, 0xFFFFB300, 0xFF000000, 0xFFFFFFFF,
];

class LayerStyle {
  int color;
  double width;
  double fillOpacity;
  double pointSize;
  String? labelField;
  String? categoryField;

  LayerStyle({
    required this.color,
    this.width = 2,
    this.fillOpacity = 0.25,
    this.pointSize = 6,
    this.labelField,
    this.categoryField,
  });

  Map<String, dynamic> toJson() => {
        'color': color,
        'width': width,
        'fillOpacity': fillOpacity,
        'pointSize': pointSize,
        'labelField': labelField,
        'categoryField': categoryField,
      };

  factory LayerStyle.fromJson(Map<String, dynamic> j) => LayerStyle(
        color: j['color'] as int,
        width: (j['width'] as num).toDouble(),
        fillOpacity: (j['fillOpacity'] as num).toDouble(),
        pointSize: (j['pointSize'] as num).toDouble(),
        labelField: j['labelField'] as String?,
        categoryField: j['categoryField'] as String?,
      );
}

class LayerInfo {
  final String id;
  String name;
  final int geomType;
  final int count;
  final String crsLabel;
  final List<String> fields;
  final List<double> bbox;
  bool visible;
  LayerStyle style;

  LayerInfo({
    required this.id,
    required this.name,
    required this.geomType,
    required this.count,
    required this.crsLabel,
    required this.fields,
    required this.bbox,
    this.visible = true,
    required this.style,
  });

  String get typeLabel => switch (geomType) {
        1 => 'Titik',
        3 => 'Garis',
        _ => 'Poligon',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'geomType': geomType,
        'count': count,
        'crs': crsLabel,
        'fields': fields,
        'bbox': bbox,
        'visible': visible,
        'style': style.toJson(),
      };

  factory LayerInfo.fromJson(Map<String, dynamic> j) => LayerInfo(
        id: j['id'] as String,
        name: j['name'] as String,
        geomType: j['geomType'] as int,
        count: j['count'] as int,
        crsLabel: j['crs'] as String,
        fields: (j['fields'] as List).cast<String>(),
        bbox: (j['bbox'] as List).map((e) => (e as num).toDouble()).toList(),
        visible: j['visible'] as bool? ?? true,
        style: LayerStyle.fromJson((j['style'] as Map).cast<String, dynamic>()),
      );
}

({List<Map<String, dynamic>> layers, List<String> errors}) _parseIsolate(
    Map<String, Uint8List> files) {
  final r = readShapefileSet(files);
  return (layers: r.layers.map((l) => l.toJson()).toList(), errors: r.errors);
}

ShpLayerData _decodeIsolate(String text) =>
    ShpLayerData.fromJson(jsonDecode(text) as Map<String, dynamic>);

/// Penyimpanan layer SHP hasil impor.
class LayerStore {
  static const _key = 'shpLayers';
  static List<LayerInfo> infos = [];
  static final Map<String, ShpLayerData> _cache = {};

  static String get dir => p.join(Storage.docs.path, 'layers');

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final s = prefs.getString(_key);
    if (s == null) {
      infos = [];
      return;
    }
    try {
      infos = (jsonDecode(s) as List)
          .map((e) => LayerInfo.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      infos = [];
    }
  }

  static Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(infos.map((e) => e.toJson()).toList()));
  }

  /// Mengimpor file pilihan pengguna (ZIP atau .shp/.dbf/.prj/.cpg).
  static Future<({int added, List<String> errors})> importFiles(
      List<String> paths) async {
    final files = <String, Uint8List>{};
    for (final path in paths) {
      files[p.basename(path)] = await File(path).readAsBytes();
    }
    final r = await compute(_parseIsolate, files);
    await Directory(dir).create(recursive: true);
    var added = 0;
    for (final j in r.layers) {
      final data = ShpLayerData.fromJson(j);
      if (data.features.isEmpty) {
        r.errors.add('${data.name}: tidak ada fitur');
        continue;
      }
      final id = '${DateTime.now().microsecondsSinceEpoch}_$added';
      await File(p.join(dir, '$id.json')).writeAsString(jsonEncode(j));
      final color = layerPalette[(infos.length + added) % 12];
      infos.add(LayerInfo(
        id: id,
        name: data.name,
        geomType: data.geomType,
        count: data.features.length,
        crsLabel: data.crsLabel,
        fields: data.fields,
        bbox: data.bbox,
        style: LayerStyle(color: color, fillOpacity: data.geomType == 5 ? 0.25 : 0),
      ));
      _cache[id] = data;
      added++;
    }
    await save();
    return (added: added, errors: r.errors);
  }

  static Future<ShpLayerData?> data(String id) async {
    if (_cache.containsKey(id)) return _cache[id];
    final f = File(p.join(dir, '$id.json'));
    if (!await f.exists()) return null;
    final d = await compute(_decodeIsolate, await f.readAsString());
    _cache[id] = d;
    return d;
  }

  static Future<void> delete(String id) async {
    infos.removeWhere((e) => e.id == id);
    _cache.remove(id);
    try {
      await File(p.join(dir, '$id.json')).delete();
    } catch (_) {}
    await save();
  }

  static void move(int from, int to) {
    final it = infos.removeAt(from);
    infos.insert(to, it);
    save();
  }
}
