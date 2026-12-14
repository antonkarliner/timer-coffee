import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/analytics_service.dart';
import '../../services/engagement_budget_service.dart';
import '../../services/finish_support_prompt.dart';
import '../../services/support_entry_point.dart';
import '../../theme/design_tokens.dart';
import '../base_buttons.dart';

class FinishSupportCard extends StatefulWidget {
  const FinishSupportCard({
    super.key,
    required this.prompt,
    required this.budget,
  });

  final FinishSupportPrompt prompt;
  final EngagementBudgetService budget;

  @override
  State<FinishSupportCard> createState() => _FinishSupportCardState();
}

class _FinishSupportCardState extends State<FinishSupportCard> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    // A purchase, another Finish or a navigation can intervene between
    // resolution and the first frame. Only count a rendered invitation.
    _closed = widget.prompt.suppressed || widget.prompt.alreadyShown;
    if (_closed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      if (ModalRoute.of(context)?.isCurrent == false ||
          widget.prompt.suppressed ||
          widget.prompt.alreadyShown) {
        setState(() => _closed = true);
        return;
      }
      unawaited(widget.prompt.markShown());
      unawaited(
        widget.budget.recordAsk(
          surface: EngagementSurface.finishSlot,
          askId: FinishSupportPrompt.triggerId,
        ),
      );
      _track('support_prompt_shown');
    });
  }

  void _track(String event) {
    AnalyticsService.maybeInstance?.track(
      event,
      properties: const {
        'trigger_id': FinishSupportPrompt.triggerId,
        'source_screen': 'finish',
      },
    );
  }

  void _dismiss({bool alreadySupports = false}) {
    if (_closed) return;
    setState(() => _closed = true);
    unawaited(widget.prompt.dismiss(alreadySupports: alreadySupports));
    // Keep self-declarations private. Neither path is a donation.
    _track('support_prompt_dismissed');
  }

  void _support() {
    if (_closed) return;
    setState(() => _closed = true);
    _track('support_prompt_tapped');
    SupportEntryPoint.finishMilestone10.open(context.router);
  }

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    final loc = AppLocalizations.of(context)!;
    final secondary = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      identifier: 'finishSupportMilestone',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.base),
        child: Card(
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.base,
              AppSpacing.xs,
              AppSpacing.xs,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        loc.supportMilestoneTitle,
                        style: AppTextStyles.itemTitle,
                      ),
                    ),
                    IconButton(
                      tooltip: loc.dismiss,
                      icon: const Icon(Icons.close),
                      onPressed: _dismiss,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    end: AppSpacing.base,
                  ),
                  child: Text(
                    loc.supportMilestoneThanks,
                    style: AppTextStyles.body.copyWith(color: secondary),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.lg,
                  children: [
                    AppTextButton(
                      label: loc.supportMilestoneGive,
                      onPressed: _support,
                      textStyle: AppButton.smallLabel,
                      isFullWidth: false,
                      padding: EdgeInsets.zero,
                      height: AppButton.heightSmall,
                    ),
                    AppTextButton(
                      label: loc.supportMilestoneAlready,
                      onPressed: () => _dismiss(alreadySupports: true),
                      isFullWidth: false,
                      padding: EdgeInsets.zero,
                      foregroundColor: secondary,
                      textStyle: AppTextStyles.caption,
                      height: AppButton.heightSmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
