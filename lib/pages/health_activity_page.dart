import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import 'dart:ui';
import 'dart:ui' as ui;
import 'dart:math' as math;
import '/features/workout/presentation/workout_screen.dart';
import 'package:confetti/confetti.dart';
import 'package:permission_handler/permission_handler.dart';
import '../features/activity/models/daily_activity_summary.dart';
import '../features/activity/presentation/walking_dashboard_page.dart';
import '../features/activity/providers/activity_providers.dart';
import '../providers/health_score_engine.dart';
import '../services/health_connect_service.dart';
import 'package:health/health.dart';

class ActivityTrackingPage extends ConsumerStatefulWidget {
  final List<Map<String, dynamic>?>? initialMonthData;
  final Map<String, dynamic>? initialUserProfile;
  final Map<String, double>? initialUserTargets;
  final bool skipInitialFetches;

  const ActivityTrackingPage({
    super.key,
    this.initialMonthData,
    this.initialUserProfile,
    this.initialUserTargets,
    this.skipInitialFetches = false,
  });

  @override
  ConsumerState<ActivityTrackingPage> createState() => _ActivityTrackingPageState();
}

class _ActivityTrackingPageState extends ConsumerState<ActivityTrackingPage> with TickerProviderStateMixin {
  final TextEditingController _stepsController = TextEditingController();
  final TextEditingController _gymController = TextEditingController();
  final TextEditingController _yogaController = TextEditingController();
  final TextEditingController _sportsController = TextEditingController();
  final TextEditingController _editController = TextEditingController();
  final TextEditingController _targetEditController = TextEditingController();

  // Inside _ActivityTrackingPageState
  bool _isAddingMore = false; // Tracks if the selection menu is open
  final TextEditingController _dynamicInputController = TextEditingController();
  String? _selectedActivity;

  // Health Connect integration
  final HealthConnectService _healthConnectService = HealthConnectService.instance;
  final TextEditingController _manualStepsController = TextEditingController();
  int? _hcTodaySteps;
  bool _isHcLoading = false;
  bool _isHcWriting = false;
  bool _hcSyncFailed = false;
  DateTime? _hcLastSyncedAt;
  String _hcStatusMessage = "Checking Health Connect...";
  HealthConnectPermissionsStatus? _hcPermissions;
  HealthConnectSdkStatus? _hcSdkStatus;
  StateSetter? _activeSheetSetState;

  void _setHcState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
    _activeSheetSetState?.call(() {});
  }

  // Map defining activities for each Pillar
  final Map<String, List<String>> _pillarMap = {
    "EXERCISES": ["Steps", "Skipping", "Cycling", "Stair Climb", "Burpees"],
    "GYM CORE": ["Treadmill", "Squats", "Weight Lifting", "Pushups", "Pullups", "Plank", "Bench Press"],
    "YOGA": ["Surya Namaskar", "Vrikshasana", "Shavasana", "Tadasana", "Pranayama", "Meditation"],
    "SPORTS": ["Football", "Cricket", "Swimming", "Badminton", "Basketball", "Tennis", "Boxing"],
  };

  // Mapping for Background Images exactly from your file logic
  final Map<String, String> _activityBgs = {
    "steps": "assets/steps_bg.png",
    "run_data": "assets/run_bg.png",
    "jog_data": "assets/jog_bg.png",
    "treadmill": "assets/tredmill_bg.png",
    "pushups": "assets/pushups_bg.png",
    "squats": "assets/squats_bg.png",
    "burpees": "assets/gym_bg.png",
    "surya_namaskar": "assets/suryanamaskar_bg.png",
    "vrikshasana": "assets/vrikshasana_bg.png",
    "swimming": "assets/swimming_bg.png",
    "football": "assets/sports_bg.png",
    "cricket": "assets/cricket_bg.png",
  };

  // Mapping for Icons exactly from your file logic
  final Map<String, IconData> _activityIcons = {
    "steps": Icons.directions_walk,
    "run_data": Icons.speed,
    "jog_data": Icons.timer,
    "treadmill": Icons.directions_run,
    "pushups": Icons.upload,
    "squats": Icons.download,
    "burpees": Icons.repeat,
    "surya_namaskar": Icons.wb_sunny,
    "vrikshasana": Icons.park,
    "swimming": Icons.pool,
    "football": Icons.sports_football,
    "cricket": Icons.sports_cricket,
  };

  late PageController _insightPageController;
  final ScrollController _timelineScrollController = ScrollController();

  int _activeDayIndex = DateTime.now().day - 1;
  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;
  DateTime get _selectedDate =>
      DateTime(_selectedYear, _selectedMonth, _activeDayIndex + 1);
  String _selectedFilter = "Day"; // Options: "Day", "Week", "Month"
  String _activeCategory = "EXERCISES"; // Default section

  bool _showBackToTop = false;
  final ScrollController _mainScrollController = ScrollController(); // Add this

  final DateTime _maxDate = DateTime(DateTime.now().year, DateTime.now().month);
  final DateTime _minDate = DateTime(DateTime.now().year - 1, DateTime.now().month);

  List<Map<String, dynamic>?> _monthData = [];
  bool _isLoading = false;
  late AnimationController _bgAnimationController;

  Map<String, double> _userTargets = {};
  Map<String, dynamic> _userProfile = {};

  late ConfettiController _confettiController;

  @override
  void initState() {
    super.initState();
    _insightPageController = PageController(initialPage: _activeDayIndex);
    _confettiController = ConfettiController(duration: const Duration(seconds: 2));

    _bgAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();

    if (widget.initialMonthData != null) {
      _monthData = widget.initialMonthData!;
    }
    if (widget.initialUserTargets != null) {
      _userTargets = widget.initialUserTargets!;
    }
    if (widget.initialUserProfile != null) {
      _userProfile = widget.initialUserProfile!;
    }

    if (!widget.skipInitialFetches) {
      _fetchMonthData();
      _fetchUserTargets();
      _fetchUserProfile();
      _checkHealthConnectStatus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToActiveDay();
    });

    _mainScrollController.addListener(() {
      if (_mainScrollController.offset > 300 && !_showBackToTop) {
        setState(() => _showBackToTop = true);
      } else if (_mainScrollController.offset <= 300 && _showBackToTop) {
        setState(() => _showBackToTop = false);
      }
    });
  }

  Future<void> _fetchUserProfile() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final data = await Supabase.instance.client
          .schema('setmefit')
          .from('profiles')
          .select('nickname, bmi, weight, goal')
          .eq('id', user.id)
          .maybeSingle();

      if (data != null) {
        setState(() => _userProfile = data);
      }
    } catch (e) {
      debugPrint("Error fetching profile: $e");
    }
  }

  Future<void> _fetchUserTargets() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final data = await Supabase.instance.client
          .schema('setmefit')
          .from('user_targets')
          .select()
          .eq('user_id', user.id)
          .maybeSingle();

      if (data != null) {
        setState(() {
          _userTargets = {
            "steps": (data['target_steps'] ?? 8000).toDouble(),
            "gym_min": (data['target_gym_mins'] ?? 0).toDouble(),
            "yoga_min": (data['target_yoga_mins'] ?? 0).toDouble(),
            "sports_min": (data['target_sports_mins'] ?? 0).toDouble(),
            "walk_data": 30.0,
            "run_data": 30.0,
            "jog_data": 30.0,
          };
        });
      }
    } catch (e) {
      debugPrint("Error fetching targets: $e");
    }
  }

  void _scrollToActiveDay() {
    if (_timelineScrollController.hasClients) {
      double screenWidth = MediaQuery.of(context).size.width;
      double targetScroll = (_activeDayIndex * 60.0) - (screenWidth / 2) + 30;
      _timelineScrollController.animateTo(
        targetScroll.clamp(0.0, _timelineScrollController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _manualStepsController.dispose();
    _stepsController.dispose(); _gymController.dispose();
    _yogaController.dispose(); _sportsController.dispose();
    _editController.dispose(); _insightPageController.dispose();
    _targetEditController.dispose();
    _mainScrollController.dispose();
    _timelineScrollController.dispose();
    _bgAnimationController.dispose();
    _confettiController.dispose();
    super.dispose();
  }

  Future<void> _fetchMonthData() async {
    setState(() => _isLoading = true);
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final daysInMonth = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
      final firstDay = DateTime(_selectedYear, _selectedMonth, 1);
      final lastDay = DateTime(_selectedYear, _selectedMonth, daysInMonth);

      final response = await Supabase.instance.client.schema('setmefit').from('activity_logs').select()
          .eq('user_id', user.id)
          .gte('date', DateFormat('yyyy-MM-dd').format(firstDay))
          .lte('date', DateFormat('yyyy-MM-dd').format(lastDay))
          .order('date', ascending: true);

      List<Map<String, dynamic>?> tempMonthly = List.filled(daysInMonth, null);
      for (var record in (response as List)) {
        DateTime recordDate = DateTime.parse(record['date']);
        if (recordDate.month == _selectedMonth && recordDate.year == _selectedYear) {
          tempMonthly[recordDate.day - 1] = record;
        }
      }

      setState(() {
        _monthData = tempMonthly;
        _isLoading = false;

        // Update the logical index
        if (_selectedMonth == DateTime.now().month && _selectedYear == DateTime.now().year) {
          _activeDayIndex = DateTime.now().day - 1;
        } else {
          _activeDayIndex = 0;
        }
      });

      // CRITICAL: Wait for the build to finish before moving controllers
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_insightPageController.hasClients) {
          _insightPageController.jumpToPage(_activeDayIndex);
        }
        _scrollToActiveDay();
      });

    } catch (e) {
      debugPrint(e.toString());
      setState(() => _isLoading = false);
    }
  }

  Future<void> _upsertActivityLog(String userId, String dateStr, Map<String, dynamic> payload) async {
    final client = Supabase.instance.client;
    final row = await client.schema('setmefit').from('activity_logs').select('id').eq('user_id', userId).eq('date', dateStr).maybeSingle();
    if (row != null) {
      await client.schema('setmefit').from('activity_logs').update(payload).eq('id', row['id']);
    } else {
      await client.schema('setmefit').from('activity_logs').insert({
        'user_id': userId,
        'date': dateStr,
        ...payload,
      });
    }
  }

  Future<void> _updateMetric(String key, dynamic val, int idx) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime(_selectedYear, _selectedMonth, idx + 1));
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null || val == null || (val is num && val < 0)) return;
      await _upsertActivityLog(user.id, dateStr, {
        key: val,
      });
      _fetchMonthData();
    } catch (e) { debugPrint(e.toString()); }
  }
  // ─────────────────────────────────────────────────────────────
  // JSON sub-activity update (pushups, squats, surya_namaskar, ...)
  // ─────────────────────────────────────────────────────────────
  Future<void> _updateSubActivity({
    required String jsonColumn,
    required String subKey,
    required dynamic newValue,
    required int dayIndex,
  }) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(
      DateTime(_selectedYear, _selectedMonth, dayIndex + 1),
    );

    try {
      final user = Supabase.instance.client.auth.currentUser;
      final existing = _monthData[dayIndex] ?? {};

      Map<String, dynamic> updatedJson = Map.from(existing[jsonColumn] ?? {});
      updatedJson[subKey] = newValue;

      await _upsertActivityLog(user!.id, dateStr, {
        jsonColumn: updatedJson,
      });

      _fetchMonthData();
    } catch (e) {
      debugPrint("Sub-update error: $e");
    }
  }

  Future<void> _submitData() async {
    // 1. Basic validation to prevent null selection errors
    if (_selectedActivity == null || _dynamicInputController.text.isEmpty) return;

    setState(() => _isLoading = true);
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final int? inputValue = int.tryParse(_dynamicInputController.text.trim());
      if (inputValue == null || inputValue < 0) return;
      String mainCol = "";
      String jsonCol = "";

      // 2. Mapping UI Pillars to Database Columns
      if (_activeCategory == "EXERCISES") {
        mainCol = (_selectedActivity == "Steps") ? "steps" : "gym_min";
        jsonCol = "exercises_data";
      } else if (_activeCategory == "GYM CORE") {
        mainCol = "gym_min";
        jsonCol = "gym_data";
      } else if (_activeCategory == "YOGA") {
        mainCol = "yoga_min";
        jsonCol = "yoga_data";
      } else if (_activeCategory == "SPORTS") {
        mainCol = "sports_min";
        jsonCol = "sports_data";
      }

      // 3. Fix Null Receiver Error: Safely access existing data
      final existingData = (_monthData.isNotEmpty && _activeDayIndex < _monthData.length)
          ? (_monthData[_activeDayIndex] ?? {})
          : {};

      // 4. Update JSON data (Incrementing value)
      Map<String, dynamic> currentJson = Map<String, dynamic>.from(existingData[jsonCol] ?? {});
      String activityKey = _selectedActivity!.toLowerCase().replaceAll(" ", "_");
      currentJson[activityKey] = (currentJson[activityKey] ?? 0) + inputValue;

      // 5. Update Main Total Column
      int currentTotal = (existingData[mainCol] ?? 0);
      int newTotal = currentTotal + inputValue;

      // 6. Push to Supabase with Conflict Resolution
      await _upsertActivityLog(user.id, dateStr, {
        mainCol: newTotal,
        jsonCol: currentJson,
      });

      // 7. GOAL CELEBRATION TRIGGER
      // Accessing _userTargets with null-safety
      double targetValue = (_userTargets != null && _userTargets!.containsKey(mainCol))
          ? (_userTargets![mainCol]?.toDouble() ?? 0.0)
          : 0.0;

      if (currentTotal < targetValue && newTotal >= targetValue && targetValue > 0) {
        _showGoalCelebration(_selectedActivity!);
      }

      // 8. Reset UI and Refresh View
      _dynamicInputController.clear();
      setState(() {
        _selectedActivity = null;
        _isAddingMore = false;
      });

      await _fetchMonthData();

    } catch (e) {
      debugPrint("Submit Error: $e");
    } finally {
      setState(() => _isLoading = false);
    }
  }

  int _recordDay(Map<String, dynamic>? record) {
    if (record == null) return 0;
    final explicitDay = _safeInt(record['day']);
    if (explicitDay > 0) return explicitDay;
    final rawDate = record['date']?.toString();
    if (rawDate == null || rawDate.trim().isEmpty) return 0;
    return DateTime.tryParse(rawDate.trim())?.day ?? 0;
  }

  Future<void> _navigateToWorkout(
    String type, {
    bool isIndoor = false,
    VoidCallback? onReturned,
  }) async {
    final saved = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => WorkoutScreen(
          activityType: type,
          isIndoor: isIndoor,
        ),
      ),
    );
    if (!mounted) return;
    if (!widget.skipInitialFetches) {
      await _fetchMonthData();
    }
    if (!mounted) return;
    if (saved == true) {
      ref.invalidate(runJogHistoryProvider);
      ref.invalidate(normalizedHealthDataProvider);
    }
    onReturned?.call();
  }

  void _changeMonth(int delta) {
    DateTime target = DateTime(_selectedYear, _selectedMonth + delta);
    if (target.isBefore(_minDate) || target.isAfter(_maxDate)) return;
    setState(() {
      _selectedMonth = target.month;
      _selectedYear = target.year;
    });
    _fetchMonthData();
  }

  // Logic to calculate totals based on selection
  Map<String, double> _calculateFilteredTotals() {
    double steps = 0;
    double gym = 0;
    double sports = 0;
    double yoga = 0;

    if (_monthData.isEmpty) {
      return {"steps": 0, "distance": 0, "calories": 0};
    }

    if (_selectedFilter == "Day") {
      final dayData = _monthData[_activeDayIndex];
      steps = (dayData?['steps'] ?? 0).toDouble();
      gym = (dayData?['gym_min'] ?? 0).toDouble();
      sports = (dayData?['sports_min'] ?? 0).toDouble();
      yoga = (dayData?['yoga_min'] ?? 0).toDouble();
    } else if (_selectedFilter == "Week") {
      // Calculate start and end of the current week relative to active day
      int start = math.max(0, _activeDayIndex - 6);
      for (int i = start; i <= _activeDayIndex; i++) {
        steps += (_monthData[i]?['steps'] ?? 0);
        gym += (_monthData[i]?['gym_min'] ?? 0);
        sports += (_monthData[i]?['sports_min'] ?? 0);
        yoga += (_monthData[i]?['yoga_min'] ?? 0);
      }
    } else {
      // Month total
      for (var day in _monthData) {
        steps += (day?['steps'] ?? 0);
        gym += (day?['gym_min'] ?? 0);
        sports += (day?['sports_min'] ?? 0);
        yoga += (day?['yoga_min'] ?? 0);
      }
    }

    // Formulas matching your calorie logic
    double distance = steps * 0.0008; // Roughly 0.8 meters per step -> km
    double calories = (steps * 0.04) + (gym * 6.0) + (yoga * 3.0) + (sports * 8.0);

    return {"steps": steps, "distance": distance, "calories": calories};
  }

  double _safeDouble(dynamic val, [double fallback = 0.0]) {
    if (val == null) return fallback;
    if (val is num) {
      final d = val.toDouble();
      return d.isNaN || d.isInfinite ? fallback : d;
    }
    return double.tryParse(val.toString().trim()) ?? fallback;
  }

  int _safeInt(dynamic val, [int fallback = 0]) {
    if (val == null) return fallback;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString().trim()) ??
        double.tryParse(val.toString().trim())?.toInt() ??
        fallback;
  }

  String _formatNumber(int value) {
    return NumberFormat('#,###').format(value);
  }

  double _extractJsonMinutes(dynamic raw) {
    if (raw == null) return 0.0;
    if (raw is Map && raw['time'] != null) {
      final str = raw['time'].toString();
      if (str.contains(':')) {
        final parts = str.split(':');
        if (parts.length == 2) {
          final m = int.tryParse(parts[0]) ?? 0;
          final s = int.tryParse(parts[1]) ?? 0;
          return m + (s / 60.0);
        }
      }
      return double.tryParse(str.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
    }
    return 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = _ActivityAdaptiveTheme.of(context);
    final normalizedAsync = widget.skipInitialFetches
        ? null
        : ref.watch(normalizedHealthDataProvider);
    final normalizedData = normalizedAsync?.valueOrNull;
    final normalizedAct = normalizedData?.activity;

    final Map<String, dynamic> dayData =
        (_monthData.isNotEmpty && _activeDayIndex < _monthData.length)
            ? (_monthData[_activeDayIndex] ?? <String, dynamic>{})
            : <String, dynamic>{};

    final now = DateTime.now();
    final bool isViewingToday = _selectedYear == now.year &&
        _selectedMonth == now.month &&
        _activeDayIndex == now.day - 1;

    final int monthDaySteps = _safeInt(dayData['steps']);
    final int engineSteps = (normalizedAct != null && normalizedAct.steps.isValid)
        ? normalizedAct.steps.value!.round()
        : 0;
    final int hcSteps = (_hcTodaySteps != null && _hcTodaySteps! > 0)
        ? _hcTodaySteps!
        : 0;
    final int steps = monthDaySteps > 0
        ? monthDaySteps
        : (isViewingToday
            ? (hcSteps > 0 ? hcSteps : engineSteps)
            : 0);

    final int engineGoal = _safeInt(
      normalizedData?.targetsRaw['target_steps'],
      10000,
    );
    final int stepGoal = _safeInt(
      _userTargets['steps'],
      engineGoal,
    ).clamp(1, 1000000);
    final double stepProgress = (steps / stepGoal).clamp(0.0, 1.0);
    final int stepPercent = (stepProgress * 100).round();

    final double gymMin = _safeDouble(dayData['gym_min']) > 0
        ? _safeDouble(dayData['gym_min'])
        : (isViewingToday && normalizedAct?.gymMinutes.isValid == true
            ? normalizedAct!.gymMinutes.value!
            : 0.0);
    final double yogaMin = _safeDouble(dayData['yoga_min']) > 0
        ? _safeDouble(dayData['yoga_min'])
        : (isViewingToday && normalizedAct?.yogaMinutes.isValid == true
            ? normalizedAct!.yogaMinutes.value!
            : 0.0);
    final double sportsMin = _safeDouble(dayData['sports_min']) > 0
        ? _safeDouble(dayData['sports_min'])
        : (isViewingToday && normalizedAct?.sportsMinutes.isValid == true
            ? normalizedAct!.sportsMinutes.value!
            : 0.0);
    final double runMin = _extractJsonMinutes(dayData['run_data']) > 0
        ? _extractJsonMinutes(dayData['run_data'])
        : (isViewingToday && normalizedAct?.runMinutes.isValid == true
            ? normalizedAct!.runMinutes.value!
            : 0.0);
    final double jogMin = _extractJsonMinutes(dayData['jog_data']) > 0
        ? _extractJsonMinutes(dayData['jog_data'])
        : (isViewingToday && normalizedAct?.jogMinutes.isValid == true
            ? normalizedAct!.jogMinutes.value!
            : 0.0);
    final double walkMin = steps / 100.0;
    final double runDistKm = dayData['run_data'] is Map
        ? _safeDouble(dayData['run_data']['distance_km'])
        : 0.0;
    final double jogDistKm = dayData['jog_data'] is Map
        ? _safeDouble(dayData['jog_data']['distance_km'])
        : 0.0;

    final double distanceKm = (steps * 0.0008) + runDistKm + jogDistKm;
    final double caloriesKcal = (steps * 0.04) +
        (gymMin * 6.0) +
        (yogaMin * 3.0) +
        (sportsMin * 8.0) +
        (runMin * 10.0) +
        (jogMin * 8.0);
    final int activeMinutes = (gymMin + yogaMin + sportsMin + runMin + jogMin + (steps > 0 ? walkMin : 0)).round();
    final double activeHours = activeMinutes / 60.0;

    return Scaffold(
      backgroundColor: theme.scaffoldBg,
      bottomNavigationBar: _buildBottomNavBar(theme),
      body: Stack(
        children: [
          _buildAnimatedBackground(theme),
          SafeArea(
            child: SingleChildScrollView(
              controller: _mainScrollController,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDashboardHeader(theme),
                  const SizedBox(height: 18),
                  _buildTodaysActivityCard(
                    theme: theme,
                    steps: steps,
                    stepGoal: stepGoal,
                    progress: stepProgress,
                    percent: stepPercent,
                  ),
                  const SizedBox(height: 16),
                  _buildActivityStatsGrid(
                    theme: theme,
                    distanceKm: distanceKm,
                    caloriesKcal: caloriesKcal,
                    activeMinutes: activeMinutes,
                    activeHours: activeHours,
                  ),
                  const SizedBox(height: 20),
                  _buildActivityBreakdownSection(
                    theme: theme,
                    walkMin: walkMin,
                    runMin: runMin + jogMin,
                    gymMin: gymMin,
                    yogaSportsMin: yogaMin + sportsMin,
                  ),
                  const SizedBox(height: 20),
                  _buildNavigationCard(
                    theme: theme,
                    icon: Icons.bar_chart_rounded,
                    title: "View Activity",
                    subtitle: "Track your progress and insights.",
                    onTap: () => _openViewActivitySheet(theme),
                  ),
                  const SizedBox(height: 12),
                  _buildNavigationCard(
                    theme: theme,
                    icon: Icons.calendar_month_rounded,
                    title: "Activity Calendar",
                    subtitle: "View your activity calendar.",
                    onTap: () => _openActivityCalendarSheet(theme),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardHeader(_ActivityAdaptiveTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                if (Navigator.canPop(context))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Icon(Icons.arrow_back_ios_new_rounded, color: theme.secondaryText, size: 18),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: theme.primaryAccent.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.directions_run_rounded, color: theme.primaryAccent, size: 20),
                ),
                const SizedBox(width: 8),
                Text(
                  "SetMeFit",
                  style: TextStyle(
                    color: theme.primaryText,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
            IconButton(
              onPressed: _fetchMonthData,
              icon: Icon(Icons.notifications_none_rounded, color: theme.primaryText, size: 24),
              tooltip: "Refresh Activity",
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          "Activity",
          style: TextStyle(
            color: theme.primaryText,
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          "Move more. Live healthier.",
          style: TextStyle(
            color: theme.mutedText,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildTodaysActivityCard({
    required _ActivityAdaptiveTheme theme,
    required int steps,
    required int stepGoal,
    required double progress,
    required int percent,
  }) {
    final String statusLabel = percent >= 100
        ? "Goal Met"
        : (percent >= 40 ? "On Track" : "Keep Moving");

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.cardBorder),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            theme.cardBg,
            theme.primaryAccent.withOpacity(theme.isDark ? 0.08 : 0.04),
          ],
        ),
        boxShadow: theme.cardShadow,
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  "Today's Activity",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: theme.primaryAccent.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: theme.primaryAccent.withOpacity(0.35)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: theme.primaryAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusLabel,
                      style: TextStyle(
                        color: theme.primaryAccent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 140,
                height: 140,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(140, 140),
                      painter: _StepArcPainter(
                        progress: progress,
                        accentColor: theme.primaryAccent,
                        trackColor: theme.isDark
                            ? Colors.white.withOpacity(0.08)
                            : const Color(0xFF0F172A).withOpacity(0.08),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.directions_walk_rounded, color: theme.primaryAccent, size: 22),
                        const SizedBox(height: 4),
                        Text(
                          _formatNumber(steps),
                          style: TextStyle(
                            color: theme.primaryText,
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.5,
                          ),
                        ),
                        Text(
                          "Steps",
                          style: TextStyle(
                            color: theme.mutedText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Goal:",
                      style: TextStyle(
                        color: theme.mutedText,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatNumber(stepGoal),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.primaryText,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: theme.isDark
                  ? Colors.white.withOpacity(0.08)
                  : const Color(0xFF0F172A).withOpacity(0.08),
              valueColor: AlwaysStoppedAnimation<Color>(theme.primaryAccent),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "$percent% of daily goal",
            style: TextStyle(
              color: theme.primaryAccent,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityStatsGrid({
    required _ActivityAdaptiveTheme theme,
    required double distanceKm,
    required double caloriesKcal,
    required int activeMinutes,
    required double activeHours,
  }) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildStatMiniCard(
                theme: theme,
                icon: Icons.location_on_rounded,
                iconColor: theme.primaryAccent,
                value: "${distanceKm.toStringAsFixed(1)} km",
                label: "Distance",
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildStatMiniCard(
                theme: theme,
                icon: Icons.local_fire_department_rounded,
                iconColor: theme.orangeAccent,
                value: "${caloriesKcal.round()} kcal",
                label: "Calories",
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildStatMiniCard(
                theme: theme,
                icon: Icons.access_time_filled_rounded,
                iconColor: theme.blueAccent,
                value: "$activeMinutes min",
                label: "Active Time",
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildStatMiniCard(
                theme: theme,
                icon: Icons.bolt_rounded,
                iconColor: theme.blueAccent,
                value: "${activeHours.toStringAsFixed(1)} hrs",
                label: "Active Hours",
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatMiniCard({
    required _ActivityAdaptiveTheme theme,
    required IconData icon,
    required Color iconColor,
    required String value,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.cardBorder),
        boxShadow: theme.cardShadow,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.mutedText,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityBreakdownSection({
    required _ActivityAdaptiveTheme theme,
    required double walkMin,
    required double runMin,
    required double gymMin,
    required double yogaSportsMin,
  }) {
    final double total = walkMin + runMin + gymMin + yogaSportsMin;
    int pct(double val) => total <= 0 ? 0 : ((val / total) * 100).round().clamp(0, 100);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.cardBorder),
        boxShadow: theme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Activity Breakdown",
            style: TextStyle(
              color: theme.primaryText,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          _buildBreakdownRow(theme, "Walking", pct(walkMin), theme.primaryAccent),
          const SizedBox(height: 10),
          _buildBreakdownRow(theme, "Running", pct(runMin), theme.blueAccent),
          const SizedBox(height: 10),
          _buildBreakdownRow(theme, "Gym", pct(gymMin), theme.purpleAccent),
          const SizedBox(height: 10),
          _buildBreakdownRow(theme, "Yoga / Sports", pct(yogaSportsMin), theme.orangeAccent),
        ],
      ),
    );
  }

  Widget _buildBreakdownRow(
    _ActivityAdaptiveTheme theme,
    String label,
    int percent,
    Color color,
  ) {
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 96,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.secondaryText,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: (percent / 100.0).clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: theme.isDark
                  ? Colors.white.withOpacity(0.08)
                  : const Color(0xFF0F172A).withOpacity(0.08),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 38,
          child: Text(
            "$percent%",
            textAlign: TextAlign.right,
            style: TextStyle(
              color: theme.primaryText,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNavigationCard({
    required _ActivityAdaptiveTheme theme,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: theme.cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.cardBorder),
          boxShadow: theme.cardShadow,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.primaryAccent.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: theme.primaryAccent, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: theme.primaryText,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: theme.mutedText,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: theme.mutedText, size: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNavBar(_ActivityAdaptiveTheme theme) {
    return Container(
      decoration: BoxDecoration(
        color: theme.cardBg,
        border: Border(top: BorderSide(color: theme.cardBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildNavItem(theme, Icons.home_outlined, "Home", false, () {
                if (Navigator.canPop(context)) Navigator.pop(context);
              }),
              _buildNavItem(theme, Icons.directions_run_rounded, "Activity", true, () {}),
              _buildNavItem(theme, Icons.favorite_border_rounded, "Health", false, () {
                _openViewActivitySheet(theme);
              }),
              _buildNavItem(theme, Icons.person_outline_rounded, "Profile", false, () {
                _openActivityCalendarSheet(theme);
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(
    _ActivityAdaptiveTheme theme,
    IconData icon,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final color = selected ? theme.primaryAccent : theme.mutedText;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openViewActivitySheet(_ActivityAdaptiveTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          return Scaffold(
            backgroundColor: sheetTheme.scaffoldBg,
            body: Stack(
              children: [
                _buildAnimatedBackground(sheetTheme),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final h = constraints.maxHeight;
                      final isCompact = h < 680;
                      final hPad = isCompact ? 16.0 : 18.0;
                      final vPadTop = isCompact ? 4.0 : 8.0;
                      final vPadBottom = isCompact ? 10.0 : 14.0;
                      final gridSpacing = isCompact ? 8.0 : 10.0;
                      final navSpacing = isCompact ? 8.0 : 10.0;

                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          hPad,
                          vPadTop,
                          hPad,
                          vPadBottom,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: isCompact ? 36 : 40,
                              child: Row(
                                children: [
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 36,
                                    ),
                                    onPressed: () => Navigator.pop(ctx),
                                    icon: Icon(
                                      Icons.arrow_back_ios_new_rounded,
                                      color: sheetTheme.primaryText,
                                      size: 19,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      "Activity",
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: sheetTheme.primaryText,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 36),
                                ],
                              ),
                            ),
                            SizedBox(height: isCompact ? 4 : 6),
                            Text(
                              "Choose an Activity",
                              style: TextStyle(
                                color: sheetTheme.primaryText,
                                fontSize: isCompact ? 22 : 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              "Track, explore and achieve your fitness goals",
                              style: TextStyle(
                                color: sheetTheme.mutedText,
                                fontSize: isCompact ? 12.5 : 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            SizedBox(height: isCompact ? 10 : 12),
                            Expanded(
                              child: Column(
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.directions_walk_rounded,
                                            title: "Walking",
                                            description:
                                                "Track your steps and distance",
                                            accentColor:
                                                sheetTheme.primaryAccent,
                                            isCompact: isCompact,
                                            onTap: () => Navigator.of(ctx).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    WalkingDashboardPage(
                                                  initialStepGoal: _safeInt(
                                                    _userTargets['steps'],
                                                    10000,
                                                  ),
                                                  skipAutoSync:
                                                      widget.skipInitialFetches,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        SizedBox(width: gridSpacing),
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.directions_run_rounded,
                                            title: "Running &\nJogging",
                                            description: "Go further, faster",
                                            accentColor: sheetTheme.blueAccent,
                                            isCompact: isCompact,
                                            onTap: () =>
                                                _openRunningJoggingSheet(
                                              sheetTheme,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(height: gridSpacing),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.directions_bike_rounded,
                                            title: "Cycling",
                                            description: "Ride and explore",
                                            accentColor:
                                                const Color(0xFF06B6D4),
                                            isCompact: isCompact,
                                            onTap: () =>
                                                _openDetailedTrackingSheet(
                                              sheetTheme,
                                              initialCategory: "EXERCISES",
                                            ),
                                          ),
                                        ),
                                        SizedBox(width: gridSpacing),
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.fitness_center_rounded,
                                            title: "Workout &\nGym",
                                            description: "Build strength",
                                            accentColor:
                                                sheetTheme.purpleAccent,
                                            isCompact: isCompact,
                                            onTap: () =>
                                                _openWorkoutGymPage(
                                              sheetTheme,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(height: gridSpacing),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.self_improvement_rounded,
                                            title: "Yoga &\nFlexibility",
                                            description: "Stretch and relax",
                                            accentColor:
                                                const Color(0xFF8B5CF6),
                                            isCompact: isCompact,
                                            onTap: () =>
                                                _openYogaFlexibilityPage(
                                              sheetTheme,
                                            ),
                                          ),
                                        ),
                                        SizedBox(width: gridSpacing),
                                        Expanded(
                                          child: _buildActivitySelectionCard(
                                            theme: sheetTheme,
                                            icon: Icons.emoji_events_rounded,
                                            title: "Sports & Other",
                                            description:
                                                "Play your favourite sports",
                                            accentColor:
                                                sheetTheme.orangeAccent,
                                            isCompact: isCompact,
                                            onTap: () =>
                                                _openDetailedTrackingSheet(
                                              sheetTheme,
                                              initialCategory: "SPORTS",
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: isCompact ? 10 : 12),
                            _buildNavigationCard(
                              theme: sheetTheme,
                              icon: Icons.insights_rounded,
                              title: "Progress & Analytics",
                              subtitle: "View detailed insights and graphs",
                              onTap: () => _openProgressAnalyticsPage(
                                sheetTheme,
                              ),
                            ),
                            SizedBox(height: navSpacing),
                            _buildNavigationCard(
                              theme: sheetTheme,
                              icon: Icons.emoji_events_rounded,
                              title: "Achievements & Challenges",
                              subtitle: "Earn badges and stay motivated",
                              onTap: () => _openAchievementsSheet(sheetTheme),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildActivitySelectionCard({
    required _ActivityAdaptiveTheme theme,
    required IconData icon,
    required String title,
    required String description,
    required Color accentColor,
    required VoidCallback onTap,
    bool isCompact = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: isCompact ? 10 : 12,
          vertical: isCompact ? 8 : 10,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: accentColor.withOpacity(0.28)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accentColor.withOpacity(theme.isDark ? 0.18 : 0.12),
              theme.cardBg,
            ],
          ),
          boxShadow: theme.cardShadow,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: accentColor, size: isCompact ? 28 : 32),
            SizedBox(height: isCompact ? 5 : 7),
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.primaryText,
                fontSize: isCompact ? 13.5 : 14.5,
                fontWeight: FontWeight.w800,
                height: 1.12,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              description,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.mutedText,
                fontSize: isCompact ? 10.5 : 11,
                fontWeight: FontWeight.w500,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openDetailedTrackingSheet(
    _ActivityAdaptiveTheme theme, {
    required String initialCategory,
    bool showHealthConnect = false,
    bool showHistory = false,
  }) {
    setState(() => _activeCategory = initialCategory);
    if (showHealthConnect && !widget.skipInitialFetches) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncHealthConnectSteps(silent: true);
      });
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.scaffoldBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          _activeSheetSetState = setSheetState;
          return DraggableScrollableSheet(
          initialChildSize: 0.9,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, scrollCtrl) => Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.mutedText.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              _buildHeader(theme),
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollCtrl,
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    children: [
                      if (showHistory) _buildTopSummarySection(theme),
                      const SizedBox(height: 10),
                      _buildInsightPager(theme),
                      if (showHistory) ...[
                        const SizedBox(height: 10),
                        Divider(color: theme.dividerColor, thickness: 1, indent: 20, endIndent: 20),
                        _buildHistoryFilterSection(theme),
                      ],
                      if (showHealthConnect) _buildHealthConnectStepSection(theme),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        },
      ),
    ).whenComplete(() => _activeSheetSetState = null);
  }

  void _openRunningJoggingSheet(_ActivityAdaptiveTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          bool isRunning = true;
          bool isOutdoor = true;
          bool isWeeklyGraph = true;
          return Consumer(
            builder: (ctx, sheetRef, _) {
              final AsyncValue<List<DailyActivitySummary>>? historyAsync =
                  widget.skipInitialFetches
                      ? null
                      : sheetRef.watch(runJogHistoryProvider);

              return StatefulBuilder(
                builder: (ctx, setRunState) {
                  final validRecords =
                      _monthData.whereType<Map<String, dynamic>>().toList();
                  final String dataKey = isRunning ? 'run_data' : 'jog_data';
                  final String legacyDistKey =
                      isRunning ? 'run_distance_km' : 'jog_distance_km';
                  final String legacyMinKey =
                      isRunning ? 'run_minutes' : 'jog_minutes';
                  final double calRate = isRunning ? 10.0 : 8.0;

                  final bool isHistoryLoading =
                      historyAsync?.isLoading ?? false;
                  final Object? historyError = historyAsync?.error;
                  final bool isMonthlyScopeOnly =
                      widget.skipInitialFetches || historyError != null;

                  final List<Map<String, dynamic>> historySourceRows;
                  if (historyAsync != null && historyAsync.hasValue) {
                    historySourceRows =
                        historyAsync.requireValue.map((s) => s.rawRow).toList();
                  } else {
                    historySourceRows = validRecords;
                  }

                  double longestDistance = 0.0;
                  int maxCalories = 0;
                  int longestSecs = 0;
                  final List<Map<String, dynamic>> recentEntries = [];

                  for (final r in historySourceRows) {
                    final map = r[dataKey] is Map ? r[dataKey] as Map : null;
                    final double d =
                        (map != null ? _safeDouble(map['distance_km']) : 0.0) +
                            _safeDouble(r[legacyDistKey]);
                    final int secs = map != null &&
                            map['duration_seconds'] != null
                        ? _safeInt(map['duration_seconds'])
                        : ((_extractJsonMinutes(r[dataKey]) +
                                    _safeInt(r[legacyMinKey])) *
                                60)
                            .round();

                    if (d > 0 || secs > 0) {
                      if (d > 0 && d > longestDistance) longestDistance = d;
                      if (secs > longestSecs) longestSecs = secs;
                      final int estCal = ((secs / 60.0) * calRate).round();
                      if (estCal > maxCalories) maxCalories = estCal;

                      DateTime? parsedDate = DateTime.tryParse(
                        (r['date'] ?? '').toString().trim(),
                      );
                      if (parsedDate == null) {
                        final day = _recordDay(r);
                        if (day > 0) {
                          parsedDate =
                              DateTime(_selectedYear, _selectedMonth, day);
                        }
                      }
                      if (parsedDate != null) {
                        final normalizedDate = DateTime(
                          parsedDate.year,
                          parsedDate.month,
                          parsedDate.day,
                        );
                        recentEntries.add({
                          'date': normalizedDate,
                          'distance': d,
                          'seconds': secs,
                          'calories': estCal,
                        });
                      }
                    }
                  }
                  recentEntries.sort(
                    (a, b) => (b['date'] as DateTime)
                        .compareTo(a['date'] as DateTime),
                  );

              final now = DateTime.now();
              final todayRec =
                  validRecords.cast<Map<String, dynamic>?>().firstWhere(
                        (r) => _recordDay(r) == now.day,
                        orElse: () => null,
                      );
              final todayMap =
                  todayRec?[dataKey] is Map ? todayRec![dataKey] as Map : null;
              final double todayDist =
                  (todayMap != null ? _safeDouble(todayMap['distance_km']) : 0.0) +
                      _safeDouble(todayRec?[legacyDistKey]);
              final int todaySecs =
                  todayMap != null && todayMap['duration_seconds'] != null
                      ? _safeInt(todayMap['duration_seconds'])
                      : ((_extractJsonMinutes(todayRec?[dataKey]) +
                                  _safeInt(todayRec?[legacyMinKey])) *
                              60)
                          .round();

              final int todayCalories = ((todaySecs / 60.0) * calRate).round();
              final String todayDurStr =
                  "${(todaySecs ~/ 60).toString().padLeft(2, '0')}:${(todaySecs % 60).toString().padLeft(2, '0')}";
              String avgPaceStr = "--:-- /km";
              if (todayDist > 0 && todaySecs > 0) {
                final secPerKm = todaySecs / todayDist;
                avgPaceStr =
                    "${(secPerKm ~/ 60).toString().padLeft(2, '0')}:${(secPerKm % 60).toStringAsFixed(0).padLeft(2, '0')} /km";
              }

              // Build weekly (7 days) or monthly (4 weeks) bars
              final List<MapEntry<String, double>> graphBars = [];
              if (isWeeklyGraph) {
                const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
                final monday = now.subtract(Duration(days: now.weekday - 1));
                for (int i = 0; i < 7; i++) {
                  final d = monday.add(Duration(days: i));
                  final rec = validRecords.cast<Map<String, dynamic>?>().firstWhere(
                        (r) => _recordDay(r) == d.day,
                        orElse: () => null,
                      );
                  final map = rec?[dataKey] is Map ? rec![dataKey] as Map : null;
                  final val =
                      (map != null ? _safeDouble(map['distance_km']) : 0.0) +
                          _safeDouble(rec?[legacyDistKey]);
                  graphBars.add(MapEntry(dayNames[i], val));
                }
              } else {
                for (int w = 0; w < 4; w++) {
                  final startDay = w * 7 + 1;
                  final endDay = (w == 3) ? 31 : (w + 1) * 7;
                  double sum = 0.0;
                  for (final r in validRecords) {
                    final day = _recordDay(r);
                    if (day >= startDay && day <= endDay) {
                      final map = r[dataKey] is Map ? r[dataKey] as Map : null;
                      sum += (map != null
                              ? _safeDouble(map['distance_km'])
                              : 0.0) +
                          _safeDouble(r[legacyDistKey]);
                    }
                  }
                  graphBars.add(MapEntry("W${w + 1}", sum));
                }
              }
              final double maxBarVal = graphBars.fold<double>(
                1.0,
                (m, e) => e.value > m ? e.value : m,
              );

              return Scaffold(
                backgroundColor: sheetTheme.scaffoldBg,
                body: Stack(
                  children: [
                    _buildAnimatedBackground(sheetTheme),
                    SafeArea(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: sheetTheme.primaryText,
                                    size: 20,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    "Running & Jogging",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _openDetailedTrackingSheet(
                                    sheetTheme,
                                    initialCategory: "EXERCISES",
                                    showHistory: true,
                                  ),
                                  icon: Icon(
                                    Icons.settings_rounded,
                                    color: sheetTheme.primaryText,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            // Running / Jogging selection tabs
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () =>
                                          setRunState(() => isRunning = true),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isRunning
                                              ? sheetTheme.primaryAccent
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          "Running",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: isRunning
                                                ? Colors.black
                                                : sheetTheme.primaryText,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () =>
                                          setRunState(() => isRunning = false),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: !isRunning
                                              ? sheetTheme.primaryAccent
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          "Jogging",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: !isRunning
                                                ? Colors.black
                                                : sheetTheme.primaryText,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            // Outdoor / Indoor selection
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () =>
                                          setRunState(() => isOutdoor = true),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isOutdoor
                                              ? sheetTheme.primaryAccent
                                                  .withOpacity(0.22)
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          "Outdoor",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: isOutdoor
                                                ? sheetTheme.primaryAccent
                                                : sheetTheme.mutedText,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () =>
                                          setRunState(() => isOutdoor = false),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: !isOutdoor
                                              ? sheetTheme.primaryAccent
                                                  .withOpacity(0.22)
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          "Indoor",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: !isOutdoor
                                                ? sheetTheme.primaryAccent
                                                : sheetTheme.mutedText,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 14,
                              runSpacing: 10,
                              alignment: WrapAlignment.spaceAround,
                              children: [
                                _buildRunMetric(
                                  todayDist.toStringAsFixed(2),
                                  "Distance (km)",
                                  sheetTheme,
                                ),
                                _buildRunMetric(
                                  todayDurStr,
                                  "Duration",
                                  sheetTheme,
                                ),
                                _buildRunMetric(
                                  "$todayCalories",
                                  "Calories",
                                  sheetTheme,
                                ),
                                _buildRunMetric(
                                  avgPaceStr,
                                  "Avg Pace",
                                  sheetTheme,
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            Center(
                              child: Container(
                                width: 156,
                                height: 156,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: sheetTheme.primaryAccent,
                                    width: 6,
                                  ),
                                  color: sheetTheme.cardBg.withOpacity(0.55),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      isRunning
                                          ? Icons.directions_run_rounded
                                          : Icons.directions_walk_rounded,
                                      color: sheetTheme.primaryAccent,
                                      size: 38,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      "Ready",
                                      style: TextStyle(
                                        color: sheetTheme.primaryAccent,
                                        fontSize: 21,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      isOutdoor ? "GPS Mode" : "Indoor Mode",
                                      style: TextStyle(
                                        color: sheetTheme.mutedText,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: () => _navigateToWorkout(
                                  dataKey,
                                  isIndoor: !isOutdoor,
                                  onReturned: () {
                                    if (ctx.mounted) setRunState(() {});
                                  },
                                ),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.black,
                                ),
                                label: Text(
                                  isRunning ? "Start Run" : "Start Jogging",
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: sheetTheme.primaryAccent,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(26),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            // Weekly / Monthly Progress Graph
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    "Progress Graph",
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Row(
                                  children: [
                                    GestureDetector(
                                      onTap: () =>
                                          setRunState(() => isWeeklyGraph = true),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isWeeklyGraph
                                              ? sheetTheme.primaryAccent
                                              : sheetTheme.cardBg,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          "Weekly",
                                          style: TextStyle(
                                            color: isWeeklyGraph
                                                ? Colors.black
                                                : sheetTheme.mutedText,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: () => setRunState(
                                          () => isWeeklyGraph = false),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: !isWeeklyGraph
                                              ? sheetTheme.primaryAccent
                                              : sheetTheme.cardBg,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          "Monthly",
                                          style: TextStyle(
                                            color: !isWeeklyGraph
                                                ? Colors.black
                                                : sheetTheme.mutedText,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              height: 110,
                              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: graphBars.map((e) {
                                  final ratio = (e.value / maxBarVal).clamp(0.0, 1.0);
                                  return Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Container(
                                        width: 16,
                                        height: (58 * ratio).clamp(4.0, 58.0),
                                        decoration: BoxDecoration(
                                          color: sheetTheme.primaryAccent,
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        e.key,
                                        style: TextStyle(
                                          color: sheetTheme.mutedText,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    ],
                                  );
                                }).toList(),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    isMonthlyScopeOnly
                                        ? "Personal Records (This Month)"
                                        : "Personal Records",
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () =>
                                      _openProgressAnalyticsPage(sheetTheme),
                                  child: Text(
                                    "View All >",
                                    style: TextStyle(
                                      color: sheetTheme.mutedText,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (isHistoryLoading)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Center(child: CircularProgressIndicator()),
                              )
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildRecordMiniCard(
                                      sheetTheme,
                                      Icons.emoji_events_rounded,
                                      const Color(0xFFFACC15),
                                      "${longestDistance.toStringAsFixed(1)} km",
                                      "Best Daily Distance",
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildRecordMiniCard(
                                      sheetTheme,
                                      Icons.timer_rounded,
                                      sheetTheme.blueAccent,
                                      "${(longestSecs ~/ 60).toString().padLeft(2, '0')}:${(longestSecs % 60).toString().padLeft(2, '0')}",
                                      "Longest Daily Duration",
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildRecordMiniCard(
                                      sheetTheme,
                                      Icons.local_fire_department_rounded,
                                      sheetTheme.orangeAccent,
                                      "$maxCalories kcal",
                                      "Most Daily Calories",
                                    ),
                                  ),
                                ],
                              ),
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    "Recent Activities",
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () =>
                                      _openProgressAnalyticsPage(sheetTheme),
                                  child: Text(
                                    "View All >",
                                    style: TextStyle(
                                      color: sheetTheme.mutedText,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (historyError != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  "Could not load full history; showing current month.",
                                  style: TextStyle(
                                    color: sheetTheme.orangeAccent,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                            if (isHistoryLoading)
                              const SizedBox.shrink()
                            else if (recentEntries.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: sheetTheme.cardBg,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: sheetTheme.cardBorder),
                                ),
                                child: Text(
                                  isMonthlyScopeOnly
                                      ? "No ${isRunning ? 'running' : 'jogging'} sessions recorded this month."
                                      : "No ${isRunning ? 'running' : 'jogging'} sessions recorded yet.",
                                  style: TextStyle(
                                    color: sheetTheme.mutedText,
                                    fontSize: 12.5,
                                  ),
                                ),
                              )
                            else
                              ...recentEntries.take(3).map((entry) {
                                final secs = entry['seconds'] as int;
                                final dist = entry['distance'] as double;
                                final cals = entry['calories'] as int;
                                final entryDate = entry['date'] as DateTime;
                                final todayDate =
                                    DateTime(now.year, now.month, now.day);
                                final yesterdayDate = todayDate
                                    .subtract(const Duration(days: 1));
                                final dur =
                                    "${(secs ~/ 60).toString().padLeft(2, '0')}:${(secs % 60).toString().padLeft(2, '0')}";
                                final String dateLabel;
                                if (entryDate == todayDate) {
                                  dateLabel = 'Today';
                                } else if (entryDate == yesterdayDate) {
                                  dateLabel = 'Yesterday';
                                } else if (entryDate.year == now.year) {
                                  dateLabel =
                                      DateFormat('MMM d').format(entryDate);
                                } else {
                                  dateLabel =
                                      DateFormat('MMM d, y').format(entryDate);
                                }
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: sheetTheme.cardBg,
                                    borderRadius: BorderRadius.circular(14),
                                    border:
                                        Border.all(color: sheetTheme.cardBorder),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          "${isRunning ? 'Running' : 'Jogging'} · $dateLabel",
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: sheetTheme.primaryText,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          "${dist.toStringAsFixed(2)} km · $dur · $cals kcal",
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.end,
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
            },
          );
        },
      ),
    );
  }

  Widget _buildRunMetric(
    String value,
    String label,
    _ActivityAdaptiveTheme theme,
  ) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            color: theme.primaryText,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            color: theme.mutedText,
            fontSize: 11.5,
          ),
        ),
      ],
    );
  }

  Widget _buildRecordMiniCard(
    _ActivityAdaptiveTheme theme,
    IconData icon,
    Color color,
    String value,
    String label,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.cardBorder),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              color: theme.primaryText,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.mutedText,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }

  void _openWorkoutGymPage(_ActivityAdaptiveTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          return Scaffold(
            backgroundColor: sheetTheme.scaffoldBg,
            body: Stack(
              children: [
                _buildAnimatedBackground(sheetTheme),
                SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: sheetTheme.primaryText,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                "Workout & Gym",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: sheetTheme.primaryText,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 48),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          height: 160,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                sheetTheme.purpleAccent.withOpacity(0.35),
                                sheetTheme.cardBg,
                              ],
                            ),
                            border: Border.all(color: sheetTheme.cardBorder),
                          ),
                          child: Center(
                            child: Icon(
                              Icons.fitness_center_rounded,
                              color: sheetTheme.purpleAccent,
                              size: 68,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          "Track Your Workouts",
                          style: TextStyle(
                            color: sheetTheme.primaryText,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "Strength, cardio or HIIT — we've got you covered!",
                          style: TextStyle(
                            color: sheetTheme.mutedText,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 18),
                        _buildNavigationCard(
                          theme: sheetTheme,
                          icon: Icons.fitness_center_rounded,
                          title: "Start a Workout",
                          subtitle: "Track exercises, sets & reps",
                          onTap: () => _openDetailedTrackingSheet(
                            sheetTheme,
                            initialCategory: "GYM CORE",
                          ),
                        ),
                        const SizedBox(height: 12),
                        _buildNavigationCard(
                          theme: sheetTheme,
                          icon: Icons.history_rounded,
                          title: "View Workout History",
                          subtitle: "See your past workouts",
                          onTap: () => _openProgressAnalyticsPage(sheetTheme),
                        ),
                        const SizedBox(height: 12),
                        _buildNavigationCard(
                          theme: sheetTheme,
                          icon: Icons.emoji_events_rounded,
                          title: "Personal Records",
                          subtitle: "Your best performances",
                          onTap: () => _openAchievementsSheet(sheetTheme),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openYogaFlexibilityPage(_ActivityAdaptiveTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          return Scaffold(
            backgroundColor: sheetTheme.scaffoldBg,
            body: Stack(
              children: [
                _buildAnimatedBackground(sheetTheme),
                SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: sheetTheme.primaryText,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                "Yoga & Flexibility",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: sheetTheme.primaryText,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 48),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          height: 170,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                const Color(0xFF8B5CF6).withOpacity(0.35),
                                sheetTheme.cardBg,
                              ],
                            ),
                            border: Border.all(color: sheetTheme.cardBorder),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.self_improvement_rounded,
                              color: Color(0xFF8B5CF6),
                              size: 72,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          "Yoga & Flexibility",
                          style: TextStyle(
                            color: sheetTheme.primaryText,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          "Improve flexibility, reduce stress and find your balance.",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: sheetTheme.mutedText,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: () => _openDetailedTrackingSheet(
                              sheetTheme,
                              initialCategory: "YOGA",
                            ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                            ),
                            label: const Text(
                              "Start Yoga Session",
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF8B5CF6),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(26),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              "Session Types",
                              style: TextStyle(
                                color: sheetTheme.primaryText,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            GestureDetector(
                              onTap: () => _openDetailedTrackingSheet(
                                sheetTheme,
                                initialCategory: "YOGA",
                              ),
                              child: Text(
                                "View All >",
                                style: TextStyle(
                                  color: sheetTheme.mutedText,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildYogaSessionCard(
                                sheetTheme,
                                Icons.self_improvement_rounded,
                                "Basic Yoga",
                                () => _openDetailedTrackingSheet(
                                  sheetTheme,
                                  initialCategory: "YOGA",
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildYogaSessionCard(
                                sheetTheme,
                                Icons.accessibility_new_rounded,
                                "Stretching",
                                () => _openDetailedTrackingSheet(
                                  sheetTheme,
                                  initialCategory: "YOGA",
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildYogaSessionCard(
                                sheetTheme,
                                Icons.spa_rounded,
                                "Meditation",
                                () => _openDetailedTrackingSheet(
                                  sheetTheme,
                                  initialCategory: "YOGA",
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildYogaSessionCard(
    _ActivityAdaptiveTheme theme,
    IconData icon,
    String title,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
        decoration: BoxDecoration(
          color: theme.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.cardBorder),
        ),
        child: Column(
          children: [
            Icon(icon, color: const Color(0xFF8B5CF6), size: 32),
            const SizedBox(height: 8),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.primaryText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openProgressAnalyticsPage(_ActivityAdaptiveTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          int selectedFilter = 1; // 0: Daily, 1: Weekly, 2: Monthly
          return StatefulBuilder(
            builder: (ctx, setPageState) {
              final now = DateTime.now();
              final validRecords = _monthData
                  .whereType<Map<String, dynamic>>()
                  .toList();

              List<Map<String, dynamic>> periodRecords = [];
              List<Map<String, dynamic>> prevRecords = [];
              List<MapEntry<String, int>> chartBars = [];

              if (selectedFilter == 0) {
                // Daily: last 7 days
                for (int i = 6; i >= 0; i--) {
                  final d = now.subtract(Duration(days: i));
                  final dayNum = d.day;
                  final rec = validRecords.cast<Map<String, dynamic>?>().firstWhere(
                        (r) => _recordDay(r) == dayNum,
                        orElse: () => null,
                      );
                  final steps = _safeInt(rec?['steps']);
                  if (rec != null) periodRecords.add(rec);
                  chartBars.add(MapEntry("${d.day}/${d.month}", steps));
                }
              } else if (selectedFilter == 1) {
                // Weekly: Mon - Sun of current week
                const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
                final monday = now.subtract(Duration(days: now.weekday - 1));
                for (int i = 0; i < 7; i++) {
                  final d = monday.add(Duration(days: i));
                  final rec = validRecords.cast<Map<String, dynamic>?>().firstWhere(
                        (r) => _recordDay(r) == d.day,
                        orElse: () => null,
                      );
                  final steps = _safeInt(rec?['steps']);
                  if (rec != null) periodRecords.add(rec);
                  chartBars.add(MapEntry(dayNames[i], steps));
                }
                final prevMonday = monday.subtract(const Duration(days: 7));
                for (int i = 0; i < 7; i++) {
                  final d = prevMonday.add(Duration(days: i));
                  final rec = validRecords.cast<Map<String, dynamic>?>().firstWhere(
                        (r) => _recordDay(r) == d.day,
                        orElse: () => null,
                      );
                  if (rec != null) prevRecords.add(rec);
                }
              } else {
                // Monthly: 4 weekly buckets
                periodRecords = List<Map<String, dynamic>>.from(validRecords);
                for (int w = 0; w < 4; w++) {
                  final startDay = w * 7 + 1;
                  final endDay = (w == 3) ? 31 : (w + 1) * 7;
                  int sum = 0;
                  for (final r in validRecords) {
                    final d = _recordDay(r);
                    if (d >= startDay && d <= endDay) {
                      sum += _safeInt(r['steps']);
                    }
                  }
                  chartBars.add(MapEntry("W${w + 1}", sum));
                }
              }

              int totalSteps = 0;
              double totalDistance = 0.0;
              int totalCalories = 0;
              int totalMinutes = 0;
              for (final r in periodRecords) {
                final s = _safeInt(r['steps']);
                final runMap = r['run_data'] is Map ? r['run_data'] as Map : null;
                final jogMap = r['jog_data'] is Map ? r['jog_data'] as Map : null;
                final runDist = (runMap != null ? _safeDouble(runMap['distance_km']) : 0.0) +
                    _safeDouble(r['run_distance_km']);
                final jogDist = (jogMap != null ? _safeDouble(jogMap['distance_km']) : 0.0) +
                    _safeDouble(r['jog_distance_km']);
                final runM = _extractJsonMinutes(r['run_data']).round() +
                    _safeInt(r['run_minutes']);
                final jogM = _extractJsonMinutes(r['jog_data']).round() +
                    _safeInt(r['jog_minutes']);
                final gymM = _safeInt(r['gym_min']) + _safeInt(r['gym_minutes']);
                final yogaM = _safeInt(r['yoga_min']) + _safeInt(r['yoga_minutes']);
                final sportsM =
                    _safeInt(r['sports_min']) + _safeInt(r['sports_minutes']);

                totalSteps += s;
                totalDistance += (s * 0.00075) + runDist + jogDist;
                final estCal = ((s * 0.04) +
                        (gymM * 6.0) +
                        (yogaM * 3.0) +
                        (sportsM * 8.0) +
                        (runM * 10.0) +
                        (jogM * 8.0))
                    .round();
                totalCalories += _safeInt(r['calories_burned'], estCal);
                totalMinutes +=
                    gymM + yogaM + sportsM + runM + jogM + (s / 100).round();
              }

              int prevSteps = 0;
              for (final r in prevRecords) {
                prevSteps += _safeInt(r['steps']);
              }

              String insightText = "Log more activity to unlock period comparisons.";
              bool isTrendUp = true;
              if (prevSteps > 0 && totalSteps > 0) {
                final pct = (((totalSteps - prevSteps) / prevSteps) * 100).round();
                isTrendUp = pct >= 0;
                insightText = pct >= 0
                    ? "You're $pct% more active than last week!"
                    : "You're ${pct.abs()}% less active than last week.";
              } else if (totalSteps > 0) {
                insightText =
                    "You've logged ${_formatNumber(totalSteps)} steps in this period.";
              }

              int maxBar = 0;
              int maxIndex = -1;
              for (int i = 0; i < chartBars.length; i++) {
                if (chartBars[i].value > maxBar) {
                  maxBar = chartBars[i].value;
                  maxIndex = i;
                }
              }
              final int yMax = maxBar > 10000 ? ((maxBar / 5000).ceil() * 5000) : 10000;
              final int activeHrs = totalMinutes ~/ 60;
              final int activeMins = totalMinutes % 60;

              return Scaffold(
                backgroundColor: sheetTheme.scaffoldBg,
                body: Stack(
                  children: [
                    _buildAnimatedBackground(sheetTheme),
                    SafeArea(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: sheetTheme.primaryText,
                                    size: 20,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    "Progress & Analytics",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 48),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                for (int i = 0; i < 3; i++) ...[
                                  if (i > 0) const SizedBox(width: 10),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => setPageState(() => selectedFilter = i),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 10),
                                        decoration: BoxDecoration(
                                          color: selectedFilter == i
                                              ? sheetTheme.primaryAccent
                                              : sheetTheme.cardBg,
                                          borderRadius: BorderRadius.circular(22),
                                          border: Border.all(
                                            color: selectedFilter == i
                                                ? sheetTheme.primaryAccent
                                                : sheetTheme.cardBorder,
                                          ),
                                        ),
                                        child: Text(
                                          const ['Daily', 'Weekly', 'Monthly'][i],
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: selectedFilter == i
                                                ? Colors.black
                                                : sheetTheme.primaryText,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 18),
                            Text(
                              "Steps Trend",
                              style: TextStyle(
                                color: sheetTheme.primaryText,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: SizedBox(
                                height: 185,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Column(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          "${(yMax / 1000).round()}k",
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 11,
                                          ),
                                        ),
                                        Text(
                                          "${(yMax / 2000).round()}k",
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 11,
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 20),
                                          child: Text(
                                            "0k",
                                            style: TextStyle(
                                              color: sheetTheme.mutedText,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                                        children: List.generate(chartBars.length, (i) {
                                          final val = chartBars[i].value;
                                          final ratio = yMax > 0 ? (val / yMax).clamp(0.0, 1.0) : 0.0;
                                          final isHighest = i == maxIndex && val > 0;
                                          return Column(
                                            mainAxisAlignment: MainAxisAlignment.end,
                                            children: [
                                              if (isHighest)
                                                Container(
                                                  margin: const EdgeInsets.only(bottom: 4),
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFACC15),
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: Text(
                                                    _formatNumber(val),
                                                    style: const TextStyle(
                                                      color: Colors.black,
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              Container(
                                                width: 18,
                                                height: (125 * ratio).clamp(4.0, 125.0),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(6),
                                                  gradient: LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [
                                                      sheetTheme.primaryAccent,
                                                      sheetTheme.primaryAccent.withOpacity(0.55),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Text(
                                                chartBars[i].key,
                                                style: TextStyle(
                                                  color: sheetTheme.mutedText,
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                          );
                                        }),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.lightbulb_rounded,
                                    color: Color(0xFFFACC15),
                                    size: 28,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          "Key Insights",
                                          style: TextStyle(
                                            color: sheetTheme.primaryText,
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          insightText,
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    isTrendUp
                                        ? Icons.trending_up_rounded
                                        : Icons.trending_down_rounded,
                                    color: isTrendUp
                                        ? sheetTheme.primaryAccent
                                        : sheetTheme.orangeAccent,
                                    size: 24,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Column(
                                children: [
                                  _buildAnalyticsStatRow(
                                    sheetTheme,
                                    Icons.location_on_rounded,
                                    sheetTheme.primaryAccent,
                                    "Distance",
                                    "${totalDistance.toStringAsFixed(1)} km",
                                  ),
                                  Divider(color: sheetTheme.cardBorder, height: 18),
                                  _buildAnalyticsStatRow(
                                    sheetTheme,
                                    Icons.local_fire_department_rounded,
                                    sheetTheme.orangeAccent,
                                    "Calories Burned",
                                    "${_formatNumber(totalCalories)} kcal",
                                  ),
                                  Divider(color: sheetTheme.cardBorder, height: 18),
                                  _buildAnalyticsStatRow(
                                    sheetTheme,
                                    Icons.access_time_filled_rounded,
                                    sheetTheme.blueAccent,
                                    "Active Time",
                                    "${activeHrs}h ${activeMins}m",
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildAnalyticsStatRow(
    _ActivityAdaptiveTheme theme,
    IconData icon,
    Color iconColor,
    String label,
    String value,
  ) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: theme.primaryText,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: theme.primaryText,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  void _openAchievementsSheet(_ActivityAdaptiveTheme theme) {
    final validRecords = _monthData.whereType<Map<String, dynamic>>().toList();
    int maxSteps = 0;
    int activeDays = 0;
    int totalYogaMins = 0;
    int totalExerciseMins = 0;
    bool has5kRun = false;

    final sortedDays = validRecords
        .where((r) =>
            _safeInt(r['steps']) > 0 ||
            _safeInt(r['gym_minutes']) > 0 ||
            _safeInt(r['yoga_minutes']) > 0 ||
            _safeInt(r['sports_minutes']) > 0)
        .map((r) => _recordDay(r))
        .toSet()
        .toList()
      ..sort();

    int currentStreak = 0;
    for (int i = sortedDays.length - 1; i >= 0; i--) {
      if (i == sortedDays.length - 1 || sortedDays[i] == sortedDays[i + 1] - 1) {
        currentStreak++;
      } else {
        break;
      }
    }

    for (final r in validRecords) {
      final s = _safeInt(r['steps']);
      if (s > maxSteps) maxSteps = s;
      if (s > 0 ||
          _safeInt(r['gym_minutes']) > 0 ||
          _safeInt(r['yoga_minutes']) > 0 ||
          _safeInt(r['sports_minutes']) > 0) {
        activeDays++;
      }
      totalYogaMins += _safeInt(r['yoga_min']) + _safeInt(r['yoga_minutes']);
      totalExerciseMins += _safeInt(r['gym_min']) +
          _safeInt(r['gym_minutes']) +
          _safeInt(r['sports_min']) +
          _safeInt(r['sports_minutes']);
      final runMap = r['run_data'] is Map ? r['run_data'] as Map : null;
      final jogMap = r['jog_data'] is Map ? r['jog_data'] as Map : null;
      final runDist = (runMap != null ? _safeDouble(runMap['distance_km']) : 0.0) +
          _safeDouble(r['run_distance_km']);
      final jogDist = (jogMap != null ? _safeDouble(jogMap['distance_km']) : 0.0) +
          _safeDouble(r['jog_distance_km']);
      if (runDist >= 5.0 || jogDist >= 5.0) {
        has5kRun = true;
      }
    }

    final badges = <Map<String, dynamic>>[
      {
        'title': '7 Day\nStreak',
        'icon': Icons.emoji_events_rounded,
        'color': const Color(0xFFFACC15),
        'unlocked': currentStreak >= 7,
      },
      {
        'title': '10K Steps',
        'icon': Icons.directions_walk_rounded,
        'color': theme.primaryAccent,
        'unlocked': maxSteps >= 10000,
      },
      {
        'title': '5K Run',
        'icon': Icons.directions_run_rounded,
        'color': theme.blueAccent,
        'unlocked': has5kRun,
      },
      {
        'title': 'Active\nWeek',
        'icon': Icons.star_rounded,
        'color': theme.orangeAccent,
        'unlocked': activeDays >= 5,
      },
      {
        'title': 'Yoga Star',
        'icon': Icons.self_improvement_rounded,
        'color': theme.purpleAccent,
        'unlocked': totalYogaMins > 0,
      },
      {
        'title': 'Cycling Pro',
        'icon': Icons.directions_bike_rounded,
        'color': const Color(0xFF22C55E),
        'unlocked': totalExerciseMins >= 30,
      },
    ];
    final unlockedCount = badges.where((b) => b['unlocked'] == true).length;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          return Scaffold(
            backgroundColor: sheetTheme.scaffoldBg,
            body: Stack(
              children: [
                _buildAnimatedBackground(sheetTheme),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: sheetTheme.primaryText,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                "Achievements",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: sheetTheme.primaryText,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 48),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: 92,
                          height: 92,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFFACC15).withOpacity(0.18),
                            border: Border.all(
                              color: const Color(0xFFFACC15),
                              width: 3,
                            ),
                          ),
                          child: const Icon(
                            Icons.emoji_events_rounded,
                            color: Color(0xFFFACC15),
                            size: 48,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          currentStreak > 0
                              ? "You're on a $currentStreak day streak!"
                              : "Start your streak today!",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: sheetTheme.primaryText,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "Keep going to unlock more badges!",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: sheetTheme.mutedText,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Expanded(
                          child: GridView.count(
                            crossAxisCount: 3,
                            physics: const NeverScrollableScrollPhysics(),
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 14,
                            childAspectRatio: 0.85,
                            children: badges.map((b) {
                              final bool unlocked = b['unlocked'] == true;
                              final Color c = b['color'] as Color;
                              return Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Stack(
                                    alignment: Alignment.bottomRight,
                                    children: [
                                      Container(
                                        width: 58,
                                        height: 58,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: unlocked
                                              ? c.withOpacity(0.22)
                                              : sheetTheme.cardBg,
                                          border: Border.all(
                                            color: unlocked
                                                ? c
                                                : sheetTheme.cardBorder,
                                            width: 2,
                                          ),
                                        ),
                                        child: Icon(
                                          b['icon'] as IconData,
                                          color: unlocked
                                              ? c
                                              : sheetTheme.mutedText.withOpacity(0.45),
                                          size: 28,
                                        ),
                                      ),
                                      if (!unlocked)
                                        Container(
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            color: sheetTheme.scaffoldBg,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.lock_rounded,
                                            size: 13,
                                            color: sheetTheme.mutedText,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    b['title'] as String,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    style: TextStyle(
                                      color: unlocked
                                          ? sheetTheme.primaryText
                                          : sheetTheme.mutedText,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      height: 1.15,
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: sheetTheme.cardBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: sheetTheme.cardBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Your Stats",
                                style: TextStyle(
                                  color: sheetTheme.primaryText,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.local_fire_department_rounded,
                                              color: sheetTheme.orangeAccent,
                                              size: 18,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              "$unlockedCount / ${badges.length}",
                                              style: TextStyle(
                                                color: sheetTheme.primaryText,
                                                fontSize: 17,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          "Total Badges",
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    height: 34,
                                    color: sheetTheme.cardBorder,
                                  ),
                                  Expanded(
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const Icon(
                                              Icons.star_rounded,
                                              color: Color(0xFFFACC15),
                                              size: 18,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              "$currentStreak",
                                              style: TextStyle(
                                                color: sheetTheme.primaryText,
                                                fontSize: 17,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          "Current Streak",
                                          style: TextStyle(
                                            color: sheetTheme.mutedText,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openActivityCalendarSheet(_ActivityAdaptiveTheme theme) {
    final now = DateTime.now();
    DateTime currentMonth = DateTime(now.year, now.month);
    int selectedDay = now.day;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) {
          final sheetTheme = _ActivityAdaptiveTheme.of(ctx);
          return StatefulBuilder(
            builder: (ctx, setCalState) {
              const monthNames = [
                'January',
                'February',
                'March',
                'April',
                'May',
                'June',
                'July',
                'August',
                'September',
                'October',
                'November',
                'December',
              ];
              const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

              final int daysInMonth =
                  DateTime(currentMonth.year, currentMonth.month + 1, 0).day;
              final int firstWeekdayOffset =
                  DateTime(currentMonth.year, currentMonth.month, 1).weekday % 7;
              final bool isCurrentMonth = currentMonth.year == now.year &&
                  currentMonth.month == now.month;

              final validRecords =
                  _monthData.whereType<Map<String, dynamic>>().toList();

              Map<String, dynamic>? recordForDay(int day) {
                if (!isCurrentMonth) return null;
                return validRecords.cast<Map<String, dynamic>?>().firstWhere(
                      (r) => _safeInt(r?['day']) == day,
                      orElse: () => null,
                    );
              }

              List<Color> dotsForRecord(Map<String, dynamic>? rec) {
                if (rec == null) return const [];
                final dots = <Color>[];
                if (_safeInt(rec['steps']) > 0) {
                  dots.add(sheetTheme.primaryAccent);
                }
                if ((rec['run_data'] is Map &&
                        _safeDouble(rec['run_data']['distance_km']) > 0) ||
                    (rec['jog_data'] is Map &&
                        _safeDouble(rec['jog_data']['distance_km']) > 0) ||
                    _safeDouble(rec['run_distance_km']) > 0 ||
                    _safeDouble(rec['jog_distance_km']) > 0) {
                  dots.add(sheetTheme.blueAccent);
                }
                if (_safeInt(rec['gym_minutes']) > 0) {
                  dots.add(sheetTheme.purpleAccent);
                }
                if (_safeInt(rec['yoga_minutes']) > 0) {
                  dots.add(const Color(0xFF8B5CF6));
                }
                if (_safeInt(rec['cycling_minutes']) > 0) {
                  dots.add(const Color(0xFF06B6D4));
                }
                if (_safeInt(rec['sports_minutes']) > 0) {
                  dots.add(sheetTheme.orangeAccent);
                }
                return dots.take(3).toList();
              }

              final selectedRec = recordForDay(selectedDay);
              final int selSteps = _safeInt(selectedRec?['steps']);
              final int selMins = _safeInt(selectedRec?['gym_minutes']) +
                  _safeInt(selectedRec?['yoga_minutes']) +
                  _safeInt(selectedRec?['sports_minutes']) +
                  (selSteps > 0 ? (selSteps / 100).round().clamp(1, 300) : 0);
              final int selCalories = _safeInt(
                selectedRec?['calories_burned'],
                (selSteps * 0.04).round(),
              );
              final bool hasActivity = selSteps > 0 || selMins > 0;

              return Scaffold(
                backgroundColor: sheetTheme.scaffoldBg,
                body: Stack(
                  children: [
                    _buildAnimatedBackground(sheetTheme),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: sheetTheme.primaryText,
                                    size: 20,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    "Activity Calendar",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 48),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: sheetTheme.cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: sheetTheme.cardBorder),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  IconButton(
                                    onPressed: () {
                                      setCalState(() {
                                        currentMonth = DateTime(
                                          currentMonth.year,
                                          currentMonth.month - 1,
                                        );
                                        final maxD = DateTime(
                                          currentMonth.year,
                                          currentMonth.month + 1,
                                          0,
                                        ).day;
                                        if (selectedDay > maxD) {
                                          selectedDay = maxD;
                                        }
                                      });
                                    },
                                    icon: Icon(
                                      Icons.chevron_left_rounded,
                                      color: sheetTheme.primaryText,
                                    ),
                                  ),
                                  Text(
                                    "${monthNames[currentMonth.month - 1]} ${currentMonth.year}",
                                    style: TextStyle(
                                      color: sheetTheme.primaryText,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: isCurrentMonth
                                        ? null
                                        : () {
                                            setCalState(() {
                                              currentMonth = DateTime(
                                                currentMonth.year,
                                                currentMonth.month + 1,
                                              );
                                              final maxD = DateTime(
                                                currentMonth.year,
                                                currentMonth.month + 1,
                                                0,
                                              ).day;
                                              if (selectedDay > maxD) {
                                                selectedDay = maxD;
                                              }
                                            });
                                          },
                                    icon: Icon(
                                      Icons.chevron_right_rounded,
                                      color: isCurrentMonth
                                          ? sheetTheme.mutedText
                                              .withOpacity(0.35)
                                          : sheetTheme.primaryText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: weekdays
                                  .map(
                                    (w) => Expanded(
                                      child: Text(
                                        w,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: sheetTheme.mutedText,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 10),
                            Expanded(
                              child: GridView.builder(
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 7,
                                  mainAxisSpacing: 6,
                                  crossAxisSpacing: 4,
                                  childAspectRatio: 0.92,
                                ),
                                itemCount: firstWeekdayOffset + daysInMonth,
                                itemBuilder: (context, index) {
                                  if (index < firstWeekdayOffset) {
                                    return const SizedBox.shrink();
                                  }
                                  final day = index - firstWeekdayOffset + 1;
                                  final isSelected = day == selectedDay;
                                  final dots =
                                      dotsForRecord(recordForDay(day));

                                  return GestureDetector(
                                    onTap: () =>
                                        setCalState(() => selectedDay = day),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 34,
                                          height: 34,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isSelected
                                                ? sheetTheme.primaryAccent
                                                : Colors.transparent,
                                          ),
                                          child: Text(
                                            "$day",
                                            style: TextStyle(
                                              color: isSelected
                                                  ? Colors.black
                                                  : sheetTheme.primaryText,
                                              fontSize: 14,
                                              fontWeight: isSelected
                                                  ? FontWeight.w800
                                                  : FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        SizedBox(
                                          height: 6,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: dots
                                                .map(
                                                  (c) => Container(
                                                    width: 5,
                                                    height: 5,
                                                    margin: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 1.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      shape: BoxShape.circle,
                                                      color: c,
                                                    ),
                                                  ),
                                                )
                                                .toList(),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                            InkWell(
                              onTap: () => _openProgressAnalyticsPage(sheetTheme),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: sheetTheme.cardBg,
                                  borderRadius: BorderRadius.circular(20),
                                  border:
                                      Border.all(color: sheetTheme.cardBorder),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.directions_run_rounded,
                                      color: sheetTheme.primaryAccent,
                                      size: 32,
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            hasActivity
                                                ? "Active Day!"
                                                : "No Activity",
                                            style: TextStyle(
                                              color: sheetTheme.primaryText,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            hasActivity
                                                ? "${_formatNumber(selSteps)} steps · $selMins min · ${_formatNumber(selCalories)} kcal"
                                                : "No activity recorded for this day.",
                                            style: TextStyle(
                                              color: sheetTheme.mutedText,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      color: sheetTheme.mutedText,
                                      size: 24,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildTopSummarySection(_ActivityAdaptiveTheme theme) {
    if (_monthData.isEmpty || _activeDayIndex >= _monthData.length) {
      return SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator(color: theme.primaryAccent)),
      );
    }
    final data = _monthData[_activeDayIndex] ?? {};
    final Map<String, double> currentValues = {
      "steps": (data['steps'] ?? 0).toDouble(),
      "gym_min": (data['gym_min'] ?? 0).toDouble(),
      "sports_min": (data['sports_min'] ?? 0).toDouble(),
      "yoga_min": (data['yoga_min'] ?? 0).toDouble(),
    };

    final mediaQuery = MediaQuery.of(context);
    final screenSize = mediaQuery.size;
    final textScale = mediaQuery.textScaler.scale(1.0);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [theme.primaryAccent.withOpacity(theme.isDark ? 0.06 : 0.08), Colors.transparent],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double availableWidth = constraints.maxWidth;
          // Switch to stacked layout on compact screens or high accessibility text scale
          // so AGENT, metrics, and the activity circle never clip or overlap.
          final bool useVerticalLayout =
              availableWidth < 310 || (availableWidth / textScale) < 285;

          if (useVerticalLayout) {
            final double circleDiameter = math
                .min(availableWidth * 0.64, screenSize.height * 0.28)
                .clamp(156.0, 210.0);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _buildActivityCircle(circleDiameter, currentValues, theme),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: _buildAgentInfoPanel(isCompactStacked: true, theme: theme),
                ),
              ],
            );
          }

          final double gap = (availableWidth * 0.045).clamp(12.0, 24.0);
          final double maxCircleByHeight = screenSize.height * 0.27;
          final double maxCircleByWidth = availableWidth * 0.52;
          final double circleDiameter = math
              .min(maxCircleByWidth, maxCircleByHeight)
              .clamp(150.0, 208.0);

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildActivityCircle(circleDiameter, currentValues, theme),
              SizedBox(width: gap),
              Expanded(
                child: _buildAgentInfoPanel(isCompactStacked: false, theme: theme),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildActivityCircle(
    double diameter,
    Map<String, double> currentValues,
    _ActivityAdaptiveTheme theme,
  ) {
    final double strokeWidth = (diameter * 0.024).clamp(3.6, 6.0);
    final double ringGap = (diameter * 0.012).clamp(1.8, 3.2);
    final double ringStep = strokeWidth + ringGap;
    final double glowMargin = diameter * 0.015;
    final double outerRadius = (diameter / 2) - (strokeWidth / 2) - glowMargin;
    final double innerEdgeRadius =
        outerRadius - (3 * ringStep) - (strokeWidth / 2) - glowMargin;

    final double innerBoxWidth = (innerEdgeRadius * 1.54).clamp(80.0, diameter);
    final double innerBoxHeight = (innerEdgeRadius * 1.18).clamp(60.0, diameter);

    return SizedBox(
      height: diameter,
      width: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _bgAnimationController,
              builder: (context, child) {
                return CustomPaint(
                  painter: SpiralRingPainter(
                    values: currentValues,
                    targets: _userTargets,
                    animationValue: _bgAnimationController.value,
                    strokeWidth: strokeWidth,
                    ringGap: ringGap,
                    glowMargin: glowMargin,
                    isDark: theme.isDark,
                    backdropColor: theme.circleBackdrop,
                    stepsColor: theme.primaryAccent,
                    gymColor: theme.orangeAccent,
                    sportsColor: theme.blueAccent,
                    yogaColor: theme.purpleAccent,
                  ),
                );
              },
            ),
          ),
          SizedBox(
            width: innerBoxWidth,
            height: innerBoxHeight,
            child: MediaQuery.withClampedTextScaling(
              minScaleFactor: 0.9,
              maxScaleFactor: 1.12,
              child: _buildCircleInnerMetrics(diameter, currentValues, theme),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCircleInnerMetrics(
    double diameter,
    Map<String, double> currentValues,
    _ActivityAdaptiveTheme theme,
  ) {
    final double iconSize = (diameter * 0.052).clamp(8.5, 11.5);
    final double labelFontSize = (diameter * 0.044).clamp(7.5, 9.5);
    final double valueFontSize = (diameter * 0.047).clamp(8.0, 10.0);

    final pillars = [
      {
        'key': 'steps',
        'color': theme.primaryAccent,
        'icon': Icons.directions_walk,
        'label': 'STEPS',
        'suffix': '',
      },
      {
        'key': 'gym_min',
        'color': theme.orangeAccent,
        'icon': Icons.fitness_center,
        'label': 'GYM',
        'suffix': 'm',
      },
      {
        'key': 'sports_min',
        'color': theme.blueAccent,
        'icon': Icons.sports_soccer,
        'label': 'SPORTS',
        'suffix': 'm',
      },
      {
        'key': 'yoga_min',
        'color': theme.purpleAccent,
        'icon': Icons.self_improvement,
        'label': 'YOGA',
        'suffix': 'm',
      },
    ];

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: pillars.map((p) {
        final key = p['key'] as String;
        final color = p['color'] as Color;
        final icon = p['icon'] as IconData;
        final label = p['label'] as String;
        final suffix = p['suffix'] as String;
        final int value = (currentValues[key] ?? 0).toInt();
        final int target = (_userTargets[key] ?? 1.0).toInt();

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: iconSize),
            const SizedBox(width: 3),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: theme.secondaryText,
                fontSize: labelFontSize,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: Text(
                "$value/$target$suffix",
                textAlign: TextAlign.right,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.primaryText,
                  fontSize: valueFontSize,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildAgentInfoPanel({
    required bool isCompactStacked,
    required _ActivityAdaptiveTheme theme,
  }) {
    final String agentName =
        _userProfile['nickname']?.toString().trim().isNotEmpty == true
            ? _userProfile['nickname'].toString().toUpperCase()
            : "AGENT";

    return Column(
      crossAxisAlignment:
          isCompactStacked ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          agentName,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: theme.primaryText,
            fontSize: isCompactStacked ? 24 : 22,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 5),
        Container(height: 3, width: 40, color: theme.primaryAccent),
        const SizedBox(height: 12),
        if (isCompactStacked)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              _profileMetricTile("BMI", "${_userProfile['bmi'] ?? '--'}", Icons.man, compact: true, theme: theme),
              _profileMetricTile("WEIGHT", "${_userProfile['weight'] ?? '--'} KG", Icons.monitor_weight, compact: true, theme: theme),
              _profileMetricTile("GOAL", "${_userProfile['goal'] ?? 'MAINTAIN'}", Icons.flag, compact: true, theme: theme),
            ],
          )
        else ...[
          _profileMetricTile("BMI", "${_userProfile['bmi'] ?? '--'}", Icons.man, theme: theme),
          _profileMetricTile("WEIGHT", "${_userProfile['weight'] ?? '--'} KG", Icons.monitor_weight, theme: theme),
          _profileMetricTile("GOAL", "${_userProfile['goal'] ?? 'MAINTAIN'}", Icons.flag, theme: theme),
        ],
      ],
    );
  }

  Widget _profileMetricTile(
    String label,
    String value,
    IconData icon, {
    bool compact = false,
    required _ActivityAdaptiveTheme theme,
  }) {
    final textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: theme.mutedText, fontSize: 11, fontWeight: FontWeight.bold),
        ),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: theme.primaryAccent, fontSize: 13, fontWeight: FontWeight.bold),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, color: theme.subtleIcon, size: 14),
          ),
          const SizedBox(width: 8),
          if (compact) Flexible(child: textColumn) else Expanded(child: textColumn),
        ],
      ),
    );
  }

  // --- INSIGHT PAGER WIDGET (REPLACES CONTROL PANEL LOGIC) ---
  Widget _buildInsightPager(_ActivityAdaptiveTheme theme) {
    if (_monthData.isEmpty) {
      return SizedBox(
        height: 100,
        child: Center(child: CircularProgressIndicator(color: theme.primaryAccent)),
      );
    }

    bool _isEditable() {
      final DateTime selectedDate = DateTime(_selectedYear, _selectedMonth, _activeDayIndex + 1);
      final DateTime now = DateTime.now();
      final DateTime today = DateTime(now.year, now.month, now.day);
      final DateTime yesterday = today.subtract(const Duration(days: 1));

      return selectedDate.isAtSameMomentAs(today) ||
          selectedDate.isAtSameMomentAs(yesterday);
    }

    final data = (_activeDayIndex < _monthData.length) ? _monthData[_activeDayIndex] : null;
    final prevData = (_activeDayIndex > 0) ? _monthData[_activeDayIndex - 1] : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Remark uses both data and prevData → perfect place to use them
          _buildRemark(data, prevData, theme),
          const SizedBox(height: 20),

          // Category selector
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildCategoryBtn("EXERCISES", Icons.bolt, theme.primaryAccent, theme),
                _buildCategoryBtn("GYM CORE", Icons.fitness_center, theme.orangeAccent, theme),
                _buildCategoryBtn("YOGA", Icons.self_improvement, theme.purpleAccent, theme),
                _buildCategoryBtn("SPORTS", Icons.sports_soccer, theme.blueAccent, theme),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // All cards
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (_activeCategory == "EXERCISES") ...[
                _bentoCard("STEPS", "${data?['steps'] ?? 0}", _activityIcons["steps"]!, theme.primaryAccent, 0.94, "steps", _activeDayIndex, _activityBgs["steps"]!, theme: theme),
                if (data?['run_data'] != null)
                  _bentoCard("RUN GPS", "${data!['run_data']['time'] ?? 0} min", _activityIcons["run_data"]!, theme.blueAccent, 0.94, "run_data", _activeDayIndex, _activityBgs["run_data"]!, isJson: true, disableEdit: true, theme: theme),
                if (data?['jog_data'] != null)
                  _bentoCard("JOG GPS", "${data!['jog_data']['time'] ?? 0} min", _activityIcons["jog_data"]!, theme.orangeAccent, 0.94, "jog_data", _activeDayIndex, _activityBgs["jog_data"]!, isJson: true, disableEdit: true, theme: theme),
                ..._buildDynamicLoggedCards(data?['exercises_data'], ["steps"], _activeDayIndex, theme.primaryAccent, "exercises_data", theme),
              ],

              if (_activeCategory == "GYM CORE") ...[
                _bentoCard("TREADMILL", "${data?['gym_data']?['treadmill'] ?? 0} MINS", _activityIcons["treadmill"]!, theme.orangeAccent, 0.94, "gym_min", _activeDayIndex, _activityBgs["treadmill"]!, jsonColumn: "gym_data", subKey: "treadmill", theme: theme),
                _bentoCard("BURPEES", "${data?['gym_data']?['burpees'] ?? 0} REPS", _activityIcons["burpees"]!, theme.orangeAccent, 0.94, "gym_min", _activeDayIndex, _activityBgs["burpees"]!, jsonColumn: "gym_data", subKey: "burpees", theme: theme),
                _bentoCard("PUSHUPS", "${data?['gym_data']?['pushups'] ?? 0} REPS", _activityIcons["pushups"]!, theme.orangeAccent, 0.94, "gym_min", _activeDayIndex, _activityBgs["pushups"]!, jsonColumn: "gym_data", subKey: "pushups", theme: theme),
                _bentoCard("SQUATS", "${data?['gym_data']?['squats'] ?? 0} REPS", _activityIcons["squats"]!, theme.orangeAccent, 0.94, "gym_min", _activeDayIndex, _activityBgs["squats"]!, jsonColumn: "gym_data", subKey: "squats", theme: theme),
                ..._buildDynamicLoggedCards(data?['gym_data'], ["treadmill", "burpees", "pushups", "squats"], _activeDayIndex, theme.orangeAccent, "gym_data", theme),
              ],

              if (_activeCategory == "YOGA") ...[
                _bentoCard("SURYA NAMASKAR", "${data?['yoga_data']?['surya_namaskar'] ?? 0} SETS", _activityIcons["surya_namaskar"]!, theme.purpleAccent, 0.94, "yoga_min", _activeDayIndex, _activityBgs["surya_namaskar"]!, jsonColumn: "yoga_data", subKey: "surya_namaskar", theme: theme),
                _bentoCard("VRIKSHASANA", "${data?['yoga_data']?['vrikshasana'] ?? 0} MINS", _activityIcons["vrikshasana"]!, theme.purpleAccent, 0.94, "yoga_min", _activeDayIndex, _activityBgs["vrikshasana"]!, jsonColumn: "yoga_data", subKey: "vrikshasana", theme: theme),
                ..._buildDynamicLoggedCards(data?['yoga_data'], ["surya_namaskar", "vrikshasana"], _activeDayIndex, theme.purpleAccent, "yoga_data", theme),
              ],

              if (_activeCategory == "SPORTS") ...[
                _bentoCard("FOOTBALL", "${data?['sports_data']?['football'] ?? 0} MINS", _activityIcons["football"]!, theme.blueAccent, 0.94, "sports_min", _activeDayIndex, _activityBgs["football"] ?? "assets/sports_bg.png", jsonColumn: "sports_data", subKey: "football", theme: theme),
                _bentoCard("CRICKET", "${data?['sports_data']?['cricket'] ?? 0} MINS", _activityIcons["cricket"]!, theme.blueAccent, 0.94, "sports_min", _activeDayIndex, _activityBgs["cricket"] ?? "assets/sports_bg.png", jsonColumn: "sports_data", subKey: "cricket", theme: theme),
                _bentoCard("SWIMMING", "${data?['sports_data']?['swimming'] ?? 0} MINS", _activityIcons["swimming"]!, theme.blueAccent, 0.94, "sports_min", _activeDayIndex, _activityBgs["swimming"] ?? "assets/sports_bg.png", jsonColumn: "sports_data", subKey: "swimming", theme: theme),
                ..._buildDynamicLoggedCards(data?['sports_data'], ["football", "cricket", "swimming"], _activeDayIndex, theme.blueAccent, "sports_data", theme),
              ],
            ],
          ),

          const SizedBox(height: 16),

          // ADD MORE – only for editable days (today + yesterday)
          if (_isEditable()) ...[
            if (_isAddingMore)
              _buildAddMoreSelectionMenu(theme)
            else
              Center(
                child: GestureDetector(
                  onTap: () => setState(() => _isAddingMore = true),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 300),
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          theme.primaryAccent.withOpacity(theme.isDark ? 0.18 : 0.14),
                          theme.primaryAccent.withOpacity(theme.isDark ? 0.08 : 0.06),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: theme.primaryAccent.withOpacity(0.45)),
                      boxShadow: [
                        BoxShadow(color: theme.primaryAccent.withOpacity(0.12), blurRadius: 12, offset: const Offset(0, 4)),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_circle_outline_rounded, color: theme.primaryAccent, size: 24),
                        const SizedBox(width: 12),
                        Text(
                          "ADD MORE",
                          style: TextStyle(
                            color: theme.primaryAccent,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }
  Widget _buildAddMoreSelectionMenu(_ActivityAdaptiveTheme theme) {
    final activities = _pillarMap[_activeCategory] ?? [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.primaryAccent.withOpacity(0.35)),
        boxShadow: theme.cardShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Select Activity",
                style: TextStyle(color: theme.primaryAccent, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              IconButton(
                icon: Icon(Icons.close, color: theme.mutedText),
                onPressed: () => setState(() => _isAddingMore = false),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: activities.map((activity) {
              bool isSelected = _selectedActivity == activity;
              return GestureDetector(
                onTap: () {
                  setState(() {
                    _selectedActivity = activity;
                    _dynamicInputController.clear();
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? theme.primaryAccent.withOpacity(0.22)
                        : theme.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isSelected ? theme.primaryAccent : theme.cardBorder),
                  ),
                  child: Text(
                    activity,
                    style: TextStyle(
                      color: isSelected ? theme.primaryAccent : theme.secondaryText,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),

          // Input field appears only after selection
          if (_selectedActivity != null) ...[
            TextField(
              controller: _dynamicInputController,
              keyboardType: TextInputType.number,
              style: TextStyle(color: theme.primaryText),
              decoration: InputDecoration(
                labelText: "Enter value for $_selectedActivity",
                labelStyle: TextStyle(color: theme.secondaryText),
                filled: true,
                fillColor: theme.inputBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: theme.cardBorder),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      _selectedActivity = null;
                      _dynamicInputController.clear();
                    });
                  },
                  child: Text("Cancel", style: TextStyle(color: theme.secondaryText)),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.primaryAccent,
                    foregroundColor: theme.onAccentText,
                  ),
                  onPressed: _submitData,  // your existing submit logic
                  child: const Text("JOURNALIZE"),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
// --- UPDATED GOAL CELEBRATION (FIXED CONFETTI ERRORS) ---
  void _showGoalCelebration(String activity) {
    _confettiController.play();

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.85),
      builder: (context) {
        Future.delayed(const Duration(seconds: 3), () {
          if (Navigator.canPop(context)) Navigator.pop(context);
        });

        return Stack(
          alignment: Alignment.center,
          children: [
            ConfettiWidget(
              confettiController: _confettiController,
              blastDirectionality: BlastDirectionality.explosive, // Error Fixed
              shouldLoop: false,
              colors: const [Colors.green, Colors.blue, Colors.pink, Colors.orange, Colors.purple],
              numberOfParticles: 30,
              gravity: 0.1,
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.greenAccent.withOpacity(0.5),
                        blurRadius: 100,
                        spreadRadius: 20,
                      ),
                    ],
                  ),
                  child: const Icon(Icons.emoji_events, color: Colors.yellowAccent, size: 90),
                ),
                const SizedBox(height: 30),
                Text(
                  "${activity.toUpperCase()} GOAL MET!",
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                    decoration: TextDecoration.none, // Required for Dialogs
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildDynamicLoggedCards(
    Map? jsonMap,
    List<String> defaults,
    int index,
    Color color,
    String dbKey,
    _ActivityAdaptiveTheme theme,
  ) {
    if (jsonMap == null) return [];

    return jsonMap.entries.where((entry) => !defaults.contains(entry.key)).map((entry) {
      String label = entry.key.replaceAll("_", " ").toUpperCase();
      String value = "${entry.value}";

      return _bentoCard(
          label,
          value,
          _activityIcons[entry.key] ?? Icons.bolt,
          color, 0.94,
          dbKey == "exercises_data" ? "gym_min" : dbKey.replaceAll("_data", "_min"),
          index,
          _activityBgs[entry.key] ?? "assets/gym_bg.png",
          subKey: entry.key,
          theme: theme,
      );
    }).toList();
  }

  Widget _buildCategoryBtn(
    String label,
    IconData icon,
    Color color,
    _ActivityAdaptiveTheme theme,
  ) {
    bool isSelected = _activeCategory == label;
    return GestureDetector(
      onTap: () => setState(() => _activeCategory = label),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(theme.isDark ? 0.2 : 0.14) : theme.cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isSelected ? color : theme.cardBorder),
          boxShadow: isSelected
              ? [BoxShadow(color: color.withOpacity(0.25), blurRadius: 10)]
              : theme.cardShadow,
        ),
        child: Row(
          children: [
            Icon(icon, color: isSelected ? color : theme.mutedText, size: 16),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? theme.primaryText : theme.mutedText,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(_ActivityAdaptiveTheme theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      child: Row(
        children: [
          IconButton(icon: Icon(Icons.arrow_back, color: theme.primaryAccent, size: 20), onPressed: () => Navigator.pop(context)),
          const SizedBox(width: 5),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                "FITNESS CORE | HEALTH PILLAR",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.primaryAccent, letterSpacing: 3, fontSize: 10, fontWeight: FontWeight.w600),
              ),
              Text(
                "ACTIVITY TRACKING PAGE",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.primaryText, fontSize: 22, fontWeight: FontWeight.w900),
              ),
            ]),
          ),
          IconButton(icon: Icon(Icons.refresh, color: theme.primaryAccent), onPressed: _fetchMonthData),
        ],
      ),
    );
  }

  Widget _buildMonthSelector(_ActivityAdaptiveTheme theme) {
    String monthStr = DateFormat('MMMM yyyy').format(DateTime(_selectedYear, _selectedMonth)).toUpperCase();
    bool canGoBack = DateTime(_selectedYear, _selectedMonth - 1).isAtSameMomentAs(_minDate) || DateTime(_selectedYear, _selectedMonth - 1).isAfter(_minDate);
    bool canGoForward = DateTime(_selectedYear, _selectedMonth + 1).isBefore(_maxDate) || DateTime(_selectedYear, _selectedMonth + 1).isAtSameMomentAs(_maxDate);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
              icon: Icon(Icons.arrow_back_ios, color: canGoBack ? theme.primaryAccent : theme.disabledText, size: 20),
              onPressed: canGoBack ? () => _changeMonth(-1) : null
          ),
          Expanded(
            child: Text(
              monthStr,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: theme.primaryText, fontWeight: FontWeight.bold, fontSize: 14, letterSpacing: 2),
            ),
          ),
          IconButton(
              icon: Icon(Icons.arrow_forward_ios, color: canGoForward ? theme.primaryAccent : theme.disabledText, size: 20),
              onPressed: canGoForward ? () => _changeMonth(1) : null
          ),
        ],
      ),
    );
  }

  Widget _buildTimeline(_ActivityAdaptiveTheme theme) {
    final daysInMonth = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
    return SizedBox(
      height: 80,
      child: ListView.builder(
        controller: _timelineScrollController,
        scrollDirection: Axis.horizontal,
        itemCount: daysInMonth,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        itemBuilder: (context, index) {
          bool isSelected = _activeDayIndex == index;
          return GestureDetector(
            onTap: () {
              setState(() => _activeDayIndex = index);
              // No more PageView controller needed!
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 50, margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
              decoration: BoxDecoration(
                color: isSelected ? theme.primaryAccent : theme.cardBg,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: isSelected ? theme.primaryAccent : theme.cardBorder,
                ),
                boxShadow: isSelected ? null : theme.cardShadow,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text("${index + 1}", style: TextStyle(color: isSelected ? theme.onAccentText : theme.primaryText, fontWeight: FontWeight.bold)),
                  Text(DateFormat('E').format(DateTime(_selectedYear, _selectedMonth, index + 1)).toUpperCase(),
                      style: TextStyle(color: isSelected ? theme.onAccentText.withOpacity(0.7) : theme.mutedText, fontSize: 8)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRemark(Map? cur, Map? prev, _ActivityAdaptiveTheme theme) {
    if (cur == null) return const SizedBox.shrink();
    int stepsToday = cur['steps'] ?? 0;
    int stepsYesterday = prev?['steps'] ?? 0;
    int gymToday = cur['gym_min'] ?? 0;
    int gymYesterday = prev?['gym_min'] ?? 0;
    String msg = "NEURAL SYNC: STABLE";
    Color themeColor = theme.primaryAccent;
    IconData statusIcon = Icons.sensors_rounded;
    bool isDrop = false;
    if (stepsYesterday > 0) {
      if (stepsToday >= stepsYesterday) {
        msg = "GROWTH: +${stepsToday - stepsYesterday} steps above yesterday's baseline.";
        themeColor = theme.primaryAccent; statusIcon = Icons.trending_up;
      } else {
        msg = "CAUTION: ${stepsYesterday - stepsToday} steps below yesterday's performance.";
        themeColor = Colors.redAccent; statusIcon = Icons.trending_down;
        isDrop = true;
      }
    }
    if (gymToday > gymYesterday && gymYesterday > 0) {
      msg = "INTENSITY: Gym duration increased by ${gymToday - gymYesterday}m!";
      themeColor = theme.primaryAccent;
      isDrop = false;
    }
    if (stepsToday == 0 && gymToday == 0) {
      msg = "WARNING: No neural data detected for the current cycle.";
      themeColor = Colors.redAccent; statusIcon = Icons.warning_amber_rounded;
      isDrop = true;
    }
    return Container(
      width: double.infinity, padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: themeColor.withOpacity(theme.isDark ? 0.1 : 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: themeColor.withOpacity(0.3)),
      ),
      child: Row(children: [
        Icon(statusIcon, color: themeColor, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(isDrop ? "PERFORMANCE DROP" : "OPTIMAL PERFORMANCE", style: TextStyle(color: themeColor, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1)),
            const SizedBox(height: 2),
            Text(msg, style: TextStyle(color: theme.primaryText, fontSize: 12, fontWeight: FontWeight.w500)),
          ]),
        ),
      ]),
    );
  }

  Widget _bentoCard(
      String label,
      String val,
      IconData icon,
      Color color,
      double width,
      String key,
      int idx,
      String bgImage, {
        bool isJson = false,
        String? subKey,
        String? jsonColumn,
        bool disableEdit = false,
        required _ActivityAdaptiveTheme theme,
      }) {
    List<double> pts = [];
    List<String> dates = [];
    double targetValue = _userTargets[key] ?? 0.0;

    double calories = 0;
    double numericVal = double.tryParse(val.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
    if (key == "steps") calories = numericVal * 0.04;
    else if (key == "gym_min") calories = numericVal * 6.0;
    else if (key == "yoga_min") calories = numericVal * 3.0;
    else if (key == "sports_min") calories = numericVal * 8.0;
    else if (key == "walk_data") calories = numericVal * 3.5;
    else if (key == "run_data") calories = numericVal * 11.5;
    else if (key == "jog_data") calories = numericVal * 7.5;

    for (int i = idx - 4; i <= idx; i++) {
      if (i < 0 || i >= _monthData.length) {
        pts.add(0);
      } else {
        var dayEntry = _monthData[i];
        if (subKey != null && jsonColumn != null) {
          Map details = dayEntry?[jsonColumn] ?? {};
          pts.add((details[subKey] ?? 0).toDouble());
        } else if (isJson && dayEntry?[key] is Map) {
          pts.add(double.tryParse(dayEntry![key]['time'].toString().replaceAll(RegExp(r'[^0-9]'), '')) ?? 0);
        } else {
          pts.add((dayEntry?[key] ?? 0).toDouble());
        }
      }
      DateTime labelDate = DateTime(_selectedYear, _selectedMonth, i + 1);
      dates.add(DateFormat('MMM d').format(labelDate));
    }

    DateTime now = DateTime.now();
    bool isToday = (idx == now.day - 1 && _selectedMonth == now.month);
    bool isEditable = (now.day - 1 - idx).abs() <= 1 && _selectedMonth == now.month;

    return Container(
      width: (MediaQuery.of(context).size.width - 55) * width,
      height: 180,
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: color.withOpacity(theme.isDark ? 0.28 : 0.32)),
        boxShadow: theme.cardShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(25),
        child: Stack(
          children: [
            Positioned.fill(
              child: Opacity(
                opacity: theme.isDark ? 0.28 : 0.14,
                child: Image.asset(bgImage, fit: BoxFit.cover),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: GraphPainter(
                  pts,
                  dates,
                  color,
                  targetValue,
                  isDark: theme.isDark,
                  axisColor: theme.chartAxis,
                  dateLabelColor: theme.secondaryText,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 0.5),
                            Row(
                              children: [
                                Icon(icon, color: color, size: 22),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    "$val/ ${targetValue.toInt()}",
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: theme.primaryText, fontSize: 18, fontWeight: FontWeight.w900),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: theme.chipBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text("🔥 ${calories.toInt()} KCAL BURNT", style: TextStyle(color: theme.orangeAccent, fontSize: 10, fontWeight: FontWeight.w900)),
                            ),
                            if ((isToday || isEditable) && !disableEdit)
                              GestureDetector(
                                onTap: () => _showEdit(
                                  key,
                                  idx,
                                  val,
                                  subKey: subKey,
                                  jsonColumn: jsonColumn,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text("EDIT", style: TextStyle(color: theme.primaryAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                                    const SizedBox(width: 2),
                                    Icon(Icons.edit_note, color: theme.primaryAccent, size: 20),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showEdit(String mainKey, int idx, String val, {String? subKey, String? jsonColumn}) {
    final theme = _ActivityAdaptiveTheme.of(context);
    _editController.text = val.replaceAll(RegExp(r'[^0-9]'), '');
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: theme.cardBg,
        title: Text("UPDATE ${mainKey.toUpperCase()}", style: TextStyle(color: theme.primaryAccent, fontSize: 16)),
        content: TextField(
          controller: _editController,
          style: TextStyle(color: theme.primaryText),
          keyboardType: TextInputType.number,
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text("CANCEL", style: TextStyle(color: theme.mutedText))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: theme.primaryAccent),
            onPressed: () {
              final newVal = int.tryParse(_editController.text) ?? 0;

              if (subKey != null && jsonColumn != null) {
                _updateSubActivity(
                  jsonColumn: jsonColumn,
                  subKey: subKey,
                  newValue: newVal,
                  dayIndex: idx,
                );
              } else {
                _updateMetric(mainKey, newVal, idx);
              }

              Navigator.pop(c);
            },
            child: Text("SAVE", style: TextStyle(color: theme.onAccentText, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _checkHealthConnectStatus() async {
    _setHcState(() {
      _isHcLoading = true;
      _hcSyncFailed = false;
    });
    try {
      final sdkStatus = await _healthConnectService.checkAvailability();
      final permissions = await _healthConnectService.checkPermissions();
      int? steps;
      if (permissions.canRead) {
        steps = await _healthConnectService.getStepsForDate(_selectedDate);
      }
      _setHcState(() {
        _hcSdkStatus = sdkStatus;
        _hcPermissions = permissions;
        _hcTodaySteps = steps;
        if (steps != null) {
          _hcLastSyncedAt = DateTime.now();
        }
        _isHcLoading = false;
        if (sdkStatus == HealthConnectSdkStatus.sdkUnavailable) {
          _hcStatusMessage = "Health Connect is not available on this device";
        } else if (sdkStatus == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
          _hcStatusMessage = "Health Connect requires an update/install from Play Store";
        } else if (!permissions.canRead) {
          _hcStatusMessage = "Health Connect read steps permission needed";
        } else if (steps == null || steps == 0) {
          _hcStatusMessage = "Connected • No step records found for selected date";
        } else {
          _hcStatusMessage = "Synced ${_formatNumber(steps)} steps from Health Connect";
        }
      });
    } catch (e) {
      _setHcState(() {
        _isHcLoading = false;
        _hcSyncFailed = true;
        _hcStatusMessage = "Sync failed while checking Health Connect: $e";
      });
    }
  }

  Future<void> _requestHealthConnectPermissions() async {
    _setHcState(() {
      _isHcLoading = true;
      _hcSyncFailed = false;
    });
    try {
      final sdkStatus = await _healthConnectService.checkAvailability();
      if (sdkStatus == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
        await _healthConnectService.installHealthConnect();
        _setHcState(() => _isHcLoading = false);
        return;
      }
      final permissions = await _healthConnectService.requestPermissions();
      int? steps;
      if (permissions.canRead) {
        steps = await _healthConnectService.getStepsForDate(_selectedDate);
        if (steps != null && steps > 0) {
          await _syncStepsToSupabase(steps, targetDate: _selectedDate);
        }
      }
      _setHcState(() {
        _hcSdkStatus = sdkStatus;
        _hcPermissions = permissions;
        _hcTodaySteps = steps;
        if (steps != null) {
          _hcLastSyncedAt = DateTime.now();
        }
        _isHcLoading = false;
        if (permissions.canRead) {
          _hcStatusMessage = (steps != null && steps > 0)
              ? "Synced ${_formatNumber(steps)} steps from Health Connect"
              : "Connected • No step records found";
        } else {
          _hcStatusMessage = "Health Connect READ_STEPS permission required";
        }
      });
      if (!mounted) return;
      if (!permissions.canRead && permissions.isActivityRecognitionPermanentlyDenied) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text("Permission denied. Tap Settings to enable Health permissions."),
            backgroundColor: Colors.redAccent,
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: "SETTINGS",
              textColor: Colors.white,
              onPressed: () => openAppSettings(),
            ),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_hcStatusMessage),
          backgroundColor: permissions.canRead ? Colors.green : Colors.orangeAccent,
        ),
      );
    } catch (e) {
      _setHcState(() {
        _isHcLoading = false;
        _hcSyncFailed = true;
        _hcStatusMessage = "Error requesting permissions: $e";
      });
    }
  }

  Future<void> _syncStepsToSupabase(int steps, {DateTime? targetDate}) async {
    if (steps <= 0) return; // Avoid overwriting existing logged steps with empty data
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      throw Exception("User not authenticated. Please sign in to sync steps.");
    }
    final dateStr = DateFormat('yyyy-MM-dd').format(targetDate ?? DateTime.now());
    await _upsertActivityLog(user.id, dateStr, {'steps': steps});
    await _fetchMonthData();
    if (mounted) {
      ref.invalidate(normalizedHealthDataProvider);
    }
  }

  Future<void> _syncHealthConnectSteps({bool silent = false}) async {
    _setHcState(() {
      _isHcLoading = true;
      _hcSyncFailed = false;
      _hcStatusMessage = "Syncing steps from Health Connect...";
    });
    try {
      final sdkStatus = await _healthConnectService.checkAvailability();
      if (sdkStatus == HealthConnectSdkStatus.sdkUnavailable) {
        _setHcState(() {
          _hcSdkStatus = sdkStatus;
          _isHcLoading = false;
          _hcStatusMessage = "Health Connect is not available on this device";
        });
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_hcStatusMessage)),
          );
        }
        return;
      }
      if (sdkStatus == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
        _setHcState(() {
          _hcSdkStatus = sdkStatus;
          _isHcLoading = false;
          _hcStatusMessage = "Health Connect requires an update/install from Play Store";
        });
        if (!silent) {
          await _healthConnectService.installHealthConnect();
        }
        return;
      }

      var permissions = await _healthConnectService.checkPermissions();
      if (!permissions.canRead) {
        permissions = await _healthConnectService.requestPermissions();
      }
      if (!permissions.canRead) {
        _setHcState(() {
          _hcSdkStatus = sdkStatus;
          _hcPermissions = permissions;
          _isHcLoading = false;
          _hcStatusMessage = permissions.isActivityRecognitionPermanentlyDenied
              ? "Permission denied. Open Settings to grant READ_STEPS."
              : "Permission Required: Grant Health Connect READ_STEPS";
        });
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_hcStatusMessage),
              action: SnackBarAction(
                label: "SETTINGS",
                textColor: Colors.white,
                onPressed: () => openAppSettings(),
              ),
            ),
          );
        }
        return;
      }

      final steps = await _healthConnectService.getStepsForDate(_selectedDate);
      if (steps != null && steps > 0) {
        await _syncStepsToSupabase(steps, targetDate: _selectedDate);
      }

      _setHcState(() {
        _hcSdkStatus = sdkStatus;
        _hcPermissions = permissions;
        _hcTodaySteps = steps;
        _hcLastSyncedAt = DateTime.now();
        _isHcLoading = false;
        _hcStatusMessage = (steps != null && steps > 0)
            ? "Synced ${_formatNumber(steps)} steps to SetMeFit"
            : "Connected • No step records found for this date";
      });
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (steps != null && steps > 0)
                  ? "Synced ${_formatNumber(steps)} steps to SetMeFit activity log!"
                  : "No step records found for this date.",
            ),
            backgroundColor: (steps != null && steps > 0) ? Colors.green : Colors.orangeAccent,
          ),
        );
      }
    } catch (e) {
      _setHcState(() {
        _isHcLoading = false;
        _hcSyncFailed = true;
        _hcStatusMessage = "Sync failed: $e";
      });
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Failed to sync steps: $e"),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _writeManualStepsToHealthConnect() async {
    if (_isHcWriting) return; // Prevent repeated/concurrent submissions

    final text = _manualStepsController.text.trim();
    final count = int.tryParse(text);
    if (count == null || count <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Please enter a valid strictly positive integer for steps."),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isHcWriting = true);
    try {
      final permissions = await _healthConnectService.checkPermissions();
      if (!permissions.canWrite) {
        final updatedPermissions = await _healthConnectService.requestPermissions();
        if (!updatedPermissions.canWrite) {
          if (!mounted) return;
          setState(() => _isHcWriting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Health Connect Write permission not granted."),
              backgroundColor: Colors.redAccent,
            ),
          );
          return;
        }
      }

      final success = await _healthConnectService.writeManualSteps(count);
      if (!mounted) return;
      setState(() => _isHcWriting = false);

      if (success) {
        _manualStepsController.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Successfully wrote $count steps to Health Connect!"),
            backgroundColor: Colors.green,
          ),
        );
        await _syncHealthConnectSteps();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Failed to write steps to Health Connect."),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isHcWriting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Error writing steps: $e"),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Widget _buildHealthConnectStepSection(_ActivityAdaptiveTheme theme) {
    final isAuthorized = (_hcPermissions?.canRead ?? false);
    final isProviderUpdateRequired =
        _hcSdkStatus == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired;
    final isUnavailable = _hcSdkStatus == HealthConnectSdkStatus.sdkUnavailable;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.primaryAccent.withOpacity(0.3),
          width: 1.5,
        ),
        boxShadow: theme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.primaryAccent.withOpacity(0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.favorite_rounded,
                  color: theme.primaryAccent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (!kIsWeb && Platform.isIOS)
                          ? "APPLE HEALTHKIT"
                          : "GOOGLE HEALTH CONNECT",
                      style: TextStyle(
                        color: theme.primaryText,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                    Text(
                      _hcLastSyncedAt != null
                          ? "Last synced: ${DateFormat('HH:mm').format(_hcLastSyncedAt!)}"
                          : "Step Tracking & Synchronization",
                      style: TextStyle(
                        color: theme.mutedText,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isHcLoading)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.primaryAccent,
                  ),
                )
              else
                Builder(
                  builder: (_) {
                    final String statusLabel;
                    final Color statusColor;
                    if (_hcSyncFailed) {
                      statusLabel = "SYNC FAILED";
                      statusColor = Colors.redAccent;
                    } else if (isUnavailable || isProviderUpdateRequired) {
                      statusLabel = "UNAVAILABLE";
                      statusColor = theme.orangeAccent;
                    } else if (!isAuthorized) {
                      statusLabel = "PERMISSION REQUIRED";
                      statusColor = theme.orangeAccent;
                    } else if (_hcTodaySteps == null || _hcTodaySteps == 0) {
                      statusLabel = "NO DATA";
                      statusColor = theme.mutedText;
                    } else {
                      statusLabel = "SYNCED";
                      statusColor = theme.primaryAccent;
                    }
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: statusColor.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: theme.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  isAuthorized ? Icons.check_circle_outline : Icons.info_outline,
                  color: isAuthorized ? theme.primaryAccent : theme.orangeAccent,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _hcStatusMessage,
                    style: TextStyle(
                      color: theme.secondaryText,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.surfaceAlt,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.cardBorder),
            ),
            child: LayoutBuilder(
              builder: (context, innerConstraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                final bool stackSyncRow =
                    innerConstraints.maxWidth < 250 || (innerConstraints.maxWidth / textScale) < 235;

                final stepsSummary = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "TODAY'S STEPS",
                      style: TextStyle(
                        color: theme.mutedText,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _hcTodaySteps != null ? "${_hcTodaySteps!}" : "--",
                      style: TextStyle(
                        color: theme.primaryAccent,
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                );

                final syncButton = ElevatedButton.icon(
                  onPressed: (_isHcLoading || isUnavailable) ? null : _syncHealthConnectSteps,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.primaryAccent,
                    foregroundColor: theme.onAccentText,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.sync, size: 16),
                  label: const Text(
                    "SYNC HEALTH DATA",
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                );

                if (stackSyncRow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      stepsSummary,
                      const SizedBox(height: 10),
                      syncButton,
                    ],
                  );
                }

                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: stepsSummary),
                    const SizedBox(width: 8),
                    syncButton,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (!isAuthorized && !isUnavailable)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isHcLoading ? null : _requestHealthConnectPermissions,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.orangeAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: Icon(
                    isProviderUpdateRequired ? Icons.download : Icons.lock_open,
                    size: 16,
                  ),
                  label: Text(
                    isProviderUpdateRequired
                        ? "INSTALL / UPDATE HEALTH CONNECT"
                        : "GRANT HEALTH CONNECT PERMISSIONS",
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          Divider(color: theme.dividerColor, height: 20),
          Text(
            "WRITE MANUAL STEPS",
            style: TextStyle(
              color: theme.mutedText,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _manualStepsController,
                  enabled: !_isHcWriting,
                  keyboardType: TextInputType.number,
                  style: TextStyle(color: theme.primaryText, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: "Enter steps (e.g. 1500)",
                    hintStyle: TextStyle(color: theme.disabledText, fontSize: 12),
                    filled: true,
                    fillColor: theme.inputBg,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.cardBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.primaryAccent),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: (_isHcWriting || isUnavailable) ? null : _writeManualStepsToHealthConnect,
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.surfaceAlt,
                  foregroundColor: theme.primaryAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: theme.primaryAccent, width: 1),
                  ),
                ),
                icon: _isHcWriting
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.primaryAccent,
                        ),
                      )
                    : const Icon(Icons.add_task, size: 16),
                label: const Text(
                  "WRITE",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryFilterSection(_ActivityAdaptiveTheme theme) {
    final totals = _calculateFilteredTotals();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(
        children: [
          // Filter Tabs (Day, Week, Month)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: ["Day", "Week", "Month"].map((filter) {
              bool isSelected = _selectedFilter == filter;
              return GestureDetector(
                onTap: () => setState(() => _selectedFilter = filter),
                child: Column(
                  children: [
                    Text(
                      filter,
                      style: TextStyle(
                        color: isSelected ? theme.primaryAccent : theme.mutedText,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (isSelected)
                      Container(height: 2, width: 40, color: theme.primaryAccent)
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          // The 3 Top Cards
          Row(
            children: [
              _buildHistoryMiniCard("${totals['steps']!.toInt()}", "Steps", theme.primaryAccent, theme),
              const SizedBox(width: 10),
              _buildHistoryMiniCard(totals['distance']!.toStringAsFixed(1), "Distance (km)", theme.blueAccent, theme),
              const SizedBox(width: 10),
              _buildHistoryMiniCard("${totals['calories']!.toInt()}", "Calories (kCal)", theme.orangeAccent, theme),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryMiniCard(
    String val,
    String label,
    Color color,
    _ActivityAdaptiveTheme theme,
  ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          color: theme.cardBg,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: color.withOpacity(0.35)),
          boxShadow: theme.cardShadow,
        ),
        child: Column(
          children: [
            Text(val, style: TextStyle(color: theme.primaryText, fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildControlPanel(_ActivityAdaptiveTheme theme) {
    // Always show GPS buttons ONLY when the selected day is TODAY
    final now = DateTime.now();
    final selectedDate = DateTime(_selectedYear, _selectedMonth, _activeDayIndex + 1);

    final isToday =
        selectedDate.year == now.year &&
            selectedDate.month == now.month &&
            selectedDate.day == now.day;

    if (!isToday) {
      return const SizedBox.shrink();
    }

    return _gpsButtons(theme);  // always return the buttons when it's today
  }

// Separate helper to keep the logic clean
  Widget _gpsButtons(_ActivityAdaptiveTheme theme, {bool isIndoor = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: theme.dividerColor, thickness: 1),
          const SizedBox(height: 20),
          Text(
              isIndoor ? "INDOOR TRACKING" : "LIVE GPS TRACKING",
              style: TextStyle(color: theme.primaryText, fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 1.2)
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: _miniBtn("TRACK RUN", theme.primaryAccent, () => _navigateToWorkout('run_data', isIndoor: isIndoor), theme)),
              const SizedBox(width: 12),
              Expanded(child: _miniBtn("TRACK JOG", theme.blueAccent, () => _navigateToWorkout('jog_data', isIndoor: isIndoor), theme)),
            ],
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _miniBtn(String t, Color c, VoidCallback o, _ActivityAdaptiveTheme theme) {
    return GestureDetector(
      onTap: o,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          color: c.withOpacity(theme.isDark ? 0.12 : 0.10),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: c.withOpacity(0.4)),
        ),
        child: Center(
          child: Text(
            t,
            style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1),
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedBackground(_ActivityAdaptiveTheme theme) {
    return AnimatedBuilder(
      animation: _bgAnimationController,
      builder: (context, child) => Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: MeshPainter(
                _bgAnimationController.value,
                glowColor: theme.primaryAccent.withOpacity(theme.isDark ? 0.16 : 0.08),
              ),
            ),
          ),
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 80, sigmaY: 80),
              child: Container(color: Colors.transparent),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityAdaptiveTheme {
  final bool isDark;
  final Color scaffoldBg;
  final Color cardBg;
  final Color surfaceAlt;
  final Color inputBg;
  final Color chipBg;
  final Color cardBorder;
  final Color dividerColor;
  final Color primaryAccent;
  final Color blueAccent;
  final Color purpleAccent;
  final Color orangeAccent;
  final Color primaryText;
  final Color secondaryText;
  final Color mutedText;
  final Color disabledText;
  final Color subtleIcon;
  final Color onAccentText;
  final Color circleBackdrop;
  final Color chartAxis;
  final List<BoxShadow> cardShadow;

  const _ActivityAdaptiveTheme({
    required this.isDark,
    required this.scaffoldBg,
    required this.cardBg,
    required this.surfaceAlt,
    required this.inputBg,
    required this.chipBg,
    required this.cardBorder,
    required this.dividerColor,
    required this.primaryAccent,
    required this.blueAccent,
    required this.purpleAccent,
    required this.orangeAccent,
    required this.primaryText,
    required this.secondaryText,
    required this.mutedText,
    required this.disabledText,
    required this.subtleIcon,
    required this.onAccentText,
    required this.circleBackdrop,
    required this.chartAxis,
    required this.cardShadow,
  });

  factory _ActivityAdaptiveTheme.of(BuildContext context) {
    final bool isDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    if (isDark) {
      return _ActivityAdaptiveTheme(
        isDark: true,
        scaffoldBg: const Color(0xFF080D18),
        cardBg: const Color(0xFF151E30),
        surfaceAlt: const Color(0xFF0E1625),
        inputBg: const Color(0xFF0C1322),
        chipBg: const Color(0xFF0A101D).withOpacity(0.85),
        cardBorder: const Color(0xFF26334D),
        dividerColor: Colors.white12,
        primaryAccent: const Color(0xFF00D69A),
        blueAccent: const Color(0xFF3B82F6),
        purpleAccent: const Color(0xFFA855F7),
        orangeAccent: const Color(0xFFF59E0B),
        primaryText: Colors.white,
        secondaryText: const Color(0xFFCBD5E1),
        mutedText: const Color(0xFF94A3B8),
        disabledText: const Color(0xFF475569),
        subtleIcon: const Color(0xFF64748B),
        onAccentText: const Color(0xFF04130E),
        circleBackdrop: const Color(0xFF0C1322).withOpacity(0.9),
        chartAxis: Colors.white38,
        cardShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      );
    }

    return _ActivityAdaptiveTheme(
      isDark: false,
      scaffoldBg: const Color(0xFFF6F8FC),
      cardBg: Colors.white,
      surfaceAlt: const Color(0xFFF1F5F9),
      inputBg: const Color(0xFFF8FAFC),
      chipBg: const Color(0xFFFFF7ED),
      cardBorder: const Color(0xFFE2E8F0),
      dividerColor: const Color(0xFFE2E8F0),
      primaryAccent: const Color(0xFF00A878),
      blueAccent: const Color(0xFF2563EB),
      purpleAccent: const Color(0xFF7C3AED),
      orangeAccent: const Color(0xFFEA580C),
      primaryText: const Color(0xFF0F172A),
      secondaryText: const Color(0xFF334155),
      mutedText: const Color(0xFF64748B),
      disabledText: const Color(0xFFCBD5E1),
      subtleIcon: const Color(0xFF94A3B8),
      onAccentText: Colors.white,
      circleBackdrop: Colors.white,
      chartAxis: const Color(0xFFCBD5E1),
      cardShadow: [
        BoxShadow(
          color: const Color(0xFF0F172A).withOpacity(0.05),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }
}

class MeshPainter extends CustomPainter {
  final double val;
  final Color glowColor;
  MeshPainter(this.val, {this.glowColor = const Color(0x2800D69A)});
  @override void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size; final pos = val * 2 * math.pi;
    final paint = Paint()..shader = RadialGradient(colors: [glowColor, Colors.transparent], center: Alignment(0.6 * math.cos(pos), 0.6 * math.sin(pos)), radius: 1.5).createShader(rect);
    canvas.drawRect(rect, paint);
  }
  @override bool shouldRepaint(covariant CustomPainter old) => true;
}

class GraphPainter extends CustomPainter {
  final List<double> pts;
  final List<String> dates;
  final Color color;
  final double target;
  final bool isDark;
  final Color axisColor;
  final Color dateLabelColor;

  GraphPainter(
    this.pts,
    this.dates,
    this.color,
    this.target, {
    this.isDark = true,
    this.axisColor = Colors.white38,
    this.dateLabelColor = Colors.white70,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.isEmpty) return;
    final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2;
    final axisPaint = Paint()..color = axisColor..strokeWidth = 1;
    double maxV = math.max(pts.reduce(math.max), target); if (maxV == 0) maxV = 1;
    double pL = 30, pB = 30, pT = 60; double cW = size.width - pL - 10, cH = size.height - pB - pT;

    final tP = Paint()
      ..color = (isDark ? const Color(0xFF00D69A) : const Color(0xFF059669)).withOpacity(0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    double tY = (size.height - pB) - (target / maxV * cH);
    double sX = pL; while (sX < size.width - 10) { canvas.drawLine(Offset(sX, tY), Offset(math.min(sX + 5, size.width - 10), tY), tP); sX += 8; }

    canvas.drawLine(Offset(pL, pT), Offset(pL, size.height - pB), axisPaint);
    canvas.drawLine(Offset(pL, size.height - pB), Offset(size.width - 10, size.height - pB), axisPaint);

    final path = Path(); double xS = cW / (pts.length - 1);
    for (int i = 0; i < pts.length; i++) {
      double x = pL + (i * xS), y = (size.height - pB) - (pts[i] / maxV * cH);
      if (i == 0) path.moveTo(x, y); else path.lineTo(x, y);

      Color performanceColor;
      double ratio = target > 0 ? (pts[i] / target) : 1.0;
      if (ratio >= 1.0) performanceColor = isDark ? const Color(0xFF00D69A) : const Color(0xFF059669);
      else if (ratio >= 0.5) performanceColor = isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
      else performanceColor = isDark ? Colors.redAccent : const Color(0xFFDC2626);

      canvas.drawCircle(Offset(x, y), 3, Paint()..color = performanceColor);
      final tp = TextPainter(text: TextSpan(text: pts[i].toInt().toString(), style: TextStyle(color: performanceColor, fontSize: 12, fontWeight: FontWeight.bold)), textDirection: ui.TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(x - (tp.width / 2), y - 15));
      final dl = TextPainter(text: TextSpan(text: dates[i], style: TextStyle(color: dateLabelColor, fontSize: 10, fontWeight: FontWeight.bold)), textDirection: ui.TextDirection.ltr)..layout();
      dl.paint(canvas, Offset(x - (dl.width / 2), size.height - pB + 5));
    }
    canvas.drawPath(path, paint);
  }
  @override bool shouldRepaint(covariant CustomPainter old) => true;
}

class SpiralRingPainter extends CustomPainter {
  final Map<String, double> values;
  final Map<String, double> targets;
  final double animationValue; // Linked to a controller for pulsing effect
  final double strokeWidth;
  final double ringGap;
  final double glowMargin;
  final bool isDark;
  final Color backdropColor;
  final Color stepsColor;
  final Color gymColor;
  final Color sportsColor;
  final Color yogaColor;

  SpiralRingPainter({
    required this.values,
    required this.targets,
    required this.animationValue,
    this.strokeWidth = 5.0,
    this.ringGap = 2.5,
    this.glowMargin = 3.0,
    this.isDark = true,
    this.backdropColor = const Color(0xE60C1322),
    this.stepsColor = const Color(0xFF00D69A),
    this.gymColor = const Color(0xFFF59E0B),
    this.sportsColor = const Color(0xFF3B82F6),
    this.yogaColor = const Color(0xFFA855F7),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double diameter = math.min(size.width, size.height);
    final center = Offset(size.width / 2, size.height / 2);
    final double ringStep = strokeWidth + ringGap;
    final double outerRadius = (diameter / 2) - (strokeWidth / 2) - glowMargin;

    // Preserve adaptive circular backdrop inside the outer ring
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()..color = backdropColor,
    );

    final pillars = [
      {'key': 'steps', 'color': stepsColor},
      {'key': 'gym_min', 'color': gymColor},
      {'key': 'sports_min', 'color': sportsColor},
      {'key': 'yoga_min', 'color': yogaColor},
    ];

    for (int i = 0; i < pillars.length; i++) {
      final p = pillars[i];
      final double radius = outerRadius - (i * ringStep);
      if (radius <= 0) continue;

      final double target = targets[p['key']] ?? 1.0;
      final double value = (values[p['key']] ?? 0.0).toDouble();
      final double progress = (target > 0) ? (value / target).clamp(0.0, 1.0) : 0.0;
      final Color baseColor = p['color'] as Color;

      // 1. Draw Track (subtle primary accent rim on outer ring, soft track on inner rings)
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = i == 0
              ? stepsColor.withOpacity(isDark ? 0.28 : 0.22)
              : (isDark ? Colors.white.withOpacity(0.07) : const Color(0xFF0F172A).withOpacity(0.07))
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );

      // 2. Draw Progress with Pulsing Glow
      if (progress > 0) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          -math.pi / 2,
          2 * math.pi * progress,
          false,
          Paint()
            ..color = baseColor.withOpacity(isDark ? 0.9 : 0.95)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round
            ..maskFilter = isDark
                ? MaskFilter.blur(BlurStyle.solid, 2 + (animationValue * 3.5))
                : null,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant SpiralRingPainter old) => true;
}

class _StepArcPainter extends CustomPainter {
  final double progress;
  final Color accentColor;
  final Color trackColor;

  _StepArcPainter({
    required this.progress,
    required this.accentColor,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double strokeWidth = 11.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - strokeWidth;
    final rect = Rect.fromCircle(center: center, radius: radius);

    const double startAngle = math.pi * 0.78;
    const double sweepTotal = math.pi * 1.44;

    canvas.drawArc(
      rect,
      startAngle,
      sweepTotal,
      false,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );

    if (progress > 0) {
      canvas.drawArc(
        rect,
        startAngle,
        sweepTotal * progress.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StepArcPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.trackColor != trackColor;
}