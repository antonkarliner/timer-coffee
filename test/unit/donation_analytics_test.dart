import 'dart:async';

import 'package:coffee_timer/purchase_manager.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_purchase_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const monthly = 'support_carafe_monthly';
  const tip = 'tip_small_coffee';
  late FakePurchaseStore store;
  late PurchaseManager manager;
  late AnalyticsService analytics;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    analytics = await AnalyticsService.initialize(
      await SharedPreferences.getInstance(),
    );
    store = FakePurchaseStore();
    manager = PurchaseManager.forStore(store);
  });

  tearDown(() async {
    manager.dispose();
    await store.updates.close();
    AnalyticsService.resetForTesting();
  });

  Iterable<Map<String, dynamic>> events(String name) =>
      analytics.bufferedEventsForTesting.where((e) => e['event_name'] == name);

  Future<void> emit(List<PurchaseDetails> items) async {
    store.updates.add(items);
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'pending locks every tier and restore, cancellation only tracks once',
    () async {
      await manager.purchase(product(monthly), entryPoint: 'finish');
      await emit([transaction(monthly, PurchaseStatus.pending)]);
      await manager.purchase(product(tip), entryPoint: 'hub');
      await manager.restore();
      expect(store.purchases, [monthly]);
      expect(store.restores, 0);
      expect(manager.busy, isTrue);
      expect(events('donation_button_tapped'), hasLength(1));
      expect(store.completed, isEmpty);
      final canceled = transaction(
        monthly,
        PurchaseStatus.canceled,
        needsCompletion: true,
      );
      await emit([canceled]);
      expect(manager.busy, isFalse);
      expect(manager.hasNotice, isFalse);
      expect(store.completed, [canceled]);
      expect(events('donation_cancelled').single['category'], 'general');
      expect(events('donation_cancelled').single['properties'], {
        'product_id': monthly,
        'source_screen': 'donation_screen',
        'entry_point': 'finish',
      });
      expect(events('donation_failed'), isEmpty);
      expect(events('donation_completed'), isEmpty);
    },
  );

  test(
    'unrelated deliveries, restore, renewal and replay cannot consume the request',
    () async {
      await manager.purchase(product(monthly), entryPoint: 'finish');
      await emit([
        transaction(monthly, PurchaseStatus.restored),
        transaction(tip, PurchaseStatus.purchased, reference: 't0'),
        transaction(
          monthly,
          PurchaseStatus.purchased,
          reference: 'm0',
          data: '{"transactionReason":"RENEWAL"}',
        ),
        transaction(
          monthly,
          PurchaseStatus.purchased,
          reference: 'm1',
          data: '{"originalTransactionId":"m0"}',
        ),
      ]);
      expect(manager.hasNotice, isFalse);
      expect(manager.busy, isTrue);
      expect(events('donation_completed'), isEmpty);
      final bought = transaction(
        monthly,
        PurchaseStatus.purchased,
        reference: 'm2',
        data: '{"transactionReason":"PURCHASE","originalTransactionId":"m0"}',
        needsCompletion: true,
      );
      await emit([bought]);
      expect(manager.busy, isFalse);
      expect(manager.takeNotice(), PurchaseNotice.thanks);
      expect(store.completed, [bought]);
      await manager.purchase(product(monthly), entryPoint: 'hub');
      await emit([bought]);
      expect(manager.busy, isTrue);
      expect(manager.hasNotice, isFalse);
      expect(events('donation_completed').single['properties'], {
        'product_id': monthly,
        'entry_point': 'finish',
      });
      await emit([transaction(monthly, PurchaseStatus.canceled)]);
    },
  );

  test('replay after failed acknowledgement retries completion only', () async {
    await manager.purchase(product(tip), entryPoint: 'hub');
    final purchased = transaction(
      tip,
      PurchaseStatus.purchased,
      reference: 'abc',
      needsCompletion: true,
    );
    store.completeFails = true;
    await emit([purchased]);
    store.completeFails = false;
    await emit([purchased]);
    expect(events('donation_completed'), hasLength(1));
    expect(manager.takeNotice(), PurchaseNotice.thanks);
    expect(manager.hasNotice, isFalse);
    expect(store.completed, [purchased, purchased]);
    await manager.purchase(product(tip), entryPoint: 'finish');
    await emit([transaction(tip, PurchaseStatus.purchased, reference: 'new')]);
    expect(events('donation_completed'), hasLength(2));
    expect(manager.takeNotice(), PurchaseNotice.thanks);
  });

  test(
    'errors release the lock and produce one failed event, even without IAPError',
    () async {
      await manager.purchase(product(tip), entryPoint: 'about');
      final error = transaction(
        tip,
        PurchaseStatus.error,
        needsCompletion: true,
      );
      await emit([error]);
      expect(store.completed, [error]);
      expect(events('donation_failed').single['properties'], {
        'product_id': tip,
        'entry_point': 'about',
      });
      expect(manager.takeNotice(), PurchaseNotice.failed);
      expect(manager.busy, isFalse);
      await manager.purchase(product(tip), entryPoint: 'finish');
      store.updates.addError(StateError('stream'));
      await Future<void>.delayed(Duration.zero);
      expect(manager.takeNotice(), PurchaseNotice.failed);
      expect(manager.busy, isFalse);
      expect(events('donation_failed'), hasLength(2));
    },
  );

  test(
    'false or thrown initiation unlocks the screen exactly once per try',
    () async {
      store.start = () async => false;
      await manager.purchase(product(tip), entryPoint: 'hub');
      expect(manager.busy, isFalse);
      store.start = () async => throw StateError('failed');
      await manager.purchase(product(monthly), entryPoint: 'finish');
      expect(manager.busy, isFalse);
      expect(events('donation_failed'), hasLength(2));
      expect(manager.takeNotice(), PurchaseNotice.failed);
      expect(manager.takeNotice(), PurchaseNotice.failed);
      expect(manager.hasNotice, isFalse);
    },
  );

  test(
    'stream can finish first without a late platform error clearing the next order',
    () async {
      final started = Completer<bool>();
      store.start = () => started.future;
      final launch = manager.purchase(product(tip), entryPoint: 'finish');
      await emit([transaction(tip, PurchaseStatus.purchased, reference: 'p1')]);
      store.start = null;
      await manager.purchase(product(tip), entryPoint: 'hub');
      started.complete(false);
      await launch;
      expect(manager.busy, isTrue);
      expect(events('donation_failed'), isEmpty);
      expect(manager.takeNotice(), PurchaseNotice.thanks);
      await emit([transaction(tip, PurchaseStatus.canceled)]);
    },
  );

  testWidgets(
    'bounded wait permits another tier without losing delayed attribution',
    (tester) async {
      await manager.purchase(product(monthly), entryPoint: 'finish');
      store.updates.add([transaction(monthly, PurchaseStatus.pending)]);
      await tester.pump();
      await tester.pump(const Duration(minutes: 2));
      expect(manager.busy, isFalse);
      expect(events('donation_failed'), isEmpty);
      await manager.purchase(product(tip), entryPoint: 'hub');
      store.updates.add([
        transaction(monthly, PurchaseStatus.purchased, reference: 'direct'),
      ]);
      await tester.pump();
      expect(manager.busy, isTrue);
      expect(
        events('donation_completed').single['properties']['entry_point'],
        'finish',
      );
      store.updates.add([
        transaction(tip, PurchaseStatus.purchased, reference: 'tip'),
      ]);
      await tester.pump();
      expect(manager.busy, isFalse);
      expect(
        events('donation_completed').last['properties']['entry_point'],
        'hub',
      );
    },
  );

  testWidgets('empty restore or unrelated consumable never reports success', (
    tester,
  ) async {
    for (final restored in <List<PurchaseDetails>>[
      [],
      [transaction(tip, PurchaseStatus.restored)],
    ]) {
      await manager.restore();
      expect(manager.hasNotice, isFalse);
      store.updates.add(restored);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(manager.takeNotice(), PurchaseNotice.noSubscription);
      expect(manager.busy, isFalse);
    }
    expect(analytics.bufferLength, 0);
  });

  test(
    'valid restore can arrive after the call completes and is never a payment',
    () async {
      await manager.restore();
      expect(manager.busy, isTrue);
      final item = transaction(
        monthly,
        PurchaseStatus.restored,
        needsCompletion: true,
      );
      await emit([item]);
      expect(store.completed, [item]);
      expect(manager.takeNotice(), PurchaseNotice.restored);
      expect(manager.busy, isFalse);
      await emit([item]);
      expect(manager.hasNotice, isFalse);
      expect(analytics.bufferLength, 0);
    },
  );

  test(
    'restore only reports success once both the method and stream succeed',
    () async {
      final returning = Completer<void>();
      store.restore = () => returning.future;
      final result = manager.restore();
      await emit([transaction(monthly, PurchaseStatus.restored)]);
      expect(manager.hasNotice, isFalse);
      returning.completeError(StateError('Restore failed'));
      await result;
      expect(manager.takeNotice(), PurchaseNotice.restoreFailed);
      expect(manager.busy, isFalse);
      store.restore = null;
      await manager.restore();
      await emit([transaction(monthly, PurchaseStatus.error)]);
      expect(manager.takeNotice(), PurchaseNotice.restoreFailed);
      await manager.restore();
      store.updates.addError(StateError('stream'));
      await Future<void>.delayed(Duration.zero);
      expect(manager.takeNotice(), PurchaseNotice.restoreFailed);
      expect(manager.busy, isFalse);
      expect(analytics.bufferLength, 0);
    },
  );

  testWidgets(
    'restore deadline releases buttons and ignores a late method return',
    (tester) async {
      final stalled = Completer<void>();
      store.restore = () => stalled.future;
      final original = manager.restore();
      await tester.pump(const Duration(seconds: 45));
      expect(manager.busy, isFalse);
      expect(manager.takeNotice(), PurchaseNotice.restoreFailed);
      store.restore = null;
      await manager.restore();
      stalled.complete();
      await original;
      store.updates.add([transaction(monthly, PurchaseStatus.restored)]);
      await tester.pump();
      expect(manager.takeNotice(), PurchaseNotice.restored);
      expect(manager.hasNotice, isFalse);
    },
  );

  testWidgets(
    'same tier after timeout keeps placements unattributed and counts both once',
    (tester) async {
      await manager.purchase(product(tip), entryPoint: 'finish');
      await tester.pump(const Duration(minutes: 2));
      await manager.purchase(product(tip), entryPoint: 'hub');
      final first = transaction(tip, PurchaseStatus.purchased, reference: 't1');
      store.updates.add([first, first]);
      await tester.pump();
      expect(manager.busy, isTrue);
      expect(manager.takeNotice(), PurchaseNotice.thanks);
      expect(manager.hasNotice, isFalse);
      store.updates.add([
        transaction(tip, PurchaseStatus.purchased, reference: 't2'),
      ]);
      await tester.pump();
      expect(manager.busy, isFalse);
      expect(manager.takeNotice(), PurchaseNotice.thanks);
      expect(
        events(
          'donation_button_tapped',
        ).map((e) => e['properties']['entry_point']),
        ['finish', 'hub'],
      );
      expect(
        events('donation_completed').map((e) => e['properties']['entry_point']),
        ['unattributed', 'unattributed'],
      );
    },
  );

  test(
    'restored transaction replay during a new checkout stays silent',
    () async {
      await emit([
        transaction(monthly, PurchaseStatus.restored, reference: 'prior'),
      ]);
      await manager.purchase(product(monthly), entryPoint: 'hub');
      await emit([
        transaction(monthly, PurchaseStatus.purchased, reference: 'prior'),
      ]);
      expect(manager.busy, isTrue);
      expect(manager.hasNotice, isFalse);
      expect(events('donation_completed'), isEmpty);
      await emit([
        transaction(monthly, PurchaseStatus.purchased, reference: 'new'),
      ]);
      expect(manager.busy, isFalse);
      expect(events('donation_completed'), hasLength(1));
    },
  );
}
