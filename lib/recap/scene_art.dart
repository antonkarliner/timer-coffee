import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme/design_tokens.dart';
import 'anton_note.dart';
import 'globe.dart';
import 'kettle.dart';

const cream = Color(0xffffefcf),
    brass = Color(0xffffd681),
    night = Color(0xff102739),
    pine = Color(0xff0c3732);
const paperInk = Color(0xff163d39);

class SceneArt extends StatelessWidget {
  const SceneArt(
    this.scene, {
    super.key,
    this.sign = '',
    this.caption = '',
    this.country,
    this.turns = 0,
    this.stars = const [],
    this.progress = 1,
  });
  static const aspectRatio = 400 / 456;
  final String scene, sign, caption;
  final String? country;
  final int turns;
  final List<int> stars;
  final double progress;
  @override
  Widget build(BuildContext context) {
    final outside = scene == 'street' || scene == 'lights';
    final note = scene == 'note';
    final notice = note || scene == 'critic';
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final w = bounds.maxWidth, h = bounds.maxHeight;
          Widget text(
            String value,
            double x,
            double y,
            double width,
            double height, {
            Color color = brass,
            double size = 27,
            double tilt = 0,
          }) => Positioned(
            left: x * w,
            top: y * h,
            width: width * w,
            height: height * h,
            child: Transform.rotate(
              angle: tilt,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: width * 400,
                  child: Text(
                    value,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.title.copyWith(
                      fontFamily: 'serif',
                      fontSize: size,
                      fontStyle: FontStyle.italic,
                      height: 1.13,
                      color: color,
                    ),
                  ),
                ),
              ),
            ),
          );
          final background = scene == 'ticket' ? 'usual' : scene;
          return Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/recap26/$background.webp',
                excludeFromSemantics: true,
                gaplessPlayback: true,
              ),
              if (background == 'usual')
                CustomPaint(
                  painter: KettlePour(
                    MediaQuery.disableAnimationsOf(context) ||
                            MediaQuery.accessibleNavigationOf(context)
                        ? .47
                        : progress,
                    finished: scene == 'ticket',
                  ),
                ),
              if (outside) text(sign, .28, .345, .44, .085, size: 33),
              if (scene == 'lights' || scene == 'street')
                CustomPaint(
                  painter: Sky(stars, progress, snow: scene == 'street'),
                ),
              if (scene == 'world') ...[
                Positioned(
                  left: w * .134,
                  top: h * .075,
                  width: w * .732,
                  height: w * .732,
                  child: CoffeeGlobe(country: country, turns: turns),
                ),
                text(caption, .304, .75, .392, .07, size: 20),
              ],
              if (note)
                CustomPaint(
                  painter: AntonNote(
                    MediaQuery.disableAnimationsOf(context) ||
                            MediaQuery.accessibleNavigationOf(context)
                        ? 1
                        : ((progress - .15) / .76).clamp(0.0, 1.0),
                  ),
                ),
              if (notice)
                text(
                  caption,
                  note ? .17 : .256,
                  note ? .48 : .572,
                  note ? .65 : .49,
                  note ? .20 : .155,
                  color: paperInk,
                  size: note ? 20 : 18,
                  tilt: note ? -.061 : -.04,
                ),
              if (scene == 'cupboard') ...[
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: h * .106,
                  child: const ColoredBox(color: pine),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: h * .14,
                  child: const ColoredBox(color: pine),
                ),
                text(sign, .15, .02, .70, .07),
                text(caption, .10, .882, .80, .08, size: 20),
              ],
            ],
          );
        },
      ),
    );
  }
}

class Sky extends CustomPainter {
  Sky(this.days, this.progress, {this.snow = false, this.foil = false});
  final List<int> days;
  final double progress;
  final bool snow, foil;

  // Preserve the seeded height and order of each light while fitting the
  // entire sparkle inside the round medallion on both sides of the card.
  static Offset foilPoint(double u, double v) {
    final y = .04 + v * .247;
    final half = math.sqrt(.47 * .47 - (y - .5) * (y - .5));
    return Offset(.5 + (2 * u - 1) * half, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = cream;
    for (int j = 0; j < (snow ? 42 : days.length); j++) {
      final r = math.Random((snow ? j : days[j] * 773 + j) * 431 + 17);
      final u = r.nextDouble(), v = r.nextDouble();
      final point = foil
          ? foilPoint(u, v)
          : Offset(.04 + u * .92, .025 + v * .208);
      final x = point.dx * size.width;
      double y = point.dy * size.height;
      if (snow) y = (r.nextDouble() + progress * .33) % 1 * size.height * .92;
      if (!snow &&
          !foil &&
          x > size.width * .64 &&
          x < size.width * .87 &&
          y > size.height * .056) {
        y *= .24;
      }
      final t = snow
          ? 1.0
          : (progress * 1.35 - j * .35 / days.length).clamp(0.0, 1.0);
      final radius =
          (snow
              ? 1.0
              : days.length < 5
              ? 2.8
              : j % 10 == 0
              ? 1.8
              : 1.0) *
          t *
          size.width /
          340;
      brush.color = (snow ? cream : brass).withValues(alpha: snow ? .64 : .93);
      canvas.drawCircle(Offset(x, y), radius, brush);
      if (!snow && (j % 10 == 0 || days.length < 5)) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: radius * 1.3,
            height: radius * 6,
          ),
          brush,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: radius * 5,
            height: radius * 1.2,
          ),
          brush,
        );
      }
    }
  }

  @override
  bool shouldRepaint(Sky old) =>
      old.progress != progress ||
      old.days != days ||
      old.snow != snow ||
      old.foil != foil;
}
