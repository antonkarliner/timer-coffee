import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pen strokes and a broken ring in the paper's original drawing coordinates.
class AntonNote extends CustomPainter {
  const AntonNote(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 400, size.height / 456);
    canvas.translate(198, 267);
    canvas.rotate(-.061);
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-168, -112, 336, 234),
        const Radius.circular(5),
      ),
    );
    _ring(canvas);
    canvas.translate(-137, 90);
    canvas.scale(.96);
    canvas.rotate(-.046);
    final ink = Paint()
      ..color = const Color(0xff91352b)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final pen = Path()
      ..moveTo(0, 3)
      ..cubicTo(9, 8, 35, -48, 42, -42)
      ..cubicTo(45, -38, 30, 1, 39, 0)
      ..cubicTo(44, 0, 50, -13, 51, -17)
      ..lineTo(45, -1)
      ..cubicTo(48, -6, 57, -19, 62, -17)
      ..cubicTo(66, -15, 54, 1, 62, -1)
      ..cubicTo(70, -3, 86, -33, 81, -34)
      ..cubicTo(77, -35, 63, 7, 74, -1)
      ..quadraticBezierTo(80, -4, 85, -13)
      ..cubicTo(81, -11, 78, 2, 85, -1)
      ..cubicTo(94, -4, 96, -22, 87, -16)
      ..cubicTo(86, -7, 98, -12, 101, -17)
      ..lineTo(95, -2)
      ..cubicTo(100, -10, 109, -20, 111, -16)
      ..cubicTo(114, -12, 101, 3, 118, -3)
      ..lineTo(131, -9)
      ..moveTo(4, -11)
      ..quadraticBezierTo(24, -13, 47, -14)
      ..moveTo(62, -20)
      ..quadraticBezierTo(80, -23, 95, -23)
      ..moveTo(15, 9)
      ..quadraticBezierTo(72, 3, 128, 5);
    final lines = pen.computeMetrics().toList();
    var left = lines.fold<double>(0, (sum, l) => sum + l.length) * progress;
    for (final l in lines) {
      if (left <= 0) break;
      ink.strokeWidth = l.contourIndex == 0 ? 2.3 : 1.55;
      canvas.drawPath(l.extractPath(0, left.clamp(0, l.length)), ink);
      left -= l.length;
    }
    canvas.restore();
  }

  void _ring(Canvas canvas) {
    canvas.save();
    canvas.translate(123, 89);
    final random = math.Random(143);
    const coffee = Color(0xff9d4916);
    final tint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var pass = 0; pass < 6; pass++) {
      final radius = 48.0 + pass;
      for (var i = 0; i < 144; i++) {
        final a = 2 * math.pi * i / 144;
        final strength = (.63 + .28 * math.sin(5 * a) + .19 * math.sin(8 * a))
            .clamp(0.0, 1.0);
        if (random.nextDouble() * .52 > strength) continue;
        final r = radius + random.nextDouble() * .9;
        tint
          ..strokeWidth = 1 + random.nextDouble() * 1.7
          ..color = coffee.withValues(
            alpha: strength * (pass == 5 ? .15 : .045),
          );
        canvas.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r),
          a,
          .047,
          false,
          tint,
        );
      }
    }
    tint.style = PaintingStyle.fill;
    for (final point in [
      const Offset(-61, -19),
      const Offset(-69, -10),
      const Offset(-57, -24),
      const Offset(-49, 31),
      const Offset(19, -55),
    ]) {
      tint.color = coffee.withValues(alpha: .21);
      canvas.drawCircle(point, .7 + 2 * random.nextDouble(), tint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(AntonNote old) => old.progress != progress;
}
