import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The mouth of the spout is the pivot. The dripper in usual.webp is centred
/// on (188, 160) in the café's 400 × 456 coordinate system.
class KettlePour extends CustomPainter {
  const KettlePour(this.time, {required this.finished});
  final double time;
  final bool finished;

  static const _ink = Color(0xff102b34);
  static const _edge = Color(0xfff8c677);
  static const _water = Color(0xfffff5ce);
  static const _jade = Color(0xff73bdb1);
  static const _body = Color(0xff125257);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 400, size.height / 456);
    if (finished) {
      for (final dx in [-17, 0, 17]) {
        final x = 188.0 + dx;
        final rise = (dx == 0 ? 53 : 39) * (.65 + time * .35);
        canvas.drawPath(
          Path()
            ..moveTo(x, 148)
            ..relativeCubicTo(12, -rise * .42, -12, -rise * .6, 2, -rise),
          _line(_water, 2.5),
        );
      }
    } else {
      final lean =
          Curves.easeInOut.transform((time / .14).clamp(0, 1)) -
          Curves.easeInOut.transform(((time - .8) / .2).clamp(0, 1));
      final orbit = time * 3 * math.pi;
      final tip = Offset(
        191 + 7 * math.sin(orbit),
        80 + 25 * lean + 3 * math.cos(orbit),
      );
      _stream(canvas, tip);
      canvas.save();
      canvas.translate(tip.dx, tip.dy);
      canvas.rotate(-.23 - .24 * lean);
      _kettle(canvas);
      canvas.restore();
    }
    canvas.restore();
  }

  Paint _line(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  void _stream(Canvas canvas, Offset tip) {
    final head = ((time - .08) / .07).clamp(0.0, 1.0);
    final tail = ((time - .80) / .075).clamp(0.0, 1.0);
    final pool = Offset(tip.dx - 4, 160);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..quadraticBezierTo(pool.dx, tip.dy + 3, pool.dx, pool.dy);
    final curve = path.computeMetrics().first;
    if (head > tail) {
      final section = curve.extractPath(
        tail * curve.length,
        head * curve.length,
      );
      canvas.drawPath(section, _line(const Color(0x8879b5b3), 4.7));
      canvas.drawPath(section, _line(_water, 3.2));
    }
    if (head == 1 && tail < 1) {
      final bounce = math.sin(time * 48);
      canvas.drawOval(
        Rect.fromCenter(center: pool, width: 17 + 5 * bounce, height: 4),
        Paint()..color = _edge,
      );
      canvas.drawOval(
        Rect.fromCenter(center: pool, width: 7, height: 2),
        Paint()..color = _water,
      );
    }
    final drop = (time - .865) / .082;
    if (drop >= 0 && drop < 1) {
      canvas.drawCircle(
        Offset(pool.dx, tip.dy + (160 - tip.dy) * drop * drop),
        2.3,
        Paint()..color = _water,
      );
    }
  }

  void _kettle(Canvas c) {
    // All parts share a local transform, including the two handle mounts.
    final fill = Paint();
    final handle = Path()
      ..moveTo(147, 10)
      ..lineTo(174, 10)
      ..quadraticBezierTo(183, 10, 183, 19)
      ..lineTo(183, 42)
      ..quadraticBezierTo(183, 49, 175, 49)
      ..lineTo(154, 49);
    c.drawPath(handle, _line(_ink, 11));
    c.drawPath(handle, _line(_edge, 6));
    c.drawLine(const Offset(183, 18), const Offset(183, 42), _line(_ink, 15));
    c.drawLine(
      const Offset(181, 18),
      const Offset(181, 42),
      _line(const Color(0xffb8663b), 11),
    );
    c.drawLine(const Offset(179, 19), const Offset(179, 40), _line(_edge, 1.6));

    final spout = Path()
      ..moveTo(-3, -3)
      ..cubicTo(13, -18, 36, -14, 44, 12)
      ..cubicTo(51, 34, 58, 40, 87, 37)
      ..lineTo(85, 59)
      ..cubicTo(45, 58, 40, 39, 34, 15)
      ..cubicTo(29, -5, 17, -6, 3, 3)
      ..close();
    c.drawPath(spout, fill..color = _body);
    c.drawPath(
      Path()
        ..moveTo(5, -5)
        ..cubicTo(22, -15, 36, -5, 41, 14)
        ..cubicTo(47, 37, 55, 43, 73, 43),
      _line(_jade, 1.8),
    );
    c.drawLine(const Offset(-3, -3), const Offset(3, 3), _line(_edge, 4));
    c.drawLine(const Offset(-3, -2), const Offset(2, 3), _line(_ink, 2.4));

    final body = Path()
      ..moveTo(84, -1)
      ..lineTo(146, -1)
      ..cubicTo(154, 1, 160, 20, 167, 51)
      ..quadraticBezierTo(170, 65, 154, 66)
      ..lineTo(78, 66)
      ..quadraticBezierTo(61, 65, 65, 51)
      ..cubicTo(72, 21, 78, 4, 84, -1)
      ..close();
    c.drawPath(
      body,
      fill
        ..shader = const LinearGradient(
          colors: [Color(0xff1a6665), _body, Color(0xff0a3b43)],
        ).createShader(const Rect.fromLTWH(66, 0, 100, 66)),
    );
    fill.shader = null;
    c.drawPath(
      Path()
        ..moveTo(70, 54)
        ..quadraticBezierTo(115, 61, 163, 54),
      _line(_jade, 1.7),
    );
    c.drawPath(
      Path()
        ..moveTo(86, 6)
        ..quadraticBezierTo(80, 19, 77, 34),
      _line(_jade, 2.1),
    );
    c.drawPath(
      Path()
        ..moveTo(115, 13)
        ..quadraticBezierTo(116, 26, 126, 29)
        ..quadraticBezierTo(116, 30, 115, 44)
        ..quadraticBezierTo(114, 30, 104, 29)
        ..quadraticBezierTo(114, 26, 115, 13),
      fill..color = _edge,
    );
    c.drawLine(const Offset(115, -9), const Offset(115, -20), _line(_edge, 7));
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(103, -25, 24, 10),
        const Radius.circular(5),
      ),
      fill..color = const Color(0xffb8663b),
    );
    c.drawLine(const Offset(108, -22), const Offset(122, -22), _line(_edge, 2));
    c.drawPath(
      Path()
        ..moveTo(81, 0)
        ..quadraticBezierTo(90, -11, 115, -11)
        ..quadraticBezierTo(141, -11, 149, 0)
        ..close(),
      fill..color = _body,
    );
    c.drawLine(const Offset(81, 0), const Offset(149, 0), _line(_edge, 3.2));
  }

  @override
  bool shouldRepaint(KettlePour old) =>
      time != old.time || finished != old.finished;
}
