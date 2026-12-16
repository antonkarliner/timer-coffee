import 'package:auto_route/auto_route.dart';

import 'analytics_service.dart';

/// Stable placement IDs shared by navigation and the donation analytics funnel.
enum SupportEntryPoint {
  hub('hub'),
  finish('finish'),
  finishMilestone10('finish_milestone_10'),
  about('about'),
  recap2024('yearly_recap_2024'),
  recap2025('yearly_recap_2025'),
  recap2026('yearly_recap_2026'),
  launchCampaign('launch_campaign'),
  finishCampaign('finish_campaign');

  const SupportEntryPoint(this.id);
  final String id;

  void open(StackRouter router) {
    AnalyticsService.maybeInstance?.track(
      'donation_entry_tapped',
      properties: {'entry_point': id},
    );
    router.pushPath('/donate?from=$id');
  }

  static String fromRoute(Object? value) =>
      value is String && values.any((point) => point.id == value)
      ? value
      : 'direct';
}
