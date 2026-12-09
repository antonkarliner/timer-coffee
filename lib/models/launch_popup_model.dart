class LaunchPopupModel {
  final int id;
  final String content;
  final String locale;
  final DateTime createdAt;
  final String platform; // 'ios' | 'android' | 'web' | 'all'
  final String? hookType;
  final double? goalAmountUsd;
  final double? progressAmountUsd;
  final DateTime? campaignEndsAt;
  final String? title;

  LaunchPopupModel({
    required this.id,
    required this.content,
    required this.locale,
    required this.createdAt,
    required this.platform,
    this.hookType,
    this.goalAmountUsd,
    this.progressAmountUsd,
    this.campaignEndsAt,
    this.title,
  });

  bool get isCampaign => hookType != null;

  bool get isCampaignActive =>
      isCampaign &&
      (campaignEndsAt == null ||
          campaignEndsAt!.isAfter(DateTime.now().toUtc()));

  /// Construct from a Supabase row/map. Normalizes platform to one of
  /// 'ios', 'android', 'web', 'all' and defaults to 'all' for null/unknown.
  ///
  /// There is no client-side allowlist on `hook_type`: any non-empty value
  /// (trimmed, lowercased) is kept, so a campaign created in Supabase with
  /// a hook_type this build has never seen still shows its Donate CTA and
  /// goal bar instead of silently degrading to an ordinary popup until the
  /// next app release. The database CHECK constraint, the admin edge
  /// function and the admin dropdown remain the gatekeepers of which
  /// values can exist. This reverses the fail-closed rule of plans 052 A3
  /// and 054 Item B (an unknown hook becomes an ordinary popup, so that
  /// server-side data cannot change an older build in the highest-earning
  /// channel): for a donation campaign, failing closed removes the CTA
  /// from every shipped build until an app release. It relies on the
  /// column's contract that a non-null hook_type is always a donation
  /// campaign; a hook that is not one needs a branch here, shipped in an
  /// app release.
  factory LaunchPopupModel.fromMap(Map<String, dynamic> map) {
    final rawPlatform = (map['platform'] as String?)?.toLowerCase() ?? 'all';
    final normalizedPlatform =
        ['ios', 'android', 'web', 'all'].contains(rawPlatform)
        ? rawPlatform
        : 'all';
    final rawHookType = (map['hook_type'] as String?)?.trim().toLowerCase();
    // an empty/whitespace hook_type must behave exactly like no hook_type
    final hookType =
        (rawHookType == null || rawHookType.isEmpty) ? null : rawHookType;

    double? parseAmount(dynamic value) {
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value);
      return null;
    }

    DateTime? parseCampaignEnd(dynamic value) {
      if (value is! String) return null;
      return DateTime.tryParse(value)?.toUtc();
    }

    final rawTitle = (map['title'] as String?)?.trim();
    // an empty/whitespace title must behave exactly like no title
    final title = (rawTitle == null || rawTitle.isEmpty) ? null : rawTitle;

    return LaunchPopupModel(
      id: map['id'] as int,
      content: map['content'] as String,
      locale: map['locale'] as String,
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      platform: normalizedPlatform,
      hookType: hookType,
      goalAmountUsd: parseAmount(map['goal_amount_usd']),
      progressAmountUsd: parseAmount(map['progress_amount_usd']),
      campaignEndsAt: parseCampaignEnd(map['campaign_ends_at']),
      title: title,
    );
  }
}
