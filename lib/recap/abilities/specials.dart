part of 'stage.dart';

extension _Specials on _Stage {
  void special() {
    final trail = award.trail;
    switch (no) {
      case 109:
        // A wax impression needs to work without the device's emoji fonts.
        final k = Curves.easeOutBack.transform((t * 2 - .65).clamp(0, 1));
        if (k == 0) return;
        canvas.save();
        canvas.translate(212, 162);
        canvas.rotate(-.22);
        canvas.scale(k);
        circle(Offset.zero, 31, brass);
        circle(Offset.zero, 28, const Color(0xff9a302b));
        for (final side in [-1, 1]) {
          circle(Offset(side * 15, -3), 4, cream);
          circle(Offset(side * 6, -12), 4.7, cream);
          circle(Offset(side * 5, 9), 7, cream);
        }
        circle(const Offset(0, 5), 8, cream);
        canvas.restore();
      case 40 || 43:
        final doses = trail.take(3).toList();
        for (int i = 0; i < doses.length; i++) {
          final k = arrive(i, doses.length);
          if (k == 0) continue;
          final p = Offset(
            160 + (i - (doses.length - 1) / 2) * (no == 40 ? 92 : 128),
            179 + 20 * (1 - k),
          );
          if (no == 40) {
            box(p, 74 * k, 56 * k, Colors.black87, r: 7);
            box(p, 74 * k, 56 * k, metal, r: 7, stroke: 1);
            box(p - Offset(0, 8 * k), 64 * k, 31 * k, const Color(0xff3d464a));
            circle(p - Offset(0, 8 * k), 14 * k, cream);
            circle(p - Offset(0, 8 * k), 11 * k, const Color(0xff82472c));
            for (final side in [-1, 1]) {
              circle(p + Offset(side * 27 * k, 18 * k), 2.5 * k, metal, 1);
            }
          } else {
            cup(
              p - const Offset(0, 9),
              k * (1.0 + i * .6),
              i == 0 ? cream : metal,
            );
          }
          label(
            p + const Offset(0, 18),
            doseLabel(doses[i]),
            metal.withValues(alpha: k),
            width: 44,
          );
        }
      case 41:
        final methods = award.refs.skip(1).take(3).toList();
        for (int i = 0; i < methods.length; i++) {
          final k = arrive(i, methods.length);
          final p = Offset(80.0 + 80 * i, 184);
          line(
            const Offset(160, 143),
            Offset.lerp(const Offset(160, 143), p, k)!,
            metal,
          );
          circle(p, 21 * k, metal);
          cup(p, k, ink);
        }
      case 42 || 49 || 152:
        shelf();
      case 46:
        final slope = .4 * (1 - t) * math.cos(t * 10);
        canvas.save();
        canvas.translate(160, 176);
        canvas.rotate(slope);
        line(const Offset(-78, 0), const Offset(78, 0), cream, 2);
        for (final side in [-1, 1]) {
          cup(Offset(side * 63, -12), 1.1, side < 0 ? _coral : metal);
        }
        canvas.restore();
        final pivot = Path()
          ..moveTo(160, 176)
          ..lineTo(145, 201)
          ..lineTo(175, 201)
          ..close();
        canvas.drawPath(pivot, brush(metal));
        sparkle(const Offset(160, 163), 10 * arrive(1, 2), cream);
      case 25:
        for (int i = 0; i < trail.length; i++) {
          cup(
            Offset(38 + (i % 10) * 27, 165 + (i ~/ 10) * 29),
            arrive(i, trail.length) * .73,
            metal,
          );
        }
      case 126:
        for (final side in [-1, 1]) {
          final w = 92 * arrive(0, 1);
          final p = Offset(160 + side * w / 2, 179);
          box(p, w, 62, const Color(0xff942f18));
          box(p, w * .92, 55, cream);
          if (w > 75) {
            label(p, side < 0 ? '№ 1' : '№ ${trail.length}', ink, size: 15);
            for (final y in [-16, 16]) {
              line(
                p + Offset(-30, y.toDouble()),
                p + Offset(30, y.toDouble()),
                metal,
              );
            }
          }
        }
      case 113:
        final ranks = trail.take(3).toList();
        for (int i = 0; i < ranks.length; i++) {
          final k = arrive(ranks.length - 1 - i, ranks.length);
          final x = 160.0 + [0, -70, 70][i];
          final h = (56 - 12 * i) * k;
          box(Offset(x, 211 - h / 2), 66, h, [metal, cream, _coral][i]);
          if (k > .6) {
            label(Offset(x, 211 - h / 2), '× ${ranks[i]}', ink, size: 15);
          }
        }
      case 114 || 154:
        postmark();
      case 153:
        if (award.singleShift) {
          final k = arrive(0, 1);
          circle(const Offset(160, 179), 23 * k, metal);
          cup(const Offset(160, 179), 1.2 * k, ink);
          return;
        }
        line(const Offset(60, 179), Offset(60 + t * 200, 179), metal);
        for (int i = 0; i < 2; i++) {
          final p = Offset(60 + i * 200, 179);
          circle(p, 19 * arrive(i, 2), metal);
          cup(p, arrive(i, 2), ink);
        }
    }
  }

  void shelf() {
    final count = award.refs.length;
    final cols = no == 152 ? 12 : 5;
    final width = no == 152 ? 22.0 : 46.0;
    for (int row = 0; row < (count / cols).ceil(); row++) {
      final y = 176.0 + row * 34;
      box(Offset(160, y), width * cols + 6, 3, metal);
      for (int j = 0; j < cols && j + row * cols < count; j++) {
        final i = j + row * cols, k = arrive(i, count);
        final p = Offset(160 + (j - (cols - 1) / 2) * width, y - 15 * k);
        final color = no == 152 && i == 23
            ? metal
            : [_aqua, cream, _coral][i % 3];
        box(p, 17, 27 * k, color, r: 2);
        if (k > .6) {
          line(p + const Offset(-7, -9), p + const Offset(7, -9), ink, 1);
          if (no == 152 && i == 23) {
            sparkle(p, 7 * k, ink);
          } else {
            label(p, '${i + 1}', ink, size: 9);
          }
        }
      }
    }
    if (no == 152) {
      for (final side in [-1, 1]) {
        final width = 135 * (1 - arrive(0, 1));
        final p = Offset(160 + side * (135 - width / 2), 178);
        box(p, width, 72, ink);
        box(p, width, 72, metal, stroke: 1);
      }
    }
  }

  void postmark() {
    final k = covered ? 0.0 : Curves.easeIn.transform((t * 10).clamp(0, 1));
    final p = Offset(160, 179 + 94 * k);
    box(p, 132, 68, cream, r: 5);
    for (final side in [-1, 1]) {
      line(p + Offset(side * 64, -31), p + const Offset(0, 6), ink, 1);
      line(p + Offset(side * 64, 31), p + Offset(side * 18, -4), ink, 1);
    }
    circle(p, 11, const Color(0xffa43e2a));
    sparkle(p, 7, metal);
    if (covered) return;
    final impact = Curves.easeOutCubic.transform(((t - .095) * 7).clamp(0, 1));
    if (impact == 0) return;
    canvas.save();
    canvas.translate(160, 179);
    canvas.rotate(-.16);
    canvas.scale(1.6 - .6 * impact);
    final stamp = metal.withValues(alpha: impact);
    for (final side in [-1, 1]) {
      for (int i = -1; i <= 1; i++) {
        final path = Path()
          ..moveTo(side * 40, i * 10)
          ..relativeCubicTo(side * 24, 16, side * 46, -16, side * 74, 0);
        canvas.drawPath(path, brush(stamp, 2));
      }
    }
    circle(Offset.zero, 32, stamp, 2);
    circle(Offset.zero, 28, stamp, 1);
    label(Offset.zero, '${award.design.year}', stamp, size: 16);
    for (final y in [-17, 17]) {
      sparkle(Offset(0, y.toDouble()), 6, stamp);
    }
    canvas.restore();
  }
}
