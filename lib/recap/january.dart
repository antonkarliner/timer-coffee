import 'dart:math';
import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../services/date_time_format_service.dart';
import '../services/notification_service.dart';
import '../services/notification_settings_service.dart';
import '../theme/design_tokens.dart';
import '../widgets/app_switch_list_tile.dart';
import '../widgets/base_buttons.dart';
import '../widgets/fields/date_field.dart';
import '../widgets/fields/time_field.dart';
import 'album.dart';
import 'preview.dart';
import 'scene_art.dart';

class January extends StatefulWidget {
  const January(this.album, {super.key, required this.onExit});
  final Album album;
  final VoidCallback onExit;
  @override
  State<January> createState() => _JanuaryState();
}

class _JanuaryState extends State<January> {
  Album get a => widget.album;
  bool edit = false, reminder = false, busy = false;
  String? chosen;
  DateTime day = DateTime(2027);
  TimeOfDay time = const TimeOfDay(hour: 10, minute: 0);
  late final options = a.recipes.values
      .where((r) => a.labels.containsKey(r.id))
      .toList();
  // Use the partition's stable name so a different library cannot replace it.
  int get alarm =>
      0x26000000 +
      (a.db.accountScope?.databaseName.codeUnits.fold<int>(
            0,
            (v, c) => (v * 31 + c) & 0x00ffffff,
          ) ??
          0);
  Future<bool> schedule(AppLocalizations l) async {
    if (kIsWeb || previewWildBrews) return false;
    try {
      final api = NotificationService.instance;
      await api.cancelNotification(alarm);
      if (!reminder ||
          !a.active ||
          !await NotificationSettingsService.instance.isMasterEnabled()) {
        return false;
      }
      if (!await api.hasNotificationPermission &&
          !await api.requestPermissions()) {
        return false;
      }
      if (!a.active) return false;
      return await api.scheduleLocalNotification(
        id: alarm,
        title: 'Timer.Coffee',
        body: l.wbReady,
        scheduledDate: DateTime(2027, 1, day.day, time.hour, time.minute),
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> save(AppLocalizations l, {bool cancel = false}) async {
    if (busy || !a.active) return;
    setState(() => busy = true);
    try {
      final id = cancel
          ? null
          : chosen ?? options[Random().nextInt(options.length)].id;
      await a.reserve(id);
      if (cancel) reminder = false;
      final scheduled = await schedule(l);
      if (!mounted) return;
      if (reminder && !scheduled) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.wbNoAlert)));
      }
      setState(() => edit = false);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!,
        fmt = context.read<DateTimeFormatService>();
    final january = a.diary.now.year >= 2027;
    final booking = a.booking != null && !edit;
    final current = a.recipes[a.booking];
    final top = a.recipes[a.diary.usual?.first.recipe];
    final visible = <Recipe>[
      ?top,
      ...options
          .where(
            (r) => r.id != top?.id && r.brewingMethodId != top?.brewingMethodId,
          )
          .take(2),
    ];
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.base),
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              tooltip: l.dialogClose,
              onPressed: widget.onExit,
              icon: const Icon(Icons.close),
            ),
          ),
          Center(
            child: SizedBox(
              width: 280,
              child: SceneArt(january ? 'arrival' : 'reserved'),
            ),
          ),
          Text(
            l.wbJanuary,
            textAlign: TextAlign.center,
            style: AppTextStyles.headline.copyWith(color: brass),
          ),
          const SizedBox(height: AppSpacing.base),
          if (booking) ...[
            Text(
              january ? l.wbReady : l.wbWait,
              textAlign: TextAlign.center,
              style: AppTextStyles.title,
            ),
            if (january && current != null) ...[
              Text(
                a.labels[current.id] ?? current.brewingMethodId,
                textAlign: TextAlign.center,
                style: AppTextStyles.title,
              ),
              AppElevatedButton(
                label: l.shortcutStartBrewing,
                onPressed: () async {
                  if (!a.active) return;
                  await context.router.push(
                    RecipeDetailRoute(
                      recipeId: current.id,
                      brewingMethodId: current.brewingMethodId,
                    ),
                  );
                },
              ),
            ],
            AppTextButton(
              label: l.edit,
              onPressed: () => setState(() => edit = true),
            ),
            AppTextButton(
              label: l.cancel,
              onPressed: busy ? null : () => save(l, cancel: true),
            ),
            AppElevatedButton(label: l.done, onPressed: widget.onExit),
          ] else if (options.isNotEmpty) ...[
            Wrap(
              spacing: AppSpacing.sm,
              alignment: WrapAlignment.center,
              children: [
                for (final r in visible)
                  ChoiceChip(
                    label: Text(a.labels[r.id] ?? r.brewingMethodId),
                    selected: chosen == r.id,
                    onSelected: (_) => setState(() => chosen = r.id),
                  ),
                ChoiceChip(
                  label: Text(l.wbSurprise),
                  selected: chosen == null,
                  onSelected: (_) => setState(() => chosen = null),
                ),
              ],
            ),
            if (!kIsWeb && !previewWildBrews && !january)
              AppSwitchListTile(
                title: l.wbRemind,
                value: reminder,
                onChanged: (v) => setState(() => reminder = v),
              ),
            if (reminder) ...[
              DateField(
                label: l.brewDate,
                initialValue: day.toIso8601String(),
                datePattern: fmt.datePattern(l.dateFormat),
                firstDate: DateTime(2027),
                lastDate: DateTime(2027, 1, 31),
                currentDate: day,
                showClearButton: false,
                onChanged: (v) {
                  if (v != null) day = DateTime.parse(v);
                },
              ),
              TimeField(
                label: l.brewTime,
                initialValue: time,
                use24HourFormat: fmt.use24Hour(
                  MediaQuery.alwaysUse24HourFormatOf(context),
                ),
                onChanged: (v) {
                  if (v != null) time = v;
                },
              ),
            ],
            const SizedBox(height: AppSpacing.base),
            AppElevatedButton(
              label: l.save,
              onPressed: busy ? null : () => save(l),
              isLoading: busy,
            ),
          ] else
            Text(l.unknownRecipe, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
