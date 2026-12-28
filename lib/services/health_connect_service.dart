import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:permission_handler/permission_handler.dart';

class HealthConnectPermissionsStatus {
  final bool hasActivityRecognition;
  final bool isActivityRecognitionPermanentlyDenied;
  final bool hasReadSteps;
  final bool hasWriteSteps;

  const HealthConnectPermissionsStatus({
    required this.hasActivityRecognition,
    this.isActivityRecognitionPermanentlyDenied = false,
    required this.hasReadSteps,
    required this.hasWriteSteps,
  });

  bool get hasAll => hasActivityRecognition && hasReadSteps && hasWriteSteps;
  bool get canRead => hasReadSteps;
  bool get canWrite => hasWriteSteps;
}

class HealthConnectService {
  HealthConnectService._internal();
  static final HealthConnectService instance = HealthConnectService._internal();

  final Health _health = Health();
  bool _isConfigured = false;

  bool get isSupportedPlatform => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Ensures Health plugin is configured
  Future<void> _ensureConfigured() async {
    if (!_isConfigured) {
      await _health.configure();
      _isConfigured = true;
    }
  }

  /// Checks Health Connect SDK status on Android (or HealthKit availability on iOS)
  Future<HealthConnectSdkStatus?> checkAvailability() async {
    if (kIsWeb) return HealthConnectSdkStatus.sdkUnavailable;
    if (Platform.isIOS) {
      return HealthConnectSdkStatus.sdkAvailable;
    }
    if (!Platform.isAndroid) {
      return HealthConnectSdkStatus.sdkUnavailable;
    }
    try {
      await _ensureConfigured();
      final status = await _health.getHealthConnectSdkStatus();
      debugPrint('[HealthConnect] SDK availability status: $status');
      return status;
    } catch (e) {
      debugPrint('[HealthConnect] Error checking availability: $e');
      return HealthConnectSdkStatus.sdkUnavailable;
    }
  }

  /// Directs user to install / update Google Health Connect from Play Store (Android 9-13)
  Future<void> installHealthConnect() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _health.installHealthConnect();
    } catch (e) {
      debugPrint('Error launching Health Connect installation: $e');
    }
  }

  /// Checks current permissions status individually
  Future<HealthConnectPermissionsStatus> checkPermissions() async {
    if (!isSupportedPlatform) {
      return const HealthConnectPermissionsStatus(
        hasActivityRecognition: false,
        hasReadSteps: false,
        hasWriteSteps: false,
      );
    }

    try {
      await _ensureConfigured();

      if (Platform.isIOS) {
        final reqStatus = await _health.getRequestStatusForAuthorization(
          [HealthDataType.STEPS],
          permissions: [HealthDataAccess.READ_WRITE],
        );
        final hasPrompted = reqStatus == HealthAuthorizationRequestStatus.unnecessary;
        final hasWrite = await _health.hasPermissions(
              [HealthDataType.STEPS],
              permissions: [HealthDataAccess.WRITE],
            ) ??
            false;

        return HealthConnectPermissionsStatus(
          hasActivityRecognition: true,
          isActivityRecognitionPermanentlyDenied: false,
          hasReadSteps: hasPrompted,
          hasWriteSteps: hasWrite,
        );
      }

      final activityRecognitionStatus = await Permission.activityRecognition.status;
      final hasActivity = activityRecognitionStatus.isGranted;
      final isActivityPermanentlyDenied = activityRecognitionStatus.isPermanentlyDenied;

      final hasRead = await _health.hasPermissions(
            [HealthDataType.STEPS],
            permissions: [HealthDataAccess.READ],
          ) ??
          false;

      final hasWrite = await _health.hasPermissions(
            [HealthDataType.STEPS],
            permissions: [HealthDataAccess.WRITE],
          ) ??
          false;

      return HealthConnectPermissionsStatus(
        hasActivityRecognition: hasActivity,
        isActivityRecognitionPermanentlyDenied: isActivityPermanentlyDenied,
        hasReadSteps: hasRead,
        hasWriteSteps: hasWrite,
      );
    } catch (e) {
      debugPrint('Error checking Health permissions: $e');
      return const HealthConnectPermissionsStatus(
        hasActivityRecognition: false,
        hasReadSteps: false,
        hasWriteSteps: false,
      );
    }
  }

  /// Requests Activity Recognition (Android) and Health read/write permissions
  Future<HealthConnectPermissionsStatus> requestPermissions() async {
    if (!isSupportedPlatform) {
      return const HealthConnectPermissionsStatus(
        hasActivityRecognition: false,
        hasReadSteps: false,
        hasWriteSteps: false,
      );
    }

    try {
      if (Platform.isAndroid) {
        // 1. Request Activity Recognition runtime permission
        var activityStatus = await Permission.activityRecognition.status;
        if (!activityStatus.isGranted) {
          activityStatus = await Permission.activityRecognition.request();
        }
      }

      // 2. Configure Health plugin
      await _ensureConfigured();

      // 3. Request Health authorization for STEPS
      final types = [HealthDataType.STEPS];
      final permissions = [HealthDataAccess.READ_WRITE];

      // Note: On Android, requestAuthorization can return true if at least one permission is granted.
      await _health.requestAuthorization(types, permissions: permissions);

      // 4. Verify individual permissions explicitly
      return await checkPermissions();
    } catch (e) {
      debugPrint('Error requesting Health permissions: $e');
      return await checkPermissions();
    }
  }

  /// Reads today's total step count from Health Connect / HealthKit (from midnight to now).
  Future<int?> getTodaySteps() async {
    return getStepsForDate(DateTime.now());
  }

  /// Reads aggregated step count for a specific local calendar date.
  /// Uses Health Connect's native interval aggregation so multiple sources (e.g. Google Fit + device)
  /// are reconciled without double counting.
  Future<int?> getStepsForDate(DateTime date) async {
    if (!isSupportedPlatform) return null;

    try {
      await _ensureConfigured();

      final permissions = await checkPermissions();
      debugPrint(
        '[HealthConnect] Permission check -> readSteps=${permissions.hasReadSteps}, '
        'writeSteps=${permissions.hasWriteSteps}, activityRec=${permissions.hasActivityRecognition}',
      );
      if (!permissions.canRead) {
        debugPrint('[HealthConnect] Cannot read steps: READ_STEPS permission not granted.');
        return null;
      }

      final now = DateTime.now();
      final startOfDay = DateTime(date.year, date.month, date.day);
      if (startOfDay.isAfter(now)) {
        return null;
      }
      final isToday = date.year == now.year &&
          date.month == now.month &&
          date.day == now.day;
      final endOfDay = isToday
          ? now
          : DateTime(date.year, date.month, date.day, 23, 59, 59, 999);

      debugPrint('[HealthConnect] Syncing steps for $startOfDay -> $endOfDay');
      final totalSteps = await _health.getTotalStepsInInterval(startOfDay, endOfDay);
      debugPrint('[HealthConnect] Aggregated getTotalStepsInInterval result: $totalSteps');

      if (totalSteps > 0) {
        return totalSteps;
      }

      // Fallback check: inspect raw step data points (e.g., if Google Fit wrote records
      // that interval aggregation returned null for on certain Android builds).
      final points = await _health.getHealthDataFromTypes(
        types: [HealthDataType.STEPS],
        startTime: startOfDay,
        endTime: endOfDay,
      );
      debugPrint('[HealthConnect] Raw step data points count: ${points.length}');
      if (points.isEmpty) {
        return totalSteps;
      }

      // Group by sourceId and take the max per source to avoid double-counting
      // when multiple apps (e.g. Google Fit + phone) record overlapping intervals.
      final Map<String, double> stepsBySource = {};
      for (final p in points) {
        final val = p.value;
        if (val is NumericHealthValue) {
          final src = p.sourceId.isNotEmpty ? p.sourceId : p.sourceName;
          stepsBySource[src] = (stepsBySource[src] ?? 0.0) + val.numericValue.toDouble();
        }
      }
      if (stepsBySource.isEmpty) return totalSteps;
      final maxSourceSteps = stepsBySource.values.reduce((a, b) => a > b ? a : b).round();
      debugPrint('[HealthConnect] Reconciled max-source steps: $maxSourceSteps');
      return maxSourceSteps;
    } catch (e) {
      debugPrint('[HealthConnect] Error reading steps for $date: $e');
      rethrow;
    }
  }

  /// Reads aggregated hourly step counts (0..23) for [date] using Health Connect's
  /// native interval aggregation to avoid double-counting across sources.
  Future<Map<int, int>> getHourlyStepsForDate(DateTime date) async {
    if (!isSupportedPlatform) return const {};

    await _ensureConfigured();
    final permissions = await checkPermissions();
    if (!permissions.canRead) return const {};

    final now = DateTime.now();
    final startOfDay = DateTime(date.year, date.month, date.day);
    if (startOfDay.isAfter(now)) return const {};

    final isToday = date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
    final int maxHour = isToday ? now.hour : 23;

    final Map<int, int> hourly = {};
    for (int hour = 0; hour <= maxHour; hour++) {
      final hStart = DateTime(date.year, date.month, date.day, hour);
      final hEnd = (isToday && hour == now.hour)
          ? now
          : DateTime(date.year, date.month, date.day, hour, 59, 59, 999);
      if (!hEnd.isAfter(hStart)) continue;
      final total = await _health.getTotalStepsInInterval(hStart, hEnd);
      if (total > 0) {
        hourly[hour] = total;
      }
    }
    return hourly;
  }

  /// Reads aggregated daily step totals for each calendar date in [start]..[end]
  /// (inclusive). Returns `null` for days without permission or data.
  Future<Map<DateTime, int?>> getDailyStepsRange(
    DateTime start,
    DateTime end,
  ) async {
    if (!isSupportedPlatform) return const {};

    await _ensureConfigured();
    final permissions = await checkPermissions();
    if (!permissions.canRead) return const {};

    final startDay = DateTime(start.year, start.month, start.day);
    final endDay = DateTime(end.year, end.month, end.day);
    final Map<DateTime, int?> result = {};

    for (DateTime d = startDay;
        !d.isAfter(endDay);
        d = d.add(const Duration(days: 1))) {
      result[d] = await getStepsForDate(d);
    }
    return result;
  }

  /// Writes manual steps to Health Connect / HealthKit
  /// Strictly requires a positive step count (> 0) and checks write permission before writing.
  /// Uses RecordingMethod.manual and a 1-minute interval ending at current time.
  Future<bool> writeManualSteps(int stepCount) async {
    if (!isSupportedPlatform) return false;
    if (stepCount <= 0) {
      throw ArgumentError('Step count must be a strictly positive integer.');
    }

    try {
      await _ensureConfigured();

      final hasWrite = await _health.hasPermissions(
            [HealthDataType.STEPS],
            permissions: [HealthDataAccess.WRITE],
          ) ??
          false;

      if (!hasWrite) {
        debugPrint('Cannot write steps: Health Write permission not granted.');
        return false;
      }

      final now = DateTime.now();
      // Ensure start time is strictly before end time
      final startTime = now.subtract(const Duration(minutes: 1));

      final success = await _health.writeHealthData(
        value: stepCount.toDouble(),
        type: HealthDataType.STEPS,
        startTime: startTime,
        endTime: now,
        recordingMethod: RecordingMethod.manual,
      );

      return success;
    } catch (e) {
      debugPrint('Error writing manual steps to Health: $e');
      return false;
    }
  }
}
