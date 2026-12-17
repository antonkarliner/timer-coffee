part of 'stage.dart';

const _skies = [
  Color(0xffbaaaff),
  Color(0xfffbc477),
  Color(0xfffff7a1),
  Color(0xfff6bc6c),
  Color(0xffff836f),
  Color(0xff82cfed),
];

extension _Rhythm on _Stage {
  void rhythm() {
    // The pendulum stores the starting minute, not a series of dates.
    final count = switch (no) {
      7 => 2,
      11 => 15,
      111 => 1,
      _ => award.trail.length,
    };
    if (no == 121 || no == 10) {
      circle(center, 92, metal.withValues(alpha: .5), 1);
    }
    for (int i = 0; i < count; i++) {
      final k = arrive(i, count);
      if (k == 0 && no != 7) continue;
      final angle = (i / count - .25) * _tau;
      Offset polar(double r) => center + Offset.fromDirection(angle, r);
      final p = polar(92);
      switch (no) {
        case 1 || 111:
          final sun = p + Offset(0, 6 * (1 - k));
          circle(sun, 6 * k, metal);
          line(p + const Offset(-9, 6), p + const Offset(9, 6), cream);
          for (int ray = 0; ray < 5; ray++) {
            final dir = Offset.fromDirection(-math.pi * ray / 4, k);
            line(sun + dir * 8, sun + dir * 10, metal);
          }
        case 2:
          circle(p, 9 * k, metal);
          circle(p + Offset(4 * k, -3 * k), 7.8 * k, ink);
          sparkle(p + const Offset(6, -6), 3 * k, cream);
        case 3:
          canvas.save();
          canvas.translate(p.dx, p.dy);
          canvas.rotate(math.sin(t * 16) * (1 - k));
          box(Offset.zero, 12 * k, 13 * k, metal, r: 6);
          box(Offset(0, 5 * k), 17 * k, 3 * k, metal);
          circle(Offset(0, 9 * k), 2 * k, cream);
          canvas.restore();
        case 4:
          line(p, p + Offset(12 * k, 8 * k), Colors.black45, 5);
          circle(p, 8 * k, metal);
        case 5:
          cup(p + Offset(0, (1 - k) * 10), k, metal);
        case 6:
          // Sunday’s porcelain seen from above as each cup fills.
          circle(p, 11 * k, metal);
          circle(p, 8 * k, ink);
          circle(p, 6 * k * k, const Color(0xffa45d31));
          circle(p + Offset(12 * k, 0), 2.7 * k, metal, 1.6);
          sparkle(p + Offset(-5 * k, -5 * k), 4 * k, cream);
        case 7:
          // Draw the two halves of the curtains. Only the difference between
          // weekday and weekend medians is stored.
          final side = i == 0 ? -1.0 : 1.0;
          for (int j = 0; j < 6; j++) {
            final x = 160 + side * (13 + j * 25 - k * (j * 17 - 82));
            box(
              Offset(x, 113),
              27 - k * 18,
              226,
              j.isEven ? ink : Color.lerp(ink, metal, .12)!,
            );
          }
          circle(Offset(160 + side * (13 + k * 82), 113), 4, metal);
        case 8:
          circle(p - Offset(6 * k, 3 * k), 6 * k, metal);
          circle(p + Offset(6 * k, 3 * k), 6 * k, _coral);
        case 9:
          final weekend =
              DateTime(award.at.year, 1, 1 + award.trail[i]).weekday >= 6;
          final r = math.min(8.0, 230 / count) * k;
          if (weekend) {
            sparkle(p, r, metal);
          } else {
            circle(p, r * .68, _coral);
          }
        case 10:
          box(p, 11 * k, 14 * k, metal);
          box(p - Offset(0, k * 2), 8 * k, 5 * k, ink);
          for (final side in [-3, 3]) {
            circle(p + Offset(side * k, 4 * k), k, ink);
          }
        case 11:
          final end =
              p +
              Offset.fromDirection(
                math.pi / 2 + math.sin(t * 19 + i * .25) * (1 - t),
                9 * k,
              );
          line(p - const Offset(0, 7), end, metal);
          circle(end, 4 * k, metal);
        case 12:
          final slot = award.trail[i] % 6;
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: 92),
            (slot / 6 - .25) * _tau + .035,
            (_tau / 6 - .07) * k,
            false,
            brush(_skies[slot], 5),
          );
        case 121:
          circle(p, 5 * k, metal.withValues(alpha: .24));
          circle(p, 2.7 * k, metal);
        case 122:
          line(
            polar(81),
            polar(81 + k * (i % 5 == 0 ? 27 : 16)),
            metal,
            i % 5 == 0 ? 2.7 : 1.3,
          );
        case 123:
          // Three rings keep the 250 lights distinct even on narrow screens.
          final ring = i % 3, j = i ~/ 3, length = (count + 2 - ring) ~/ 3;
          final light =
              center +
              Offset.fromDirection((j / length - .25) * _tau, 83 + ring * 10);
          sparkle(light, 3.8 * k, i % 5 == 0 ? cream : metal);
      }
    }
  }
}
