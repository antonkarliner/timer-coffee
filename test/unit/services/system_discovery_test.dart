import 'dart:async';

import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/services/system_discovery.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.coffee.timer/system_discovery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const recipe = {'action': 'recipe', 'id': '105', 'source': 'android_pin'};
  const diary = {'action': 'diary', 'source': 'app_intent'};
  final item = RecipeModel(
    id: '105',
    name: 'One Cup',
    brewingMethodId: 'v60',
    vendorId: 'timercoffee',
    coffeeAmount: 15,
    waterAmount: 250,
    grindSize: 'Fine',
    brewTime: const Duration(minutes: 3),
    shortDescription: '',
    steps: const [],
  );

  Future<void> signal() => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('launchAvailable'),
    ),
    (_) {},
  );

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('drains cold then warm launches once, skips malformed items', () async {
    final pending = <Object>[diary, 2, recipe];
    final seen = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'takeLaunch');
      return pending.isEmpty ? null : pending.removeAt(0);
    });
    final service = SystemDiscovery(
      (launch) async => seen.add(launch.action.name),
    );
    addTearDown(service.dispose);
    expect(seen, isEmpty);
    await service.start();
    expect(seen, ['diary', 'recipe']);
    pending.add(recipe);
    await signal();
    await signal();
    expect(seen, ['diary', 'recipe', 'recipe']);
  });

  test('a signal racing an empty response is preserved', () async {
    final empty = Completer<Object?>();
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      reads++;
      return reads == 1
          ? empty.future
          : reads == 2
          ? diary
          : null;
    });
    final seen = <DiscoveryLaunch>[];
    final service = SystemDiscovery((action) async => seen.add(action));
    addTearDown(service.dispose);
    final draining = service.start();
    await signal();
    empty.complete(null);
    await draining;
    expect(seen.single.action, DiscoveryAction.diary);
    expect(reads, 3);
  });

  test('disposing cancels an outstanding launch on account switch', () async {
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async => pending.future);
    final seen = <DiscoveryLaunch>[];
    final service = SystemDiscovery((action) async => seen.add(action));
    final draining = service.start();
    service.dispose();
    pending.complete(diary);
    await draining;
    expect(seen, isEmpty);
  });

  test(
    'external input cannot select a private ID, link or arbitrary route',
    () {
      for (final raw in [
        {...recipe, 'id': 'usr-user-recipe'},
        {...recipe, 'id': '../profile'},
        {...recipe, 'action': '/donate'},
        {...recipe, 'source': 'unknown'},
        {...diary, 'id': '105'},
        {...diary, 'coffee': 15},
      ]) {
        expect(DiscoveryLaunch.parse(raw), isNull);
      }
    },
  );

  test(
    'only public catalog recipes can be sent to a supported launcher',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final requests = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        requests.add(call);
        return true;
      });
      for (final private in [
        item.copyWith(id: 'usr-owner-token', isPublic: true),
        item.copyWith(vendorId: 'usr-owner'),
        item.copyWith(isImported: true),
        item.copyWith(importId: 'user-id'),
        item.copyWith(originalAuthorId: 'user-id'),
      ]) {
        expect(await SystemDiscovery.canPin(private), isFalse);
        expect(await SystemDiscovery.pinRecipe(private), isFalse);
      }
      expect(requests, isEmpty);
      expect(await SystemDiscovery.canPin(item), isTrue);
      expect(await SystemDiscovery.pinRecipe(item), isTrue);
      expect(requests.map((e) => e.method), ['canPin', 'pinRecipe']);
      expect(requests.last.arguments, {'id': '105', 'name': 'One Cup'});
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(await SystemDiscovery.canPin(item), isFalse);
      expect(requests, hasLength(2));
    },
  );
}
