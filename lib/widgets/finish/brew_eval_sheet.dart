// lib/widgets/finish/brew_eval_sheet.dart
//
// Compact bottom sheet opened from the finish screen's star row (plan 039,
// "Item B — Brew evaluation CTA", Phase B1). Lets the user refine the rating
// they just tapped and capture taste balance, notes, and tags for the brew
// they just finished — the same four diary fields `BrewDetailSheet` edits,
// but scoped to a single compact sheet with no bean/recipe/extraction/delete
// sections (those stay diary-only). Takes a bare [statUuid] and plain
// initial values rather than a `DiaryEntry`, because the finish screen never
// builds one.
//
// Each field instant-saves through the same narrow `UserStatProvider`
// helpers `BrewDetailSheet` uses (`updateDiaryRating` and friends), and
// emits its own `diary_entry_edited {field, entry_source,
// source: 'finish_eval_sheet'}` per successful save — the provider helpers
// emit nothing themselves. Does NOT fire `diary_entry_opened`: that event's
// `analyticsSource` assert enumerates diary-origin values only, and this
// sheet is not a diary entry open.
//
// Notes are the one field that isn't a discrete tap/chip interaction, so a
// short debounce coalesces keystrokes into a single write + analytics event
// per pause, instead of one of each per character.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/user_stat_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/haptics_service.dart';
import '../../theme/design_tokens.dart';
import '../../utils/app_logger.dart';
import '../../utils/diary_tags.dart';
import '../brew_diary/diary_field_editors.dart';
import '../fields/labeled_field.dart';

/// Signature used by [BrewEvalSheet] to report each successful field save.
/// Defaults to `AnalyticsService.maybeInstance?.track`; overridable so tests
/// can assert without a live [AnalyticsService].
typedef BrewEvalAnalyticsTrack =
    void Function(String event, Map<String, Object?> properties);

/// Each diary edit fetches and replaces the whole row. Serialize the star
/// row and all sheets for this brew so one edit can't undo another.
class BrewEvalWrites {
  Future<void> _pending = Future<void>.value();

  void enqueue(Future<void> Function() save) {
    _pending = _pending.then((_) => save()).catchError((
      Object error,
      StackTrace stack,
    ) {
      AppLogger.error(
        'Error saving brew evaluation',
        errorObject: error,
        stackTrace: stack,
      );
    });
  }
}

/// Read back the saved evaluation after the star tap and any edits still
/// finishing from the previous presentation. Only the last tap opens a sheet.
Future<void> showBrewEvalSheet(
  BuildContext context, {
  required String statUuid,
  required String entrySource,
  required BrewEvalWrites writes,
  required double initialRating,
  ValueChanged<double>? onRatingChanged,
}) async {
  final stats = context.read<UserStatProvider>();
  final pending = writes._pending;
  await pending;
  if (!context.mounted || pending != writes._pending) return;
  final stat = await stats.fetchUserStatByUuid(statUuid);
  if (!context.mounted || pending != writes._pending || stat == null) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => BrewEvalSheet(
      statUuid: statUuid,
      entrySource: entrySource,
      writes: writes,
      initialRating: initialRating,
      initialTasteBalance: stat.tasteBalance,
      initialNotes: stat.notes,
      initialTags: diaryTagsFromStorage(stat.tags),
      onRatingChanged: onRatingChanged,
    ),
  );
}

class BrewEvalSheet extends StatefulWidget {
  const BrewEvalSheet({
    super.key,
    required this.statUuid,
    required this.entrySource,
    this.writes,
    this.initialRating,
    this.initialTasteBalance,
    this.initialNotes,
    this.initialTags = const [],
    this.onRatingChanged,
    this.tagSuggestionsFuture,
    this.trackEvent,
  });

  /// The `user_stats.stat_uuid` row this sheet writes to. Must already
  /// exist — every write goes through a narrow `UserStatProvider` helper
  /// that fetches the row by uuid first.
  final String statUuid;

  /// `timer` | `manual` | `legacy` — the `entry_source` analytics
  /// dimension, matching `diaryEntrySourceLabel` in `brew_detail_sheet.dart`.
  /// The finish screen always passes `timer` (its brews are always
  /// `entrySource: 0`).
  final String entrySource;
  final BrewEvalWrites? writes;

  final double? initialRating;

  /// Called after each successful in-sheet rating save, so the opening
  /// surface can keep its own rating display in sync.
  final ValueChanged<double>? onRatingChanged;
  final int? initialTasteBalance;
  final String? initialNotes;
  final List<String> initialTags;

  /// Tag autocomplete source. Defaults to
  /// `UserStatProvider.fetchAllDistinctTags()`; overridable for tests.
  final Future<List<String>>? tagSuggestionsFuture;

  /// Overridable analytics sink for tests. Defaults to
  /// `AnalyticsService.maybeInstance?.track`.
  final BrewEvalAnalyticsTrack? trackEvent;

  @override
  State<BrewEvalSheet> createState() => _BrewEvalSheetState();
}

class _BrewEvalSheetState extends State<BrewEvalSheet> {
  static const Duration _notesDebounceDelay = Duration(milliseconds: 600);

  late double? _rating;
  late int? _tasteBalance;
  late List<String> _tags;
  late Future<List<String>> _tagSuggestions;
  late final UserStatProvider _stats;
  late final BrewEvalWrites _writes;
  late String _notes;
  Timer? _notesDebounce;

  @override
  void initState() {
    super.initState();
    _rating = widget.initialRating;
    _tasteBalance = widget.initialTasteBalance;
    _tags = widget.initialTags;
    _notes = widget.initialNotes ?? '';
    _stats = context.read<UserStatProvider>();
    _writes = widget.writes ?? BrewEvalWrites();
    _tagSuggestions =
        widget.tagSuggestionsFuture ?? _stats.fetchAllDistinctTags();
  }

  @override
  void dispose() {
    _flushNotes();
    super.dispose();
  }

  void _save(String field, Future<void> Function(BrewEvalSheet) write) {
    // A write can finish after disposal. Capture its configuration now.
    final sheet = widget;
    _writes.enqueue(() async {
      await write(sheet);
      final track = sheet.trackEvent ?? _defaultTrack;
      track('diary_entry_edited', {
        'field': field,
        'entry_source': sheet.entrySource,
        'source': 'finish_eval_sheet',
      });
    });
  }

  static void _defaultTrack(String event, Map<String, Object?> properties) {
    AnalyticsService.maybeInstance?.track(event, properties: properties);
  }

  void _saveRating(double value) {
    if (value != _rating) {
      if (value >= 5.0) {
        AppHaptics.tap();
      } else {
        AppHaptics.tick();
      }
    }
    setState(() => _rating = value);
    _save('rating', (sheet) async {
      await _stats.updateDiaryRating(statUuid: sheet.statUuid, rating: value);
      sheet.onRatingChanged?.call(value);
    });
  }

  void _saveTaste(int value) {
    setState(() => _tasteBalance = value);
    _save(
      'taste',
      (sheet) => _stats.updateDiaryTasteBalance(
        statUuid: sheet.statUuid,
        tasteBalance: value,
      ),
    );
  }

  void _onNotesChanged(String value) {
    if (value == _notes) return;
    _notes = value;
    _notesDebounce?.cancel();
    _notesDebounce = Timer(_notesDebounceDelay, _flushNotes);
  }

  void _flushNotes() {
    if (_notesDebounce == null) return;
    _notesDebounce!.cancel();
    _notesDebounce = null;
    final value = _notes;
    _save(
      'notes',
      (sheet) =>
          _stats.updateDiaryNotes(statUuid: sheet.statUuid, notes: value),
    );
  }

  void _saveTags(List<String> value) {
    setState(() => _tags = value);
    final tags = diaryTagsToStorage(value);
    _save(
      'tags',
      (sheet) => _stats.updateDiaryTags(statUuid: sheet.statUuid, tags: tags),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Queue pending edits at pop, before the reverse animation finishes and
    // the star row can open another sheet. Disposal also covers route removal.
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _flushNotes();
      },
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: AppSpacing.base,
          right: AppSpacing.base,
          top: AppSpacing.xs,
          bottom: AppSpacing.base + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      loc.finishEvalSheetTitle,
                      style: AppTextStyles.sectionHeader,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: MaterialLocalizations.of(context).closeButtonLabel,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: KeyedSubtree(
                  key: const Key('evalSheetRatingBar'),
                  child: RatingBar.builder(
                    initialRating: _rating ?? 0,
                    minRating: 0.5,
                    allowHalfRating: true,
                    itemCount: 5,
                    itemSize: AppIconSize.large,
                    itemBuilder: (context, index) =>
                        Icon(Icons.star, color: theme.colorScheme.primary),
                    onRatingUpdate: (value) => _saveRating(value),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.base),
              Text(
                loc.tasteFeedbackPrompt,
                style: AppTextStyles.caption.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              DiaryTasteEditor(
                value: _tasteBalance,
                labels: [loc.tasteSour, loc.tasteBalanced, loc.tasteBitter],
                onChanged: _saveTaste,
              ),
              const SizedBox(height: AppSpacing.base),
              LabeledField(
                key: const Key('evalSheetNotesInput'),
                label: loc.notes,
                initialValue: widget.initialNotes,
                isMultiline: true,
                minLines: 2,
                maxLines: 4,
                onChanged: _onNotesChanged,
              ),
              const SizedBox(height: AppSpacing.base),
              DiaryTagsFieldEditor(
                initialValues: _tags,
                suggestionsFuture: _tagSuggestions,
                onChanged: _saveTags,
              ),
              const SizedBox(height: AppSpacing.base),
            ],
          ),
        ),
      ),
    );
  }
}
