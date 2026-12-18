import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/design_tokens.dart';
import '../widgets/base_buttons.dart';
import 'diary.dart';
import 'edition.dart';
import 'letters.dart';
import 'print_face.dart';
import 'scene_art.dart';

const _red = Color(0xff933426);

class FigLetter extends StatelessWidget {
  const FigLetter({
    super.key,
    required this.index,
    required this.total,
    required this.ids,
    required this.onOpen,
    required this.ready,
    this.finish = false,
  });
  final int index, total;
  final List<int> ids;
  final VoidCallback? onOpen;
  final bool ready, finish;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final extra = FigPost.isPostscript(index);
    final gold = ids.any((n) => edition[n]!.gold);
    final title = switch (themeOf(ids.first)) {
      LetterTheme.rhythm => l.wbRhythmLetter,
      LetterTheme.tools => l.wbToolsLetter,
      LetterTheme.gold => l.wbGoldLetter,
      LetterTheme.notebook => l.wbNotesLetter,
    };
    final note = extra
        ? ids.contains(121)
              ? l.wbFiftiethWindow
              : l.wbPostscript
        : gold
        ? l.wbHeavy
        : switch (index % 3) {
            0 => l.wbWarm,
            1 => l.wbPouring,
            _ => l.wbNap,
          };
    if (!ready) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Row(
          children: [
            const Icon(Icons.mark_email_unread_outlined, color: brass),
            const SizedBox(width: AppSpacing.base),
            Expanded(
              child: Text(
                l.wbNextLetter,
                style: AppTextStyles.caption.copyWith(color: cream),
              ),
            ),
          ],
        ),
      );
    }
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    return TweenAnimationBuilder<double>(
      key: ValueKey(index),
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 430),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Transform.translate(
        offset: Offset(0, (1 - t) * 24),
        child: Transform.rotate(angle: -.05 * (1 - t), child: child),
      ),
      child: Material(
        color: cream,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          excludeFromSemantics: true,
          child: CustomPaint(
            painter: const _AirMail(),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                AppSpacing.base,
                AppSpacing.base,
                AppSpacing.base,
                AppSpacing.sm,
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              extra
                                  ? l.wbFromFig
                                  : '${l.wbFromFig}   ·   ${index + 1} / $total',
                              style: AppTextStyles.caption.copyWith(
                                color: _red,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              finish || extra ? note : title,
                              style: AppTextStyles.title.copyWith(
                                fontFamily: 'serif',
                                fontStyle: FontStyle.italic,
                                color: pine,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Row(
                              children: [
                                const Icon(
                                  Icons.style_outlined,
                                  size: AppTokens.iconSmall,
                                  color: pine,
                                ),
                                Flexible(
                                  child: Text(
                                    finish && !extra
                                        ? ' × ${ids.length}   ·   $title'
                                        : ' × ${ids.length}   ·   2026',
                                    style: AppTextStyles.caption.copyWith(
                                      color: pine,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      if (extra && gold)
                        const _WaxSeal(gold: true)
                      else
                        Transform.rotate(
                          angle: .095,
                          child: Container(
                            padding: const EdgeInsets.all(AppSpacing.xs),
                            decoration: BoxDecoration(
                              border: Border.all(color: _red),
                            ),
                            child: Image.asset(
                              edition[109]!.art,
                              width: 58,
                              height: 62,
                              fit: BoxFit.cover,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                    ],
                  ),
                  AppTextButton(
                    label: l.wbOpenLetter,
                    textStyle: AppButton.label.copyWith(fontFamily: 'Inter'),
                    icon: Icons.drafts_outlined,
                    onPressed: onOpen,
                    foregroundColor: _red,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The flap and perforation follow the pack's slanted tear line.
class SealedLetter extends StatelessWidget {
  const SealedLetter({super.key, this.gold = false});
  final bool gold;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(AppRadius.card),
    child: ColoredBox(
      color: cream,
      child: CustomPaint(
        painter: const _Flap(),
        foregroundPainter: const _AirMail(),
        child: Center(child: _WaxSeal(gold: gold)),
      ),
    ),
  );
}

class _WaxSeal extends StatelessWidget {
  const _WaxSeal({required this.gold});
  final bool gold;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: 31,
    backgroundColor: gold ? const Color(0xffa16419) : const Color(0xff712119),
    child: CircleAvatar(
      radius: 27,
      backgroundColor: gold ? brass : _red,
      child: Icon(
        Icons.pets,
        size: AppIconSize.large,
        color: gold ? const Color(0xff76400d) : brass,
      ),
    ),
  );
}

/// A keepsake tucked into the album. No unread badge, expiry or alert.
class FigFinalNote extends StatelessWidget {
  const FigFinalNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Transform.rotate(
      angle: -.018,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: cream,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        child: CustomPaint(
          painter: const _AirMail(),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.base),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    AppLocalizations.of(context)!.wbFinalNote,
                    style: AppTextStyles.itemTitle.copyWith(
                      color: pine,
                      fontFamily: 'serif',
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Transform.rotate(
                  angle: .24,
                  child: const Icon(
                    Icons.pets,
                    size: AppIconSize.large,
                    color: _red,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Flap extends CustomPainter {
  const _Flap();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final pen = Paint()
      ..color = const Color(0xffc69065)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(0, h), Offset(w * .5, h * .38), pen);
    canvas.drawLine(Offset(w, h), Offset(w * .5, h * .38), pen);
    final flap = Path()
      ..lineTo(w, 0)
      ..lineTo(w * .56, h * .54)
      ..quadraticBezierTo(w * .5, h * .62, w * .44, h * .54)
      ..close();
    canvas.drawPath(flap, Paint()..color = const Color(0xffffe6b6));
    canvas.drawPath(flap, pen..style = PaintingStyle.stroke);
    pen.color = _red;
    Offset seam(double x) => Offset(w * x, h * (.14 - .053 * x));
    for (var i = 0; i < 26; i++) {
      canvas.drawLine(seam(i / 26), seam((i + .54) / 26), pen);
    }
  }

  @override
  bool shouldRepaint(_Flap oldDelegate) => false;
}

class _AirMail extends CustomPainter {
  const _AirMail();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 9;
    for (final y in [0.0, size.height - 5]) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, y, size.width, 5));
      for (var i = 0; i * 18 < size.width + 12; i++) {
        paint.color = i.isEven ? _red : const Color(0xff326378);
        final x = i * 18.0;
        canvas.drawLine(Offset(x - 6, y + 9), Offset(x + 7, y - 4), paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_AirMail oldDelegate) => false;
}

class YearMark extends StatelessWidget {
  const YearMark(this.year, {super.key});
  final int year;
  @override
  Widget build(BuildContext context) => Semantics(
    label: AppLocalizations.of(context)!.wbYearStamps,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: brass,
        borderRadius: const BorderRadiusDirectional.horizontal(
          end: Radius.circular(AppRadius.chip),
        ),
        border: Border.all(color: pine),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        child: Text(
          '✦ $year',
          style: AppTextStyles.badge.copyWith(color: pine),
        ),
      ),
    ),
  );
}

class YearStamps extends StatelessWidget {
  const YearStamps(this.earned, {super.key});
  final List<Award> earned;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Column(
      children: [
        Text(
          AppLocalizations.of(context)!.wbYearStamps,
          style: AppTextStyles.caption.copyWith(color: cream),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          alignment: WrapAlignment.center,
          children: [
            for (final stamp in earned)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: pine,
                  border: Border.all(color: brass),
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.xs,
                    horizontal: AppSpacing.sm,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        dateLabel(context, stamp.at),
                        style: AppTextStyles.fieldLabel.copyWith(color: brass),
                      ),
                      Text(
                        cardStat(context, stamp),
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption.copyWith(color: cream),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}
