import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:setmefit/services/health_connect_service.dart';
import 'package:setmefit/services/health_field_mapper.dart';
import '../models/activity_category.dart';
import '../models/activity_session.dart';
import '../models/daily_activity_summary.dart';

/// Centralized repository for SetMeFit's `setmefit.activity_logs` table
/// and [HealthConnectService] step synchronization.
///
/// Preserves existing `activity_logs` columns and merge/upsert semantics so
/// `health_score_engine.dart` and existing dashboards remain 100% compatible.
class ActivityRepository {
  final SupabaseClient _client;
  final HealthConnectService _healthConnect;

  ActivityRepository({
    SupabaseClient? client,
    HealthConnectService? healthConnect,
  })  : _client = client ?? Supabase.instance.client,
        _healthConnect = healthConnect ?? HealthConnectService.instance;

  String? get currentUserId => _client.auth.currentUser?.id;

  String _formatDate(DateTime date) =>
      DateFormat('yyyy-MM-dd').format(date.toLocal());

  /// Fetches all `setmefit.activity_logs` rows for the given [year] and [month].
  /// Returns a fixed-length list indexed by `day - 1` (`null` for days without logs).
  Future<List<DailyActivitySummary?>> fetchMonthSummaries({
    required int year,
    required int month,
  }) async {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final summaries = List<DailyActivitySummary?>.filled(daysInMonth, null);

    final userId = currentUserId;
    if (userId == null) return summaries;

    final firstDay = DateTime(year, month, 1);
    final lastDay = DateTime(year, month, daysInMonth);

    final response = await _client
        .schema('setmefit')
        .from('activity_logs')
        .select()
        .eq('user_id', userId)
        .gte('date', _formatDate(firstDay))
        .lte('date', _formatDate(lastDay))
        .order('date', ascending: true);

    for (final raw in (response as List)) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final parsed = DateTime.tryParse((row['date'] ?? '').toString());
      if (parsed != null && parsed.year == year && parsed.month == month) {
        summaries[parsed.day - 1] = DailyActivitySummary.fromActivityLogRow(
          row,
          fallbackDate: parsed,
        );
      }
    }

    return summaries;
  }

  /// Fetches a single day's `setmefit.activity_logs` summary for [date].
  Future<DailyActivitySummary?> fetchDaySummary(DateTime date) async {
    final userId = currentUserId;
    if (userId == null) return null;

    final row = await _client
        .schema('setmefit')
        .from('activity_logs')
        .select()
        .eq('user_id', userId)
        .eq('date', _formatDate(date))
        .maybeSingle();

    if (row == null) return null;
    return DailyActivitySummary.fromActivityLogRow(
      Map<String, dynamic>.from(row),
      fallbackDate: date,
    );
  }

  /// Read-only paginated fetch of all historical daily Running & Jogging records
  /// for the authenticated user across all months and years, ordered newest first.
  ///
  /// Uses [maxPages] as a hard loop cap to prevent infinite pagination.
  Future<List<DailyActivitySummary>> fetchRunJogHistory({
    int pageSize = 200,
    int maxPages = 50,
  }) async {
    final userId = currentUserId;
    if (userId == null) return const [];

    final int safePageSize = pageSize < 1 ? 200 : pageSize;
    final int safeMaxPages = maxPages < 1 ? 1 : maxPages;
    final List<DailyActivitySummary> results = [];

    for (int page = 0; page < safeMaxPages; page++) {
      final int from = page * safePageSize;
      final int to = from + safePageSize - 1;

      final response = await _client
          .schema('setmefit')
          .from('activity_logs')
          .select('id, user_id, date, run_data, jog_data')
          .eq('user_id', userId)
          .order('date', ascending: false)
          .range(from, to);

      final rows = response as List;
      if (rows.isEmpty) break;

      for (final raw in rows) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        if (row['run_data'] == null && row['jog_data'] == null) continue;
        final parsed = DateTime.tryParse((row['date'] ?? '').toString());
        if (parsed == null) continue;
        results.add(
          DailyActivitySummary.fromActivityLogRow(
            row,
            fallbackDate: parsed,
          ),
        );
      }

      if (rows.length < safePageSize) break;
    }

    results.sort((a, b) => b.date.compareTo(a.date));
    return results;
  }

  /// Preserves existing `_upsertActivityLog` semantics:
  /// updates only the provided keys if a row exists for (userId, date),
  /// otherwise inserts a new row.
  ///
  /// By default (`allowNullOverwrite == false`), explicit `null` values in
  /// [payload] are stripped so missing fields never overwrite existing data.
  Future<void> upsertActivityLog({
    required DateTime date,
    required Map<String, dynamic> payload,
    bool allowNullOverwrite = false,
  }) async {
    final userId = currentUserId;
    if (userId == null) {
      throw StateError('User must be authenticated to save activity logs.');
    }
    final sanitized = allowNullOverwrite
        ? Map<String, dynamic>.from(payload)
        : (Map<String, dynamic>.from(payload)..removeWhere((_, v) => v == null));
    if (sanitized.isEmpty) return;

    final dateStr = _formatDate(date);
    final existing = await _client
        .schema('setmefit')
        .from('activity_logs')
        .select('id')
        .eq('user_id', userId)
        .eq('date', dateStr)
        .maybeSingle();

    if (existing != null) {
      await _client
          .schema('setmefit')
          .from('activity_logs')
          .update(sanitized)
          .eq('id', existing['id']);
    } else {
      await _client.schema('setmefit').from('activity_logs').insert({
        'user_id': userId,
        'date': dateStr,
        ...sanitized,
      });
    }
  }

  /// Syncs aggregated steps from [HealthConnectService] for [date] and persists
  /// them into `setmefit.activity_logs` without adding on top of existing steps.
  /// Returns `null` if unavailable, unauthorized, or no step records exist.
  Future<int?> syncHealthConnectStepsForDate(DateTime date) async {
    final sdkStatus = await _healthConnect.checkAvailability();
    if (sdkStatus != HealthConnectSdkStatus.sdkAvailable) {
      return null;
    }
    final permissions = await _healthConnect.checkPermissions();
    if (!permissions.canRead) {
      return null;
    }

    final steps = await _healthConnect.getStepsForDate(date);
    if (steps != null && steps > 0 && currentUserId != null) {
      await upsertActivityLog(date: date, payload: {'steps': steps});
    }
    return steps;
  }

  /// Persists a completed [ActivitySession] into the existing `setmefit.activity_logs`
  /// columns so the Health Score engine and dashboards reflect the session immediately.
  ///
  /// Does not assume `setmefit.activity_sessions` exists yet.
  Future<void> recordCompletedSession(ActivitySession session) async {
    final localStart = session.startedAt.toLocal();
    final existing = await fetchDaySummary(localStart);
    final raw = existing?.rawRow ?? <String, dynamic>{};
    final int addMins = (session.durationSeconds / 60.0).round();
    final payload = <String, dynamic>{};

    switch (session.category) {
      case ActivityCategory.walking:
        // Avoid double-counting Health Connect daily totals; only write steps
        // when explicitly provided by a manual/non-HC session and higher than existing.
        if (session.steps != null && session.steps! > 0) {
          final currentSteps = existing?.steps ?? 0;
          if (session.source == ActivityTrackingSource.healthConnect) {
            payload['steps'] = session.steps!;
          } else if (session.steps! > currentSteps) {
            payload['steps'] = session.steps!;
          }
        }
        break;
      case ActivityCategory.runningJogging:
        final hasDistance = (session.distanceKm ?? 0.0) > 0.0;
        if (session.durationSeconds <= 0 && !hasDistance) break;
        final isJog = (session.subtype ?? '').toLowerCase().contains('jog');
        final col = isJog ? 'jog_data' : 'run_data';
        final existingMap = raw[col] is Map
            ? Map<String, dynamic>.from(raw[col] as Map)
            : <String, dynamic>{};
        final prevSeconds =
            (existingMap['duration_seconds'] as num?)?.toInt() ??
                (((isJog ? existing?.jogMinutes : existing?.runMinutes) ?? 0.0) *
                        60)
                    .round();
        final totalSeconds = prevSeconds + session.durationSeconds;
        final totalMins = totalSeconds ~/ 60;
        final remSecs = totalSeconds % 60;
        existingMap['duration_seconds'] = totalSeconds;
        existingMap['time'] =
            '${totalMins.toString().padLeft(2, '0')}:${remSecs.toString().padLeft(2, '0')}';
        existingMap['minutes'] =
            double.parse((totalSeconds / 60.0).toStringAsFixed(2));
        if (session.metadata['pace'] != null) {
          existingMap['pace'] = session.metadata['pace'].toString();
        }
        if (hasDistance) {
          final prevDist =
              HealthFieldMapper.parseNullableDouble(existingMap['distance_km']) ??
                  0.0;
          existingMap['distance_km'] =
              double.parse((prevDist + session.distanceKm!).toStringAsFixed(2));
        }
        existingMap['recorded_at'] = DateTime.now().toUtc().toIso8601String();
        payload[col] = existingMap;
        break;
      case ActivityCategory.workoutGym:
        if (addMins <= 0) break;
        final prevGym = (existing?.gymMinutes ?? 0.0).round();
        payload['gym_min'] = prevGym + addMins;
        if (session.subtype != null && session.subtype!.isNotEmpty) {
          final gymMap = raw['gym_data'] is Map
              ? Map<String, dynamic>.from(raw['gym_data'] as Map)
              : <String, dynamic>{};
          final key = session.subtype!.toLowerCase().replaceAll(' ', '_');
          gymMap[key] = ((gymMap[key] as num?)?.toInt() ?? 0) + addMins;
          payload['gym_data'] = gymMap;
        }
        break;
      case ActivityCategory.yogaFlexibility:
        if (addMins <= 0) break;
        final prevYoga = (existing?.yogaMinutes ?? 0.0).round();
        payload['yoga_min'] = prevYoga + addMins;
        if (session.subtype != null && session.subtype!.isNotEmpty) {
          final yogaMap = raw['yoga_data'] is Map
              ? Map<String, dynamic>.from(raw['yoga_data'] as Map)
              : <String, dynamic>{};
          final key = session.subtype!.toLowerCase().replaceAll(' ', '_');
          yogaMap[key] = ((yogaMap[key] as num?)?.toInt() ?? 0) + addMins;
          payload['yoga_data'] = yogaMap;
        }
        break;
      case ActivityCategory.cycling:
        if (addMins <= 0) break;
        final exMap = raw['exercises_data'] is Map
            ? Map<String, dynamic>.from(raw['exercises_data'] as Map)
            : <String, dynamic>{};
        exMap['cycling'] = ((exMap['cycling'] as num?)?.toInt() ?? 0) + addMins;
        payload['exercises_data'] = exMap;
        break;
      case ActivityCategory.sportsOther:
        if (addMins <= 0) break;
        final prevSports = (existing?.sportsMinutes ?? 0.0).round();
        payload['sports_min'] = prevSports + addMins;
        if (session.subtype != null && session.subtype!.isNotEmpty) {
          final sportsMap = raw['sports_data'] is Map
              ? Map<String, dynamic>.from(raw['sports_data'] as Map)
              : <String, dynamic>{};
          final key = session.subtype!.toLowerCase().replaceAll(' ', '_');
          sportsMap[key] = ((sportsMap[key] as num?)?.toInt() ?? 0) + addMins;
          payload['sports_data'] = sportsMap;
        }
        break;
    }

    if (payload.isNotEmpty) {
      await upsertActivityLog(date: localStart, payload: payload);
    } else {
      debugPrint(
        '[ActivityRepository] No activity_logs delta generated for ${session.category.key}',
      );
    }
  }
}
