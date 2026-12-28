import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setmefit/features/activity/data/activity_repository.dart';
import 'package:setmefit/features/activity/models/activity_category.dart';
import 'package:setmefit/features/activity/models/activity_session.dart';
import 'package:setmefit/features/activity/models/daily_activity_summary.dart';
import 'package:setmefit/features/activity/providers/activity_providers.dart';
import 'package:setmefit/services/health_field_mapper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// In-memory fake of [ActivityRepository] that mirrors the exact merge/upsert
/// and `recordCompletedSession` logic without touching Supabase or Health Connect.
class FakeActivityRepository extends ActivityRepository {
  final Map<String, Map<String, dynamic>> store = {};
  final String? fakeUserId;
  bool throwOnSave = false;
  int? fakeHealthConnectSteps;

  FakeActivityRepository({
    this.fakeUserId = 'user-1',
  }) : super(client: SupabaseClient('https://example.supabase.co', 'anon-key'));

  @override
  String? get currentUserId => fakeUserId;

  String _key(DateTime date) {
    final local = date.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Future<DailyActivitySummary?> fetchDaySummary(DateTime date) async {
    final row = store[_key(date)];
    if (row == null) return null;
    return DailyActivitySummary.fromActivityLogRow(row, fallbackDate: date);
  }

  @override
  Future<List<DailyActivitySummary?>> fetchMonthSummaries({
    required int year,
    required int month,
  }) async {
    final days = DateTime(year, month + 1, 0).day;
    final list = List<DailyActivitySummary?>.filled(days, null);
    for (int d = 1; d <= days; d++) {
      final dt = DateTime(year, month, d);
      final row = store[_key(dt)];
      if (row != null) {
        list[d - 1] = DailyActivitySummary.fromActivityLogRow(
          row,
          fallbackDate: dt,
        );
      }
    }
    return list;
  }

  @override
  Future<void> upsertActivityLog({
    required DateTime date,
    required Map<String, dynamic> payload,
    bool allowNullOverwrite = false,
  }) async {
    if (throwOnSave) throw Exception('Simulated network error');
    if (fakeUserId == null) throw StateError('Not authenticated');
    final sanitized = allowNullOverwrite
        ? Map<String, dynamic>.from(payload)
        : (Map<String, dynamic>.from(payload)..removeWhere((_, v) => v == null));
    if (sanitized.isEmpty) return;

    final k = _key(date);
    final existing = store[k];
    if (existing != null) {
      store[k] = {...existing, ...sanitized};
    } else {
      store[k] = {'id': 'log-$k', 'user_id': fakeUserId, 'date': k, ...sanitized};
    }
  }

  @override
  Future<List<DailyActivitySummary>> fetchRunJogHistory({
    int pageSize = 200,
    int maxPages = 50,
  }) async {
    if (throwOnSave) throw Exception('Simulated network error');
    if (fakeUserId == null) return const [];
    final allRows = store.values
        .where((r) => r['run_data'] != null || r['jog_data'] != null)
        .map((r) => DailyActivitySummary.fromActivityLogRow(r))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    // Simulate paginated slicing with maxPages cap
    final safePage = pageSize < 1 ? 200 : pageSize;
    final safeMax = maxPages < 1 ? 1 : maxPages;
    final int cap = safePage * safeMax;
    return allRows.take(cap).toList();
  }

  @override
  Future<int?> syncHealthConnectStepsForDate(DateTime date) async {
    if (fakeHealthConnectSteps != null && fakeHealthConnectSteps! > 0) {
      await upsertActivityLog(
        date: date,
        payload: {'steps': fakeHealthConnectSteps},
      );
    }
    return fakeHealthConnectSteps;
  }
}

void main() {
  final testDate = DateTime(2026, 12, 26);

  group('ActivityRepository merge & session recording', () {
    test('updating one category preserves existing category data', () async {
      final repo = FakeActivityRepository();
      await repo.upsertActivityLog(
        date: testDate,
        payload: {'steps': 2510, 'gym_min': 30},
      );
      await repo.upsertActivityLog(
        date: testDate,
        payload: {'yoga_min': 20},
      );

      final summary = await repo.fetchDaySummary(testDate);
      expect(summary?.steps, 2510);
      expect(summary?.gymMinutes, 30.0);
      expect(summary?.yogaMinutes, 20.0);
    });

    test('recordCompletedSession maps all 6 categories & stays compatible with HealthFieldMapper', () async {
      final repo = FakeActivityRepository();

      // 1. Walking (manual 1500, then HC 2510, then lower manual 800 should NOT overwrite 2510)
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.walking,
        source: ActivityTrackingSource.manual,
        startedAt: testDate,
        steps: 1500,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.walking,
        source: ActivityTrackingSource.healthConnect,
        startedAt: testDate,
        steps: 2510,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.walking,
        source: ActivityTrackingSource.manual,
        startedAt: testDate,
        steps: 800,
      ));

      // 2. Running & Jogging
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Outdoor Run',
        startedAt: testDate,
        durationSeconds: 1800,
        distanceKm: 5.0,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Morning Jog',
        startedAt: testDate,
        durationSeconds: 900,
      ));

      // 3. Workout & Gym
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.workoutGym,
        subtype: 'Squats',
        startedAt: testDate,
        durationSeconds: 2400,
      ));

      // 4. Yoga & Flexibility
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.yogaFlexibility,
        subtype: 'Basic Yoga',
        startedAt: testDate,
        durationSeconds: 1200,
      ));

      // 5. Cycling
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.cycling,
        startedAt: testDate,
        durationSeconds: 1500,
      ));

      // 6. Sports & Other
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.sportsOther,
        subtype: 'Football',
        startedAt: testDate,
        durationSeconds: 3600,
      ));

      final summary = await repo.fetchDaySummary(testDate);
      expect(summary, isNotNull);
      expect(summary!.steps, 2510); // Not double-counted!
      expect(summary.runMinutes, 30.0);
      expect(summary.jogMinutes, 15.0);
      expect(summary.gymMinutes, 40.0);
      expect(summary.yogaMinutes, 20.0);
      expect(summary.sportsMinutes, 60.0);
      expect(summary.cyclingMinutes, 25.0);
      expect(summary.rawRow['exercises_data']['cycling'], 25);

      // HealthFieldMapper compatibility check
      final mapped = HealthFieldMapper.mapActivityRow(summary.rawRow);
      expect(mapped.hasRecord, isTrue);
      expect(mapped.steps.value, 2510.0);
      expect(mapped.runMinutes.value, 30.0);
      expect(mapped.jogMinutes.value, 15.0);
      expect(mapped.gymMinutes.value, 40.0);
      expect(mapped.yogaMinutes.value, 20.0);
      expect(mapped.sportsMinutes.value, 60.0);
    });

    test('null values do not overwrite existing fields unless allowNullOverwrite is true', () async {
      final repo = FakeActivityRepository();
      await repo.upsertActivityLog(
        date: testDate,
        payload: {'steps': 4200, 'gym_min': 35},
      );

      // Explicit null without allowNullOverwrite must be ignored
      await repo.upsertActivityLog(
        date: testDate,
        payload: {'steps': null, 'yoga_min': 15},
      );
      var summary = await repo.fetchDaySummary(testDate);
      expect(summary?.steps, 4200);
      expect(summary?.gymMinutes, 35.0);
      expect(summary?.yogaMinutes, 15.0);

      // Explicit clear when allowNullOverwrite is true
      await repo.upsertActivityLog(
        date: testDate,
        payload: {'steps': null},
        allowNullOverwrite: true,
      );
      summary = await repo.fetchDaySummary(testDate);
      expect(summary?.steps, isNull);
      expect(summary?.gymMinutes, 35.0);
    });

    test('DailyActivitySummary supports cycling_min, cycling_data, and exercises_data fallback', () {
      final fromCol = DailyActivitySummary.fromActivityLogRow({
        'date': '2026-12-26',
        'cycling_min': 45,
      });
      expect(fromCol.cyclingMinutes, 45.0);

      final fromJson = DailyActivitySummary.fromActivityLogRow({
        'date': '2026-12-26',
        'cycling_data': {'minutes': 32},
      });
      expect(fromJson.cyclingMinutes, 32.0);

      final fromExercises = DailyActivitySummary.fromActivityLogRow({
        'date': '2026-12-26',
        'exercises_data': {'cycling': 28},
      });
      expect(fromExercises.cyclingMinutes, 28.0);
    });

    test('UTC timestamp near midnight resolves consistently to local calendar day', () async {
      final repo = FakeActivityRepository();
      final utcLate = DateTime.utc(2026, 12, 26, 23, 30);
      final localDate = utcLate.toLocal();

      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.workoutGym,
        startedAt: utcLate,
        durationSeconds: 1200,
      ));

      final fromUtc = await repo.fetchDaySummary(utcLate);
      final fromLocal = await repo.fetchDaySummary(
        DateTime(localDate.year, localDate.month, localDate.day),
      );
      expect(fromUtc?.gymMinutes, 20.0);
      expect(fromLocal?.gymMinutes, 20.0);
      expect(fromUtc?.date, fromLocal?.date);
    });

    test('short sessions (<30s) do not write zero-minute deltas while >=30s sessions do', () async {
      final repo = FakeActivityRepository();

      // 10s & 29s sessions should not create a 0-minute log entry
      final s10 = ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.workoutGym,
        status: ActivitySessionStatus.completed,
        startedAt: testDate,
        durationSeconds: 10,
      );
      final s29 = ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.yogaFlexibility,
        status: ActivitySessionStatus.completed,
        startedAt: testDate,
        durationSeconds: 29,
      );
      await repo.recordCompletedSession(s10);
      await repo.recordCompletedSession(s29);
      expect(s10.durationSeconds, 10);
      expect(s29.durationSeconds, 29);
      expect(await repo.fetchDaySummary(testDate), isNull);

      // 30s rounds to 1 min; 60s adds 1 min
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.workoutGym,
        status: ActivitySessionStatus.completed,
        startedAt: testDate,
        durationSeconds: 30,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.workoutGym,
        status: ActivitySessionStatus.completed,
        startedAt: testDate,
        durationSeconds: 60,
      ));

      final summary = await repo.fetchDaySummary(testDate);
      expect(summary?.gymMinutes, 2.0);
    });
  });

  group('ActiveSessionController with FakeActivityRepository', () {
    test('saves session, updates state, and captures errors safely', () async {
      final repo = FakeActivityRepository();
      final container = ProviderContainer(
        overrides: [
          activityRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(activeSessionControllerProvider.notifier);
      ctrl.startSession(
        category: ActivityCategory.workoutGym,
        subtype: 'Bench Press',
      );
      expect(
        container.read(activeSessionControllerProvider).session?.status,
        ActivitySessionStatus.active,
      );

      ctrl.pauseSession();
      expect(
        container.read(activeSessionControllerProvider).session?.status,
        ActivitySessionStatus.paused,
      );

      ctrl.resumeSession();
      ctrl.updateMetrics(durationSeconds: 1800);

      final ok = await ctrl.completeAndSaveSession();
      expect(ok, isTrue);
      expect(
        container.read(activeSessionControllerProvider).session?.status,
        ActivitySessionStatus.completed,
      );
      expect(
        container.read(activeSessionControllerProvider).errorMessage,
        isNull,
      );

      // Simulate repository error
      repo.throwOnSave = true;
      ctrl.startSession(category: ActivityCategory.yogaFlexibility);
      ctrl.updateMetrics(durationSeconds: 600);
      final failed = await ctrl.completeAndSaveSession();
      expect(failed, isFalse);
      expect(
        container.read(activeSessionControllerProvider).errorMessage,
        isNotNull,
      );
    });

    test('fetchRunJogHistory handles multi-month/year sorting, pagination cap, empty & error states', () async {
      final repo = FakeActivityRepository();

      // Empty history
      expect(await repo.fetchRunJogHistory(), isEmpty);

      // Multi-year / multi-month records (step-only row should be excluded)
      await repo.upsertActivityLog(
        date: DateTime(2025, 11, 30),
        payload: {'run_data': {'distance_km': 4.0, 'duration_seconds': 1500}},
      );
      await repo.upsertActivityLog(
        date: DateTime(2026, 1, 5),
        payload: {'jog_data': {'distance_km': 2.0, 'duration_seconds': 900}},
      );
      await repo.upsertActivityLog(
        date: DateTime(2026, 12, 2),
        payload: {'steps': 5000}, // No run_data or jog_data
      );
      await repo.upsertActivityLog(
        date: DateTime(2026, 12, 27),
        payload: {'run_data': {'distance_km': 6.5, 'duration_seconds': 2100}},
      );

      final history = await repo.fetchRunJogHistory(pageSize: 2, maxPages: 5);
      expect(history.length, 3);
      expect(history[0].date, DateTime(2026, 12, 27));
      expect(history[1].date, DateTime(2026, 1, 5));
      expect(history[2].date, DateTime(2025, 11, 30));

      // Pagination cap prevents infinite fetching
      final capped = await repo.fetchRunJogHistory(pageSize: 1, maxPages: 2);
      expect(capped.length, 2);

      // Error state propagates cleanly
      repo.throwOnSave = true;
      expect(() => repo.fetchRunJogHistory(), throwsException);
    });
  });
}
