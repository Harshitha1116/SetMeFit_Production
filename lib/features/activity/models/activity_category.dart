/// Canonical activity categories for Phase 1 of the SetMeFit Activity
/// Tracking Architecture. Pure domain enums — no Flutter UI imports.
enum ActivityCategory {
  walking('walking', 'Walking', 'Track your steps and distance'),
  runningJogging('running_jogging', 'Running & Jogging', 'Go further, faster'),
  cycling('cycling', 'Cycling', 'Ride and explore'),
  workoutGym('workout_gym', 'Workout & Gym', 'Build strength'),
  yogaFlexibility(
    'yoga_flexibility',
    'Yoga & Flexibility',
    'Stretch and relax',
  ),
  sportsOther('sports_other', 'Sports & Other', 'Play your favourite sports');

  final String key;
  final String displayName;
  final String subtitle;

  const ActivityCategory(this.key, this.displayName, this.subtitle);

  static ActivityCategory fromKey(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final value in ActivityCategory.values) {
      if (value.key == normalized) return value;
    }
    return ActivityCategory.sportsOther;
  }
}

/// Lifecycle state of an activity tracking session.
enum ActivitySessionStatus {
  idle('idle'),
  active('active'),
  paused('paused'),
  completed('completed'),
  cancelled('cancelled');

  final String key;
  const ActivitySessionStatus(this.key);

  static ActivitySessionStatus fromKey(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final value in ActivitySessionStatus.values) {
      if (value.key == normalized) return value;
    }
    return ActivitySessionStatus.idle;
  }
}

/// Origin of recorded activity metrics.
enum ActivityTrackingSource {
  manual('manual'),
  gps('gps'),
  healthConnect('health_connect');

  final String key;
  const ActivityTrackingSource(this.key);

  static ActivityTrackingSource fromKey(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final value in ActivityTrackingSource.values) {
      if (value.key == normalized) return value;
    }
    return ActivityTrackingSource.manual;
  }
}
