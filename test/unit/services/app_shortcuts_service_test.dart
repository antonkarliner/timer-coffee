import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/services/app_shortcuts_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // No federated platform implementation registers in a unit test, so
  // QuickActions() falls back to MethodChannelQuickActions, which talks on
  // this channel.
  const channel = MethodChannel('plugins.flutter.io/quick_actions');

  final channelCalls = <MethodCall>[];

  void recordCalls() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          return null;
        });
  }

  /// Drives the Dart-side handler the plugin registers in `initialize`,
  /// the way a warm-start `launch` push arrives from native code.
  Future<void> simulateNativeLaunch(String type) {
    return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('launch', type),
          ),
          (ByteData? data) {},
        );
  }

  /// Lets the service's launch handling settle: the plugin invokes the
  /// handler without awaiting it, and a last-recipe delivery resolves its
  /// path asynchronously before it is delivered or queued.
  Future<void> flushLaunchHandling() => Future<void>.delayed(Duration.zero);

  setUp(() {
    channelCalls.clear();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('iOS preserves localized titles and the recipe subtitle', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    recordCalls();
    final service = AppShortcutsService();
    await service.setShortcuts(
      lastRecipeTitle: 'Last recipe',
      myBeansTitle: 'My Beans',
      lastRecipe: (methodId: 'v60', name: 'V60', isCatalog: true),
      diaryTitle: 'Brew Diary',
    );

    expect(channelCalls, hasLength(1));
    expect(channelCalls.single.method, 'setShortcutItems');
    expect(channelCalls.single.arguments, [
      {
        'type': 'last_recipe',
        'localizedTitle': 'Last recipe',
        'localizedSubtitle': 'V60',
        'icon': 'coffeico_f105',
      },
      {
        'type': 'my_beans',
        'localizedTitle': 'My Beans',
        'icon': 'coffeico_f10d',
      },
      {
        'type': 'brew_diary',
        'localizedTitle': 'Brew Diary',
        'icon': 'material_library_books',
      },
    ]);
  });

  test(
    'iOS hides both personal details on opt-out but keeps the action',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      recordCalls();
      final service = AppShortcutsService(
        resolveLastRecipePath: () async => '/recipes/chemex/local',
      );
      final delivered = <String>[];
      await service.initialize(delivered.add);
      service.routerReady();
      for (final enabled in [true, false, true]) {
        if (!enabled) {
          await AppShortcutsService.clearIosMenu();
          expect(channelCalls.last.method, 'clearShortcutItems');
        }
        await service.setShortcuts(
          lastRecipeTitle: 'Last recipe',
          myBeansTitle: 'My Beans',
          lastRecipe: (methodId: 'chemex', name: 'My brew', isCatalog: false),
          showPersonalRecipes: enabled,
        );
        final items = channelCalls.last.arguments as List<dynamic>;
        expect(items.first, {
          'type': 'last_recipe',
          'localizedTitle': 'Last recipe',
          if (enabled) 'localizedSubtitle': 'My brew',
          'icon': enabled ? 'coffeico_f102' : 'coffeico_f10a',
        });
        if (!enabled) {
          await simulateNativeLaunch('last_recipe');
          await flushLaunchHandling();
          expect(delivered, ['/recipes/chemex/local']);
        }
      }
    },
  );

  test('iOS publishes bundled template assets for every brewer', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    recordCalls();
    final service = AppShortcutsService();
    final methods =
        jsonDecode(
              File('assets/data/seed/brewing_methods.json').readAsStringSync(),
            )
            as List<dynamic>;
    final ids = methods.map((m) => m['brewing_method_id'] as String);
    final checked = <String>{};
    for (final method in [...ids, 'fellowstagg', 'unknown']) {
      await service.setShortcuts(
        lastRecipeTitle: 'Last recipe',
        myBeansTitle: 'My Beans',
        diaryTitle: 'Brew Diary',
        lastRecipe: (methodId: method, name: '', isCatalog: true),
      );
      final items = channelCalls.last.arguments as List<dynamic>;
      if (method == 'unknown') {
        expect(items.first['icon'], 'coffeico_f10a');
      }
      for (final item in items) {
        final icon = item['icon'] as String;
        if (!checked.add(icon)) continue;
        final dir = 'ios/Runner/Assets.xcassets/Shortcuts/$icon.imageset';
        final asset = jsonDecode(File('$dir/Contents.json').readAsStringSync());
        expect(asset['properties']['template-rendering-intent'], 'template');
        final file = asset['images'].single['filename'];
        expect(File('$dir/$file').readAsStringSync(), contains('<path'));
      }
    }
  });

  test('omits the last-recipe shortcut when there is no last brew', () async {
    recordCalls();
    final service = AppShortcutsService();
    await service.setShortcuts(
      lastRecipeTitle: 'Last recipe',
      myBeansTitle: 'My Beans',
    );

    final items = channelCalls.single.arguments as List<dynamic>;
    expect(items, hasLength(1));
    expect(items.map((item) => item['type']), ['my_beans']);
  });

  test('unsupported platform makes no calls', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    recordCalls();
    final service = AppShortcutsService(
      resolveLastRecipePath: () async => '/recipes/v60/recipe-1',
    );
    await service.initialize((path) {});
    await service.setShortcuts(
      lastRecipeTitle: 'Last recipe',
      myBeansTitle: 'My Beans',
    );

    expect(channelCalls, isEmpty);
  });

  test('a launch action of each type yields its route path', () async {
    recordCalls();
    final service = AppShortcutsService(
      resolveLastRecipePath: () async => '/recipes/v60/recipe-1',
    );
    final delivered = <String>[];
    await service.initialize(delivered.add);
    service.routerReady();

    await simulateNativeLaunch('start_brewing');
    await simulateNativeLaunch('last_recipe');
    await simulateNativeLaunch('my_beans');
    await flushLaunchHandling();

    expect(delivered, ['/', '/recipes/v60/recipe-1', '/beans']);
  });

  test(
    'brew again and diary preserve cold launch ordering and fit the launcher',
    () async {
      recordCalls();
      final service = AppShortcutsService();
      final delivered = <String>[];
      await service.initialize(delivered.add);
      await simulateNativeLaunch('brew_again');
      await simulateNativeLaunch('brew_diary');
      expect(delivered, isEmpty);
      service.routerReady();
      expect(delivered, [AppShortcutsService.shortcutBrewAgain, '/brewdiary']);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      for (final limit in [2, 3]) {
        await service.setShortcuts(
          lastRecipeTitle: 'Last recipe',
          myBeansTitle: 'Beans',
          diaryTitle: 'Diary',
          brewAgainTitle: 'Brew again',
          limit: limit,
        );
        final items = channelCalls.last.arguments as List<dynamic>;
        expect(items.map((item) => item['type']), [
          'my_beans',
          'brew_again',
          if (limit == 3) 'brew_diary',
        ]);
      }
    },
  );

  test('Android fills the available slots without Start brewing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    recordCalls();
    final service = AppShortcutsService();
    for (final limit in [2, 3, 4]) {
      await service.setShortcuts(
        lastRecipeTitle: 'Last recipe',
        lastRecipe: (methodId: 'v60', name: 'V60', isCatalog: true),
        myBeansTitle: 'Beans',
        diaryTitle: 'Diary',
        brewAgainTitle: 'Brew again',
        limit: limit,
      );
      final items = channelCalls.last.arguments as List<dynamic>;
      expect(items.map((item) => item['type']), [
        'last_recipe',
        'my_beans',
        if (limit >= 3) 'brew_again',
        if (limit >= 4) 'brew_diary',
      ]);
      for (final item in items) {
        expect(item['icon'], 'ic_shortcut_${item['type']}');
        expect(item.containsKey('localizedSubtitle'), isFalse);
      }
    }
  });

  test('an unknown shortcut type is dropped', () async {
    recordCalls();
    final service = AppShortcutsService();
    final delivered = <String>[];
    await service.initialize(delivered.add);
    service.routerReady();

    await simulateNativeLaunch('some_other_app_action');

    expect(delivered, isEmpty);
  });

  test('a launch before the router is ready is delivered once it is', () async {
    recordCalls();
    final service = AppShortcutsService(
      resolveLastRecipePath: () async => '/recipes/v60/recipe-1',
    );
    final delivered = <String>[];
    // A cold start delivers the launch action during initialize, before the
    // first frame has built the router's navigator.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          return call.method == 'getLaunchAction' ? 'my_beans' : null;
        });
    await service.initialize(delivered.add);

    expect(delivered, isEmpty,
        reason: 'nothing may open before the router exists');

    service.routerReady();
    expect(delivered, ['/beans']);
  });

  test('a cold-start launch resolves its path from the resolver', () async {
    recordCalls();
    final service = AppShortcutsService(
      resolveLastRecipePath: () async => '/recipes/v60/recipe-1',
    );
    final delivered = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          return call.method == 'getLaunchAction' ? 'last_recipe' : null;
        });
    await service.initialize(delivered.add);
    await flushLaunchHandling();
    service.routerReady();

    expect(delivered, ['/recipes/v60/recipe-1']);
  });

  test('no last-recipe path drops the last-recipe launch', () async {
    recordCalls();
    final service = AppShortcutsService(resolveLastRecipePath: () async => null);
    final delivered = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          return call.method == 'getLaunchAction' ? 'last_recipe' : null;
        });
    await service.initialize(delivered.add);
    await flushLaunchHandling();
    service.routerReady();
    await flushLaunchHandling();

    expect(delivered, isEmpty);
  });

  test('launches pushed before the router is ready are queued in order', () async {
    recordCalls();
    final service = AppShortcutsService();
    final delivered = <String>[];
    await service.initialize(delivered.add);

    // iOS pushes the cold-start action once the scene is active, which is
    // before the first frame has built the router's navigator.
    await simulateNativeLaunch('my_beans');
    await simulateNativeLaunch('start_brewing');

    expect(delivered, isEmpty,
        reason: 'nothing may open before the router exists');

    service.routerReady();
    expect(delivered, ['/beans', '/'], reason: 'launches keep their order');

    service.routerReady();
    expect(delivered, ['/beans', '/'],
        reason: 'a second routerReady delivers nothing');
  });

  test('one Android launch handed over twice opens once', () async {
    recordCalls();
    // Android pushes the action when the activity attaches and also returns
    // it from getLaunchAction, which the plugin calls inside initialize.
    var launchAction = 'my_beans';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          if (call.method != 'getLaunchAction') return null;
          await simulateNativeLaunch(launchAction);
          return launchAction;
        });
    for (final (action, path) in const [
      ('my_beans', '/beans'),
      ('start_brewing', '/'),
      ('last_recipe', '/recipes/v60/recipe-1'),
    ]) {
      launchAction = action;
      final delivered = <String>[];
      final service = AppShortcutsService(
        resolveLastRecipePath: () async => '/recipes/v60/recipe-1',
      );
      await service.initialize(delivered.add);
      await flushLaunchHandling();

      expect(delivered, isEmpty, reason: '$action: nothing before the router');

      service.routerReady();
      expect(delivered, [path], reason: action);
    }
  });

  test('the repeat is dropped when the router becomes ready in between', () async {
    recordCalls();
    // The buffered push is drained while initialize still waits for the
    // launch action, and a frame in between can deliver the queue before
    // the same action is returned.
    final delivered = <String>[];
    late AppShortcutsService service;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          if (call.method != 'getLaunchAction') return null;
          await simulateNativeLaunch('my_beans');
          service.routerReady();
          return 'my_beans';
        });
    service = AppShortcutsService();

    await service.initialize(delivered.add);
    await flushLaunchHandling();

    expect(delivered, ['/beans']);
  });

  test('the repeat is dropped when the recipe lookup ends after the router', () async {
    recordCalls();
    final lookup = Completer<String?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          if (call.method != 'getLaunchAction') return null;
          await simulateNativeLaunch('last_recipe');
          return 'last_recipe';
        });
    final delivered = <String>[];
    final service = AppShortcutsService(resolveLastRecipePath: () => lookup.future);

    await service.initialize(delivered.add);
    await flushLaunchHandling();
    service.routerReady();
    expect(delivered, isEmpty, reason: 'both hand-overs wait for the lookup');

    lookup.complete('/recipes/v60/recipe-1');
    await flushLaunchHandling();

    expect(delivered, ['/recipes/v60/recipe-1']);
  });

  test('the same shortcut tapped twice after startup opens twice', () async {
    recordCalls();
    final service = AppShortcutsService();
    final delivered = <String>[];
    await service.initialize(delivered.add);
    service.routerReady();

    await simulateNativeLaunch('my_beans');
    await simulateNativeLaunch('my_beans');
    await flushLaunchHandling();

    expect(delivered, ['/beans', '/beans']);
  });

  test('clear removes every shortcut from the launcher', () async {
    recordCalls();
    final service = AppShortcutsService();
    await service.setShortcuts(
      lastRecipeTitle: 'Last recipe',
      myBeansTitle: 'My Beans',
    );
    channelCalls.clear();

    await service.clear();

    expect(channelCalls.map((call) => call.method), ['clearShortcutItems']);
  });

  test('clear makes no call on an unsupported platform', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    recordCalls();
    final service = AppShortcutsService();

    await service.clear();

    expect(channelCalls, isEmpty);
  });
}
