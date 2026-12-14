import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, visibleForTesting;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/launch_popup_model.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/engagement_budget_service.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/utils/seen_popup_ids.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:coffee_timer/widgets/campaign_support_block.dart';
import 'package:url_launcher/url_launcher.dart'; // Ensure correct import path
import 'package:flutter_markdown/flutter_markdown.dart';

/// Source-screen tag sent on every popup analytics event fired from this
/// widget. The finish-screen duplicate (Item C, Phase C2) will use a
/// different value; this widget only ever fires 'home'.
const String _kSourceScreen = 'home';

class LaunchPopupWidget extends StatefulWidget {
  const LaunchPopupWidget({
    super.key,
    this.fetchPopupOverride,
    this.budgetServiceBuilder,
  });

  /// Injectable override for fetching the latest popup, bypassing the real
  /// `RecipeProvider` (and its database/provider-tree dependencies) so this
  /// widget is testable in isolation. Defaults to the real
  /// `RecipeProvider.fetchLatestLaunchPopup` flow.
  final Future<LaunchPopupModel?> Function(BuildContext context, String locale)?
  fetchPopupOverride;

  /// Injectable builder for the engagement-budget service, so tests can
  /// supply a fake clock or intercept `recordAsk`. Defaults to
  /// `EngagementBudgetService(prefs: prefs)`.
  final EngagementBudgetService Function(SharedPreferences prefs)?
  budgetServiceBuilder;

  /// Resets the session-only "already shown" guard. Test-only — production
  /// code relies on the guard persisting for the lifetime of the app process.
  @visibleForTesting
  static void resetForTesting() {
    _LaunchPopupWidgetState._shownThisSession = false;
  }

  @override
  State<LaunchPopupWidget> createState() => _LaunchPopupWidgetState();
}

class _LaunchPopupWidgetState extends State<LaunchPopupWidget> {
  // Session-only guard to prevent multiple dialogs in the same app run
  static bool _shownThisSession = false;

  // Determine whether the given platform target (from the popup model)
  // matches the current runtime/platform. If the platform is null treat as
  // "all" (show everywhere). Normalizes common names.
  bool _platformMatches(String? platform) {
    if (platform == null) return true;
    final normalized = platform.trim().toLowerCase();
    if (normalized == 'all') return true;

    if (kIsWeb) {
      return normalized == 'web';
    } else {
      // Use TargetPlatform (web-safe) instead of dart:io's Platform.
      if (defaultTargetPlatform == TargetPlatform.iOS)
        return normalized == 'ios';
      if (defaultTargetPlatform == TargetPlatform.android)
        return normalized == 'android';
      // Other non-web platforms are not targeted specifically; only 'all' will show
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      checkForNewPopup();
    });
  }

  void checkForNewPopup() async {
    // Session guard: prevent duplicates during the same app run
    if (_shownThisSession) return;

    final prefs = await SharedPreferences.getInstance();

    // Don't show launch popups on the very first session (let onboarding breathe).
    // The popup will show normally on the next app open.
    final hasCompletedFirstSession =
        prefs.getBool('launch_popup_first_session_done') ?? false;
    if (!hasCompletedFirstSession) {
      await prefs.setBool('launch_popup_first_session_done', true);
      return;
    }
    if (!mounted) return;
    final locale = Localizations.localeOf(context).languageCode;

    // Fetch latest popup (remote-first via provider, unless overridden for tests).
    // Captured synchronously (before the await) so context is never touched
    // across an async gap.
    final Future<LaunchPopupModel?> popupFuture;
    if (widget.fetchPopupOverride != null) {
      popupFuture = widget.fetchPopupOverride!(context, locale);
    } else {
      final recipeProvider = Provider.of<RecipeProvider>(
        context,
        listen: false,
      );
      popupFuture = recipeProvider.fetchLatestLaunchPopup(locale);
    }
    final popup = await popupFuture;

    if (popup == null) return; // nothing to show
    // Platform gating: skip popups that don't target this platform
    if (!_platformMatches(popup.platform)) return;

    final idKey = 'lastPopupId_$locale';
    final legacyDateKey = 'lastPopupDate_$locale';

    final savedId = prefs.getInt(idKey);
    // Already shown here — not only the last one: see SeenPopupIds.
    if (SeenPopupIds.contains(prefs, idKey, popup.id)) return;

    // Legacy migration: if user had seen same popup by createdAt date, mark id and skip
    final legacyDate = prefs.getString(legacyDateKey);
    if (savedId == null && legacyDate != null) {
      final currentPopupDate = popup.createdAt.toIso8601String();
      if (legacyDate == currentPopupDate) {
        await SeenPopupIds.add(prefs, idKey, popup.id);
        return;
      }
    }

    if (!mounted) return;

    // Only active campaigns share the engagement ask budget with Finish.
    // Keep this classification fixed for the lifetime of the dialog.
    final campaignActive = popup.isCampaignActive;
    final askId = popup.id.toString();
    final budgetService = campaignActive
        ? (widget.budgetServiceBuilder?.call(prefs) ??
              EngagementBudgetService(prefs: prefs))
        : null;
    if (budgetService != null &&
        !await budgetService.allowAsk(
          surface: EngagementSurface.homePopup,
          askId: askId,
        )) {
      return;
    }
    if (!mounted || _shownThisSession) return;

    _shownThisSession = true;
    var impressionRecorded = false;
    var campaignCtaTapped = false;

    // showDialog<bool> resolves to `true` only when the Close button popped
    // it explicitly; a barrier tap or the system back gesture resolves to
    // `null`, which is exactly the reflex-dismissal signal this analytics
    // event exists to capture. Seen-state (idKey) is written by the Close
    // button's onPressed and, since S04-01, also after a campaign CTA tap:
    // the user acted on the popup, so it must not re-show. A barrier tap or
    // system back stays re-showable (plan 039).
    final closedExplicitly = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!context.mounted || impressionRecorded) return;
          impressionRecorded = true;
          AnalyticsService.maybeInstance?.track(
            'popup_shown',
            properties: {
              'popup_id': popup.id,
              'source_screen': _kSourceScreen,
              'locale': locale,
            },
          );
          await budgetService?.recordAsk(
            surface: EngagementSurface.homePopup,
            askId: askId,
          );
        });
        return AlertDialog(
          title: Text(
            popup.title ?? AppLocalizations.of(context)!.whatsnewtitle,
          ),
          content: SingleChildScrollView(
            // Non-campaign popups keep the exact pre-campaign tree; only an
            // active campaign adds the support block below the markdown.
            child: campaignActive
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildMarkdown(context, popup.content, popup.id),
                      CampaignSupportBlock(
                        popup: popup,
                        sourceScreen: _kSourceScreen,
                        onCtaTapped: () => campaignCtaTapped = true,
                      ),
                    ],
                  )
                : _buildMarkdown(context, popup.content, popup.id),
          ),
          actions: <Widget>[
            AppTextButton(
              label: AppLocalizations.of(context)!.whatsnewclose,
              isFullWidth: false,
              height: AppButton.heightSmall,
              padding: AppButton.paddingSmall,
              onPressed: () async {
                await SeenPopupIds.add(prefs, idKey, popup.id);
                if (context.mounted) Navigator.of(context).pop(true);
              },
            ),
          ],
        );
      },
    );

    if (!impressionRecorded) return;

    // S04-01: a campaign CTA tap navigated away from the dialog (e.g. to
    // the donation screen), so the popup counts as acted-on rather than
    // dismissed — write the seen-state the Close button writes.
    if (campaignCtaTapped) {
      await SeenPopupIds.add(prefs, idKey, popup.id);
    }

    AnalyticsService.maybeInstance?.track(
      'popup_dismissed',
      properties: {
        'popup_id': popup.id,
        'source_screen': _kSourceScreen,
        'dismiss_method': campaignCtaTapped
            ? 'cta'
            : (closedExplicitly == true ? 'close' : 'barrier_or_back'),
      },
    );

    // Plan 052, Item A: a dialog that showed an active campaign block and
    // closed without the CTA having been tapped is a support-prompt
    // dismissal, derived from the same close path as popup_dismissed.
    if (campaignActive && !campaignCtaTapped) {
      AnalyticsService.maybeInstance?.track(
        'support_prompt_dismissed',
        properties: {
          'trigger_id': campaignTriggerId(popup.id),
          'source_screen': _kSourceScreen,
        },
      );
    }
  }

  Widget _buildMarkdown(BuildContext context, String data, int popupId) {
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.bodyMedium;
    final linkColor = Colors.lightBlue;

    final styleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: baseStyle,
      a: baseStyle?.copyWith(color: linkColor),
    );

    return MarkdownBody(
      data: data,
      styleSheet: styleSheet,
      selectable: false,
      softLineBreak: true,
      onTapLink: (text, href, title) async {
        if (href == null) return;
        final hrefType = href.startsWith('app://') ? 'deep_link' : 'external';
        AnalyticsService.maybeInstance?.track(
          'popup_link_tapped',
          properties: {
            'popup_id': popupId,
            'source_screen': _kSourceScreen,
            'href_type': hrefType,
          },
        );
        if (href.startsWith('app://')) {
          final routePath = href.substring(6);
          // S04-01: pop the dialog before pushing so the target route is
          // not stacked under a still-open dialog. The programmatic pop
          // resolves showDialog to null, so this tap's popup_dismissed
          // carries dismiss_method 'barrier_or_back' — acceptable, there
          // is no dedicated method for navigating away from the dialog.
          // The router is captured before the pop so it does not depend on
          // the dialog's context afterwards.
          final router = context.router;
          if (context.mounted) Navigator.of(context).pop();
          router.pushPath(routePath);
          return;
        }
        // External or mailto links
        final uri = Uri.parse(href);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri);
        } else {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(AppLocalizations.of(context)!.couldNotOpenLink),
              ),
            );
          }
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(); // This widget does not need to display anything itself
  }
}
