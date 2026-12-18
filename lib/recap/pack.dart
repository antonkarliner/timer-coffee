import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/haptics_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'fig_letter.dart';
import 'scene_art.dart';
import 'sound.dart';

/// The same seam, gesture and accessible alternative open packs and letters.
class Pack extends StatefulWidget {
  const Pack(
    this.year, {
    super.key,
    required this.onOpen,
    this.onKeep,
    this.keepLabel,
  }) : letter = false,
       gold = false;

  const Pack.letter({super.key, required this.onOpen, this.gold = false})
    : year = 2026,
      letter = true,
      onKeep = null,
      keepLabel = null;

  final int year;
  final bool letter, gold;
  final Future<void> Function() onOpen;
  final VoidCallback? onKeep;
  final String? keepLabel;
  @override
  State<Pack> createState() => _PackState();
}

class _PackState extends State<Pack> with SingleTickerProviderStateMixin {
  late final strip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );
  bool busy = false;
  bool get archive => widget.year != 2026;
  bool get reduced =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);
  @override
  void dispose() {
    strip.dispose();
    super.dispose();
  }

  Future<void> tear() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      AppHaptics.tap();
      context.read<RecapSound?>()?.play(
        widget.letter ? RecapCue.letter : RecapCue.wrapper(widget.year),
      );
      if (!reduced) await strip.forward().orCancel;
      if (mounted) await widget.onOpen();
    } on TickerCanceled {
      return;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.wbSaveError)),
        );
      }
    } finally {
      // Keep the seam torn while a completed sheet slides out.
      if (mounted && ModalRoute.of(context)?.isActive != false) {
        strip.reset();
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final year = widget.year;
    final name = switch (year) {
      2024 => 'Grand Prix',
      2025 => 'Air Mail',
      _ => 'Wild Brews',
    };
    return Column(
      children: [
        GestureDetector(
          onTap: tear,
          onHorizontalDragUpdate: (e) {
            if (!busy && !reduced) {
              strip.value = (strip.value + e.delta.dx.abs() / 340).clamp(
                0,
                .64,
              );
            }
          },
          onHorizontalDragCancel: () {
            if (!busy) strip.reverse();
          },
          onHorizontalDragEnd: (e) {
            if (busy) return;
            if (reduced ||
                strip.value > .20 ||
                (e.primaryVelocity ?? 0).abs() > 100) {
              tear();
            } else {
              strip.reverse();
            }
          },
          child: SizedBox(
            width: widget.letter
                ? 338
                : archive
                ? 232
                : 390,
            child: AspectRatio(
              aspectRatio: widget.letter
                  ? 1.8
                  : archive
                  ? 214 / 318
                  : 400 / 456,
              child: AnimatedBuilder(
                animation: strip,
                child: widget.letter
                    ? SealedLetter(gold: widget.gold)
                    : archive
                    ? Image.asset('assets/recap26/pack-$year.webp')
                    : const SceneArt('sealed'),
                builder: (_, art) {
                  final t = strip.value;
                  if (t == 0) return art!;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      FractionalTranslation(
                        translation: Offset(0, .19 * t * t),
                        child: Opacity(
                          opacity: 1 - .65 * t * t,
                          child: ClipPath(
                            clipper: _Seam(archive, false),
                            child: art,
                          ),
                        ),
                      ),
                      FractionalTranslation(
                        translation: Offset(.19 * t, -.28 * t),
                        child: Transform.rotate(
                          angle: -.3 * t,
                          alignment: Alignment.topLeft,
                          child: Opacity(
                            opacity: 1 - t * t,
                            child: ClipPath(
                              clipper: _Seam(archive, true),
                              child: art,
                            ),
                          ),
                        ),
                      ),
                      CustomPaint(painter: _Sparks(t)),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.base),
          child: Text(
            widget.letter ? l.wbFromFig : '$name  ·  $year',
            style: AppTextStyles.headline.copyWith(
              color: brass,
              fontFamily: 'serif',
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
        if (archive)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.base),
            child: Text(
              l.wbArchive('$year'),
              textAlign: TextAlign.center,
              style: AppTextStyles.body.copyWith(color: cream),
            ),
          ),
        AppElevatedButton(
          label: widget.letter ? l.wbTear : l.wbOpen,
          onPressed: busy ? null : tear,
          isLoading: busy,
          backgroundColor: brass,
          foregroundColor: pine,
        ),
        if (widget.onKeep != null)
          AppTextButton(
            label: widget.keepLabel ?? l.wbKeep,
            onPressed: busy ? null : widget.onKeep,
            foregroundColor: cream,
          ),
      ],
    );
  }
}

class _Seam extends CustomClipper<Path> {
  const _Seam(this.archive, this.top);
  final bool archive, top;
  @override
  Path getClip(Size size) {
    final edge = top ? 0.0 : size.height;
    final path = Path()..moveTo(0, edge);
    for (int i = 0; i <= 52; i++) {
      final u = i / 52;
      path.lineTo(
        size.width * u,
        size.height * ((archive ? .07 : .14 - .053 * u) + (i.isOdd ? .011 : 0)),
      );
    }
    return path
      ..lineTo(size.width, edge)
      ..close();
  }

  @override
  bool shouldReclip(_Seam old) => old.top != top || old.archive != archive;
}

class _Sparks extends CustomPainter {
  const _Sparks(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size s) {
    final brush = Paint()
      ..color = brass.withValues(alpha: math.sin(math.pi * t));
    final r = math.Random(24);
    for (int i = 0; i < 27; i++) {
      final p = Offset(
        s.width * (.08 + r.nextDouble() * .84),
        s.height * (.12 + t * (r.nextDouble() * .41 - .21)),
      );
      final a = 1 + r.nextDouble() * 2;
      canvas.drawOval(
        Rect.fromCenter(center: p, width: a, height: 4 * a),
        brush,
      );
      canvas.drawOval(
        Rect.fromCenter(center: p, width: 3 * a, height: a),
        brush,
      );
    }
  }

  @override
  bool shouldRepaint(_Sparks old) => old.t != t;
}

/// Single sweep at reveal, excluded from the downloadable print.
class Foil extends CustomPainter {
  const Foil(this.t, this.signature);
  final double t;
  final bool signature;
  @override
  void paint(Canvas canvas, Size s) {
    if (t == 0 || t == 1) return;
    final bounds = Offset.zero & s;
    canvas.clipRRect(
      RRect.fromRectAndRadius(bounds, const Radius.circular(AppRadius.large)),
    );
    canvas.translate((t * 2 - .5) * s.width, 0);
    canvas.rotate(-.27);
    final band = Rect.fromLTWH(
      -.22 * s.width,
      0,
      s.width * .33,
      s.height * 1.25,
    );
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            signature ? const Color(0x507cdafe) : const Color(0x59ffcd52),
            const Color(0x66ffffff),
            signature ? const Color(0x49ff94e9) : const Color(0x36fffde2),
            Colors.transparent,
          ],
        ).createShader(band),
    );
  }

  @override
  bool shouldRepaint(Foil old) => old.t != t || old.signature != signature;
}
