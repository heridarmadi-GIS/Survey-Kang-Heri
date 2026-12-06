import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/util.dart';

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings I = AppSettings._();

  late SharedPreferences _p;

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  String get surveyor => _p.getString('surveyor') ?? '';
  set surveyor(String v) {
    _p.setString('surveyor', v.trim());
    notifyListeners();
  }

  String get idPrefix => idPrefixFrom(surveyor);

  bool get useUtm => _p.getBool('useUtm') ?? false;
  set useUtm(bool v) {
    _p.setBool('useUtm', v);
    notifyListeners();
  }

  String get basemapId => _p.getString('basemap') ?? 'osm';
  set basemapId(String v) {
    _p.setString('basemap', v);
    notifyListeners();
  }

  /// Jarak minimum antar vertex saat merekam jejak GPS (meter).
  double get trackMinDist => _p.getDouble('trackMinDist') ?? 3;
  set trackMinDist(double v) {
    _p.setDouble('trackMinDist', v);
    notifyListeners();
  }

  /// Akurasi GPS terburuk yang masih diterima saat merekam jejak (meter).
  double get trackMaxAcc => _p.getDouble('trackMaxAcc') ?? 30;
  set trackMaxAcc(double v) {
    _p.setDouble('trackMaxAcc', v);
    notifyListeners();
  }

  int? get activeProject => _p.getInt('activeProject');
  set activeProject(int? v) {
    if (v == null) {
      _p.remove('activeProject');
    } else {
      _p.setInt('activeProject', v);
    }
    notifyListeners();
  }

  bool get showLabels => _p.getBool('showLabels') ?? true;
  set showLabels(bool v) {
    _p.setBool('showLabels', v);
    notifyListeners();
  }

  /// Nama file MBTiles yang ditampilkan di peta.
  List<String> get activeMbtiles => _p.getStringList('activeMbtiles') ?? [];
  set activeMbtiles(List<String> v) {
    _p.setStringList('activeMbtiles', v);
    notifyListeners();
  }

  double? get lastLat => _p.getDouble('lastLat');
  double? get lastLon => _p.getDouble('lastLon');
  double? get lastZoom => _p.getDouble('lastZoom');
  void saveView(double lat, double lon, double zoom) {
    _p.setDouble('lastLat', lat);
    _p.setDouble('lastLon', lon);
    _p.setDouble('lastZoom', zoom);
  }
}
