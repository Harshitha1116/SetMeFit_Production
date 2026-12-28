import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setmefit/features/activity/data/activity_repository.dart';
import 'package:setmefit/features/activity/models/activity_category.dart';
import 'package:setmefit/features/activity/models/activity_session.dart';
import 'package:setmefit/features/activity/models/daily_activity_summary.dart';
import 'package:setmefit/features/activity/providers/activity_providers.dart';
import 'package:setmefit/features/workout/data/location_service.dart';
import 'package:setmefit/features/workout/presentation/workout_screen.dart';
import 'package:setmefit/features/workout/state/workout_controller.dart';
import 'package:setmefit/pages/health_activity_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationPermissionResult> checkAndRequestPermission() async {
    return const LocationPermissionResult(granted: true);
  }

  @override
  double distanceBetweenMeters(
    double startLatitude,
    double startLongitude,
    double endLatitude,
    double endLongitude,
  ) {
    final dLat = (endLatitude - startLatitude) * 111100.0;
    final dLng = (endLongitude - startLongitude) * 111100.0;
    return (dLat.abs() + dLng.abs());
  }
}

class _FakeWorkoutActivityRepo extends ActivityRepository {
  final Map<String, Map<String, dynamic>> store = {};
  int saveCalls = 0;

  _FakeWorkoutActivityRepo()
      : super(
          client: SupabaseClient(
            'https://example.supabase.co',
            'anon-key',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
        );

  @override
  String? get currentUserId => 'user-1';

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
  Future<void> upsertActivityLog({
    required DateTime date,
    required Map<String, dynamic> payload,
    bool allowNullOverwrite = false,
  }) async {
    saveCalls++;
    final k = _key(date);
    final existing = store[k];
    if (existing != null) {
      store[k] = {...existing, ...payload};
    } else {
      store[k] = {'id': 'log-$k', 'user_id': 'user-1', 'date': k, ...payload};
    }
  }
}

void main() {
  group('WorkoutTrackingNotifier GPS filtering & pause/resume', () {
    test('filters inaccurate readings, rejects unrealistic jumps, and pauses cleanly', () async {
      final notifier = WorkoutTrackingNotifier(
        locationService: _FakeLocationService(),
      );
      await notifier.start(isIndoor: true);

      final t0 = DateTime(2026, 12, 26, 8, 0, 0);
      notifier.onPosition(
        latitude: 12.9000,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0,
      );
      expect(notifier.state.points.length, 1);

      // Inaccurate reading (>35m) must be ignored
      notifier.onPosition(
        latitude: 12.9050,
        longitude: 77.6000,
        accuracyMeters: 80.0,
        timestamp: t0.add(const Duration(seconds: 10)),
      );
      expect(notifier.state.distanceKm, 0.0);

      // Unrealistic jump (0.01 deg = ~1111m in 1s = 1111 m/s > 12 m/s) must be rejected
      notifier.onPosition(
        latitude: 12.9100,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0.add(const Duration(seconds: 1)),
      );
      expect(notifier.state.distanceKm, 0.0);

      // Realistic run (~111m in 30s = 3.7 m/s) must be accepted
      notifier.onPosition(
        latitude: 12.9010,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0.add(const Duration(seconds: 30)),
      );
      expect(notifier.state.distanceKm, closeTo(0.1111, 0.001));
      expect(notifier.state.points.length, 2);

      // While paused, incoming coordinates must be ignored
      notifier.pause();
      expect(notifier.state.status, GpsTrackingStatus.paused);
      notifier.onPosition(
        latitude: 12.9020,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0.add(const Duration(seconds: 60)),
      );
      expect(notifier.state.distanceKm, closeTo(0.1111, 0.001));
      expect(notifier.state.points.length, 2);

      // Resume after moving while paused: first fix re-anchors baseline with isBreak=true
      // without adding paused displacement to distanceKm.
      notifier.resume();
      expect(notifier.state.status, GpsTrackingStatus.tracking);
      notifier.onPosition(
        latitude: 12.9030,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0.add(const Duration(seconds: 120)),
      );
      expect(notifier.state.distanceKm, closeTo(0.1111, 0.001));
      expect(notifier.state.points.length, 3);
      expect(notifier.state.points.last.isBreak, isTrue);

      // Subsequent movement after resume accumulates normally and computes rolling Current Pace
      notifier.onPosition(
        latitude: 12.9040,
        longitude: 77.6000,
        accuracyMeters: 5.0,
        timestamp: t0.add(const Duration(seconds: 150)),
      );
      expect(notifier.state.distanceKm, closeTo(0.2222, 0.001));
      expect(notifier.state.points.last.isBreak, isFalse);
      // 111.1m in 30s -> ~270 sec/km (distinct from total session average pace)
      expect(notifier.state.currentPaceSecPerKm, closeTo(270.0, 5.0));

      await notifier.finish();
      expect(notifier.state.status, GpsTrackingStatus.completed);
    });
  });

  group('WorkoutScreen controls & single-save integration', () {
    testWidgets('supports START -> PAUSE -> RESUME -> FINISH -> SAVE without duplicate writes', (tester) async {
      final repo = _FakeWorkoutActivityRepo();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: WorkoutScreen(activityType: 'jog_data', isIndoor: true),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Jogging'), findsOneWidget);
      expect(find.text('--:-- /km'), findsNWidgets(2));
      expect(find.text('START'), findsOneWidget);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(find.text('PAUSE'), findsOneWidget);
      expect(find.text('FINISH'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '2.5');
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('2.50'), findsOneWidget);

      await tester.tap(find.text('PAUSE'));
      await tester.pump();
      expect(find.text('RESUME'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('00:02'), findsOneWidget);

      await tester.tap(find.text('RESUME'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('00:03'), findsOneWidget);

      // Finish shows Summary + SAVE
      await tester.tap(find.text('FINISH'));
      await tester.pump();
      expect(find.text('Jogging Summary'), findsOneWidget);
      expect(find.text('SAVE'), findsOneWidget);

      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      expect(repo.saveCalls, 1);
      final summary = await repo.fetchDaySummary(DateTime.now());
      expect(summary?.rawRow['jog_data'], isNotNull);
      expect(summary?.rawRow['run_data'], isNull);
    });
  });

  group('Legacy String distance_km compatibility', () {
    test('ActivityRepository safely parses legacy String distance_km in run_data', () async {
      final repo = _FakeWorkoutActivityRepo();
      final today = DateTime(2026, 12, 26);
      await repo.upsertActivityLog(
        date: today,
        payload: {
          'run_data': {'distance_km': '2.50', 'minutes': 15},
        },
      );

      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Running',
        startedAt: today,
        durationSeconds: 600,
        distanceKm: 1.5,
      ));

      final summary = await repo.fetchDaySummary(today);
      expect(summary?.runMinutes, 25.0);
      expect(summary?.rawRow['run_data']['distance_km'], 4.0);
    });

    test('preserves exact duration_seconds and MM:SS for 10s, 30s, and 90s workouts', () async {
      final repo = _FakeWorkoutActivityRepo();
      final d10 = DateTime(2026, 12, 24);
      final d30 = DateTime(2026, 12, 25);
      final d90 = DateTime(2026, 12, 26);

      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Running',
        startedAt: d10,
        durationSeconds: 10,
        distanceKm: 0.05,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Running',
        startedAt: d30,
        durationSeconds: 30,
        distanceKm: 0.15,
      ));
      await repo.recordCompletedSession(ActivitySession(
        userId: 'user-1',
        category: ActivityCategory.runningJogging,
        subtype: 'Jogging',
        startedAt: d90,
        durationSeconds: 90,
        distanceKm: 0.35,
      ));

      final s10 = await repo.fetchDaySummary(d10);
      final s30 = await repo.fetchDaySummary(d30);
      final s90 = await repo.fetchDaySummary(d90);

      expect(s10?.rawRow['run_data']['time'], '00:10');
      expect(s10?.rawRow['run_data']['duration_seconds'], 10);
      expect(s30?.rawRow['run_data']['time'], '00:30');
      expect(s30?.rawRow['run_data']['duration_seconds'], 30);
      expect(s90?.rawRow['jog_data']['time'], '01:30');
      expect(s90?.rawRow['jog_data']['duration_seconds'], 90);
    });
  });

  group('Back navigation confirmation during active workout', () {
    testWidgets('shows confirmation dialog and resets tracking when discarded', (tester) async {
      final repo = _FakeWorkoutActivityRepo();
      final container = ProviderContainer(
        overrides: [
          activityRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => Navigator.push(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => const WorkoutScreen(
                        activityType: 'run_data',
                        isIndoor: true,
                      ),
                    ),
                  ),
                  child: const Text('OPEN'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(
        container.read(workoutTrackingProvider).status,
        GpsTrackingStatus.tracking,
      );

      // Trigger back button via Navigator
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('End Workout?'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.text('OPEN'), findsOneWidget);
      expect(
        container.read(workoutTrackingProvider).status,
        GpsTrackingStatus.ready,
      );
      expect(repo.saveCalls, 0);
    });
  });

  group('Analytics & Achievements Run/Jog integration', () {
    testWidgets('Progress & Analytics and Achievements read run_data and jog_data', (tester) async {
      final now = DateTime.now();
      final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
      final todayStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final monthData = List<Map<String, dynamic>?>.filled(daysInMonth, null);
      monthData[now.day - 1] = {
        'date': todayStr,
        'steps': 2000,
        'run_data': {'distance_km': 5.2, 'minutes': 28, 'time': '28:00'},
        'jog_data': {'distance_km': 1.3, 'minutes': 12, 'time': '12:00'},
      };

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ActivityTrackingPage(
              initialMonthData: monthData,
              initialUserProfile: const {'nickname': 'AGENT'},
              initialUserTargets: const {'steps': 10000},
              skipInitialFetches: true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Open Choose an Activity -> Progress & Analytics
      await tester.ensureVisible(find.text('View Activity'));
      await tester.tap(find.text('View Activity'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Progress & Analytics'));
      await tester.pumpAndSettle();

      expect(find.text('8.0 km'), findsOneWidget);
      expect(find.text('1h 0m'), findsOneWidget);

      // Return to Choose an Activity -> open Achievements & Challenges
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Achievements & Challenges'));
      await tester.pumpAndSettle();

      expect(find.text("You're on a 1 day streak!"), findsOneWidget);
      expect(find.text('5K Run'), findsOneWidget);
      // 5K Run badge unlocked from run_data (5.2 km >= 5.0 km) -> 1 / 6 badges
      expect(find.text('1 / 6'), findsOneWidget);
    });

    testWidgets('Running & Jogging Dashboard recognizes Supabase date-string rows and refreshes after WorkoutScreen save', (tester) async {
      final now = DateTime.now();
      final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
      final todayStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final prevDay = now.day > 1 ? now.day - 1 : 2;
      final prevStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${prevDay.toString().padLeft(2, '0')}';

      final monthData = List<Map<String, dynamic>?>.filled(daysInMonth, null);
      // Historical entry using Supabase 'date' (no 'day' field)
      monthData[prevDay - 1] = {
        'date': prevStr,
        'run_data': {'distance_km': 0.06, 'duration_seconds': 50, 'minutes': 0.83},
      };
      // Today's 12-minute Indoor Jogging entry using Supabase 'date' (no 'day' field)
      monthData[now.day - 1] = {
        'date': todayStr,
        'jog_data': {'duration_seconds': 720, 'minutes': 12.0, 'distance_km': 0.0},
      };

      final repo = _FakeWorkoutActivityRepo();
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: ActivityTrackingPage(
              initialMonthData: monthData,
              initialUserProfile: const {'nickname': 'AGENT'},
              initialUserTargets: const {'steps': 10000},
              skipInitialFetches: true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Navigate: View Activity -> Running & Jogging
      await tester.ensureVisible(find.text('View Activity'));
      await tester.tap(find.text('View Activity'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Running &\nJogging'));
      await tester.pumpAndSettle();

      // Historical Running entry is visible with Yesterday label
      expect(
        find.text(
          prevDay == now.day - 1 ? 'Running · Yesterday' : 'Running · Day $prevDay',
        ),
        findsOneWidget,
      );
      expect(find.text('Best Daily Distance'), findsOneWidget);
      expect(find.text('Longest Daily Duration'), findsOneWidget);
      expect(find.text('Most Daily Calories'), findsOneWidget);
      expect(find.text('Personal Records (This Month)'), findsOneWidget);
      expect(find.text('0.1 km'), findsOneWidget);

      // Switch to Jogging tab -> Today's 12-minute session (0.00 km, 12:00, 96 cal)
      await tester.tap(find.text('Jogging'));
      await tester.pumpAndSettle();

      expect(find.text('12:00'), findsNWidgets(2)); // Today + Longest Duration
      expect(find.text('96'), findsOneWidget);
      expect(find.text('0.00'), findsOneWidget);
      expect(find.text('0.0 km'), findsOneWidget); // Zero-distance ignored for Longest Distance
      expect(find.text('96 kcal'), findsOneWidget);
      expect(find.text('Jogging · Today'), findsOneWidget);

      // Switch to Indoor and start Jogging -> FINISH -> SAVE -> returns cleanly
      await tester.tap(find.text('Indoor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Jogging'));
      await tester.pumpAndSettle();

      expect(find.text('Jogging'), findsOneWidget);
      await tester.tap(find.text('START'));
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('FINISH'));
      await tester.pump();
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      // Returned to Running & Jogging Dashboard without error
      expect(find.text('Running & Jogging'), findsOneWidget);
      expect(repo.saveCalls, 1);
    });

    testWidgets('Running & Jogging Dashboard shows empty state when no history exists', (tester) async {
      final now = DateTime.now();
      final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
      final monthData = List<Map<String, dynamic>?>.filled(daysInMonth, null);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ActivityTrackingPage(
              initialMonthData: monthData,
              initialUserProfile: const {'nickname': 'AGENT'},
              initialUserTargets: const {'steps': 10000},
              skipInitialFetches: true,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(find.text('View Activity'));
      await tester.tap(find.text('View Activity'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Running &\nJogging'));
      await tester.pumpAndSettle();

      expect(find.text('No running sessions recorded this month.'), findsOneWidget);
      await tester.tap(find.text('Jogging'));
      await tester.pumpAndSettle();
      expect(find.text('No jogging sessions recorded this month.'), findsOneWidget);
    });
  });
}
