import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/geo.dart';
import '../core/models.dart';
import '../core/util.dart';
import '../export/exporter.dart';
import '../import/layers.dart';
import '../map/tiles.dart';
import '../map/vector_layers.dart';
import '../services/db.dart';
import '../services/location.dart';
import '../services/photo_service.dart';
import '../services/settings.dart';
import '../services/storage.dart';
import 'basemap_sheet.dart';
import 'feature_list_screen.dart';
import 'feature_sheet.dart';
import 'layer_sheets.dart';
import 'project_screen.dart';
import 'settings_screen.dart';

enum Mode { view, addPoint, draw }

const _draftColor = Color(0xFF1565C0);
const _featColor = Color(0xFFF26A1B);
const _photoPointColor = Color(0xFF7B1FA2);

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  final _map = MapController();
  final _loc = LocationService.I;
  final _set = AppSettings.I;

  List<Feature> _features = [];
  String _projectName = '';
  List<MbtilesSource> _mbtiles = [];
  List<RenderedLayer> _vlayers = []; // urutan: atas lebih dulu
  bool _ready = false;
  bool _follow = false;
  bool _centeredOnce = false;
  Timer? _saveViewTimer;
  StreamSubscription<Position>? _posSub;

  // Status menggambar garis/poligon
  Mode _mode = Mode.view;
  FType _drawType = FType.line;
  String? _drawId;
  Feature? _editing; // fitur lama yang sedang diedit geometrinya
  List<LatLng> _verts = [];
  final List<List<LatLng>> _undo = [];
  int? _sel;
  bool _recording = false;
  final Set<String> _childPoints = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _set.addListener(_onSettings);
    _posSub = _loc.positions.listen(_onPosition);
    _reload();
    _loadMbtiles();
    _loadVectorLayers();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startup());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _set.removeListener(_onSettings);
    _posSub?.cancel();
    _saveViewTimer?.cancel();
    for (final m in _mbtiles) {
      m.close();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _loc.state != GpsState.ok) {
      _loc.ensure();
    }
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  Future<void> _startup() async {
    if (_set.surveyor.isEmpty) {
      final n = await askSurveyorName(context, force: true);
      if (n != null) _set.surveyor = n;
    }
    await _ensureProject();
    await _loc.ensure();
  }

  /// Memastikan ada proyek aktif; jika belum, pengguna wajib memilih/membuat.
  Future<void> _ensureProject() async {
    var pr = Db.project == 0 ? null : await Db.projectById(Db.project);
    while (pr == null && mounted) {
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => const ProjectScreen(force: true)));
      pr = Db.project == 0 ? null : await Db.projectById(Db.project);
    }
    if (pr == null) return;
    setState(() => _projectName = pr!.nama);
    await _reload();
  }

  Future<void> _openProjects() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => const ProjectScreen()));
    await _ensureProject();
  }

  Future<void> _reload() async {
    final fs = await Db.all();
    if (mounted) setState(() => _features = fs);
  }

  Future<void> _loadMbtiles() async {
    for (final m in _mbtiles) {
      await m.close();
    }
    final list = <MbtilesSource>[];
    for (final name in _set.activeMbtiles) {
      final path = p.join(Storage.mbtilesDir, name);
      if (!File(path).existsSync()) continue;
      try {
        list.add(await MbtilesSource.open(path));
      } catch (_) {}
    }
    if (mounted) setState(() => _mbtiles = list);
  }

  Future<void> _loadVectorLayers() async {
    final out = <RenderedLayer>[];
    for (final info in LayerStore.infos.where((l) => l.visible)) {
      try {
        final d = await LayerStore.data(info.id);
        if (d != null) out.add(RenderedLayer(info, d));
      } catch (_) {}
    }
    if (mounted) setState(() => _vlayers = out);
  }

  void _msg(String m, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), action: action));
  }

  // ---------------------------------------------------------------------------
  // GPS

  void _onPosition(Position pos) {
    if (!mounted) return;
    final ll = LatLng(pos.latitude, pos.longitude);
    setState(() {});
    if (_ready && !_centeredOnce && _set.lastLat == null) {
      _centeredOnce = true;
      _map.move(ll, 17);
    }
    if (_ready && _follow) {
      _map.move(ll, _map.camera.zoom);
    }
    if (_recording && _mode == Mode.draw) {
      if (pos.accuracy <= _set.trackMaxAcc) {
        if (_verts.isEmpty || distanceM(_verts.last, ll) >= _set.trackMinDist) {
          setState(() => _verts.add(ll));
        }
      }
    }
  }

  Future<Position?> _needGps() async {
    if (_loc.state != GpsState.ok) {
      final st = await _loc.ensure();
      if (st != GpsState.ok) {
        _msg(st == GpsState.serviceOff ? 'GPS HP belum aktif' : 'Izin lokasi belum diberikan',
            action: SnackBarAction(label: 'Buka', onPressed: _loc.openSettings));
        return null;
      }
    }
    final pos = _loc.fresh();
    if (pos == null) _msg('Menunggu sinyal GPS... coba lagi sebentar');
    return pos;
  }

  Future<void> _myLocation() async {
    final pos = await _needGps();
    if (pos == null) return;
    setState(() => _follow = true);
    _map.move(LatLng(pos.latitude, pos.longitude), math.max(_map.camera.zoom, 17));
  }

  // ---------------------------------------------------------------------------
  // Titik

  Future<String> _newId(FType t) async =>
      nextId(_set.idPrefix, t, await Db.allIds());

  Future<void> _addPoint(LatLng at, {Position? gps}) async {
    final f = Feature(
      id: await _newId(FType.point),
      type: FType.point,
      surveyor: _set.surveyor,
      waktu: formatWaktu(DateTime.now()),
      coords: [at],
      accuracy: gps?.accuracy,
      alt: gps?.altitude,
    );
    await Db.save(f);
    setState(() => _mode = Mode.view);
    await _reload();
    if (!mounted) return;
    await showFeatureSheet(context, f);
    await _reload();
  }

  // ---------------------------------------------------------------------------
  // Garis & poligon

  Future<void> _startDraw(FType t, {Feature? edit}) async {
    final id = edit?.id ?? await _newId(t);
    setState(() {
      _mode = Mode.draw;
      _drawType = t;
      _drawId = id;
      _editing = edit;
      _verts = edit == null ? [] : List.of(edit.coords);
      _undo.clear();
      _sel = null;
      _recording = false;
      _childPoints.clear();
      _follow = false;
    });
    if (edit != null && edit.coords.isNotEmpty) {
      _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(edit.coords),
          padding: const EdgeInsets.all(60),
          maxZoom: 19));
    }
  }

  void _push(void Function() change) {
    _undo.add(List.of(_verts));
    if (_undo.length > 200) _undo.removeAt(0);
    setState(change);
  }

  void _addCenterVertex() {
    final c = _map.camera.center;
    _push(() {
      if (_sel != null) {
        _verts.insert(_sel! + 1, c);
        _sel = _sel! + 1;
      } else {
        _verts.add(c);
      }
    });
  }

  Future<void> _addGpsVertex() async {
    final pos = await _needGps();
    if (pos == null) return;
    _push(() => _verts.add(LatLng(pos.latitude, pos.longitude)));
  }

  Future<void> _toggleRecord() async {
    if (_recording) {
      await _stopRecording();
      return;
    }
    final pos = await _needGps();
    if (pos == null) return;
    await _loc.setBackground(true);
    await WakelockPlus.enable();
    _undo.add(List.of(_verts));
    setState(() {
      _recording = true;
      _sel = null;
      _follow = true;
    });
    _onPosition(pos);
    _msg('Merekam jejak: vertex ditambah tiap ${_set.trackMinDist.toStringAsFixed(0)} m');
  }

  Future<void> _stopRecording() async {
    if (!_recording) return;
    setState(() => _recording = false);
    await _loc.setBackground(false);
    await WakelockPlus.disable();
  }

  void _undoStep() {
    if (_undo.isEmpty) return;
    setState(() {
      _verts = _undo.removeLast();
      _sel = null;
    });
  }

  void _moveSelected() {
    if (_sel == null) return;
    final c = _map.camera.center;
    _push(() => _verts[_sel!] = c);
  }

  void _deleteSelected() {
    if (_sel == null) return;
    _push(() {
      _verts.removeAt(_sel!);
      _sel = null;
    });
  }

  /// Foto sambil merekam: membuat titik baru di posisi GPS dengan id_garis.
  Future<void> _photoWhileDrawing() async {
    final pos = _loc.fresh();
    LatLng at;
    if (pos != null) {
      at = LatLng(pos.latitude, pos.longitude);
    } else {
      at = _map.camera.center;
      _msg('GPS belum siap, titik foto memakai posisi tengah peta');
    }
    final f = Feature(
      id: await _newId(FType.point),
      type: FType.point,
      surveyor: _set.surveyor,
      waktu: formatWaktu(DateTime.now()),
      coords: [at],
      accuracy: pos?.accuracy,
      alt: pos?.altitude,
      parentId: _drawId,
    );
    await Db.save(f);
    Photo? ph;
    try {
      ph = await PhotoService.take(f);
    } catch (e) {
      _msg('Gagal mengambil foto: $e');
    }
    if (ph == null) {
      await Db.delete(f.id);
      await _reload();
      return;
    }
    _childPoints.add(f.id);
    await _reload();
    _msg('${f.id} + foto tersimpan',
        action: SnackBarAction(
          label: 'Keterangan',
          onPressed: () async {
            final fresh = _features.firstWhere((e) => e.id == f.id, orElse: () => f);
            await showFeatureSheet(context, fresh);
            await _reload();
          },
        ));
  }

  Future<void> _finishDraw() async {
    final need = _drawType == FType.line ? 2 : 3;
    if (_verts.length < need) {
      _msg('${_drawType.label} butuh minimal $need vertex');
      return;
    }
    await _stopRecording();
    Feature f;
    if (_editing != null) {
      f = _editing!..coords = List.of(_verts);
    } else {
      f = Feature(
        id: _drawId!,
        type: _drawType,
        surveyor: _set.surveyor,
        waktu: formatWaktu(DateTime.now()),
        coords: List.of(_verts),
      );
    }
    await Db.save(f);
    final isNew = _editing == null;
    _exitDraw();
    await _reload();
    if (isNew && mounted) {
      await _openSheet(f);
    }
  }

  Future<void> _cancelDraw() async {
    final changed = _editing == null ? _verts.isNotEmpty : _undo.isNotEmpty;
    if (changed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Batalkan?'),
          content: Text(_editing == null
              ? 'Garis/poligon yang sedang dibuat akan dibuang.'
                  '${_childPoints.isNotEmpty ? ' Titik foto yang sudah diambil tetap disimpan.' : ''}'
              : 'Perubahan geometri tidak disimpan.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Lanjut edit')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Buang')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _stopRecording();
    if (_editing == null && _drawId != null && _childPoints.isNotEmpty) {
      await Db.clearParent(_drawId!);
    }
    _exitDraw();
    await _reload();
  }

  void _exitDraw() {
    setState(() {
      _mode = Mode.view;
      _verts = [];
      _undo.clear();
      _sel = null;
      _editing = null;
      _drawId = null;
      _childPoints.clear();
    });
  }

  // ---------------------------------------------------------------------------
  // Interaksi peta

  Offset _scr(LatLng ll) {
    final pt = _map.camera.latLngToScreenPoint(ll);
    return Offset(pt.x.toDouble(), pt.y.toDouble());
  }

  void _onTap(TapPosition tp, LatLng ll) {
    final t = _scr(ll);
    if (_mode == Mode.addPoint) {
      _addPoint(ll);
      return;
    }
    if (_mode == Mode.draw) {
      int? best;
      var bestD = 30.0;
      for (var i = 0; i < _verts.length; i++) {
        final d = (_scr(_verts[i]) - t).distance;
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      setState(() => _sel = best == _sel ? null : best);
      return;
    }
    final f = _hit(ll, t);
    if (f != null) {
      _openSheet(f);
      return;
    }
    final z = _map.camera.zoom;
    final mPerPx = 156543.03 * math.cos(ll.latitude * math.pi / 180) / math.pow(2, z);
    final tolDeg = mPerPx * 24 / 111320;
    for (final l in _vlayers) {
      final i = l.hitTest(ll, t, tolDeg, _scr);
      if (i != null) {
        showAttributeSheet(context, l.info, l.data, i);
        return;
      }
    }
  }

  Feature? _hit(LatLng ll, Offset t) {
    Feature? best;
    var bestD = 28.0;
    for (final f in _features.where((f) => f.type == FType.point)) {
      final d = (_scr(f.first) - t).distance;
      if (d < bestD) {
        bestD = d;
        best = f;
      }
    }
    if (best != null) return best;
    bestD = 18;
    for (final f in _features.where((f) => f.type != FType.point)) {
      final pts = f.type == FType.polygon ? [...f.coords, f.coords.first] : f.coords;
      for (var i = 1; i < pts.length; i++) {
        final a = _scr(pts[i - 1]), b = _scr(pts[i]);
        final d = distToSegment(t.dx, t.dy, a.dx, a.dy, b.dx, b.dy);
        if (d < bestD) {
          bestD = d;
          best = f;
        }
      }
    }
    if (best != null) return best;
    final inside = _features
        .where((f) => f.type == FType.polygon && pointInPolygon(ll, f.coords))
        .toList()
      ..sort((a, b) => a.areaM2.compareTo(b.areaM2));
    return inside.isEmpty ? null : inside.first;
  }

  Future<void> _openSheet(Feature f) async {
    final r = await showFeatureSheet(context, f);
    await _reload();
    if (r == SheetResult.editGeometry) {
      final fresh = _features.firstWhere((e) => e.id == f.id, orElse: () => f);
      _startDraw(fresh.type, edit: fresh);
    }
  }

  void _zoomTo(Feature f) {
    setState(() => _follow = false);
    if (f.type == FType.point || f.coords.length < 2) {
      _map.move(f.first, math.max(_map.camera.zoom, 18));
    } else {
      _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(f.coords),
          padding: const EdgeInsets.all(60),
          maxZoom: 19));
    }
  }

  // ---------------------------------------------------------------------------
  // Menu

  Future<void> _openList() async {
    final f = await Navigator.push<Feature>(
      context,
      MaterialPageRoute(builder: (_) => FeatureListScreen(features: _features)),
    );
    if (f != null) {
      _zoomTo(f);
      await _openSheet(f);
    }
  }

  Future<void> _openBasemaps() async {
    final b = await showBasemapSheet(context);
    await _loadMbtiles();
    await _loadVectorLayers();
    if (b != null) {
      setState(() => _follow = false);
      _map.fitCamera(CameraFit.bounds(bounds: b, padding: const EdgeInsets.all(24)));
    }
  }

  Future<void> _export() async {
    final fs = await Db.all();
    if (fs.isEmpty) {
      _msg('Belum ada data untuk di-export');
      return;
    }
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Expanded(child: Text('Menyiapkan file export...')),
        ]),
      ),
    );
    ExportResult? r;
    Object? err;
    try {
      r = await Exporter.run(
        features: fs,
        photoDir: Storage.photoDir,
        outDir: Storage.exportDir,
        useUtm: _set.useUtm,
        surveyor: _set.surveyor,
        projectName: _projectName,
      );
    } catch (e) {
      err = e;
    }
    if (!mounted) return;
    Navigator.pop(context);
    if (r == null) {
      _msg('Export gagal: $err');
      return;
    }
    final res = r;
    final size = Storage.formatSize(File(res.zipPath).lengthSync());
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Export selesai'),
        content: Text(
          '${p.basename(res.zipPath)} ($size)\n\n'
          '• ${res.points} titik\n• ${res.lines} garis\n• ${res.polygons} poligon\n'
          '• ${res.photos} foto${res.missingPhotos > 0 ? ' (${res.missingPhotos} file foto hilang)' : ''}\n\n'
          'Sistem koordinat: ${res.crsLabel}\n\n'
          'Kirim ke Google Drive, WhatsApp, email, atau simpan ke folder HP lewat tombol Bagikan.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup')),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(c);
              Share.shareXFiles([XFile(res.zipPath)],
                  subject: 'Hasil survei ${_set.surveyor}');
            },
            icon: const Icon(Icons.share),
            label: const Text('Bagikan'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tampilan

  @override
  Widget build(BuildContext context) {
    final bm = basemapById(_set.basemapId);
    final drawing = _mode == Mode.draw;
    return PopScope(
      canPop: _mode == Mode.view,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_mode == Mode.addPoint) setState(() => _mode = Mode.view);
        if (_mode == Mode.draw) _cancelDraw();
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: _mode == Mode.view ? 4 : null,
          title: _mode == Mode.view
              ? InkWell(
                  onTap: _openProjects,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.folder_open, size: 22),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_projectName.isEmpty ? 'Pilih proyek' : _projectName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                            const Text('Survey Kang Heri • ganti proyek',
                                style: TextStyle(fontSize: 11, color: Colors.white70)),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down),
                    ]),
                  ),
                )
              : Text(switch (_mode) {
            Mode.view => 'Survey Kang Heri',
            Mode.addPoint => 'Tambah titik',
            Mode.draw => '${_editing != null ? 'Edit' : 'Buat'} ${_drawType.label.toLowerCase()} $_drawId',
          }),
          actions: _mode != Mode.view
              ? null
              : [
                  IconButton(
                      tooltip: 'Basemap',
                      onPressed: _openBasemaps,
                      icon: const Icon(Icons.layers)),
                  IconButton(
                      tooltip: 'Daftar data',
                      onPressed: _openList,
                      icon: const Icon(Icons.list_alt)),
                  IconButton(
                      tooltip: 'Export',
                      onPressed: _export,
                      icon: const Icon(Icons.ios_share)),
                  IconButton(
                    tooltip: 'Pengaturan',
                    onPressed: () async {
                      await Navigator.push(context,
                          MaterialPageRoute(builder: (_) => const SettingsScreen()));
                      await _ensureProject();
                    },
                    icon: const Icon(Icons.settings),
                  ),
                ],
        ),
        body: Stack(children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: LatLng(_set.lastLat ?? -2.5, _set.lastLon ?? 118.0),
              initialZoom: _set.lastZoom ?? 5,
              minZoom: 2,
              maxZoom: 22,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onMapReady: () => _ready = true,
              onTap: _onTap,
              onPositionChanged: (camera, hasGesture) {
                if ((hasGesture && _follow) || drawing || _mode == Mode.addPoint) {
                  scheduleMicrotask(() {
                    if (!mounted) return;
                    setState(() {
                      if (hasGesture) _follow = false;
                    });
                  });
                }
                _saveViewTimer?.cancel();
                _saveViewTimer = Timer(const Duration(seconds: 2), () {
                  _set.saveView(camera.center.latitude, camera.center.longitude,
                      camera.zoom);
                });
              },
            ),
            children: [
              if (bm.id != 'none')
                TileLayer(
                  key: ValueKey(bm.id),
                  urlTemplate: bm.url,
                  tileProvider: CachedTileProvider(bm.id, Storage.tileCacheDir),
                  maxNativeZoom: bm.maxNativeZoom,
                  maxZoom: 22,
                  userAgentPackageName: 'com.heridarmadi.survey_kang_heri',
                ),
              for (final m in _mbtiles)
                TileLayer(
                  key: ValueKey('mb:${m.file}'),
                  urlTemplate: 'mbtiles://{z}/{x}/{y}',
                  tileProvider: MbtilesTileProvider(m),
                  minNativeZoom: m.minZoom,
                  maxNativeZoom: m.maxZoom,
                  maxZoom: 22,
                ),
              for (final l in _vlayers.reversed) ...[
                if (l.polygons.isNotEmpty)
                  PolygonLayer(polygons: l.polygons),
                if (l.polylines.isNotEmpty)
                  PolylineLayer(polylines: l.polylines),
                if (l.circles.isNotEmpty) CircleLayer(circles: l.circles),
              ],
              if (_vlayers.any((l) => l.labels.isNotEmpty)) _LabelLayer(_vlayers),
              PolygonLayer(polygons: [
                for (final f in _features.where((f) =>
                    f.type == FType.polygon && f.coords.length >= 3 && f.id != _drawId))
                  Polygon(
                    points: f.coords,
                    color: _featColor.withValues(alpha: 0.25),
                    borderColor: _featColor,
                    borderStrokeWidth: 2.5,
                  ),
                if (drawing && _drawType == FType.polygon && _verts.length >= 3)
                  Polygon(
                    points: _verts,
                    color: _draftColor.withValues(alpha: 0.2),
                    borderColor: _draftColor,
                    borderStrokeWidth: 3,
                  ),
              ]),
              PolylineLayer(polylines: [
                for (final f in _features.where((f) =>
                    f.type == FType.line && f.coords.length >= 2 && f.id != _drawId))
                  Polyline(points: f.coords, color: _featColor, strokeWidth: 4),
                if (drawing && _verts.length >= 2 && _drawType == FType.line)
                  Polyline(points: _verts, color: _draftColor, strokeWidth: 4),
                if (drawing && _ready && _verts.isNotEmpty && !_recording)
                  Polyline(
                    points: [_verts.last, _map.camera.center],
                    color: _draftColor.withValues(alpha: 0.6),
                    strokeWidth: 2,
                  ),
              ]),
              if (_loc.last != null)
                CircleLayer(circles: [
                  CircleMarker(
                    point: _loc.latLng!,
                    radius: _loc.last!.accuracy,
                    useRadiusInMeter: true,
                    color: Colors.blue.withValues(alpha: 0.12),
                    borderColor: Colors.blue.withValues(alpha: 0.4),
                    borderStrokeWidth: 1,
                  ),
                ]),
              MarkerLayer(markers: [
                for (final f in _features.where((f) => f.type == FType.point))
                  Marker(
                    point: f.first,
                    width: 140,
                    height: 60,
                    child: _PointMarker(
                      label: _set.showLabels ? f.id : null,
                      color: f.parentId != null ? _photoPointColor : _featColor,
                      hasPhoto: f.photos.isNotEmpty,
                    ),
                  ),
                if (_set.showLabels)
                  for (final f in _features.where((f) =>
                      f.type != FType.point && f.coords.isNotEmpty && f.id != _drawId))
                    Marker(
                      point: f.type == FType.polygon ? _centroid(f.coords) : f.coords[f.coords.length ~/ 2],
                      width: 140,
                      height: 24,
                      child: IgnorePointer(child: Center(child: _Label(f.id))),
                    ),
                if (drawing)
                  for (var i = 0; i < _verts.length; i++)
                    Marker(
                      point: _verts[i],
                      width: 22,
                      height: 22,
                      child: Container(
                        decoration: BoxDecoration(
                          color: i == _sel ? Colors.red : Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(color: _draftColor, width: 3),
                        ),
                      ),
                    ),
                if (_loc.last != null)
                  Marker(
                    point: _loc.latLng!,
                    width: 22,
                    height: 22,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.blue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
                      ),
                    ),
                  ),
              ]),
              Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  margin: const EdgeInsets.all(4),
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  color: Colors.white70,
                  child: Text(bm.attribution, style: const TextStyle(fontSize: 9)),
                ),
              ),
            ],
          ),
          if (_mode != Mode.view)
            const IgnorePointer(
              child: Center(
                child: Icon(Icons.add, size: 44, color: Colors.black87, shadows: [
                  Shadow(color: Colors.white, blurRadius: 6),
                ]),
              ),
            ),
          Positioned(top: 8, left: 8, child: _GpsChip(loc: _loc, recording: _recording)),
          Positioned(
            right: 12,
            bottom: 16,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _RoundBtn(
                  icon: Icons.add,
                  onTap: () => _map.move(_map.camera.center, _map.camera.zoom + 1)),
              const SizedBox(height: 8),
              _RoundBtn(
                  icon: Icons.remove,
                  onTap: () => _map.move(_map.camera.center, _map.camera.zoom - 1)),
              const SizedBox(height: 16),
              _RoundBtn(
                icon: _follow ? Icons.my_location : Icons.location_searching,
                active: _follow,
                onTap: _myLocation,
              ),
            ]),
          ),
        ]),
        bottomNavigationBar: SafeArea(child: _bottomPanel()),
      ),
    );
  }

  LatLng _centroid(List<LatLng> pts) {
    var la = 0.0, lo = 0.0;
    for (final q in pts) {
      la += q.latitude;
      lo += q.longitude;
    }
    return LatLng(la / pts.length, lo / pts.length);
  }

  Widget _bottomPanel() {
    switch (_mode) {
      case Mode.view:
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            for (final t in FType.values) ...[
              Expanded(
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () => t == FType.point
                      ? setState(() {
                          _mode = Mode.addPoint;
                          _follow = false;
                        })
                      : _startDraw(t),
                  icon: Icon(typeIcon(t)),
                  label: Text(t.label),
                ),
              ),
              if (t != FType.polygon) const SizedBox(width: 8),
            ],
          ]),
        );
      case Mode.addPoint:
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Tap langsung di peta, atau pilih:'),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () async {
                    final pos = await _needGps();
                    if (pos == null) return;
                    _addPoint(LatLng(pos.latitude, pos.longitude), gps: pos);
                  },
                  icon: const Icon(Icons.gps_fixed),
                  label: const Text('Posisi GPS'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () => _addPoint(_map.camera.center),
                  icon: const Icon(Icons.center_focus_strong),
                  label: const Text('Tengah peta'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                onPressed: () => setState(() => _mode = Mode.view),
                icon: const Icon(Icons.close),
              ),
            ]),
          ]),
        );
      case Mode.draw:
        final measure = _drawType == FType.line
            ? formatMeter(lineLengthM(_verts))
            : '${formatLuas(polygonAreaM2(_verts))} • keliling ${formatMeter(polygonPerimeterM(_verts))}';
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${_verts.length} vertex • $measure',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (_sel != null)
              Row(children: [
                Expanded(
                    child: _Act(Icons.open_with, 'Pindah ke +', _moveSelected)),
                Expanded(
                    child: _Act(Icons.add_circle_outline, 'Sisip di +', _addCenterVertex)),
                Expanded(child: _Act(Icons.delete_outline, 'Hapus vertex', _deleteSelected)),
                Expanded(child: _Act(Icons.close, 'Batal pilih', () => setState(() => _sel = null))),
              ])
            else
              Row(children: [
                Expanded(child: _Act(Icons.add_location_alt, 'Tambah +', _recording ? null : _addCenterVertex)),
                Expanded(child: _Act(Icons.gps_fixed, 'Tambah GPS', _recording ? null : _addGpsVertex)),
                Expanded(
                  child: _Act(
                    _recording ? Icons.stop_circle : Icons.fiber_manual_record,
                    _recording ? 'Stop rekam' : 'Rekam GPS',
                    _toggleRecord,
                    color: Colors.red,
                  ),
                ),
                Expanded(child: _Act(Icons.photo_camera, 'Foto', _photoWhileDrawing)),
                Expanded(child: _Act(Icons.undo, 'Undo', _undo.isEmpty ? null : _undoStep)),
              ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _cancelDraw,
                  child: const Text('Batal'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _finishDraw,
                  icon: const Icon(Icons.check),
                  label: const Text('Selesai'),
                ),
              ),
            ]),
          ]),
        );
    }
  }
}

class _Act extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  const _Act(this.icon, this.label, this.onTap, {this.color});

  @override
  Widget build(BuildContext context) {
    final c = onTap == null
        ? Colors.black26
        : (color ?? Theme.of(context).colorScheme.primary);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: c, size: 28),
          const SizedBox(height: 2),
          Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: onTap == null ? Colors.black38 : null)),
        ]),
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  const _RoundBtn({required this.icon, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? Theme.of(context).colorScheme.primary : Colors.white,
      shape: const CircleBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(icon, color: active ? Colors.white : Colors.black87),
        ),
      ),
    );
  }
}

class _PointMarker extends StatelessWidget {
  final String? label;
  final Color color;
  final bool hasPhoto;
  const _PointMarker({this.label, required this.color, required this.hasPhoto});

  @override
  Widget build(BuildContext context) {
    return Stack(clipBehavior: Clip.none, children: [
      Center(
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black38)],
          ),
          child: hasPhoto
              ? const Icon(Icons.photo_camera, size: 10, color: Colors.white)
              : null,
        ),
      ),
      if (label != null)
        Positioned(left: 0, right: 0, top: 42, child: Center(child: _Label(label!))),
    ]);
  }
}

/// Label layer SHP; ikut diperbarui saat peta digeser karena membaca MapCamera.
class _LabelLayer extends StatelessWidget {
  final List<RenderedLayer> layers;
  const _LabelLayer(this.layers);

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    if (cam.zoom < 13) return const SizedBox.shrink();
    final b = cam.visibleBounds;
    final out = <Marker>[];
    for (final l in layers) {
      for (final lb in l.labels) {
        if (!b.contains(lb.at)) continue;
        out.add(Marker(
          point: lb.at,
          width: 160,
          height: 22,
          child: IgnorePointer(child: Center(child: _Label(lb.text))),
        ));
        if (out.length >= 250) break;
      }
      if (out.length >= 250) break;
    }
    return MarkerLayer(markers: out);
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
      );
}

class _GpsChip extends StatelessWidget {
  final LocationService loc;
  final bool recording;
  const _GpsChip({required this.loc, required this.recording});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: loc,
      builder: (context, _) {
        String text;
        Color c;
        VoidCallback? tap;
        switch (loc.state) {
          case GpsState.serviceOff:
            text = 'GPS mati — tap untuk aktifkan';
            c = Colors.red;
            tap = loc.openSettings;
          case GpsState.denied:
            text = 'Izin lokasi ditolak — tap';
            c = Colors.red;
            tap = loc.ensure;
          case GpsState.deniedForever:
            text = 'Izin lokasi diblokir — tap';
            c = Colors.red;
            tap = loc.openSettings;
          case GpsState.unknown:
            text = 'Memeriksa GPS...';
            c = Colors.grey;
          case GpsState.ok:
            final pos = loc.fresh();
            if (pos == null) {
              text = 'Mencari sinyal GPS...';
              c = Colors.orange;
            } else {
              text = '± ${pos.accuracy.toStringAsFixed(0)} m';
              c = pos.accuracy <= 10
                  ? Colors.green
                  : (pos.accuracy <= 25 ? Colors.orange : Colors.red);
            }
        }
        return GestureDetector(
          onTap: tap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black26)],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(recording ? Icons.fiber_manual_record : Icons.satellite_alt,
                  size: 16, color: recording ? Colors.red : c),
              const SizedBox(width: 6),
              Text(recording ? 'REKAM  $text' : text,
                  style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600)),
            ]),
          ),
        );
      },
    );
  }
}
