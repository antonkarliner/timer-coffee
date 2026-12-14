import 'package:coffee_timer/purchase_manager.dart';
import 'package:coffee_timer/services/supporter_status_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_purchase_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePurchaseStore store;
  late PurchaseManager manager;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = FakePurchaseStore();
    manager = PurchaseManager.forStore(store);
  });

  tearDown(() async {
    manager.dispose();
    await store.updates.close();
  });

  /// The purchase-path write is fire-and-forget; with the in-memory mock
  /// store the future settles on the microtask queue, so draining the event
  /// loop twice is enough for the value to be observable.
  Future<void> flushAsyncWrites() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  test('hasSupported starts false and recordSupported makes it true', () async {
    final service = SupporterStatusService();
    expect(service.hasSupported, isFalse);

    await service.recordSupported();
    expect(service.hasSupported, isTrue);

    // Idempotent: recording twice is harmless.
    await service.recordSupported();
    expect(service.hasSupported, isTrue);
  });

  test('the stored value is exactly supporter_has_supported = true', () async {
    final service = SupporterStatusService();
    await service.recordSupported();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('supporter_has_supported'), isTrue);
  });

  test(
    'a purchased tip event through the purchase stream sets the flag',
    () async {
      store.updates.add([
        transaction('tip_small_coffee', PurchaseStatus.purchased),
      ]);
      await flushAsyncWrites();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
    },
  );

  test(
    'a purchased monthly event through the purchase stream sets the flag',
    () async {
      store.updates.add([
        transaction('support_carafe_monthly', PurchaseStatus.purchased),
      ]);
      await flushAsyncWrites();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
    },
  );

  test(
    'a purchased event sets the flag with no screen callback registered',
    () async {
      store.updates.add([
        transaction('tip_medium_coffee', PurchaseStatus.purchased),
      ]);
      await flushAsyncWrites();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
    },
  );

  test('error and canceled events do not set the flag', () async {
    store.updates.add([
      transaction('tip_small_coffee', PurchaseStatus.error),
      transaction('tip_small_coffee', PurchaseStatus.canceled),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isNull);
    expect(prefs.getKeys(), isEmpty);
  });

  test('a restored purchase event sets the flag', () async {
    store.updates.add([
      transaction('support_pourover_monthly', PurchaseStatus.restored),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
  });

  test('a restored event still fires no screen callback', () async {
    store.updates.add([
      transaction('support_pourover_monthly', PurchaseStatus.restored),
    ]);
    await flushAsyncWrites();

    expect(manager.hasNotice, isFalse);
  });
}
