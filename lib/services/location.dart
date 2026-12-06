import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

enum GpsState { unknown, serviceOff, denied, deniedForever, ok }

class LocationService extends ChangeNotifier {
  LocationService._();
  static final LocationService I = LocationService._();

  Position? last;
  GpsState state = GpsState.unknown;
  StreamSubscription<Position>? _sub;
  bool _background = false;
  final _controller = StreamController<Position>.broadcast();

  Stream<Position> get positions => _controller.stream;

  LatLng? get latLng => last == null ? null : LatLng(last!.latitude, last!.longitude);

  /// Posisi dianggap segar jika umurnya kurang dari [maxAge].
  Position? fresh([Duration maxAge = const Duration(seconds: 30)]) {
    final l = last;
    if (l == null) return null;
    if (DateTime.now().difference(l.timestamp) > maxAge) return null;
    return l;
  }

  Future<GpsState> ensure() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      state = GpsState.serviceOff;
      notifyListeners();
      return state;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.deniedForever) {
      state = GpsState.deniedForever;
    } else if (perm == LocationPermission.denied) {
      state = GpsState.denied;
    } else {
      state = GpsState.ok;
    }
    notifyListeners();
    if (state == GpsState.ok && _sub == null) _listen();
    return state;
  }

  void _listen() {
    _sub?.cancel();
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0,
      intervalDuration: const Duration(seconds: 1),
      foregroundNotificationConfig: _background
          ? const ForegroundNotificationConfig(
              notificationTitle: 'Survey Kang Heri',
              notificationText: 'Merekam jejak GPS...',
              enableWakeLock: true,
              setOngoing: true,
            )
          : null,
    );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        last = pos;
        _controller.add(pos);
        notifyListeners();
      },
      onError: (_) {
        _sub = null;
      },
    );
  }

  /// Mode latar belakang dipakai saat merekam jejak agar GPS tetap
  /// berjalan walau layar mati.
  Future<void> setBackground(bool on) async {
    if (_background == on) return;
    _background = on;
    if (state == GpsState.ok) _listen();
  }

  Future<void> openSettings() async {
    if (state == GpsState.serviceOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }
}
