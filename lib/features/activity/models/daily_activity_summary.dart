import 'package:setmefit/services/health_field_mapper.dart';
import 'activity_category.dart';

/// Strongly typed daily activity summary backed by `setmefit.activity_logs`.
/// Preserves nullable raw fields so missing data is never silently coerced to 0.
class DailyActivitySummary {
  final String? logId;
  final String? userId;
  final DateTime date;
  final int? steps;
  final double? runMinutes;
  final double? jogMinutes;
  final double? gymMinutes;
  final double? yogaMinutes;
  final double? sportsMinutes;
  final double? cyclingMinutes;
  final double? distanceKm;
  final int? caloriesBurned;
  final ActivityTrackingSource? stepSource;
  final Map<String, dynamic> rawRow;

  const DailyActivitySummary({
    this.logId,
    this.userId,
    required this.date,
    this.steps,
    this.runMinutes,
    this.jogMinutes,
    this.gymMinutes,
    this.yogaMinutes,
    this.sportsMinutes,
    this.cyclingMinutes,
    this.distanceKm,
    this.caloriesBurned,
    this.stepSource,
    this.rawRow = const {},
  });

  bool get hasAnyActivity =>
      (steps ?? 0) > 0 ||
      (runMinutes ?? 0) > 0 ||
      (jogMinutes ?? 0) > 0 ||
      (gymMinutes ?? 0) > 0 ||
      (yogaMinutes ?? 0) > 0 ||
      (sportsMinutes ?? 0) > 0 ||
      (cyclingMinutes ?? 0) > 0;

  double get totalActiveMinutes {
    final walkMin = (steps ?? 0) > 0 ? (steps! / 100.0) : 0.0;
    return walkMin +
        (runMinutes ?? 0) +
        (jogMinutes ?? 0) +
        (gymMinutes ?? 0) +
        (yogaMinutes ?? 0) +
        (sportsMinutes ?? 0) +
        (cyclingMinutes ?? 0);
  }

  double get estimatedDistanceKm {
    if (distanceKm != null) return distanceKm!;
    return (steps ?? 0) * 0.0008;
  }

  int get estimatedCaloriesKcal {
    if (caloriesBurned != null) return caloriesBurned!;
    return ((steps ?? 0) * 0.04 +
            (runMinutes ?? 0) * 10.0 +
            (jogMinutes ?? 0) * 8.0 +
            (gymMinutes ?? 0) * 6.0 +
            (yogaMinutes ?? 0) * 3.0 +
            (sportsMinutes ?? 0) * 8.0 +
            (cyclingMinutes ?? 0) * 7.0)
        .round();
  }

  factory DailyActivitySummary.fromActivityLogRow(
    Map<String, dynamic> row, {
    DateTime? fallbackDate,
  }) {
    final parsedDate = DateTime.tryParse((row['date'] ?? '').toString()) ??
        fallbackDate ??
        DateTime.now();

    final runReading = HealthFieldMapper.parseDurationMinutes(row['run_data']);
    final jogReading = HealthFieldMapper.parseDurationMinutes(row['jog_data']);
    final cyclingReading =
        HealthFieldMapper.parseDurationMinutes(row['cycling_data']);

    final rawSteps = HealthFieldMapper.parseNullableDouble(row['steps']);
    final rawGym = HealthFieldMapper.parseNullableDouble(row['gym_min']);
    final rawYoga = HealthFieldMapper.parseNullableDouble(row['yoga_min']);
    final rawSports = HealthFieldMapper.parseNullableDouble(row['sports_min']);
    final rawCyclingMin =
        HealthFieldMapper.parseNullableDouble(row['cycling_min']);
    final rawExercises = row['exercises_data'];
    final double? exercisesCyclingMin = rawExercises is Map
        ? HealthFieldMapper.parseNullableDouble(rawExercises['cycling'])
        : null;
    final rawDistance =
        HealthFieldMapper.parseNullableDouble(row['distance_km']);
    final rawCalories =
        HealthFieldMapper.parseNullableDouble(row['calories_burned']);

    return DailyActivitySummary(
      logId: row['id']?.toString(),
      userId: row['user_id']?.toString(),
      date: DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
      steps: rawSteps?.round(),
      runMinutes: runReading.isValid ? runReading.value : null,
      jogMinutes: jogReading.isValid ? jogReading.value : null,
      gymMinutes: rawGym,
      yogaMinutes: rawYoga,
      sportsMinutes: rawSports,
      cyclingMinutes: rawCyclingMin ??
          (cyclingReading.isValid ? cyclingReading.value : null) ??
          exercisesCyclingMin,
      distanceKm: rawDistance,
      caloriesBurned: rawCalories?.round(),
      stepSource: row['step_source'] != null
          ? ActivityTrackingSource.fromKey(row['step_source'].toString())
          : null,
      rawRow: Map<String, dynamic>.from(row),
    );
  }

  Map<String, dynamic> toJson() {
    final dateStr =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return {
      if (logId != null) 'id': logId,
      if (userId != null) 'user_id': userId,
      'date': dateStr,
      if (steps != null) 'steps': steps,
      if (runMinutes != null) 'run_minutes': runMinutes,
      if (jogMinutes != null) 'jog_minutes': jogMinutes,
      if (gymMinutes != null) 'gym_min': gymMinutes,
      if (yogaMinutes != null) 'yoga_min': yogaMinutes,
      if (sportsMinutes != null) 'sports_min': sportsMinutes,
      if (cyclingMinutes != null) 'cycling_min': cyclingMinutes,
      if (distanceKm != null) 'distance_km': distanceKm,
      if (caloriesBurned != null) 'calories_burned': caloriesBurned,
    };
  }
}
