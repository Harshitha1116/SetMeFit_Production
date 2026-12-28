import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:setmefit/features/activity/models/activity_category.dart';
import 'package:setmefit/features/activity/providers/activity_providers.dart';
import '../state/workout_controller.dart';
import 'route_canvas.dart';

class WorkoutScreen extends ConsumerStatefulWidget {
  final String activityType; // walk_data / run_data / jog_data
  final bool isIndoor;

  const WorkoutScreen({
    super.key,
    required this.activityType,
    this.isIndoor = false,
  });

  @override
  ConsumerState<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends ConsumerState<WorkoutScreen> {
  final TextEditingController _indoorDistController = TextEditingController();
  Timer? _timer;
  Duration _activeElapsed = Duration.zero;
  bool _savedSuccessfully = false;

  bool get _isJog => widget.activityType == 'jog_data';
  String get _titleLabel => _isJog
      ? 'Jogging'
      : (widget.activityType == 'walk_data' ? 'Walking' : 'Running');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(workoutTrackingProvider.notifier).reset();
      ref.read(activeSessionControllerProvider.notifier).cancelSession();
    });
  }

  Future<void> _startSession() async {
    _timer?.cancel();
    _activeElapsed = Duration.zero;
    _savedSuccessfully = false;

    final trackingNotifier = ref.read(workoutTrackingProvider.notifier);
    final started = await trackingNotifier.start(isIndoor: widget.isIndoor);
    if (!started || !mounted) return;

    final sessionCtrl = ref.read(activeSessionControllerProvider.notifier);
    sessionCtrl.startSession(
      category: widget.activityType == 'walk_data'
          ? ActivityCategory.walking
          : ActivityCategory.runningJogging,
      source: widget.isIndoor
          ? ActivityTrackingSource.manual
          : ActivityTrackingSource.gps,
      subtype: _isJog
          ? 'Jogging'
          : (widget.activityType == 'walk_data' ? 'Walking' : 'Running'),
    );

    _startActiveTimer();
  }

  void _startActiveTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _activeElapsed += const Duration(seconds: 1);
      });
      final tracking = ref.read(workoutTrackingProvider);
      ref.read(activeSessionControllerProvider.notifier).updateMetrics(
            durationSeconds: _activeElapsed.inSeconds,
            distanceKm: tracking.distanceKm,
            caloriesKcal: _estimateCalories(_activeElapsed, tracking.distanceKm),
            metadata: {
              'pace': _formatPace(_activeElapsed, tracking.distanceKm),
              'indoor': widget.isIndoor,
            },
          );
    });
  }

  void _pauseSession() {
    _timer?.cancel();
    ref.read(workoutTrackingProvider.notifier).pause();
    ref.read(activeSessionControllerProvider.notifier).pauseSession();
  }

  void _resumeSession() {
    ref.read(workoutTrackingProvider.notifier).resume();
    ref.read(activeSessionControllerProvider.notifier).resumeSession();
    _startActiveTimer();
  }

  Future<void> _finishSession() async {
    _timer?.cancel();
    await ref.read(workoutTrackingProvider.notifier).finish();
    final tracking = ref.read(workoutTrackingProvider);
    ref.read(activeSessionControllerProvider.notifier).updateMetrics(
          durationSeconds: _activeElapsed.inSeconds,
          distanceKm: tracking.distanceKm,
          caloriesKcal: _estimateCalories(_activeElapsed, tracking.distanceKm),
          routePoints: tracking.points
              .map((p) => {
                    'x': p.x,
                    'y': p.y,
                    'time': p.time.toIso8601String(),
                  })
              .toList(),
          metadata: {
            'pace': _formatPace(_activeElapsed, tracking.distanceKm),
            'indoor': widget.isIndoor,
          },
        );
  }

  Future<void> _saveCompletedSession() async {
    final sessionState = ref.read(activeSessionControllerProvider);
    if (sessionState.isSaving || _savedSuccessfully) return;

    final ok = await ref
        .read(activeSessionControllerProvider.notifier)
        .completeAndSaveSession();

    if (!mounted) return;
    if (ok) {
      _savedSuccessfully = true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$_titleLabel workout saved!'),
          backgroundColor: const Color(0xFF00D69A),
        ),
      );
      Navigator.pop(context, true);
    } else {
      final err =
          ref.read(activeSessionControllerProvider).errorMessage ?? 'Save failed';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save workout: $err'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  int _estimateCalories(Duration elapsed, double distanceKm) {
    final mins = elapsed.inSeconds / 60.0;
    final rate = _isJog ? 8.0 : 10.0;
    return (mins * rate).round();
  }

  Future<void> _discardAndExit() async {
    _timer?.cancel();
    await ref.read(workoutTrackingProvider.notifier).reset();
    ref.read(activeSessionControllerProvider.notifier).cancelSession();
    if (mounted) {
      Navigator.pop(context, false);
    }
  }

  Future<void> _handleBackNavigation() async {
    final status = ref.read(workoutTrackingProvider).status;
    final isSessionActive = status == GpsTrackingStatus.acquiring ||
        status == GpsTrackingStatus.tracking ||
        status == GpsTrackingStatus.paused;

    if (!isSessionActive) {
      if (status != GpsTrackingStatus.completed) {
        await ref.read(workoutTrackingProvider.notifier).reset();
      }
      if (mounted) Navigator.pop(context, false);
      return;
    }

    final action = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('End Workout?'),
        content: const Text(
          'Your workout is still in progress. Would you like to continue, finish and save, or discard it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, 'continue'),
            child: const Text('Continue'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, 'discard'),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Discard'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dlgCtx, 'finish_save'),
            child: const Text('Finish & Save'),
          ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'continue') return;
    if (action == 'discard') {
      await _discardAndExit();
    } else if (action == 'finish_save') {
      await _finishSession();
      await _saveCompletedSession();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _indoorDistController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = ref.watch(workoutTrackingProvider);
    final sessionState = ref.watch(activeSessionControllerProvider);
    final distanceKm = tracking.distanceKm;
    final avgPace = _formatPace(_activeElapsed, distanceKm);
    final currentPace = tracking.currentPaceSecPerKm != null
        ? _formatPaceFromSecPerKm(tracking.currentPaceSecPerKm!)
        : '--:-- /km';
    final calories = _estimateCalories(_activeElapsed, distanceKm);

    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg = isDark ? const Color(0xFF080D18) : const Color(0xFFF6F8FA);
    final Color card = isDark ? const Color(0xFF151E30) : Colors.white;
    final Color text = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final Color accent = const Color(0xFF00D69A);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackNavigation();
      },
      child: Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        iconTheme: IconThemeData(color: text),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _titleLabel,
              style: TextStyle(color: text, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                widget.isIndoor ? 'INDOOR' : 'OUTDOOR GPS',
                style: TextStyle(
                  color: accent,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildGpsStatusBanner(tracking, card, text, muted, accent),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.2),
                  ),
                ),
                child: (widget.isIndoor || tracking.points.isEmpty)
                    ? (tracking.status == GpsTrackingStatus.completed
                        ? _buildCompletedSummaryCard(
                            distanceKm: distanceKm,
                            avgPace: avgPace,
                            calories: calories,
                            text: text,
                            muted: muted,
                            accent: accent,
                          )
                        : Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  widget.isIndoor
                                      ? Icons.directions_run_rounded
                                      : Icons.gps_fixed_rounded,
                                  color: accent,
                                  size: 44,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  _emptyCanvasMessage(tracking.status),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: muted, fontSize: 13.5),
                                ),
                                if (widget.isIndoor &&
                                    (tracking.status ==
                                            GpsTrackingStatus.tracking ||
                                        tracking.status ==
                                            GpsTrackingStatus.paused))
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        32, 14, 32, 0),
                                    child: TextField(
                                      controller: _indoorDistController,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      style: TextStyle(color: text),
                                      decoration: InputDecoration(
                                        labelText: 'Manual Distance (km)',
                                        labelStyle: TextStyle(color: muted),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                      ),
                                      onChanged: (v) {
                                        final parsed =
                                            double.tryParse(v.trim());
                                        if (parsed != null && parsed >= 0) {
                                          ref
                                              .read(workoutTrackingProvider
                                                  .notifier)
                                              .setManualDistanceKm(parsed);
                                        }
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ))
                    : (tracking.status == GpsTrackingStatus.completed
                        ? _buildCompletedSummaryCard(
                            distanceKm: distanceKm,
                            avgPace: avgPace,
                            calories: calories,
                            text: text,
                            muted: muted,
                            accent: accent,
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: CustomPaint(
                              painter: RouteCanvas(tracking.points),
                              child: const SizedBox.expand(),
                            ),
                          )),
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    alignment: WrapAlignment.spaceAround,
                    children: [
                      _statCol(_formatDuration(_activeElapsed), 'Duration', text, muted),
                      _statCol(distanceKm.toStringAsFixed(2), 'Distance (km)', text, muted),
                      _statCol(currentPace, 'Current Pace', text, muted),
                      _statCol(avgPace, 'Avg Pace', text, muted),
                      _statCol('$calories', 'kcal', text, muted),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildActionControls(
                    tracking.status,
                    sessionState.isSaving,
                    accent,
                    text,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildGpsStatusBanner(
    WorkoutTrackingState tracking,
    Color card,
    Color text,
    Color muted,
    Color accent,
  ) {
    final String label;
    final Color badgeColor;
    switch (tracking.status) {
      case GpsTrackingStatus.ready:
        label = widget.isIndoor ? 'Ready (Indoor)' : 'GPS Ready';
        badgeColor = muted;
        break;
      case GpsTrackingStatus.acquiring:
        label = 'Acquiring GPS signal...';
        badgeColor = Colors.amber;
        break;
      case GpsTrackingStatus.tracking:
        label = widget.isIndoor
            ? 'In Progress · Indoor'
            : 'In Progress · GPS Active${tracking.lastAccuracyMeters != null ? ' (±${tracking.lastAccuracyMeters!.round()}m)' : ''}';
        badgeColor = accent;
        break;
      case GpsTrackingStatus.paused:
        label = 'Paused (Timer & Distance Frozen)';
        badgeColor = Colors.orangeAccent;
        break;
      case GpsTrackingStatus.completed:
        label = 'Workout Summary — Ready to Save';
        badgeColor = accent;
        break;
      case GpsTrackingStatus.error:
        label = tracking.errorMessage ?? 'GPS Unavailable';
        badgeColor = Colors.redAccent;
        break;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          if (tracking.status == GpsTrackingStatus.acquiring)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: badgeColor,
              ),
            )
          else
            Icon(
              tracking.status == GpsTrackingStatus.error
                  ? Icons.error_outline_rounded
                  : Icons.gps_fixed_rounded,
              color: badgeColor,
              size: 16,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: text,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionControls(
    GpsTrackingStatus status,
    bool isSaving,
    Color accent,
    Color text,
  ) {
    if (status == GpsTrackingStatus.ready || status == GpsTrackingStatus.error) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton(
          onPressed: _startSession,
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          child: const Text(
            'START',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
        ),
      );
    }

    if (status == GpsTrackingStatus.completed) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton(
          onPressed: isSaving ? null : _saveCompletedSession,
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          child: isSaving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.black,
                  ),
                )
              : const Text(
                  'SAVE',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
        ),
      );
    }

    final bool isPaused = status == GpsTrackingStatus.paused;
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: isPaused ? _resumeSession : _pauseSession,
              style: ElevatedButton.styleFrom(
                backgroundColor: isPaused ? accent : Colors.orangeAccent,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: Text(
                isPaused ? 'RESUME' : 'PAUSE',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _finishSession,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: const Text(
                'FINISH',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _statCol(String val, String label, Color text, Color muted) {
    return Column(
      children: [
        Text(
          val,
          style: TextStyle(
            color: text,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(color: muted, fontSize: 11)),
      ],
    );
  }

  String _emptyCanvasMessage(GpsTrackingStatus status) {
    switch (status) {
      case GpsTrackingStatus.ready:
        return widget.isIndoor
            ? 'Tap START to begin your indoor session'
            : 'Tap START to acquire GPS and draw your route';
      case GpsTrackingStatus.acquiring:
        return 'Waiting for accurate GPS fix...';
      case GpsTrackingStatus.tracking:
      case GpsTrackingStatus.paused:
        return widget.isIndoor
            ? 'Indoor tracking active — enter distance below if known'
            : 'Move outdoors to record your GPS route';
      case GpsTrackingStatus.completed:
        return 'Session complete! Review stats below and tap SAVE.';
      case GpsTrackingStatus.error:
        return 'GPS unavailable. Check location settings and tap START to retry.';
    }
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  Widget _buildCompletedSummaryCard({
    required double distanceKm,
    required String avgPace,
    required int calories,
    required Color text,
    required Color muted,
    required Color accent,
  }) {
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_rounded, color: accent, size: 46),
          const SizedBox(height: 10),
          Text(
            '$_titleLabel Summary',
            style: TextStyle(
              color: text,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Date: $dateStr · ${widget.isIndoor ? 'Indoor' : 'Outdoor GPS'}',
            style: TextStyle(color: muted, fontSize: 12.5),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 20,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              _statCol('${distanceKm.toStringAsFixed(2)} km', 'Total Distance', text, muted),
              _statCol(_formatDuration(_activeElapsed), 'Total Duration', text, muted),
              _statCol('$calories kcal', 'Calories', text, muted),
              _statCol(avgPace, 'Avg Pace', text, muted),
            ],
          ),
        ],
      ),
    );
  }

  String _formatPace(Duration time, double km) {
    if (km <= 0 || time.inSeconds <= 0) return '--:-- /km';
    return _formatPaceFromSecPerKm(time.inSeconds / km);
  }

  String _formatPaceFromSecPerKm(double secPerKm) {
    if (secPerKm <= 0 || secPerKm.isNaN || secPerKm.isInfinite) {
      return '--:-- /km';
    }
    final paceMins = (secPerKm ~/ 60).toString().padLeft(2, '0');
    final paceSecs = (secPerKm % 60).toStringAsFixed(0).padLeft(2, '0');
    return '$paceMins:$paceSecs /km';
  }
}
