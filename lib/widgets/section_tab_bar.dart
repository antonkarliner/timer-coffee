import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';

/// Keep equal tabs when the labels can wrap at word boundaries. Only scroll
/// when even a single word needs more than its share of the row.
class SectionTabBar extends StatelessWidget {
  const SectionTabBar({
    super.key,
    required this.controller,
    required this.labels,
    required this.labelStyle,
    required this.unselectedLabelStyle,
    this.onTap,
    this.labelColor,
    this.unselectedLabelColor,
    this.indicatorColor,
    this.dividerColor,
  });

  final TabController controller;
  final List<String> labels;
  final TextStyle labelStyle, unselectedLabelStyle;
  final ValueChanged<int>? onTap;
  final Color? labelColor, unselectedLabelColor, indicatorColor, dividerColor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const padding = EdgeInsets.symmetric(horizontal: AppSpacing.sm);
      final slot = math.max(
        0.0,
        constraints.maxWidth / labels.length - padding.horizontal,
      );
      final style = Theme.of(context).textTheme.titleSmall!.merge(labelStyle);
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.localeOf(context),
      );
      var scroll = false;
      var singleLineHeight = const Tab(text: '').preferredSize.height;
      var wrappedHeight = singleLineHeight;
      for (final label in labels) {
        painter.text = TextSpan(text: label, style: style);
        // Measure before wrapping. A paragraph already broken to the slot
        // can report a narrower minimum than its original longest word.
        painter.layout();
        singleLineHeight = math.max(
          singleLineHeight,
          painter.height + AppSpacing.sm,
        );
        if (painter.minIntrinsicWidth > slot) scroll = true;
        if (!scroll) {
          painter.layout(maxWidth: slot);
          wrappedHeight = math.max(
            wrappedHeight,
            painter.height + AppSpacing.sm,
          );
        }
      }
      painter.dispose();
      return TabBar(
        controller: controller,
        onTap: onTap,
        isScrollable: scroll,
        tabAlignment: scroll ? TabAlignment.start : TabAlignment.fill,
        labelPadding: padding,
        labelColor: labelColor,
        unselectedLabelColor: unselectedLabelColor,
        labelStyle: labelStyle,
        unselectedLabelStyle: unselectedLabelStyle,
        indicatorColor: indicatorColor,
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: dividerColor,
        tabs: [
          for (final label in labels)
            Tab(
              height: scroll ? singleLineHeight : wrappedHeight,
              child: Text(label, textAlign: TextAlign.center),
            ),
        ],
      );
    },
  );
}
