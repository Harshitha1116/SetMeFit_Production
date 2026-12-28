import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../data/location_service.dart';
import '../domain/workout_point.dart';

enum GpsTrackingStatus {
  ready,
  acquiring,
  tracking,
  paused,
  completed,
  error,
}

@immutable
class WorkoutTrackingState {
  final GpsTrackingStatus status;
  final List<WorkoutPoint> points;
  final double distanceKm;
  final double? currentPaceSecPerKm;
  final double? lastAccuracyMeters;
  final String? errorMessage;

  const WorkoutTrackingState({
    this.status = GpsTrackingStatus.ready,
    this.points = const [],
    this.distanceKm = 0.0,
    this.currentPaceSecPerKm,
    this.lastAccuracyMeters,
    this.errorMessage,
  });

  WorkoutTrackingState copyWith({
    GpsTrackingStatus? status,
    List<WorkoutPoint>? points,
    double? distanceKm,
    double? currentPaceSecPerKm,
    bool clearCurrentPace = false,
    double? lastAccuracyMeters,
    String? errorMessage,
    bool clearError = false,
  }) {
    return WorkoutTrackingState(
      status: status ?? this.status,
      points: points ?? this.points,
      distanceKm: distanceKm ?? this.distanceKm,
      currentPaceSecPerKm: clearCurrentPace
          ? null
          : (currentPaceSecPerKm ?? this.currentPaceSecPerKm),
      lastAccuracyMeters: lastAccuracyMeters ?? this.lastAccuracyMeters,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final workoutTrackingProvider =
    StateNotifierProvider<WorkoutTrackingNotifier, WorkoutTrackingState>(
  (ref) => WorkoutTrackingNotifier(),
);

class WorkoutTrackingNotifier extends StateNotifier<WorkoutTrackingState> {
  static const double maxAcceptableAccuracyMeters = 35.0;
  static const double maxRealisticSpeedMps = 12.0; // ~43.2 km/h

  final LocationService _locationService;
  StreamSubscription<Position>? _positionSub;
  double? _startLat;
  double? _startLng;
  double? _lastLat;
  double? _lastLng;
  DateTime? _lastTimestamp;
  bool _skipNextDistanceSegment = false;
  final List<({DateTime time, double meters})> _recentSegments = [];

  WorkoutTrackingNotifier({LocationService? locationService})
      : _locationService = locationService ?? LocationService(),
        super(const WorkoutTrackingState());

  Future<bool> start({bool isIndoor = false}) async {
    await _cancelSubscription();
    _startLat = null;
    _startLng = null;
    _lastLat = null;
    _lastLng = null;
    _lastTimestamp = null;
    _skipNextDistanceSegment = false;
    _recentSegments.clear();

    if (isIndoor) {
      state = const WorkoutTrackingState(
        status: GpsTrackingStatus.tracking,
        points: [],
        distanceKm: 0.0,
      );
      return true;
    }

    state = const WorkoutTrackingState(
      status: GpsTrackingStatus.acquiring,
      points: [],
      distanceKm: 0.0,
    );

    final perm = await _locationService.checkAndRequestPermission();
    if (!perm.granted) {
      state = state.copyWith(
        status: GpsTrackingStatus.error,
        errorMessage: perm.errorMessage ?? 'GPS permission unavailable.',
      );
      return false;
    }

    _positionSub = _locationService.getPositionStream().listen(
      (pos) => onPosition(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        timestamp: pos.timestamp,
      ),
      onError: (Object err) {
        state = state.copyWith(
          status: GpsTrackingStatus.error,
          errorMessage: 'GPS error: $err',
        );
      },
    );
    return true;
  }

  /// Processes a GPS coordinate with accuracy and speed-jump filtering.
  /// Exposed for deterministic unit testing without a live GPS sensor.
  void onPosition({
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    DateTime? timestamp,
  }) {
    if (state.status != GpsTrackingStatus.acquiring &&
        state.status != GpsTrackingStatus.tracking) {
      return;
    }

    if (accuracyMeters < 0 || accuracyMeters > maxAcceptableAccuracyMeters) {
      state = state.copyWith(lastAccuracyMeters: accuracyMeters);
      return;
    }

    final now = timestamp ?? DateTime.now();

    if (_startLat == null || _startLng == null) {
      _startLat = latitude;
      _startLng = longitude;
      _lastLat = latitude;
      _lastLng = longitude;
      _lastTimestamp = now;
      state = state.copyWith(
        status: GpsTrackingStatus.tracking,
        lastAccuracyMeters: accuracyMeters,
        clearError: true,
        points: [WorkoutPoint(x: 0.0, y: 0.0, time: now)],
      );
      return;
    }

    final dx = _locationService.distanceBetweenMeters(
          _startLat!,
          _startLng!,
          _startLat!,
          longitude,
        ) *
        (longitude >= _startLng! ? 1.0 : -1.0);
    final dy = _locationService.distanceBetweenMeters(
          _startLat!,
          _startLng!,
          latitude,
          _startLng!,
        ) *
        (latitude >= _startLat! ? 1.0 : -1.0);

    if (_skipNextDistanceSegment) {
      _skipNextDistanceSegment = false;
      _lastLat = latitude;
      _lastLng = longitude;
      _lastTimestamp = now;
      state = state.copyWith(
        status: GpsTrackingStatus.tracking,
        lastAccuracyMeters: accuracyMeters,
        clearError: true,
        points: [
          ...state.points,
          WorkoutPoint(x: dx, y: dy, time: now, isBreak: true),
        ],
      );
      return;
    }

    final segmentMeters = _locationService.distanceBetweenMeters(
      _lastLat!,
      _lastLng!,
      latitude,
      longitude,
    );

    final dtSeconds = _lastTimestamp != null
        ? now.difference(_lastTimestamp!).inMilliseconds / 1000.0
        : 0.0;

    if (dtSeconds > 0 && (segmentMeters / dtSeconds) > maxRealisticSpeedMps) {
      // Reject unrealistic GPS jump
      return;
    }

    // Ignore micro-jitter below 2 meters
    if (segmentMeters < 2.0) {
      return;
    }

    _lastLat = latitude;
    _lastLng = longitude;
    _lastTimestamp = now;

    // Rolling 30-second window for genuine Current Pace (separate from Average Pace)
    _recentSegments.add((time: now, meters: segmentMeters));
    final cutoff = now.subtract(const Duration(seconds: 30));
    _recentSegments.removeWhere((s) => s.time.isBefore(cutoff));
    double? rollingPaceSecPerKm;
    if (_recentSegments.isNotEmpty) {
      final windowMeters =
          _recentSegments.fold<double>(0.0, (sum, s) => sum + s.meters);
      final windowSecs = _recentSegments.length > 1
          ? now.difference(_recentSegments.first.time).inMilliseconds / 1000.0
          : dtSeconds;
      if (windowMeters >= 5.0 && windowSecs > 0.5) {
        rollingPaceSecPerKm = windowSecs / (windowMeters / 1000.0);
      }
    }

    state = state.copyWith(
      status: GpsTrackingStatus.tracking,
      distanceKm: state.distanceKm + (segmentMeters / 1000.0),
      currentPaceSecPerKm: rollingPaceSecPerKm,
      clearCurrentPace: rollingPaceSecPerKm == null,
      lastAccuracyMeters: accuracyMeters,
      clearError: true,
      points: [
        ...state.points,
        WorkoutPoint(x: dx, y: dy, time: now),
      ],
    );
  }

  void setManualDistanceKm(double km) {
    if (km < 0 || km.isNaN || km.isInfinite) return;
    state = state.copyWith(distanceKm: km);
  }

  void pause() {
    if (state.status == GpsTrackingStatus.tracking ||
        state.status == GpsTrackingStatus.acquiring) {
      _recentSegments.clear();
      state = state.copyWith(
        status: GpsTrackingStatus.paused,
        clearCurrentPace: true,
      );
    }
  }

  void resume() {
    if (state.status == GpsTrackingStatus.paused) {
      // Re-anchor GPS baseline on resume so paused movement is never added
      // to distance or connected with a straight route line.
      _skipNextDistanceSegment = true;
      _lastTimestamp = DateTime.now();
      state = state.copyWith(status: GpsTrackingStatus.tracking);
    }
  }

  Future<void> finish() async {
    await _cancelSubscription();
    state = state.copyWith(status: GpsTrackingStatus.completed);
  }

  Future<void> reset() async {
    await _cancelSubscription();
    _startLat = null;
    _startLng = null;
    _lastLat = null;
    _lastLng = null;
    _lastTimestamp = null;
    state = const WorkoutTrackingState();
  }

  Future<void> _cancelSubscription() async {
    await _positionSub?.cancel();
    _positionSub = null;
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    super.dispose();
  }
}

/// Legacy compatibility provider retained for any existing consumers.
final workoutProvider =
    StateNotifierProvider<WorkoutController, List<WorkoutPoint>>(
  (ref) => WorkoutController(),
);

class WorkoutController extends StateNotifier<List<WorkoutPoint>> {
  WorkoutController() : super([]);

  final _locationService = LocationService();
  StreamSubscription<Position>? _sub;
  double? _lastLat;
  double? _lastLng;
  double _distanceKm = 0.0;

  void start() {
    _sub?.cancel();
    state = [];
    _lastLat = null;
    _lastLng = null;
    _distanceKm = 0.0;

    _sub = _locationService.getPositionStream().listen((pos) {
      if (_lastLat != null && _lastLng != null) {
        final meters = _locationService.distanceBetweenMeters(
          _lastLat!,
          _lastLng!,
          pos.latitude,
          pos.longitude,
        );
        _distanceKm += meters / 1000.0;
      }
      _lastLat = pos.latitude;
      _lastLng = pos.longitude;
      state = [
        ...state,
        WorkoutPoint(x: pos.longitude, y: pos.latitude, time: DateTime.now()),
      ];
    });
  }

  double get distance => _distanceKm;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
