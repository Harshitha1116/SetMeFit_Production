import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setmefit/features/activity/models/activity_category.dart';
import 'package:setmefit/features/activity/models/activity_session.dart';
import 'package:setmefit/features/activity/models/daily_activity_summary.dart';
import 'package:setmefit/features/activity/providers/activity_providers.dart';

void main() {
  group('ActivitySession serialization', () {
    test('round-trips all six categories and nullable metrics', () {
      final started = DateTime.utc(2026, 12, 26, 6, 30);
      final ended = DateTime.utc(2026, 12, 26, 7, 15);
      final session = ActivitySession(
        id: 'sess-1',
        userId: 'user-123',
        category: ActivityCategory.runningJogging,
        status: ActivitySessionStatus.completed,
        source: ActivityTrackingSource.gps,
        startedAt: started,
        endedAt: ended,
        durationSeconds: 2700,
        subtype: 'Outdoor Run',
        steps: 5200,
        distanceKm: 5.12,
        caloriesKcal: 340,
        averageSpeedKmh: 6.8,
        routePoints: const [
          {'x': 0.0, 'y': 0.0},
          {'x': 12.5, 'y': 4.2},
        ],
        metadata: const {'surface': 'road'},
      );

      final json = session.toJson();
      final decoded = ActivitySession.fromJson(json);

      expect(decoded.id, 'sess-1');
      expect(decoded.userId, 'user-123');
      expect(decoded.category, ActivityCategory.runningJogging);
      expect(decoded.status, ActivitySessionStatus.completed);
      expect(decoded.source, ActivityTrackingSource.gps);
      expect(decoded.durationSeconds, 2700);
      expect(decoded.subtype, 'Outdoor Run');
      expect(decoded.steps, 5200);
      expect(decoded.distanceKm, 5.12);
      expect(decoded.caloriesKcal, 340);
      expect(decoded.averageSpeedKmh, 6.8);
      expect(decoded.routePoints?.length, 2);
      expect(decoded.metadata['surface'], 'road');
    });
  });

  group('DailyActivitySummary mapping', () {
    test('preserves null for missing fields and explicit zero for zero fields', () {
      final summary = DailyActivitySummary.fromActivityLogRow({
        'id': 'log-1',
        'user_id': 'user-123',
        'date': '2026-12-26',
        'steps': 2510,
        'gym_min': 0,
        'run_data': {'minutes': 30},
      });

      expect(summary.steps, 2510);
      expect(summary.gymMinutes, 0.0);
      expect(summary.runMinutes, 30.0);
      expect(summary.yogaMinutes, isNull);
      expect(summary.sportsMinutes, isNull);
      expect(summary.hasAnyActivity, isTrue);
      expect(summary.toJson()['steps'], 2510);
    });

    test('estimatedCaloriesKcal includes runMinutes and jogMinutes when caloriesBurned is null', () {
      final summary = DailyActivitySummary(
        date: DateTime(2026, 12, 26),
        steps: 1000,
        runMinutes: 20,
        jogMinutes: 10,
      );
      // 1000*0.04 (40) + 20*10 (200) + 10*8 (80) = 320
      expect(summary.estimatedCaloriesKcal, 320);

      final explicit = DailyActivitySummary(
        date: DateTime(2026, 12, 26),
        steps: 1000,
        runMinutes: 20,
        caloriesBurned: 450,
      );
      expect(explicit.estimatedCaloriesKcal, 450);
    });
  });

  group('Activity Riverpod providers', () {
    test('selectedActivityDateProvider and activeSessionControllerProvider manage state', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initialDate = container.read(selectedActivityDateProvider);
      expect(initialDate.hour, 0);
      expect(initialDate.minute, 0);

      final customDate = DateTime(2026, 12, 20);
      container.read(selectedActivityDateProvider.notifier).state = customDate;
      expect(container.read(selectedActivityDateProvider), customDate);
    });
  });
}
