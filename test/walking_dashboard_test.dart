import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:setmefit/features/activity/presentation/walking_dashboard_page.dart';
import 'package:setmefit/pages/health_activity_page.dart';
import 'package:setmefit/services/health_connect_service.dart';

class _FakeWalkingHealthConnectService implements HealthConnectService {
  HealthConnectSdkStatus sdkStatus = HealthConnectSdkStatus.sdkAvailable;
  HealthConnectPermissionsStatus permissionsStatus =
      const HealthConnectPermissionsStatus(
    hasActivityRecognition: true,
    hasReadSteps: true,
    hasWriteSteps: false,
  );
  int? steps = 6250;
  Map<int, int> hourly = const {8: 1200, 12: 2450, 18: 2600};
  bool throwOnRead = false;

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<HealthConnectSdkStatus?> checkAvailability() async => sdkStatus;

  @override
  Future<HealthConnectPermissionsStatus> checkPermissions() async =>
      permissionsStatus;

  @override
  Future<HealthConnectPermissionsStatus> requestPermissions() async =>
      permissionsStatus;

  @override
  Future<int?> getTodaySteps() async => getStepsForDate(DateTime.now());

  @override
  Future<int?> getStepsForDate(DateTime date) async {
    if (throwOnRead) throw Exception('Simulated HC read error');
    return steps;
  }

  @override
  Future<Map<int, int>> getHourlyStepsForDate(DateTime date) async {
    if (throwOnRead) throw Exception('Simulated HC hourly error');
    return hourly;
  }

  @override
  Future<Map<DateTime, int?>> getDailyStepsRange(
    DateTime start,
    DateTime end,
  ) async {
    if (throwOnRead) throw Exception('Simulated HC range error');
    final map = <DateTime, int?>{};
    final startDay = DateTime(start.year, start.month, start.day);
    final endDay = DateTime(end.year, end.month, end.day);
    for (var d = startDay; !d.isAfter(endDay); d = d.add(const Duration(days: 1))) {
      map[d] = steps;
    }
    return map;
  }

  @override
  Future<void> installHealthConnect() async {}

  @override
  Future<bool> writeManualSteps(int stepCount) async => true;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('WalkingDashboardPage', () {
    testWidgets('displays synced steps, summary, hourly steps, progress tabs, and updates goal', (tester) async {
      final fakeHc = _FakeWalkingHealthConnectService();

      await tester.pumpWidget(
        MaterialApp(
          home: WalkingDashboardPage(
            healthConnectService: fakeHc,
            initialStepGoal: 10000,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Walking'), findsOneWidget);
      expect(find.text('SYNCED'), findsOneWidget);
      expect(find.text('6,250'), findsOneWidget);
      expect(find.text('of 10,000 steps'), findsOneWidget);
      expect(find.text('3,750 steps remaining'), findsOneWidget);
      expect(find.text('4.69 km'), findsOneWidget);
      expect(find.text('250 kcal'), findsOneWidget);
      expect(find.text('63 min'), findsOneWidget);
      expect(find.text('Hourly Steps'), findsOneWidget);
      expect(find.text('Progress'), findsOneWidget);

      // Switch Progress tabs: Daily / Weekly / Monthly
      await tester.ensureVisible(find.text('Daily'));
      await tester.tap(find.text('Daily'));
      await tester.pump();
      expect(find.text('Total: 6,250 steps'), findsOneWidget);

      await tester.ensureVisible(find.text('Monthly'));
      await tester.tap(find.text('Monthly'));
      await tester.pump();
      expect(find.text('Monthly'), findsOneWidget);

      // Update step goal via dialog
      await tester.ensureVisible(find.text('Goal: 10,000'));
      await tester.tap(find.text('Goal: 10,000'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '5000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('of 5,000 steps'), findsOneWidget);
      expect(find.text('Daily goal reached!'), findsOneWidget);
    });

    testWidgets('handles permission denied, unavailable, no-data, and sync failed states', (tester) async {
      final fakeHc = _FakeWalkingHealthConnectService()
        ..permissionsStatus = const HealthConnectPermissionsStatus(
          hasActivityRecognition: true,
          hasReadSteps: false,
          hasWriteSteps: false,
        );

      await tester.pumpWidget(
        MaterialApp(
          home: WalkingDashboardPage(healthConnectService: fakeHc),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('PERMISSION REQUIRED'), findsOneWidget);
      expect(find.text('Grant Health Connect Permission'), findsOneWidget);

      // Unavailable state
      fakeHc.sdkStatus = HealthConnectSdkStatus.sdkUnavailable;
      await tester.tap(find.byTooltip('Refresh steps'));
      await tester.pumpAndSettle();
      expect(find.text('UNAVAILABLE'), findsOneWidget);

      // No data state
      fakeHc
        ..sdkStatus = HealthConnectSdkStatus.sdkAvailable
        ..permissionsStatus = const HealthConnectPermissionsStatus(
          hasActivityRecognition: true,
          hasReadSteps: true,
          hasWriteSteps: false,
        )
        ..steps = 0
        ..hourly = const {};
      await tester.tap(find.byTooltip('Refresh steps'));
      await tester.pumpAndSettle();
      expect(find.text('NO DATA'), findsOneWidget);
      expect(find.text('No hourly step data available for today.'), findsOneWidget);

      // Sync failed state
      fakeHc.throwOnRead = true;
      await tester.tap(find.byTooltip('Refresh steps'));
      await tester.pumpAndSettle();
      expect(find.text('SYNC FAILED'), findsOneWidget);
    });

    testWidgets('tapping Walking on Choose an Activity opens dedicated WalkingDashboardPage', (tester) async {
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
              initialUserTargets: const {'steps': 8000},
              skipInitialFetches: true,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(find.text('View Activity'));
      await tester.tap(find.text('View Activity'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Walking').last);
      await tester.pumpAndSettle();

      expect(find.text("Today's Steps"), findsOneWidget);
      expect(find.text('Goal: 8,000'), findsOneWidget);
      expect(find.text('LIVE GPS TRACKING'), findsNothing);
    });
  });
}
