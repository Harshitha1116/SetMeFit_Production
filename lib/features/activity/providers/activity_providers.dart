import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:setmefit/providers/health_score_engine.dart';
import '../data/activity_repository.dart';
import '../models/activity_category.dart';
import '../models/activity_session.dart';
import '../models/daily_activity_summary.dart';

/// Shared singleton [ActivityRepository] provider.
final activityRepositoryProvider = Provider<ActivityRepository>((ref) {
  return ActivityRepository();
});

/// Currently selected calendar date for activity views (local date, midnight).
final selectedActivityDateProvider = StateProvider<DateTime>((ref) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
});

/// Monthly activity summaries keyed by `(year, month)` and scoped to [authUserIdProvider].
final monthlyActivitySummariesProvider = FutureProvider.autoDispose
    .family<List<DailyActivitySummary?>, ({int year, int month})>(
  (ref, period) async {
    final userId = ref.watch(authUserIdProvider).valueOrNull;
    if (userId == null) {
      final days = DateTime(period.year, period.month + 1, 0).day;
      return List<DailyActivitySummary?>.filled(days, null);
    }
    final repo = ref.watch(activityRepositoryProvider);
    return repo.fetchMonthSummaries(year: period.year, month: period.month);
  },
);

/// Full historical Running & Jogging daily records scoped to [authUserIdProvider].
final runJogHistoryProvider =
    FutureProvider.autoDispose<List<DailyActivitySummary>>((ref) async {
  final userId = ref.watch(authUserIdProvider).valueOrNull;
  if (userId == null) return const [];
  final repo = ref.watch(activityRepositoryProvider);
  return repo.fetchRunJogHistory();
});

/// Summary for the currently selected [selectedActivityDateProvider].
final selectedDayActivitySummaryProvider =
    Provider.autoDispose<AsyncValue<DailyActivitySummary?>>((ref) {
  final date = ref.watch(selectedActivityDateProvider);
  final monthAsync = ref.watch(
    monthlyActivitySummariesProvider((year: date.year, month: date.month)),
  );
  return monthAsync.whenData((list) {
    final idx = date.day - 1;
    if (idx < 0 || idx >= list.length) return null;
    return list[idx];
  });
});

/// State for an in-progress or recently completed activity session.
class ActiveSessionState {
  final ActivitySession? session;
  final bool isSaving;
  final String? errorMessage;

  const ActiveSessionState({
    this.session,
    this.isSaving = false,
    this.errorMessage,
  });

  ActiveSessionState copyWith({
    ActivitySession? session,
    bool? isSaving,
    String? errorMessage,
    bool clearError = false,
    bool clearSession = false,
  }) {
    return ActiveSessionState(
      session: clearSession ? null : (session ?? this.session),
      isSaving: isSaving ?? this.isSaving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages active-session lifecycle and persists completed sessions through
/// [ActivityRepository], keeping [normalizedHealthDataProvider] in sync.
class ActiveSessionController extends StateNotifier<ActiveSessionState> {
  final Ref _ref;

  ActiveSessionController(this._ref) : super(const ActiveSessionState());

  void startSession({
    required ActivityCategory category,
    ActivityTrackingSource source = ActivityTrackingSource.manual,
    String? subtype,
  }) {
    final userId = _ref.read(activityRepositoryProvider).currentUserId ?? '';
    state = ActiveSessionState(
      session: ActivitySession(
        userId: userId,
        category: category,
        status: ActivitySessionStatus.active,
        source: source,
        startedAt: DateTime.now(),
        subtype: subtype,
      ),
    );
  }

  void updateMetrics({
    int? durationSeconds,
    int? steps,
    double? distanceKm,
    int? caloriesKcal,
    double? averageSpeedKmh,
    List<Map<String, dynamic>>? routePoints,
    Map<String, dynamic>? metadata,
  }) {
    final current = state.session;
    if (current == null) return;
    state = state.copyWith(
      clearError: true,
      session: current.copyWith(
        durationSeconds: durationSeconds,
        steps: steps,
        distanceKm: distanceKm,
        caloriesKcal: caloriesKcal,
        averageSpeedKmh: averageSpeedKmh,
        routePoints: routePoints,
        metadata: metadata,
      ),
    );
  }

  void pauseSession() {
    final current = state.session;
    if (current == null) return;
    state = state.copyWith(
      session: current.copyWith(status: ActivitySessionStatus.paused),
    );
  }

  void resumeSession() {
    final current = state.session;
    if (current == null) return;
    state = state.copyWith(
      session: current.copyWith(status: ActivitySessionStatus.active),
    );
  }

  void cancelSession() {
    state = const ActiveSessionState();
  }

  Future<bool> completeAndSaveSession() async {
    final current = state.session;
    if (current == null) return false;

    state = state.copyWith(isSaving: true, clearError: true);
    try {
      final completed = current.copyWith(
        status: ActivitySessionStatus.completed,
        endedAt: DateTime.now(),
      );
      final repo = _ref.read(activityRepositoryProvider);
      await repo.recordCompletedSession(completed);

      final d = completed.startedAt;
      _ref.invalidate(
        monthlyActivitySummariesProvider((year: d.year, month: d.month)),
      );
      _ref.invalidate(runJogHistoryProvider);
      _ref.invalidate(normalizedHealthDataProvider);

      state = ActiveSessionState(session: completed, isSaving: false);
      return true;
    } catch (e) {
      state = state.copyWith(
        isSaving: false,
        errorMessage: e.toString(),
      );
      return false;
    }
  }
}

final activeSessionControllerProvider =
    StateNotifierProvider<ActiveSessionController, ActiveSessionState>(
  (ref) => ActiveSessionController(ref),
);
