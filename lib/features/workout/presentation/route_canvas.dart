import 'package:flutter/material.dart';
import '../domain/workout_point.dart';

class RouteCanvas extends CustomPainter {
  final List<WorkoutPoint> points;

  RouteCanvas(this.points);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final paint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    final path = Path();

    final center = Offset(size.width / 2, size.height / 2);
    path.moveTo(center.dx + points.first.x, center.dy - points.first.y);

    for (int i = 1; i < points.length; i++) {
      final p = points[i];
      if (p.isBreak) {
        path.moveTo(center.dx + p.x, center.dy - p.y);
      } else {
        path.lineTo(center.dx + p.x, center.dy - p.y);
      }
    }

    canvas.drawPath(path, paint);

    // Start marker
    canvas.drawCircle(
      Offset(center.dx + points.first.x, center.dy - points.first.y),
      6,
      Paint()..color = Colors.green,
    );

    // Current location indicator
    final last = points.last;
    final currentOffset = Offset(center.dx + last.x, center.dy - last.y);
    canvas.drawCircle(
      currentOffset,
      11,
      Paint()..color = Colors.greenAccent.withValues(alpha: 0.28),
    );
    canvas.drawCircle(
      currentOffset,
      6,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      currentOffset,
      4,
      Paint()..color = Colors.greenAccent,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
