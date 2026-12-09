import 'package:coffee_timer/purchase_manager.dart';
import 'package:coffee_timer/services/supporter_status_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Unsupported platform, so constructing PurchaseManager never touches the
  // in_app_purchase plugin; processPurchaseUpdatesForTesting drives the
  // listener directly.
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
  });

  PurchaseDetails purchaseDetails(String productID, PurchaseStatus status) {
    return PurchaseDetails(
      productID: productID,
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: '',
        source: 'test',
      ),
      transactionDate: null,
      status: status,
    );
  }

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

  test('a purchased tip event through the purchase stream sets the flag', () async {
    PurchaseManager().processPurchaseUpdatesForTesting([
      purchaseDetails('tip_small_coffee', PurchaseStatus.purchased),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
  });

  test('a purchased monthly event through the purchase stream sets the flag',
      () async {
    PurchaseManager().processPurchaseUpdatesForTesting([
      purchaseDetails('support_carafe_monthly', PurchaseStatus.purchased),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
  });

  test(
      'a purchased event sets the flag with no screen callback registered',
      () async {
    final manager = PurchaseManager();
    expect(manager.onProductDelivered, isNull);

    manager.processPurchaseUpdatesForTesting([
      purchaseDetails('tip_medium_coffee', PurchaseStatus.purchased),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
  });

  test('error and canceled events do not set the flag', () async {
    PurchaseManager().processPurchaseUpdatesForTesting([
      purchaseDetails('tip_small_coffee', PurchaseStatus.error),
      purchaseDetails('tip_small_coffee', PurchaseStatus.canceled),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isNull);
    expect(prefs.getKeys(), isEmpty);
  });

  test('a restored purchase event sets the flag', () async {
    PurchaseManager().processPurchaseUpdatesForTesting([
      purchaseDetails('support_pourover_monthly', PurchaseStatus.restored),
    ]);
    await flushAsyncWrites();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SupporterStatusService.hasSupportedKey), isTrue);
  });

  test('a restored event still fires no screen callback', () async {
    final manager = PurchaseManager();
    var callbacks = 0;
    manager.setDeliverProductCallback((_) => callbacks++);
    manager.setPurchaseErrorCallback((_) => callbacks++);
    manager.setPurchaseCancelledCallback((_) => callbacks++);
    addTearDown(() {
      manager.setDeliverProductCallback(null);
      manager.setPurchaseErrorCallback(null);
      manager.setPurchaseCancelledCallback(null);
    });

    manager.processPurchaseUpdatesForTesting([
      purchaseDetails('support_pourover_monthly', PurchaseStatus.restored),
    ]);
    await flushAsyncWrites();

    expect(callbacks, 0);
  });
}
