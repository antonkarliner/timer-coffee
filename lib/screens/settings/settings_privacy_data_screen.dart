import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';

import 'library_check_screen.dart';
import '../../l10n/app_localizations.dart';
import '../../models/bean_recommendation_model.dart';
import '../../providers/recommendation_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/feature_flags/feature_flags_repository.dart';
import '../../services/personal_recipe_discovery.dart';
import '../../services/settings_analytics.dart';
import '../../theme/design_tokens.dart';
import '../../widgets/app_bar_title.dart';
import '../../widgets/markdown/app_markdown_style.dart';
import '../../widgets/settings/data_export_section.dart';
import '../../widgets/settings/settings_list.dart';
import '../../widgets/smart_back_button.dart';

/// Privacy & data settings page (Settings → Privacy & data): the three
/// usage-analytics switches, data export, personal recipe discovery and
/// the bundled privacy policy.
@RoutePage()
class SettingsPrivacyDataScreen extends StatelessWidget {
  const SettingsPrivacyDataScreen({super.key});

  /// Keeps the generated parameterless route intact while allowing widget
  /// tests to exercise the build-time debug tool.
  @visibleForTesting
  static bool? forYouDebugOverride;

  static bool get _forYouDebug =>
      forYouDebugOverride ?? const bool.fromEnvironment('FOR_YOU_DEBUG');

  String _debugSubtitle(RecommendationProvider provider) {
    final at = provider.lastGenerateAt?.toLocal();
    final time = at == null
        ? '-'
        : '${at.hour.toString().padLeft(2, '0')}:'
              '${at.minute.toString().padLeft(2, '0')}';
    final status = provider.lastGenerateFailed
        ? 'failed'
        : switch (provider.lastGenerateStatus) {
            BeanRecommendationStatus.insufficientHistory =>
              'insufficient_history',
            BeanRecommendationStatus.noSupply => 'no_supply',
            BeanRecommendationStatus.ok => 'ok',
            BeanRecommendationStatus.unknown => 'unknown',
            null => '-',
          };
    return 'state: ${provider.state.name} · '
        'reason: ${provider.unavailableStatus ?? '-'} · '
        'items: ${provider.items.length} · last: $status $time';
  }

  // Product decision D6a: nothing is ever reported about the general switch,
  // in either direction — hence no handler-side analytics at all. The brews
  // and beans switches ARE reported, after the change has been applied, so
  // `setting_changed` (category `general`) is dropped by the service's own
  // category check whenever general analytics is off. That is intended; do
  // not work around it.
  Future<void> _setBrews(AnalyticsService analytics, bool value) async {
    final previous = analytics.brewsEnabled;
    await analytics.setBrewsEnabled(value);
    SettingsAnalytics.settingChanged(
      key: SettingKey.analyticsBrews,
      value: SettingsAnalytics.onOff(value),
      previous: SettingsAnalytics.onOff(previous),
      source: SettingSource.settings,
    );
  }

  Future<void> _setBeans(AnalyticsService analytics, bool value) async {
    final previous = analytics.beansEnabled;
    await analytics.setBeansEnabled(value);
    SettingsAnalytics.settingChanged(
      key: SettingKey.analyticsBeans,
      value: SettingsAnalytics.onOff(value),
      previous: SettingsAnalytics.onOff(previous),
      source: SettingSource.settings,
    );
  }

  Future<void> _setGeneral(AnalyticsService analytics, bool value) async {
    await analytics.setGeneralEnabled(value);
  }

  Future<void> _setDiscovery(
    BuildContext context,
    PersonalRecipeDiscovery discovery,
    bool value,
  ) async {
    if (await discovery.setEnabled(value) || !context.mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final current = discovery.enabled;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.settingsPersonalRecipeDiscoveryFailed),
        action: SnackBarAction(
          label: l10n.retry,
          onPressed: () {
            // Retry removal directly without toggling personal results on.
            if (context.mounted && discovery.enabled == current) {
              _setDiscovery(context, discovery, value);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final analytics = context.watch<AnalyticsService>();
    final discovery = context.watch<PersonalRecipeDiscovery?>();
    final flags = context.watch<Map<String, bool>?>();
    final suggestionsAvailable =
        _forYouDebug || (flags?[FeatureFlagKeys.beanRecommendations] ?? false);
    final recommendations = suggestionsAvailable
        ? context.watch<RecommendationProvider>()
        : null;
    recommendations?.ensurePreferenceLoaded();

    return SettingsPageScaffold(
      title: l10n.settingsPrivacyDataTitle,
      titleIcon: Icons.shield_outlined,
      children: [
        SettingsSection(
          header: l10n.settingsUsageAnalyticsHeader,
          footer: l10n.settingsUsageAnalyticsFooter,
          children: [
            SettingsSwitchRow(
              identifier: 'settingsAnalyticsBrewsSwitch',
              title: l10n.settingsAnalyticsBrews,
              subtitle: l10n.settingsAnalyticsBrewsSubtitle,
              value: analytics.brewsEnabled,
              onChanged: (value) => _setBrews(analytics, value),
            ),
            SettingsSwitchRow(
              identifier: 'settingsAnalyticsBeansSwitch',
              title: l10n.settingsAnalyticsBeans,
              subtitle: l10n.settingsAnalyticsBeansSubtitle,
              value: analytics.beansEnabled,
              onChanged: (value) => _setBeans(analytics, value),
            ),
            SettingsSwitchRow(
              identifier: 'settingsAnalyticsGeneralSwitch',
              title: l10n.settingsAnalyticsGeneral,
              subtitle: l10n.settingsAnalyticsGeneralSubtitle,
              value: analytics.generalEnabled,
              onChanged: (value) => _setGeneral(analytics, value),
            ),
          ],
        ),
        // Always occupy this slot. Dropping the entry would shift "Your
        // data" to another index and remount it, losing the export section's
        // state (the remount trap in CLAUDE.md).
        if (recommendations == null)
          const SizedBox.shrink()
        else
          SettingsSection(
            children: [
              if (recommendations.preferenceKnown)
                SettingsSwitchRow(
                  identifier: 'settingsBeanSuggestionsSwitch',
                  title: l10n.forYouSettingTitle,
                  subtitle: l10n.forYouSettingSubtitle,
                  value: !recommendations.optedOut,
                  onChanged: (value) async {
                    await recommendations.setOptedOut(!value);
                    if (recommendations.optedOut == value) return;
                    AnalyticsService.maybeInstance?.track(
                      'for_you_setting_toggled',
                      properties: {'enabled': value, 'source': 'settings'},
                    );
                  },
                )
              else
                const SizedBox.shrink(),
              // Debug tools use hard-coded English, like DebugNotificationPanel.
              if (_forYouDebug)
                SettingsActionRow(
                  identifier: 'settingsDebugRefreshSuggestions',
                  title: 'Debug: refresh suggestions',
                  subtitle: _debugSubtitle(recommendations),
                  onTap: () => recommendations.refresh(
                    Localizations.localeOf(context).toLanguageTag(),
                  ),
                ),
            ],
          ),
        SettingsSection(
          header: l10n.settingsYourDataHeader,
          headerWidget:
              !kIsWeb &&
                  (defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS)
              ? LibraryCheckHeading(title: l10n.settingsYourDataHeader)
              : null,
          children: [
            const DataExportSection(),
            if (discovery != null && discovery.supported)
              SettingsSwitchRow(
                identifier: 'settingsPersonalRecipeDiscoverySwitch',
                title: l10n.settingsPersonalRecipeDiscovery,
                subtitle: defaultTargetPlatform == TargetPlatform.iOS
                    ? l10n.settingsPersonalRecipeDiscoveryIos
                    : l10n.settingsPersonalRecipeDiscoveryAndroid,
                value: discovery.enabled,
                onChanged: (value) => _setDiscovery(context, discovery, value),
              ),
            SettingsNavRow(
              identifier: 'settingsPrivacyPolicyRow',
              title: l10n.privacyPolicyTitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const _PrivacyPolicyPage(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Full-screen rendering of the bundled privacy policy document.
///
/// A private page pushed with a plain [MaterialPageRoute] (no AutoRoute): it
/// has no deep link of its own and is only ever reached from this page. The
/// document is the same asset the Info screen shows — web vs. native — but
/// here it scrolls the full height instead of the Info screen's half-screen
/// cap.
class _PrivacyPolicyPage extends StatefulWidget {
  const _PrivacyPolicyPage();

  @override
  State<_PrivacyPolicyPage> createState() => _PrivacyPolicyPageState();
}

class _PrivacyPolicyPageState extends State<_PrivacyPolicyPage> {
  Future<String>? _policy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Load once, here rather than in initState: DefaultAssetBundle.of needs
    // an inherited-widget lookup, which initState must not perform.
    _policy ??= DefaultAssetBundle.of(context).loadString(
      kIsWeb
          ? 'assets/data/privacy_policy_web.md'
          : 'assets/data/privacy_policy.md',
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      appBar: AppBar(
        leading: Semantics(
          identifier: 'privacyPolicyBackButton',
          button: true,
          container: true,
          child: const SmartBackButton(),
        ),
        title: AppBarTitle(
          text: l10n.privacyPolicyTitle,
          icon: Icons.shield_outlined,
        ),
      ),
      body: FutureBuilder<String>(
        future: _policy,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            // Markdown scrolls itself (shrinkWrap defaults to false), so it
            // shows the whole document, not the Info screen's half cap. The
            // sheet is the Help Center article style, with the same padding.
            // The document is English-only, so it keeps English direction.
            return Directionality(
              textDirection: TextDirection.ltr,
              child: Markdown(
                data: snapshot.data!,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.base,
                  AppSpacing.sm,
                  AppSpacing.base,
                  AppSpacing.lg,
                ),
                styleSheet: appMarkdownStyleSheet(Theme.of(context)),
              ),
            );
          }
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsetsDirectional.all(AppSpacing.base),
              child: Text(l10n.privacyPolicyLoadFailed),
            );
          }
          return const Center(child: CircularProgressIndicator());
        },
      ),
    );
  }
}
