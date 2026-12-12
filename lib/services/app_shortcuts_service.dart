// lib/services/app_shortcuts_service.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:quick_actions/quick_actions.dart';

/// Home-screen quick actions (iOS) and app shortcuts (Android) — audit
/// finding S08-20. A thin wrapper over `package:quick_actions` so the app
/// deals in route paths only: [initialize] registers the launch handler and
/// hands it the route path a tapped shortcut stands for, and [setShortcuts]
/// publishes the three items. No-op everywhere but Android and iOS — the
/// plugin has no web implementation, so nothing here may be reached on the
/// web (the app state never constructs the service there).
class AppShortcutsService {
  AppShortcutsService({
    QuickActions quickActions = const QuickActions(),
    Future<String?> Function()? resolveLastRecipePath,
  }) : _quickActions = quickActions,
       _resolveLastRecipePath = resolveLastRecipePath;

  final QuickActions _quickActions;

  /// Resolves the "last recipe" route path at launch time. A cold start
  /// delivers the launch action before [setShortcuts] has ever run in this
  /// process, so the path cannot be remembered from an earlier call; the app
  /// injects a closure over its database.
  final Future<String?> Function()? _resolveLastRecipePath;

  /// The launch handler the app passed to [initialize].
  void Function(String routePath)? _onLaunch;

  /// Launch paths that arrived before [routerReady]. A cold start delivers
  /// the action while the native code handles the launch — long before the
  /// first frame has built the router's navigator.
  final List<String> _pendingLaunchPaths = <String>[];

  bool _routerReady = false;

  /// Whether this platform can host quick actions. `defaultTargetPlatform`
  /// rather than `Platform.isIOS` keeps the check honest in tests and makes
  /// desktop shells no-ops; web is excluded outright.
  static bool get isPlatformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  // Shortcut types — the identity the native side stores for each item;
  // never shown to the user.
  static const String shortcutStartBrewing = 'start_brewing';
  static const String shortcutLastRecipe = 'last_recipe';
  static const String shortcutMyBeans = 'my_beans';

  /// Registers [onLaunch] with the plugin. Must run as early as possible:
  /// on Android a cold-start action is delivered as the result of
  /// `getLaunchAction` inside `initialize` (and can also arrive as a push
  /// from the same launch), and on iOS the native side pushes it as soon as
  /// the scene becomes active. Launches that arrive before [routerReady] are
  /// queued and delivered once it is. No-op on unsupported platforms.
  Future<void> initialize(void Function(String routePath) onLaunch) async {
    if (!isPlatformSupported) return;
    _onLaunch = onLaunch;
    await _quickActions.initialize(_handleShortcutType);
  }

  /// The router can navigate from the first completed frame on; the app
  /// calls this then, delivering anything queued before.
  void routerReady() {
    if (_routerReady) return;
    _routerReady = true;
    if (_pendingLaunchPaths.isEmpty) return;
    final pending = List<String>.of(_pendingLaunchPaths);
    _pendingLaunchPaths.clear();
    for (final path in pending) {
      _onLaunch?.call(path);
    }
  }

  /// Publishes the three shortcuts in their fixed order. When the most
  /// recent brew has no usable recipe, [lastRecipeRoutePath] is null and the
  /// last-recipe item is omitted entirely ([lastRecipeSubtitle] carries the
  /// recipe name shown under the title on iOS; Android has no subtitles and
  /// the plugin drops it). No-op on unsupported platforms.
  Future<void> setShortcuts({
    required String startBrewingTitle,
    required String lastRecipeTitle,
    required String myBeansTitle,
    String? lastRecipeRoutePath,
    String? lastRecipeSubtitle,
  }) async {
    if (!isPlatformSupported) return;
    final items = <ShortcutItem>[
      ShortcutItem(type: shortcutStartBrewing, localizedTitle: startBrewingTitle),
      if (lastRecipeRoutePath != null)
        ShortcutItem(
          type: shortcutLastRecipe,
          localizedTitle: lastRecipeTitle,
          localizedSubtitle: lastRecipeSubtitle,
        ),
      ShortcutItem(type: shortcutMyBeans, localizedTitle: myBeansTitle),
    ];
    await _quickActions.setShortcutItems(items);
  }

  /// Removes every shortcut from the launcher. No-op on unsupported
  /// platforms.
  Future<void> clear() async {
    if (!isPlatformSupported) return;
    await _quickActions.clearShortcutItems();
  }

  /// Maps a tapped shortcut's type to the route path it stands for and
  /// delivers it, queuing the path while the router is not ready yet.
  Future<void> _handleShortcutType(String type) async {
    String? path;
    if (type == shortcutStartBrewing) {
      path = '/';
    } else if (type == shortcutMyBeans) {
      path = '/beans';
    } else if (type == shortcutLastRecipe) {
      path = await _resolveLastRecipePath?.call();
    } else {
      // A type this app never published (stale shortcut from an older
      // install, or another app's action on a shared surface).
      return;
    }
    if (path == null) return;
    if (_routerReady) {
      _onLaunch?.call(path);
      return;
    }
    // One Android launch can hand the same action over twice: pushed when
    // the activity attaches, and returned by `getLaunchAction`. Nothing can
    // be tapped twice before the first frame, so the repeat is dropped.
    if (!_pendingLaunchPaths.contains(path)) {
      _pendingLaunchPaths.add(path);
    }
  }
}
