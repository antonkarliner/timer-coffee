part of 'stage.dart';

extension _Brewers on _Stage {
  /// Only the five doses are common to every brewer's original snapshot.
  /// The movement and symbols belong to the instrument, not to extra data.
  void brewer() {
    final doses = award.trail.take(5).toList();
    final peak = doses.fold<int>(1, math.max);
    if (no == 13 || no == 148 || no == 151) {
      final path = Path()
        ..moveTo(18, 172)
        ..cubicTo(98, 119, 166, 208, 302, 157);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * t),
        brush(no == 13 ? _aqua : metal, no == 13 ? 3 : 1.5),
      );
    }
    for (int i = 0; i < doses.length; i++) {
      final k = arrive(i, doses.length);
      if (k == 0) continue;
      final x = 44.0 + i * 58;
      final dose = doses[i], p = Offset(x, 170);
      final color = dose == peak ? metal : cream;
      label(
        Offset(x, 203),
        doseLabel(dose),
        color.withValues(alpha: k),
        width: 54,
      );
      if (dose <= 0) {
        circle(p, 8 * k, cream.withValues(alpha: .5), 1);
        continue;
      }
      final h = (9 + 21 * dose / peak) * k;
      switch (no) {
        case 14 || 144:
          // A spring-loaded piston rebounds. A plunger stays down.
          final drop = no == 14 ? math.sin(k * math.pi) : k;
          final piston = p + Offset(0, -6 + 16 * drop);
          box(p + const Offset(0, 4), 22 * k, 25 * k, color, stroke: 1.5);
          line(
            piston - const Offset(9, 0),
            piston + const Offset(9, 0),
            metal,
            3,
          );
          line(piston, piston - const Offset(0, 12), metal, 2);
          box(piston - const Offset(0, 13), 12 * k, 4, metal);
          if (no == 14) {
            for (int j = 0; j < 3; j++) {
              line(
                p + Offset(-6, 8.0 + j * 3),
                p + Offset(6, 5.0 + j * 3),
                _aqua,
                1,
              );
            }
          } else {
            circle(p + const Offset(0, -17), 3 * k, _aqua);
          }
        case 15 || 16 || 134 || 135:
          box(p + Offset(0, 15 - h / 2), 26, h, color);
          if (no == 15) {
            line(p + Offset(-17, 11 - h), p + Offset(17, 11 - h), _aqua, 2.5);
          }
          if (no == 16) {
            line(p + const Offset(-16, 1), p + const Offset(16, 1), _coral, 3);
          }
          if (no == 134) {
            box(p + Offset(0, 15 - h / 2), 20, math.max(0, h - 4), ink);
          }
          if (no == 135) {
            for (int j = -1; j <= 1; j++) {
              final q = p + Offset(8.0 * j, 8 - h);
              line(q, q - const Offset(0, 8), _aqua);
            }
          }
        case 24:
          final top = p - Offset(0, 15 * k);
          final bottom = p + Offset(0, 15 * k);
          for (final end in [top, bottom]) {
            final a = end - Offset(11 * k, 0), b = end + Offset(11 * k, 0);
            line(a, b, color, 3);
            line(a, p, color);
            line(b, p, color);
          }
          canvas.drawPath(
            Path()
              ..moveTo(x - 7 * k, bottom.dy - 2)
              ..lineTo(x, bottom.dy - 10 * k)
              ..lineTo(x + 7 * k, bottom.dy - 2)
              ..close(),
            brush(metal),
          );
        case 139:
          for (int j = -1; j <= 1; j++) {
            final q = p + Offset(j * 10.0, -16 + (j == 0 ? 8 : 13) * k);
            line(q, q + Offset(0, 6 * k), _aqua, 2);
          }
          canvas.drawOval(
            Rect.fromCenter(
              center: p + const Offset(0, 14),
              width: 35 * k,
              height: 7 * k,
            ),
            brush(color, 1.4),
          );
        case 19 || 23 || 133 || 138 || 140 || 145:
          canvas.save();
          canvas.translate(x, 170 + (no == 23 ? -1 : 1) * 12 * (1 - k));
          canvas.rotate((no == 138 ? math.pi : 1) * k);
          for (int r = 1; r <= 3; r++) {
            final rad = r * 5.5 * k;
            if (no == 19) {
              canvas.drawOval(
                Rect.fromCenter(
                  center: Offset.zero,
                  width: 2 * rad,
                  height: rad,
                ),
                brush(_aqua, 1.3),
              );
            } else {
              canvas.drawArc(
                Rect.fromCircle(center: Offset.zero, radius: rad),
                r * .8,
                _tau * (no == 133 ? .62 : .87),
                false,
                brush(color, 1.3),
              );
            }
          }
          circle(Offset.zero, 3.8 * k, no == 140 ? _coral : metal);
          if (no == 145) circle(Offset(16 * k, 0), 3 * k, cream);
          canvas.restore();
        case 137:
          final cell = Path()
            ..addPolygon([
              for (int j = 0; j < 6; j++)
                p + Offset.fromDirection(j * _tau / 6, 16 * k),
            ], true);
          canvas.drawPath(cell, brush(metal, 2));
          circle(p, 7 * k, const Color(0xffffb343));
          sparkle(p - const Offset(3, 3), 3 * k, cream);
        case 148:
          for (final side in [-1, 1]) {
            canvas.save();
            canvas.translate(x, 170);
            canvas.rotate(side * (.8 + .5 * math.sin(15 * t) * (1 - k)));
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(0, -10 * k),
                width: 10 * k,
                height: 20 * k,
              ),
              brush(color),
            );
            canvas.restore();
          }
          circle(p, 4 * k, _aqua);
        case 20 || 143 || 149 || 151:
          canvas.save();
          canvas.translate(x, 170);
          canvas.rotate(no == 151 ? (i.isEven ? -.6 : .6) : k);
          final petals = switch (no) {
            20 => 12,
            143 => 5,
            149 => 8,
            _ => 1,
          };
          for (int j = 0; j < petals; j++) {
            canvas.rotate(_tau / petals);
            final leaf = Rect.fromCenter(
              center: Offset(0, no == 151 ? 0 : 9 * k),
              width: (no == 151 ? 15 : 6) * k,
              height: (no == 151 ? 32 : 16) * k,
            );
            canvas.drawOval(leaf, brush(j.isEven ? color : _aqua));
          }
          if (no == 151) {
            line(Offset(0, -11 * k), Offset(0, 13 * k), ink);
          } else {
            circle(Offset.zero, 4 * k, ink);
          }
          canvas.restore();
        case 21 || 136 || 142 || 146:
          canvas.save();
          canvas.translate(x, 170);
          canvas.rotate(no == 142 ? 0 : k * math.pi / 4);
          box(Offset.zero, 23 * k, 23 * k, no == 146 ? _skies[i] : color);
          if (no == 136) {
            line(Offset(-10 * k, -10 * k), Offset(10 * k, 10 * k), ink);
          } else if (no == 21) {
            line(Offset(0, 7 * k), Offset(0, -7 * k), ink, 4);
            circle(Offset(0, 5 - 10 * k), 4 * k, ink);
          } else {
            sparkle(Offset.zero, 9 * k, ink);
          }
          canvas.restore();
        case 18 || 141 || 150:
          if (no == 141) {
            final beam = Path()
              ..moveTo(x, 144)
              ..lineTo(x - 16 * k, 183)
              ..lineTo(x + 16 * k, 183)
              ..close();
            canvas.drawPath(beam, brush(_aqua.withValues(alpha: .35)));
          }
          cup(p + Offset(0, 14 * (1 - k)), k * (no == 18 ? .8 : 1.1), color);
          if (no == 150) {
            line(p + const Offset(-5, -3), p + Offset(-13 * k, -17 * k), cream);
          }
        case 17:
          canvas.save();
          canvas.translate(x, 170);
          canvas.rotate(.6 * k);
          canvas.drawOval(
            Rect.fromCenter(center: Offset.zero, width: 19 * k, height: 30 * k),
            brush(color),
          );
          canvas.drawPath(
            Path()
              ..moveTo(0, -13 * k)
              ..cubicTo(-7, 1, 7, -1, 0, 13 * k),
            brush(ink, 2),
          );
          canvas.restore();
        default:
          final dy = 12 * (1 - k);
          if (no == 22) line(p - const Offset(21, -10), p, _coral);
          if (no == 147) {
            for (int j = 0; j < 8; j++) {
              circle(
                p + Offset.fromDirection(j * _tau / 8, 17 * k),
                k * 1.6,
                metal,
              );
            }
          }
          sparkle(p + Offset(0, dy), k * (no == 147 ? 10 : 15), color);
      }
    }
  }
}
