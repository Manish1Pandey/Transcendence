import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The Transcendence mark: rings and a sweep, drawn (no image asset).
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(size: Size.square(size), painter: _Mark(color)));
}

class _Mark extends CustomPainter {
  _Mark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = color.withValues(alpha: 0.9);
    canvas.drawCircle(c, r, ring);
    canvas.drawCircle(c, r * 0.62, ring..color = color.withValues(alpha: 0.55));
    final sweep = Paint()
      ..shader = SweepGradient(startAngle: -math.pi / 2 - 1.1, endAngle: -math.pi / 2, colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.55)]).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, sweep);
    canvas.drawLine(c, c + Offset(0, -r), Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round);
    canvas.drawCircle(c + Offset(r * 0.38, -r * 0.30), 2.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Mark old) => old.color != color;
}
