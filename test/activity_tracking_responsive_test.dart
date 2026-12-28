import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setmefit/pages/health_activity_page.dart';

void main() {
  final now = DateTime.now();
  final int daysInMonth = DateTime(now.year, now.month + 1, 0).day;

  List<Map<String, dynamic>?> buildSampleMonthData({int steps = 7842}) {
    final list = List<Map<String, dynamic>?>.filled(daysInMonth, null);
    list[now.day - 1] = {
      'steps': steps,
      'gym_min': 35,
      'sports_min': 20,
      'yoga_min': 15,
      'exercises_data': <String, dynamic>{},
      'gym_data': <String, dynamic>{'treadmill': 20},
      'yoga_data': <String, dynamic>{'surya_namaskar': 10},
      'sports_data': <String, dynamic>{'football': 20},
    };
    return list;
  }

  Future<void> pumpDashboard(
    WidgetTester tester, {
    required Size size,
    required List<Map<String, dynamic>?> monthData,
    required Map<String, double> targets,
  }) async {
    final List<FlutterErrorDetails> errors = [];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };

    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: const EdgeInsets.only(top: 24, bottom: 16),
            ),
            child: ActivityTrackingPage(
              initialMonthData: monthData,
              initialUserProfile: const {'nickname': 'AGENT'},
              initialUserTargets: targets,
              skipInitialFetches: true,
            ),
          ),
        ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        errors,
        isEmpty,
        reason: 'Unexpected Flutter errors: ${errors.map((e) => e.exceptionAsString()).join('; ')}',
      );
    } finally {
      FlutterError.onError = previousOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }

  testWidgets('renders redesigned Activity Dashboard with valid data without overflow', (tester) async {
    await pumpDashboard(
      tester,
      size: const Size(360, 800),
      monthData: buildSampleMonthData(steps: 7842),
      targets: const {'steps': 10000, 'gym_min': 60, 'sports_min': 60, 'yoga_min': 30},
    );

    expect(find.text('SetMeFit'), findsOneWidget);
    expect(find.text('Activity'), findsAtLeastNWidgets(1));
    expect(find.text('Move more. Live healthier.'), findsOneWidget);
    expect(find.text("Today's Activity"), findsOneWidget);
    expect(find.text('7,842'), findsOneWidget);
    expect(find.text('10,000'), findsOneWidget);
    expect(find.text('78% of daily goal'), findsOneWidget);
    expect(find.text('Activity Breakdown'), findsOneWidget);
    expect(find.text('View Activity'), findsOneWidget);
    expect(find.text('Activity Calendar'), findsOneWidget);
  });

  testWidgets('handles empty/null activity data and missing user targets without TypeError', (tester) async {
    await pumpDashboard(
      tester,
      size: const Size(320, 720),
      monthData: List<Map<String, dynamic>?>.filled(daysInMonth, null),
      targets: const {},
    );

    expect(find.text('0'), findsOneWidget);
    expect(find.text('10,000'), findsOneWidget);
    expect(find.text('0% of daily goal'), findsOneWidget);
    expect(find.text('Keep Moving'), findsOneWidget);
  });

  testWidgets('handles zero steps and opens View Activity & Activity Calendar sheets', (tester) async {
    await pumpDashboard(
      tester,
      size: const Size(412, 915),
      monthData: buildSampleMonthData(steps: 0),
      targets: const {},
    );

    expect(find.text('0'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('View Activity'), 200);
    await tester.tap(find.text('View Activity'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Choose an Activity'), findsOneWidget);
    expect(find.text('Walking'), findsAtLeastNWidgets(1));
    expect(find.text('Progress & Analytics'), findsOneWidget);
    expect(find.text('Achievements & Challenges'), findsOneWidget);
  });
}
