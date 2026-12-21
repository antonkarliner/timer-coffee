part of 'analytics_service.dart';

/// Fixed labels only. Card numbers and letter contents can reveal brew history.
enum WildBrewsEvent {
  storyStarted('wild_brews_story', 'started'),
  storyFinished('wild_brews_story', 'finished'),
  albumViewed('wild_brews_album', 'viewed'),
  packKept('wild_brews_pack', 'kept'),
  packOpened('wild_brews_pack', 'opened'),
  packReopened('wild_brews_pack', 'reopened'),
  archiveOpened('wild_brews_pack', 'archive_opened'),
  cardSelected('wild_brews_card', 'selected'),
  cardBrowsed('wild_brews_card', 'browsed'),
  cardFlipped('wild_brews_card', 'flipped'),
  cardPower('wild_brews_card', 'power'),
  cardPinned('wild_brews_card', 'pinned'),
  cardUnpinned('wild_brews_card', 'unpinned'),
  studioOpened('wild_brews_share', 'studio_opened'),
  shareRequested('wild_brews_share', 'requested'),
  shareSuccess('wild_brews_share', 'success'),
  shareDismissed('wild_brews_share', 'dismissed'),
  shareUnavailable('wild_brews_share', 'unavailable'),
  shareFailed('wild_brews_share', 'failed'),
  mailShown('wild_brews_mail', 'finish_shown'),
  mailTapped('wild_brews_mail', 'finish_tapped'),
  mailNotification('wild_brews_mail', 'notification_tapped'),
  mailAlbum('wild_brews_mail', 'album_tapped'),
  mailOpened('wild_brews_mail', 'opened');

  const WildBrewsEvent(this.eventName, this.action);
  final String eventName, action;

  void track({WildBrewsPrint? print}) {
    AnalyticsService.maybeInstance?.track(eventName, properties: {
      'action': action,
      if (print != null) 'format': print.name,
    });
  }
}

enum WildBrewsPrint { card, invitation, year }
