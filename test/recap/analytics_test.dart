import 'package:coffee_timer/services/analytics_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AnalyticsService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = await AnalyticsService.initialize(
      await SharedPreferences.getInstance(),
    );
  });
  tearDown(AnalyticsService.resetForTesting);

  test('every Wild Brews event is general and respects both switches', () async {
    void record() {
      for (final event in WildBrewsEvent.values) {
        event.track();
      }
    }

    record();
    expect(service.bufferLength, WildBrewsEvent.values.length);
    for (final e in service.bufferedEventsForTesting) {
      expect(e['category'], 'general');
    }
    await service.setGeneralEnabled(false);
    expect(service.bufferLength, 0);
    record();
    expect(service.bufferLength, 0);
    await service.setGeneralEnabled(true);
    service.setGlobalKillSwitch(true);
    record();
    expect(service.bufferLength, 0);
  });

  test('only action and print type leave the device', () async {
    final sent = <Map<String, dynamic>>[];
    AnalyticsService.sendOverride = (batch) async => sent.addAll(batch);
    service.track('wild_brews_share', properties: {
      'action': 'dismissed',
      'format': 'invitation',
      'initials': 'AB',
      'image': 'secret',
      'note': 'private',
      'raw': 'recipient',
    });
    service.track('wild_brews_card', properties: {
      'action': 'flipped',
      'format': 'year',
      'card': 110,
    });
    service.track('wild_brews_mail', properties: {
      'action': 'flipped',
      'id': 42,
      'letter': 'private',
    });
    service.track('wild_brews_share', properties: {
      'action': false,
      'format': 'private',
    });
    await service.flushNow();
    expect(sent.map((e) => e['properties']), [
      {'action': 'dismissed', 'format': 'invitation'},
      {'action': 'flipped'},
      null,
      null,
    ]);
  });
}
