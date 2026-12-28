import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:health/health.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:setmefit/services/health_connect_service.dart';

enum WalkingSyncStatus {
  syncing,
  synced,
  permissionRequired,
  unavailable,
  noData,
  failed,
}

/// Dedicated Walking & Step Tracking Dashboard powered by Health Connect.
class WalkingDashboardPage extends StatefulWidget {
  final HealthConnectService? healthConnectService;
  final int initialStepGoal;
  final int? initialTodaySteps;
  final Map<int, int>? initialHourlySteps;
  final Map<DateTime, int?>? initialRangeSteps;
  final WalkingSyncStatus? initialSyncStatus;
  final bool skipAutoSync;

  const WalkingDashboardPage({
    super.key,
    this.healthConnectService,
    this.initialStepGoal = 10000,
    this.initialTodaySteps,
    this.initialHourlySteps,
    this.initialRangeSteps,
    this.initialSyncStatus,
    this.skipAutoSync = false,
  });

  @override
  State<WalkingDashboardPage> createState() => _WalkingDashboardPageState();
}

class _WalkingDashboardPageState extends State<WalkingDashboardPage> {
  static const String _goalPrefKey = 'walking_daily_step_goal';

  late final HealthConnectService _hc;
  late int _stepGoal;
  int? _todaySteps;
  Map<int, int> _hourlySteps = const {};
  Map<DateTime, int?> _rangeSteps = const {};
  WalkingSyncStatus _syncStatus = WalkingSyncStatus.syncing;
  String _statusMessage = 'Checking Health Connect...';
  DateTime? _lastSyncedAt;
  bool _isPermanentlyDenied = false;
  int _progressFilter = 1; // 0: Daily, 1: Weekly, 2: Monthly

  @override
  void initState() {
    super.initState();
    _hc = widget.healthConnectService ?? HealthConnectService.instance;
    _stepGoal = widget.initialStepGoal.clamp(1000, 100000);
    _todaySteps = widget.initialTodaySteps;
    _hourlySteps = widget.initialHourlySteps ?? const {};
    _rangeSteps = widget.initialRangeSteps ?? const {};

    if (widget.initialSyncStatus != null) {
      _syncStatus = widget.initialSyncStatus!;
      _statusMessage = _defaultMessageForStatus(_syncStatus);
    } else if (widget.skipAutoSync) {
      _syncStatus = (_todaySteps != null && _todaySteps! > 0)
          ? WalkingSyncStatus.synced
          : WalkingSyncStatus.noData;
      _statusMessage = _defaultMessageForStatus(_syncStatus);
    }

    if (!widget.skipAutoSync) {
      _loadGoalAndSync();
    }
  }

  String _defaultMessageForStatus(WalkingSyncStatus status) {
    switch (status) {
      case WalkingSyncStatus.syncing:
        return 'Syncing steps from Health Connect...';
      case WalkingSyncStatus.synced:
        return 'Connected to Health Connect';
      case WalkingSyncStatus.permissionRequired:
        return 'Grant READ_STEPS permission in Health Connect to sync steps.';
      case WalkingSyncStatus.unavailable:
        return 'Health Connect is unavailable on this device.';
      case WalkingSyncStatus.noData:
        return 'Connected • No step records found for today.';
      case WalkingSyncStatus.failed:
        return 'Could not sync step data.';
    }
  }

  Future<void> _loadGoalAndSync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedGoal = prefs.getInt(_goalPrefKey);
      if (savedGoal != null && savedGoal >= 1000 && mounted) {
        setState(() => _stepGoal = savedGoal);
      }
    } catch (_) {
      // SharedPreferences fallback cleanly keeps initialStepGoal
    }
    await _syncSteps(requestIfNeeded: true);
  }

  Future<void> _syncSteps({bool requestIfNeeded = false}) async {
    if (!mounted) return;
    setState(() {
      _syncStatus = WalkingSyncStatus.syncing;
      _statusMessage = 'Syncing steps from Health Connect...';
    });

    try {
      final sdkStatus = await _hc.checkAvailability();
      if (sdkStatus != HealthConnectSdkStatus.sdkAvailable) {
        if (!mounted) return;
        setState(() {
          _syncStatus = WalkingSyncStatus.unavailable;
          _statusMessage =
              sdkStatus == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired
                  ? 'Health Connect requires an update from Play Store.'
                  : 'Health Connect is not available on this device.';
        });
        return;
      }

      var perms = await _hc.checkPermissions();
      if (!perms.canRead && requestIfNeeded) {
        perms = await _hc.requestPermissions();
      }

      if (!perms.canRead) {
        if (!mounted) return;
        setState(() {
          _isPermanentlyDenied = perms.isActivityRecognitionPermanentlyDenied;
          _syncStatus = WalkingSyncStatus.permissionRequired;
          _statusMessage = _isPermanentlyDenied
              ? 'Permission denied. Open Settings to allow Health Connect.'
              : 'READ_STEPS permission is required to read your steps.';
        });
        return;
      }

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final monthStart = today.subtract(const Duration(days: 29));

      final steps = await _hc.getStepsForDate(today);
      final hourly = await _hc.getHourlyStepsForDate(today);
      final range = await _hc.getDailyStepsRange(monthStart, today);

      if (!mounted) return;
      setState(() {
        _todaySteps = steps;
        _hourlySteps = hourly;
        _rangeSteps = range;
        _lastSyncedAt = DateTime.now();
        _isPermanentlyDenied = false;
        if (steps != null && steps > 0) {
          _syncStatus = WalkingSyncStatus.synced;
          _statusMessage = 'Synced ${_formatNumber(steps)} steps from Health Connect';
        } else {
          _syncStatus = WalkingSyncStatus.noData;
          _statusMessage = 'Connected • No step records found for today.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncStatus = WalkingSyncStatus.failed;
        _statusMessage = 'Sync failed: $e';
      });
    }
  }

  Future<void> _editStepGoal(bool isDark, Color cardBg, Color text, Color muted, Color accent) async {
    final newGoal = await showDialog<int>(
      context: context,
      builder: (_) => _StepGoalDialog(
        initialGoal: _stepGoal,
        cardBg: cardBg,
        textColor: text,
        mutedColor: muted,
        accentColor: accent,
      ),
    );
    if (newGoal == null || !mounted) return;
    setState(() => _stepGoal = newGoal);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_goalPrefKey, newGoal);
    } catch (_) {}
  }

  String _formatNumber(int n) {
    final str = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) buf.write(',');
      buf.write(str[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final Color bg = isDark ? const Color(0xFF080D18) : const Color(0xFFF6F8FA);
    final Color card = isDark ? const Color(0xFF151E30) : Colors.white;
    final Color border = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final Color text = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color muted =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    const Color accent = Color(0xFF00D69A);

    final int steps = _todaySteps ?? 0;
    final double progress = (steps / _stepGoal).clamp(0.0, 1.0);
    final int remaining = math.max(0, _stepGoal - steps);
    final double estDistKm = steps * 0.00075;
    final int estCalories = (steps * 0.04).round();
    final int estActiveMins = (steps / 100.0).round();

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: text, size: 20),
        ),
        title: Text(
          'Walking',
          style: TextStyle(color: text, fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Refresh steps',
            onPressed: _syncStatus == WalkingSyncStatus.syncing
                ? null
                : () => _syncSteps(requestIfNeeded: true),
            icon: Icon(Icons.refresh_rounded, color: accent),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSyncCard(card, border, text, muted, accent),
              const SizedBox(height: 16),
              _buildTodaysStepsCard(
                card,
                border,
                text,
                muted,
                accent,
                steps,
                progress,
                remaining,
                isDark,
              ),
              const SizedBox(height: 14),
              _buildSummaryRow(
                card,
                border,
                text,
                muted,
                accent,
                estDistKm,
                estCalories,
                estActiveMins,
              ),
              const SizedBox(height: 16),
              _buildHourlySection(card, border, text, muted, accent),
              const SizedBox(height: 16),
              _buildProgressSection(card, border, text, muted, accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSyncCard(
    Color card,
    Color border,
    Color text,
    Color muted,
    Color accent,
  ) {
    final String badge;
    final Color badgeColor;
    switch (_syncStatus) {
      case WalkingSyncStatus.syncing:
        badge = 'SYNCING';
        badgeColor = Colors.amber;
        break;
      case WalkingSyncStatus.synced:
        badge = 'SYNCED';
        badgeColor = accent;
        break;
      case WalkingSyncStatus.permissionRequired:
        badge = 'PERMISSION REQUIRED';
        badgeColor = Colors.orangeAccent;
        break;
      case WalkingSyncStatus.unavailable:
        badge = 'UNAVAILABLE';
        badgeColor = Colors.orangeAccent;
        break;
      case WalkingSyncStatus.noData:
        badge = 'NO DATA';
        badgeColor = muted;
        break;
      case WalkingSyncStatus.failed:
        badge = 'SYNC FAILED';
        badgeColor = Colors.redAccent;
        break;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.favorite_rounded, color: accent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _lastSyncedAt != null
                      ? 'Last sync: ${DateFormat('HH:mm').format(_lastSyncedAt!)}'
                      : 'Health Connect Sync',
                  style: TextStyle(
                    color: text,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(_statusMessage, style: TextStyle(color: muted, fontSize: 12)),
          if (_syncStatus == WalkingSyncStatus.permissionRequired) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _isPermanentlyDenied
                    ? openAppSettings
                    : () => _syncSteps(requestIfNeeded: true),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent),
                ),
                child: Text(
                  _isPermanentlyDenied
                      ? 'Open Settings'
                      : 'Grant Health Connect Permission',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTodaysStepsCard(
    Color card,
    Color border,
    Color text,
    Color muted,
    Color accent,
    int steps,
    double progress,
    int remaining,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  "Today's Steps",
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    _editStepGoal(isDark, card, text, muted, accent),
                icon: Icon(Icons.flag_rounded, size: 16, color: accent),
                label: Text(
                  'Goal: ${_formatNumber(_stepGoal)}',
                  style: TextStyle(
                    color: accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: 150,
            height: 150,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 142,
                  height: 142,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 11,
                    backgroundColor: muted.withValues(alpha: 0.18),
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.directions_walk_rounded, color: accent, size: 22),
                    const SizedBox(height: 2),
                    Text(
                      _todaySteps != null ? _formatNumber(steps) : '--',
                      style: TextStyle(
                        color: text,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'of ${_formatNumber(_stepGoal)} steps',
                      style: TextStyle(color: muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _todaySteps == null
                ? 'Sync Health Connect to view remaining steps'
                : (remaining == 0
                    ? 'Daily goal reached!'
                    : '${_formatNumber(remaining)} steps remaining'),
            style: TextStyle(
              color: remaining == 0 && _todaySteps != null ? accent : muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(
    Color card,
    Color border,
    Color text,
    Color muted,
    Color accent,
    double estDistKm,
    int estCalories,
    int estActiveMins,
  ) {
    return Row(
      children: [
        Expanded(
          child: _summaryTile(
            card,
            border,
            text,
            muted,
            Icons.location_on_rounded,
            accent,
            '${estDistKm.toStringAsFixed(2)} km',
            'Est. Distance',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _summaryTile(
            card,
            border,
            text,
            muted,
            Icons.local_fire_department_rounded,
            Colors.orangeAccent,
            '$estCalories kcal',
            'Est. Calories',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _summaryTile(
            card,
            border,
            text,
            muted,
            Icons.access_time_filled_rounded,
            Colors.blueAccent,
            '$estActiveMins min',
            'Est. Active Time',
          ),
        ),
      ],
    );
  }

  Widget _summaryTile(
    Color card,
    Color border,
    Color text,
    Color muted,
    IconData icon,
    Color color,
    String value,
    String label,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              color: text,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 10.5),
          ),
        ],
      ),
    );
  }

  Widget _buildHourlySection(
    Color card,
    Color border,
    Color text,
    Color muted,
    Color accent,
  ) {
    final int maxHourly = _hourlySteps.values.fold<int>(0, math.max);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Hourly Steps',
            style: TextStyle(
              color: text,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          if (_hourlySteps.isEmpty)
            Text(
              'No hourly step data available for today.',
              style: TextStyle(color: muted, fontSize: 12.5),
            )
          else
            SizedBox(
              height: 110,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: List.generate(24, (hour) {
                  final val = _hourlySteps[hour] ?? 0;
                  final ratio = maxHourly > 0 ? (val / maxHourly) : 0.0;
                  return Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          height: val > 0 ? (78 * ratio).clamp(4.0, 78.0) : 2.0,
                          decoration: BoxDecoration(
                            color: val > 0
                                ? accent
                                : muted.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          hour % 6 == 0 ? '${hour}h' : '',
                          style: TextStyle(color: muted, fontSize: 9),
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProgressSection(
    Color card,
    Color border,
    Color text,
    Color muted,
    Color accent,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final List<MapEntry<String, int>> bars = [];

    if (_progressFilter == 0) {
      // Daily: today's single bar
      bars.add(MapEntry('Today', _todaySteps ?? 0));
    } else if (_progressFilter == 1) {
      // Weekly: last 7 days
      for (int i = 6; i >= 0; i--) {
        final d = today.subtract(Duration(days: i));
        bars.add(MapEntry(DateFormat('E').format(d), _rangeSteps[d] ?? 0));
      }
    } else {
      // Monthly: 4 weekly buckets across last 28 days
      for (int w = 0; w < 4; w++) {
        int sum = 0;
        for (int i = 0; i < 7; i++) {
          final d = today.subtract(Duration(days: (3 - w) * 7 + (6 - i)));
          sum += _rangeSteps[d] ?? 0;
        }
        bars.add(MapEntry('W${w + 1}', sum));
      }
    }

    final int periodTotal = bars.fold<int>(0, (s, b) => s + b.value);
    final int avgDenominator = _progressFilter == 0
        ? 1
        : (_progressFilter == 1 ? 7 : 28);
    final int avgDaily = (periodTotal / avgDenominator).round();
    final int maxBar = bars.fold<int>(1, (m, b) => math.max(m, b.value));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Progress',
            style: TextStyle(
              color: text,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (int i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _progressFilter = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _progressFilter == i
                            ? accent
                            : muted.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        const ['Daily', 'Weekly', 'Monthly'][i],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _progressFilter == i ? Colors.black : text,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 105,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: bars.map((b) {
                final ratio = (b.value / maxBar).clamp(0.0, 1.0);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      width: 18,
                      height: b.value > 0 ? (72 * ratio).clamp(4.0, 72.0) : 3.0,
                      decoration: BoxDecoration(
                        color: b.value > 0
                            ? accent
                            : muted.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      b.key,
                      style: TextStyle(color: muted, fontSize: 10.5),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Total: ${_formatNumber(periodTotal)} steps',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Avg/day: ${_formatNumber(avgDaily)} steps',
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StepGoalDialog extends StatefulWidget {
  final int initialGoal;
  final Color cardBg;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;

  const _StepGoalDialog({
    required this.initialGoal,
    required this.cardBg,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
  });

  @override
  State<_StepGoalDialog> createState() => _StepGoalDialogState();
}

class _StepGoalDialogState extends State<_StepGoalDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.initialGoal}');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.cardBg,
      title: Text(
        'Daily Step Goal',
        style: TextStyle(color: widget.textColor),
      ),
      content: TextField(
        controller: _ctrl,
        keyboardType: TextInputType.number,
        style: TextStyle(color: widget.textColor),
        decoration: InputDecoration(
          labelText: 'Steps per day (1,000 - 100,000)',
          labelStyle: TextStyle(color: widget.mutedColor),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: widget.mutedColor)),
        ),
        ElevatedButton(
          onPressed: () {
            final parsed = int.tryParse(_ctrl.text.trim());
            if (parsed != null && parsed >= 1000 && parsed <= 100000) {
              Navigator.pop(context, parsed);
            }
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: widget.accentColor,
            foregroundColor: Colors.black,
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
