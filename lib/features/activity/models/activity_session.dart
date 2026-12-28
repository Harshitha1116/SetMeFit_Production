import 'activity_category.dart';

/// Strongly typed domain model representing a single activity tracking session
/// across any of the six [ActivityCategory] pillars.
class ActivitySession {
  final String? id;
  final String userId;
  final ActivityCategory category;
  final ActivitySessionStatus status;
  final ActivityTrackingSource source;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int durationSeconds;
  final String? subtype;
  final int? steps;
  final double? distanceKm;
  final int? caloriesKcal;
  final double? averageSpeedKmh;
  final List<Map<String, dynamic>>? routePoints;
  final Map<String, dynamic> metadata;

  const ActivitySession({
    this.id,
    required this.userId,
    required this.category,
    this.status = ActivitySessionStatus.idle,
    this.source = ActivityTrackingSource.manual,
    required this.startedAt,
    this.endedAt,
    this.durationSeconds = 0,
    this.subtype,
    this.steps,
    this.distanceKm,
    this.caloriesKcal,
    this.averageSpeedKmh,
    this.routePoints,
    this.metadata = const {},
  });

  double get durationMinutes => durationSeconds / 60.0;

  ActivitySession copyWith({
    String? id,
    String? userId,
    ActivityCategory? category,
    ActivitySessionStatus? status,
    ActivityTrackingSource? source,
    DateTime? startedAt,
    DateTime? endedAt,
    int? durationSeconds,
    String? subtype,
    int? steps,
    double? distanceKm,
    int? caloriesKcal,
    double? averageSpeedKmh,
    List<Map<String, dynamic>>? routePoints,
    Map<String, dynamic>? metadata,
  }) {
    return ActivitySession(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      category: category ?? this.category,
      status: status ?? this.status,
      source: source ?? this.source,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      subtype: subtype ?? this.subtype,
      steps: steps ?? this.steps,
      distanceKm: distanceKm ?? this.distanceKm,
      caloriesKcal: caloriesKcal ?? this.caloriesKcal,
      averageSpeedKmh: averageSpeedKmh ?? this.averageSpeedKmh,
      routePoints: routePoints ?? this.routePoints,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'user_id': userId,
      'category': category.key,
      'status': status.key,
      'source': source.key,
      'started_at': startedAt.toUtc().toIso8601String(),
      if (endedAt != null) 'ended_at': endedAt!.toUtc().toIso8601String(),
      'duration_seconds': durationSeconds,
      if (subtype != null) 'subtype': subtype,
      if (steps != null) 'steps': steps,
      if (distanceKm != null) 'distance_km': distanceKm,
      if (caloriesKcal != null) 'calories_kcal': caloriesKcal,
      if (averageSpeedKmh != null) 'average_speed_kmh': averageSpeedKmh,
      if (routePoints != null) 'route_points': routePoints,
      if (metadata.isNotEmpty) 'metadata': metadata,
    };
  }

  factory ActivitySession.fromJson(Map<String, dynamic> json) {
    final rawRoute = json['route_points'];
    List<Map<String, dynamic>>? parsedRoute;
    if (rawRoute is List) {
      parsedRoute = rawRoute
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final rawMeta = json['metadata'];
    final parsedMeta = rawMeta is Map
        ? Map<String, dynamic>.from(rawMeta)
        : <String, dynamic>{};

    return ActivitySession(
      id: json['id']?.toString(),
      userId: (json['user_id'] ?? '').toString(),
      category: ActivityCategory.fromKey(json['category']?.toString()),
      status: ActivitySessionStatus.fromKey(json['status']?.toString()),
      source: ActivityTrackingSource.fromKey(json['source']?.toString()),
      startedAt: DateTime.tryParse((json['started_at'] ?? '').toString()) ??
          DateTime.now(),
      endedAt: json['ended_at'] != null
          ? DateTime.tryParse(json['ended_at'].toString())
          : null,
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      subtype: json['subtype']?.toString(),
      steps: (json['steps'] as num?)?.toInt(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      caloriesKcal: (json['calories_kcal'] as num?)?.toInt(),
      averageSpeedKmh: (json['average_speed_kmh'] as num?)?.toDouble(),
      routePoints: parsedRoute,
      metadata: parsedMeta,
    );
  }
}
