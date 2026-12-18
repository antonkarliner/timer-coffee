import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/diary_entry.dart';
import '../../models/user_stat_model.dart';
import '../../providers/user_stat_provider.dart';
import '../../theme/design_tokens.dart';
import '../../utils/temperature_format.dart';
import '../base_buttons.dart';

class DiaryConflictReview extends StatefulWidget {
  const DiaryConflictReview({
    super.key,
    required this.entries,
    required this.date,
    required this.time,
    required this.onRefresh,
  });

  final List<DiaryEntry> entries;
  final DateFormat date;
  final DateFormat time;
  final VoidCallback onRefresh;

  @override
  State<DiaryConflictReview> createState() => _DiaryConflictReviewState();
}

class _DiaryConflictReviewState extends State<DiaryConflictReview> {
  bool _saving = false;

  Future<void> _review(
    UserStatProvider diary,
    List<DiaryConflict> items,
  ) async {
    final loc = AppLocalizations.of(context)!;
    final choice = await showModalBottomSheet<(DiaryConflict, bool)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(AppSpacing.base),
          children: [
            Text(loc.diaryConflictReview, style: AppTextStyles.title),
            for (final item in items) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(_title(item.local), style: AppTextStyles.itemTitle),
              const SizedBox(height: AppSpacing.sm),
              Text(
                item.affectsInventory
                    ? loc.diaryConflictInventory
                    : loc.diaryConflictPrompt,
                style: AppTextStyles.body,
              ),
              for (final local in [true, false])
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.base),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          local
                              ? loc.diaryConflictLocal
                              : loc.diaryConflictCloud,
                          style: AppTextStyles.sectionHeader,
                        ),
                        ..._differences(loc, item, local),
                        if (!item.affectsInventory) ...[
                          const SizedBox(height: AppSpacing.base),
                          AppElevatedButton(
                            label: loc.diaryConflictKeep,
                            detail: local
                                ? loc.diaryConflictLocal
                                : loc.diaryConflictCloud,
                            onPressed: () =>
                                Navigator.pop(context, (item, local)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
            AppTextButton(
              label: loc.cancel,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    setState(() => _saving = true);
    final saved = await diary.resolveDiaryConflict(
      choice.$1,
      keepLocal: choice.$2,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onRefresh();
    if (!saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(loc.diaryConflictRetry)));
    }
  }

  String _timestamp(UserStatsModel row, {bool seconds = false}) {
    final at = row.createdAt.toLocal();
    final time = seconds
        ? DateFormat(
            widget.time.pattern!.replaceFirst('mm', 'mm:ss'),
            widget.time.locale,
          )
        : widget.time;
    return '${widget.date.format(at)} · ${time.format(at)}';
  }

  String _title(UserStatsModel row) {
    final entry = widget.entries
        .where((e) => e.statUuid == row.statUuid)
        .firstOrNull;
    return '${entry?.recipeName ?? row.recipeId} · ${_timestamp(row)}';
  }

  Iterable<Widget> _differences(
    AppLocalizations loc,
    DiaryConflict item,
    bool local,
  ) sync* {
    final a = item.local;
    final b = item.cloud;
    final showSeconds =
        a.createdAt.second != b.createdAt.second &&
        _timestamp(a) == _timestamp(b);
    final fields = <(String, Object?, Object?)>[
      (loc.notes, a.notes, b.notes),
      (loc.rating, a.rating, b.rating),
      (loc.diaryTags, a.tags, b.tags),
      (loc.diaryBookmarked, a.isMarked, b.isMarked),
      (loc.grindsize, a.grindSize, b.grindSize),
      (
        loc.watertemp,
        formatTemperatureDual(a.waterTemp),
        formatTemperatureDual(b.waterTemp),
      ),
      (loc.coffeeamount, a.coffeeAmount, b.coffeeAmount),
      (loc.wateramount, a.waterAmount, b.waterAmount),
      (loc.beans, a.beans, b.beans),
      (loc.roaster, a.roaster, b.roaster),
      (loc.beans, a.coffeeBeansUuid, b.coffeeBeansUuid),
      (loc.beans, a.coffeeBeansId, b.coffeeBeansId),
      (loc.extractionCalcTdsLabel, a.tdsPercent, b.tdsPercent),
      (
        loc.extractionCalcResultLabel,
        a.extractionYieldPercent,
        b.extractionYieldPercent,
      ),
      (loc.brewDiaryTasted, a.tasteBalance, b.tasteBalance),
      (loc.tasteSweet, a.sweetnessSliderPosition, b.sweetnessSliderPosition),
      (
        loc.extractionCalcStrengthLabel,
        a.strengthSliderPosition,
        b.strengthSliderPosition,
      ),
      (loc.brewDiaryAutoLogged, a.entrySource, b.entrySource),
      (loc.reviewBrewMethodLabel, a.brewingMethodId, b.brewingMethodId),
      (loc.recipesummary, a.recipeId, b.recipeId),
      (
        loc.brewDate,
        _timestamp(a, seconds: showSeconds),
        _timestamp(b, seconds: showSeconds),
      ),
    ];
    for (final (label, left, right) in fields) {
      if (left == right) continue;
      final value = local ? left : right;
      final text = switch (value) {
        null => loc.notProvided,
        String s when s.trim().isEmpty => loc.notProvided,
        -1 when label == loc.brewDiaryTasted => loc.tasteSour,
        0 when label == loc.brewDiaryTasted => loc.tasteBalanced,
        1 when label == loc.brewDiaryTasted => loc.tasteBitter,
        int n when label == loc.brewDiaryAutoLogged =>
          n == 0 ? loc.yes : loc.no,
        bool marked => marked ? loc.yes : loc.no,
        _ => value.toString(),
      };
      yield const SizedBox(height: AppSpacing.sm);
      yield Text(label, style: AppTextStyles.caption);
      yield SelectableText(text, style: AppTextStyles.body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final diary = context.watch<UserStatProvider>();
    return ValueListenableBuilder(
      valueListenable: diary.diaryConflicts,
      builder: (context, conflicts, _) {
        if (conflicts.isEmpty || !diary.canReviewDiary) {
          return const SizedBox.shrink();
        }
        return AppTextButton(
          icon: Icons.sync_problem,
          isLoading: _saving,
          label: AppLocalizations.of(context)!.diaryConflictReview,
          onPressed: () => _review(diary, conflicts.values.toList()),
        );
      },
    );
  }
}
