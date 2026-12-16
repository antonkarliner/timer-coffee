import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/recipe_model.dart';
import '../utils/app_logger.dart';

enum DiscoveryAction { diary, beans, favorites, again, method, recipe }

/// Native launchers name a catalog item or an opaque personal recipe.
/// Account identifiers, local recipe IDs and arbitrary links are invalid.
class DiscoveryLaunch {
  const DiscoveryLaunch._(this.action, this.source, this.id, this.coffee);

  const DiscoveryLaunch.launcherBrewAgain()
    : this._(DiscoveryAction.again, 'launcher', null, null);

  const DiscoveryLaunch.launcherDiary()
    : this._(DiscoveryAction.diary, 'launcher', null, null);

  final DiscoveryAction action;
  final String source;
  final String? id;
  final double? coffee;

  static final _catalogId = RegExp(r'^[0-9]{1,18}$');
  static final _personalId = RegExp(r'^p_[0-9a-f]{64}$');
  static final _methodId = RegExp(r'^[a-z0-9_-]{1,64}$');

  static DiscoveryLaunch? parse(Object? raw) {
    if (raw is! Map) return null;
    final source = raw['source'];
    if (source is! String ||
        !const {
          'app_intent',
          'android_pin',
          'android_search',
        }.contains(source)) {
      return null;
    }
    final action = DiscoveryAction.values.asNameMap()[raw['action']];
    if (action == null) return null;
    final id = raw['id'];
    final coffee = raw['coffee'];
    if (action == DiscoveryAction.recipe) {
      if (id is! String ||
          (!_catalogId.hasMatch(id) &&
              (source == 'android_pin' || !_personalId.hasMatch(id)))) {
        return null;
      }
    } else if (action == DiscoveryAction.method) {
      if (id is! String || !_methodId.hasMatch(id)) return null;
    } else if (id != null) {
      return null;
    }
    if (coffee != null &&
        (action != DiscoveryAction.recipe ||
            coffee is! num ||
            !coffee.isFinite ||
            coffee < 0.1 ||
            coffee > 1000)) {
      return null;
    }
    return DiscoveryLaunch._(
      action,
      source,
      id as String?,
      (coffee as num?)?.toDouble(),
    );
  }
}

/// One consumer per active account tree. The native side queues cold launches
/// until the navigator exists. A signal received during a drain requests one
/// more pass, including when a null response is already in transit.
class SystemDiscovery {
  static const _channel = MethodChannel('com.coffee.timer/system_discovery');

  static bool isPersonalId(String id) =>
      DiscoveryLaunch._personalId.hasMatch(id);

  static bool validMethod(String id) => DiscoveryLaunch._methodId.hasMatch(id);

  static bool validCatalogIds(String id, String method) =>
      DiscoveryLaunch._catalogId.hasMatch(id) && validMethod(method);

  static bool isCatalogRecipe(RecipeModel recipe) =>
      recipe.vendorId == 'timercoffee' &&
      !recipe.isImported &&
      recipe.importId == null &&
      recipe.originalAuthorId == null &&
      validCatalogIds(recipe.id, recipe.brewingMethodId);

  static Future<void> setCatalog(Map<String, Object> catalog) async {
    try {
      await _channel.invokeMethod<void>('setCatalog', catalog);
    } on MissingPluginException {
      // The base iOS 15 application has no App Intents registration.
    }
  }

  static Future<void> clearPersonal() =>
      _channel.invokeMethod<void>('clearPersonal');

  static Future<int> shortcutLimit() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 4;
    try {
      return await _channel.invokeMethod<int>('shortcutLimit') ?? 3;
    } on PlatformException {
      return 3;
    } on MissingPluginException {
      return 3;
    }
  }

  static Future<bool> canPin(RecipeModel recipe) => _pin('canPin', recipe);

  static Future<bool> pinRecipe(RecipeModel recipe) =>
      _pin('pinRecipe', recipe);

  static Future<bool> _pin(String method, RecipeModel recipe) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !isCatalogRecipe(recipe)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>(
            method,
            method == 'canPin' ? null : {'id': recipe.id, 'name': recipe.name},
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  SystemDiscovery(this._onLaunch);
  final Future<void> Function(DiscoveryLaunch) _onLaunch;
  bool _active = false;
  bool _draining = false;
  bool _signaled = false;

  Future<void> start() {
    _active = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'launchAvailable') throw MissingPluginException();
      await _drain();
    });
    return _drain();
  }

  Future<void> _drain() async {
    if (_draining) {
      _signaled = true;
      return;
    }
    _draining = true;
    try {
      while (_active) {
        _signaled = false;
        final raw = await _channel.invokeMethod<Object>('takeLaunch');
        if (!_active || (raw == null && !_signaled)) return;
        final launch = DiscoveryLaunch.parse(raw);
        if (launch != null) {
          try {
            await _onLaunch(launch);
          } catch (_) {
            AppLogger.warning('System shortcut could not be opened');
          }
        }
      }
    } on MissingPluginException {
      // App Intents are unavailable on earlier iOS releases.
    } on PlatformException {
      AppLogger.warning('System shortcuts unavailable');
    } finally {
      _draining = false;
    }
  }

  void dispose() {
    _active = false;
    _channel.setMethodCallHandler(null);
  }
}
