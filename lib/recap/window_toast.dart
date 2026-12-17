import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'scene_art.dart';

/// The café illustration uses a 400 × 456 canvas. Keep the two scenes on
/// the same camera, and use the story clock for the toast and its sound.
class WindowToast extends StatefulWidget {
  const WindowToast({
    super.key,
    required this.progress,
    required this.raised,
    required this.onClink,
  });

  final Animation<double> progress;
  final bool raised;
  final VoidCallback onClink;

  @override
  State<WindowToast> createState() => _WindowToastState();
}

class _WindowToastState extends State<WindowToast> {
  bool played = false;

  @override
  void initState() {
    super.initState();
    widget.progress.addListener(_listen);
    // Reduced motion starts on the last frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _listen();
    });
  }

  void _listen() {
    // The recording has about 50 ms of room tone before the impact.
    if (!played && widget.raised && widget.progress.value >= .26) {
      played = true;
      widget.onClink();
    }
  }

  @override
  void didUpdateWidget(WindowToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress != oldWidget.progress) {
      oldWidget.progress.removeListener(_listen);
      widget.progress.addListener(_listen);
    }
  }

  @override
  void dispose() {
    widget.progress.removeListener(_listen);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context)) {
      return SceneArt(widget.raised ? 'raised' : 'toast');
    }
    return AspectRatio(
      aspectRatio: SceneArt.aspectRatio,
      child: FittedBox(
        child: SizedBox(
          width: 400,
          height: 456,
          child: AnimatedBuilder(
            animation: widget.progress,
            builder: (_, _) =>
                _street(widget.raised ? widget.progress.value : 0),
          ),
        ),
      ),
    );
  }

  Widget _street(double t) {
    final lift = Curves.easeInOut.transform((t / .30).clamp(0, 1));
    final hop = Curves.easeInOut.transform((t / .17).clamp(0, 1));
    final red = Offset(150 - 11 * lift, 286 - 55 * lift);
    final ivory = Offset(470 - 209 * lift, 231);
    Widget layer(String name, Rect rect) => Positioned(
      left: rect.left,
      top: 20 + rect.top * 1.15,
      width: rect.width,
      height: rect.height * 1.15,
      child: Image.asset(
        'assets/recap26/toast-$name.webp',
        excludeFromSemantics: true,
        fit: BoxFit.fill,
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/recap26/toast-street.webp',
          excludeFromSemantics: true,
        ),
        CustomPaint(painter: _Windows(t)),
        if (hop < 1)
          layer(
            'cat',
            Rect.fromLTWH(
              282 + hop * 120,
              217 - 8 * math.sin(hop * math.pi),
              82,
              80,
            ),
          ),
        layer('red', Rect.fromLTWH(red.dx - 104, red.dy - 104, 170, 110)),
        layer('ivory', Rect.fromLTWH(ivory.dx - 66, ivory.dy - 104, 170, 110)),
        CustomPaint(painter: _Cheers(t, red, ivory)),
      ],
    );
  }
}

class _Windows extends CustomPainter {
  const _Windows(this.time);
  final double time;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(0, 20);
    canvas.scale(1, 1.15);
    final light = Paint();
    final frame = Paint()..strokeWidth = 1.3;
    // Seven façades from the original drawing. Leave the existing lit
    // windows alone and let each remaining kitchen answer in turn.
    for (int j = 0; j < 7; j++) {
      for (int row = 0; row < 3; row++) {
        for (int col = 0; col < 3; col++) {
          if ((col + j * row) % 3 == 1) continue;
          final start = .26 + j * .09 + (2 - row) * .026 + col * .013;
          if (time <= start) continue;
          final t = Curves.easeOut.transform(
            ((time - start) / .12).clamp(0, 1),
          );
          final x = -22.0 + 69 * j + 19 * col;
          final y = 125.0 + (j * 17) % 47 + 27 * row;
          light.color = const Color(0xffffca6c).withValues(alpha: t);
          frame.color = const Color(0xff0e192c).withValues(alpha: t);
          canvas.drawRect(Rect.fromLTWH(x, y, 13, 19), light);
          canvas.drawLine(Offset(x + 6, y), Offset(x + 6, y + 19), frame);
          canvas.drawLine(Offset(x, y + 8), Offset(x + 13, y + 8), frame);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Windows old) => time != old.time;
}

class _Cheers extends CustomPainter {
  const _Cheers(this.time, this.red, this.ivory);
  final double time;
  final Offset red, ivory;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(0, 20);
    canvas.scale(1, 1.15);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = cream;
    for (final cup in [red, ivory]) {
      for (var i = 0; i < 3; i++) {
        final x = cup.dx - 10 + 10 * i, y = cup.dy - 110;
        final rise = (i == 1 ? 52 : 34) + 6 * math.sin(5 * time + i);
        canvas.drawPath(
          Path()
            ..moveTo(x, y)
            ..relativeCubicTo(13, -15, -12, -19, 3, -rise),
          stroke,
        );
      }
    }
    if (time <= .30) return;
    final spread = Curves.easeOut.transform(((time - .30) / .46).clamp(0, 1));
    final brush = Paint();
    final spark = Path()
      ..moveTo(0, -1)
      ..quadraticBezierTo(.1, -.1, .7, 0)
      ..quadraticBezierTo(.1, .1, 0, 1)
      ..quadraticBezierTo(-.1, .1, -.7, 0)
      ..quadraticBezierTo(-.1, -.1, 0, -1);
    for (int i = 0; i < 13; i++) {
      final a = 2 * math.pi * i / 13;
      final r =
          (7 + 4 * math.sin(i)) *
          spread *
          (1 + .5 * math.sin(math.pi * spread));
      canvas.save();
      canvas.translate(
        200 + math.cos(a) * (48 + i * 8) * spread,
        112 + math.sin(a) * (41 + i * 5) * spread,
      );
      canvas.scale(r);
      canvas.drawPath(spark, brush..color = i.isEven ? brass : cream);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Cheers old) => time != old.time;
}
