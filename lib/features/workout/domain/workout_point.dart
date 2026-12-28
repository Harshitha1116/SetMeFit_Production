class WorkoutPoint {
  final double x;
  final double y;
  final DateTime time;
  final bool isBreak;

  WorkoutPoint({
    required this.x,
    required this.y,
    required this.time,
    this.isBreak = false,
  });
}
