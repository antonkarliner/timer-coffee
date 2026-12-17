import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/country_names.dart';

typedef _Rings = Map<String, List<List<Offset>>>;

/// Orthographic projection of Natural Earth outlines. Clip each visible
/// coastline at the horizon rather than connecting it across the far side.
class CoffeeGlobe extends StatefulWidget {
  const CoffeeGlobe({super.key, required this.country, required this.turns});
  final String? country;
  final int turns;
  @override
  State<CoffeeGlobe> createState() => _CoffeeGlobeState();
}

class _CoffeeGlobeState extends State<CoffeeGlobe> {
  static final Future<_Rings> _world = rootBundle
      .loadString('assets/recap26/world.txt')
      .then((text) {
        final map = jsonDecode(text) as Map;
        return {
          for (final e in map.entries)
            e.key as String: [
              for (final ring in e.value as List)
                [
                  for (int i = 0; i < ring.length; i += 2)
                    Offset(
                      ring[i] * math.pi / 18000,
                      ring[i + 1] * math.pi / 18000,
                    ),
                ],
            ],
        };
      });
  @override
  Widget build(BuildContext context) => FutureBuilder<_Rings>(
    future: _world,
    builder: (context, state) {
      final world = state.data;
      final code = countryAlpha3(widget.country ?? '');
      var center = Offset(.20 + widget.turns * math.pi / 2, .42);
      final rings = world?[code];
      if (rings != null && rings.isNotEmpty) {
        final main = rings.reduce((a, b) => a.length > b.length ? a : b);
        center =
            main.fold(Offset.zero, (a, b) => a + b) / main.length.toDouble();
      }
      return TweenAnimationBuilder<Offset>(
        tween: Tween(begin: const Offset(-.64, .12), end: center),
        duration:
            MediaQuery.disableAnimationsOf(context) ||
                MediaQuery.accessibleNavigationOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 730),
        curve: Curves.easeInOut,
        builder: (_, p, child) =>
            CustomPaint(painter: _GlobePainter(world, p, code)),
      );
    },
  );
}

class _GlobePainter extends CustomPainter {
  _GlobePainter(this.world, this.center, this.code);
  final _Rings? world;
  final Offset center;
  final String? code;
  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.width / 2, o = size.center(Offset.zero);
    final bounds = Offset.zero & size;
    final paint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-.3, -.4),
        radius: .74,
        colors: [Color(0xff246878), Color(0xff092537)],
      ).createShader(bounds);
    canvas.drawCircle(o, radius, paint);
    canvas.save();
    canvas.clipPath(Path()..addOval(bounds));
    final cos = math.cos(center.dy), sin = math.sin(center.dy);
    paint.shader = null;
    world?.forEach((iso, rings) {
      final path = Path();
      for (final ring in rings) {
        var started = false, hidden = false;
        final coast = Path();
        for (final point in ring) {
          final angle = point.dx - center.dx,
              c = math.cos(point.dy),
              s = math.sin(point.dy),
              v = c * math.cos(angle);
          if (sin * s + cos * v <= 0) {
            started = false;
            hidden = true;
            continue;
          }
          final x = radius * (1 + c * math.sin(angle)),
              y = radius * (1 - cos * s + sin * v);
          if (started) {
            coast.lineTo(x, y);
          } else {
            coast.moveTo(x, y);
            started = true;
          }
        }
        if (!hidden) {
          path.addPath(coast, Offset.zero);
        } else {
          canvas.drawPath(
            coast,
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = const Color(0xff71b3a5),
          );
        }
      }
      canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.fill
          ..color = iso == code
              ? const Color(0xffffc260)
              : const Color(0xff408779),
      );
      canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = .5
          ..color = const Color(0xff143f44),
      );
    });
    canvas.restore();
    canvas.drawCircle(
      o,
      radius,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xffb4d8c6),
    );
  }

  @override
  bool shouldRepaint(_GlobePainter old) =>
      world != old.world || center != old.center || code != old.code;
}
