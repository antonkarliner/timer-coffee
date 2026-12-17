import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';
import 'diary.dart';
import 'pack.dart';
import 'print_face.dart';

/// The selected print owns the buttons and the accessible label. Its neighbour
/// only appears while sliding. A flip belongs to a single print.
class CardPager extends StatefulWidget {
  const CardPager({
    super.key,
    required this.cards,
    required this.index,
    required this.back,
    required this.onFlip,
    required this.onChange,
    required this.onFinish,
    this.onAbility,
  });

  final List<Award> cards;
  final int index;
  final bool back;
  final ValueChanged<int> onChange;
  final VoidCallback onFlip, onFinish;
  final VoidCallback? onAbility;

  @override
  State<CardPager> createState() => _CardPagerState();
}

class _CardPagerState extends State<CardPager>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    lowerBound: -1,
    value: 0,
  );
  int? _outgoingBack;
  double _drag = 0;
  bool _still = false;

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_still) _slide.value = 0;
  }

  @override
  void didUpdateWidget(CardPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    final step = widget.index - oldWidget.index;
    if (step == 0) return;
    _outgoingBack = oldWidget.back ? oldWidget.index : null;
    // Transfer the remaining travel to the incoming card without moving
    // either face on the frame where the parent changes the selected index.
    _slide.value = _still ? 0 : (_slide.value + step).clamp(-1.0, 1.0);
    _settle();
  }

  void _settle() {
    if (_slide.value == 0) return;
    _slide.animateTo(
      0,
      duration: Duration(
        milliseconds: (120 + 175 * _slide.value.abs()).round(),
      ),
      curve: Curves.easeOutCubic,
    );
  }

  void _release(double velocity) {
    final step = velocity.abs() > 540
        ? -velocity.sign.toInt()
        : _drag.abs() > .24
        ? -_drag.sign.toInt()
        : 0;
    final target = widget.index + step;
    if (step == 0 || target < 0) {
      _settle();
    } else if (target == widget.cards.length) {
      widget.onFinish();
    } else {
      widget.onChange(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.rtl
        ? -1.0
        : 1.0;
    final item = widget.cards[widget.index];
    final width = math.min(326.0, MediaQuery.sizeOf(context).height * .372);
    return LayoutBuilder(
      builder: (context, bounds) {
        final pitch =
            direction * (bounds.constrainWidth(width) + AppSpacing.base);
        return SizedBox(
          width: width,
          child: AspectRatio(
            aspectRatio: 3 / 5,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onFlip,
              onHorizontalDragStart: (_) {
                _slide.stop();
                if (_slide.value == 0) _outgoingBack = null;
                _drag = _slide.value;
              },
              onHorizontalDragUpdate: (event) {
                _drag += event.delta.dx / pitch;
                if (_still) return;
                final edge =
                    _drag > 0 && widget.index == 0 ||
                    _drag < 0 && widget.index == widget.cards.length - 1;
                _slide.value = (_drag * (edge ? .18 : 1)).clamp(-1.0, 1.0);
              },
              onHorizontalDragEnd: (e) =>
                  _release(direction * (e.primaryVelocity ?? 0)),
              onHorizontalDragCancel: _settle,
              child: AnimatedBuilder(
                animation: _slide,
                child: _Face(
                  key: ValueKey(item.no),
                  item: item,
                  back: widget.back,
                  still: _still,
                  onAbility: widget.onAbility,
                ),
                builder: (context, child) {
                  final offset = _slide.value;
                  final neighbour = widget.index - offset.sign.toInt();
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Transform.translate(
                        offset: Offset(pitch * offset, 0),
                        child: child,
                      ),
                      if (offset != 0 &&
                          neighbour >= 0 &&
                          neighbour < widget.cards.length)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(pitch * (offset - offset.sign), 0),
                            child: ExcludeSemantics(
                              child: PrintFace(
                                widget.cards[neighbour],
                                back: neighbour == _outgoingBack,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Face extends StatelessWidget {
  const _Face({
    super.key,
    required this.item,
    required this.back,
    required this.still,
    required this.onAbility,
  });
  final Award item;
  final bool back, still;
  final VoidCallback? onAbility;

  @override
  Widget build(BuildContext context) {
    final foil = item.design.gold || item.no == 110;
    final side = back ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: side, end: side),
      curve: Curves.easeInOut,
      duration: still ? Duration.zero : const Duration(milliseconds: 350),
      builder: (context, value, _) {
        final reverse = value > .5;
        final angle = math.pi * (value - (reverse ? 1 : 0));
        final face = PrintFace(item, back: reverse, onAbility: onAbility);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, .001)
            ..rotateY(angle),
          child: !foil || reverse || still
              ? face
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 940),
                  builder: (_, t, child) => CustomPaint(
                    foregroundPainter: Foil(
                      ((t - .2) / .8).clamp(0, 1),
                      item.no == 110,
                    ),
                    child: child,
                  ),
                  child: face,
                ),
        );
      },
    );
  }
}
