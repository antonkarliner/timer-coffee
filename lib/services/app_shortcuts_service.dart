// lib/services/app_shortcuts_service.dart
import 'dart:async';

import 'package:coffeico_plus/coffeico_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:quick_actions/quick_actions.dart';

import '../utils/app_logger.dart';
import '../utils/icon_utils.dart';

typedef ShortcutRecipe = ({String methodId, String name, bool isCatalog});

/// Home-screen quick actions (iOS) and app shortcuts (Android) — audit
/// finding S08-20. A thin wrapper over `package:quick_actions` so the app
/// deals in route paths only: [initialize] registers the launch handler and
/// hands it the route path a tapped shortcut stands for, and [setShortcuts]
/// publishes the available items. No-op everywhere but Android and iOS — the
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
  /// router has built its first page.
  final List<String> _pendingLaunchPaths = <String>[];

  /// Shortcut types handed over while [initialize] runs. One Android launch
  /// hands its action over twice inside it: pushed when the activity attaches
  /// — buffered until the handler is registered — and returned by
  /// `getLaunchAction`. Nothing can be tapped while the plugin is still
  /// starting, and deciding as each arrives keeps a repeat that resolves its
  /// path late from being taken for a second tap.
  final Set<String> _launchTypesDuringInitialize = <String>{};

  /// Whether [initialize] is running, the window the set above is used in.
  bool _initializing = false;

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
  // Keep accepting old launcher entries after an upgrade.
  static const String shortcutStartBrewing = 'start_brewing';
  static const String shortcutLastRecipe = 'last_recipe';
  static const String shortcutMyBeans = 'my_beans';
  static const String shortcutDiary = 'brew_diary';
  static const String shortcutBrewAgain = 'brew_again';

  /// Registers [onLaunch] with the plugin. Must run as early as possible:
  /// on Android a cold-start action is delivered as the result of
  /// `getLaunchAction` inside `initialize` (and can also arrive as a push
  /// from the same launch), and on iOS the native side pushes it as soon as
  /// the scene becomes active. Launches that arrive before the router can
  /// navigate are queued and delivered at [routerReady]. No-op on
  /// unsupported platforms.
  Future<void> initialize(void Function(String routePath) onLaunch) async {
    if (!isPlatformSupported) return;
    _onLaunch = onLaunch;
    _initializing = true;
    try {
      await _quickActions.initialize(_handleShortcutType);
    } finally {
      _initializing = false;
      _launchTypesDuringInitialize.clear();
    }
  }

  /// The router has built its first page and can navigate; the app calls
  /// this then, delivering anything queued before.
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

  /// Omits Last recipe only if the recipe itself is unavailable. A private
  /// recipe can still be opened when its launcher details are hidden.
  Future<void> setShortcuts({
    required String lastRecipeTitle,
    required String myBeansTitle,
    ShortcutRecipe? lastRecipe,
    bool showPersonalRecipes = false,
    int limit = 4,
    String? diaryTitle,
    String? brewAgainTitle,
  }) async {
    if (!isPlatformSupported) return;
    final details =
        defaultTargetPlatform == TargetPlatform.iOS &&
            (lastRecipe?.isCatalog == true || showPersonalRecipes)
        ? lastRecipe
        : null;
    // The iOS plugin loads template images by asset name. Brew Diary uses
    // Icons.library_books. The other assets use Coffeico's font code points.
    String iconName(String type) {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return 'ic_shortcut_$type';
      }
      if (type == shortcutDiary) return 'material_library_books';
      final glyph = type == shortcutMyBeans
          ? Coffeico.bag_with_bean
          : getIconByBrewingMethod(details?.methodId).icon!;
      return 'coffeico_${glyph.codePoint.toRadixString(16)}';
    }

    ShortcutItem item(String type, String title, {String? subtitle}) =>
        ShortcutItem(
          type: type,
          localizedTitle: title,
          localizedSubtitle: subtitle,
          icon: iconName(type),
        );

    final items = <ShortcutItem>[
      if (lastRecipe != null)
        item(
          shortcutLastRecipe,
          lastRecipeTitle,
          subtitle: details == null || details.name.isEmpty
              ? null
              : details.name,
        ),
      item(shortcutMyBeans, myBeansTitle),
      if (brewAgainTitle != null) item(shortcutBrewAgain, brewAgainTitle),
      if (diaryTitle != null) item(shortcutDiary, diaryTitle),
    ];
    await _quickActions.setShortcutItems(
      items.take(limit.clamp(0, items.length)).toList(),
    );
  }

  /// Removes every shortcut from the launcher. No-op on unsupported
  /// platforms.
  Future<void> clear() async {
    if (!isPlatformSupported) return;
    await _quickActions.clearShortcutItems();
  }

  /// Remove the previous iOS menu before a library change or privacy opt-out
  /// can leave personal details visible during the next database read.
  static Future<void> clearIosMenu() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await AppShortcutsService().clear();
    } catch (e) {
      AppLogger.warning(
        'Failed to clear home-screen shortcuts',
        errorObject: e,
      );
    }
  }

  /// Maps a tapped shortcut's type to the route path it stands for and
  /// delivers it, queuing the path while the router is not ready yet.
  Future<void> _handleShortcutType(String type) async {
    if (_initializing && !_launchTypesDuringInitialize.add(type)) return;
    String? path;
    if (type == shortcutStartBrewing) {
      path = '/';
    } else if (type == shortcutMyBeans) {
      path = '/beans';
    } else if (type == shortcutDiary) {
      path = '/brewdiary';
    } else if (type == shortcutBrewAgain) {
      path = shortcutBrewAgain;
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
    _pendingLaunchPaths.add(path);
  }
}
