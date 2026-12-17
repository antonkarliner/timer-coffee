import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/design_tokens.dart';
import '../diary.dart';
import '../earn.dart';
import '../scene_art.dart';

part 'brewers.dart';
part 'rhythm.dart';
part 'specials.dart';

String doseLabel(int dose) => dose > 0 ? '${grams(dose / 10)} g' : '—';

/// A small, fixed-coordinate theatre inside the sheet. All the figures shown
/// here also have screen-reader labels and reflow at larger text sizes.
class AbilityStage extends StatelessWidget {
  const AbilityStage(this.award, {super.key, this.covered = false});
  final Award award;
  final bool covered;

  @override
  Widget build(BuildContext context) {
    final d = award.design;
    final ring =
        d.no <= 12 || const {109, 110, 111, 121, 122, 123}.contains(d.no);
    final radius = d.no == 110
        ? 102.0
        : ring
        ? 72.0
        : 61.0;
    final center = Offset(160, ring ? 113 : 75);
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context) ||
        covered;
    final ink = Color(d.ink), foil = Color(d.foil);
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 384),
        child: AspectRatio(
          aspectRatio: 320 / 226,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.large),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: .9,
                  colors: [
                    Color.lerp(ink, foil, .23)!,
                    ink,
                    Color.lerp(ink, Colors.black, .36)!,
                  ],
                ),
              ),
              child: FittedBox(
                child: SizedBox(
                  width: 320,
                  height: 226,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: still ? 1 : 0, end: 1),
                    duration: still
                        ? Duration.zero
                        : Duration(milliseconds: d.gold ? 2150 : 1650),
                    child: ClipOval(
                      child: Image.asset(
                        d.art,
                        fit: BoxFit.cover,
                        cacheWidth: 512,
                      ),
                    ),
                    builder: (_, t, art) => Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fromRect(
                          rect: Rect.fromCircle(center: center, radius: radius),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              art!,
                              if (d.no == 110)
                                ClipOval(
                                  child: CustomPaint(
                                    painter: Sky(award.trail, t, foil: true),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        CustomPaint(
                          painter: _Stage(award, t, center, radius, covered),
                        ),
                        if (d.method != null)
                          Positioned(
                            left: 192,
                            top: 98,
                            width: 42,
                            height: 42,
                            child: Transform.scale(
                              scale: Curves.easeOutBack.transform(
                                (t * 3).clamp(0, 1),
                              ),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/recap26/mark-${d.number}.webp',
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _tau = math.pi * 2;
const _aqua = Color(0xff83e7d6);
const _coral = Color(0xffff9875);

class _Stage extends CustomPainter {
  _Stage(this.award, this.t, this.center, this.radius, this.covered);
  final Award award;
  final double t, radius;
  final Offset center;
  final bool covered;
  int get no => award.no;
  Color get metal => Color(award.design.foil);
  Color get ink => Color(award.design.ink);
  final _brush = Paint();
  late Canvas canvas;

  @override
  void paint(Canvas canvas, Size size) {
    this.canvas = canvas;
    circle(center, radius + 2, metal, 1.3);
    circle(center, radius + 5, metal.withValues(alpha: .42), .7);
    if (award.design.method != null) {
      brewer();
    } else if (no <= 12 || {111, 121, 122, 123}.contains(no)) {
      rhythm();
    } else {
      special();
    }
  }

  double arrive(int i, int count) => Curves.easeOutCubic.transform(
    (t * 2.7 - 1.7 * i / math.max(1, count - 1)).clamp(0, 1),
  );

  Paint brush(Color color, [double stroke = 0]) => _brush
    ..color = color
    ..style = stroke == 0 ? PaintingStyle.fill : PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = stroke;

  void circle(Offset p, double radius, Color color, [double width = 0]) =>
      canvas.drawCircle(p, radius, brush(color, width));
  void line(Offset a, Offset b, Color color, [double width = 1.5]) =>
      canvas.drawLine(a, b, brush(color, width));
  void box(
    Offset center,
    double w,
    double h,
    Color color, {
    double r = 3,
    double stroke = 0,
  }) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: w, height: h),
      Radius.circular(r),
    ),
    brush(color, stroke),
  );
  void sparkle(Offset p, double r, Color color) {
    final star = Path();
    for (int j = 0; j < 8; j++) {
      final pt = p + Offset.fromDirection(j * _tau / 8, j.isEven ? r : r * .3);
      if (j == 0) {
        star.moveTo(pt.dx, pt.dy);
      } else {
        star.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(star..close(), brush(color));
  }

  void cup(Offset p, double k, Color color) {
    circle(p + Offset(10 * k, -k), 4 * k, color, 2 * k);
    box(p, 20 * k, 14 * k, color, r: 5 * k);
    box(p - Offset(0, 4 * k), 16 * k, 3 * k, ink);
    box(p + Offset(0, 10 * k), 27 * k, 2 * k, color);
  }

  void label(
    Offset p,
    String value,
    Color color, {
    double size = 12,
    double width = 60,
  }) {
    final text = TextPainter(
      text: TextSpan(
        text: value,
        style: AppTextStyles.badge.copyWith(
          fontFamily: 'Inter',
          color: color,
          fontSize: size,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.scale(math.min(1.0, width / text.width));
    text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
    canvas.restore();
    text.dispose();
  }

  @override
  bool shouldRepaint(_Stage old) =>
      award != old.award || t != old.t || covered != old.covered;
}
