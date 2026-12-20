import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../database/database.dart';
import '../utils/app_logger.dart';
import 'personal_recipe_discovery.dart';
import 'recipe_publication.dart';
import 'system_discovery.dart';

/// One reactive snapshot, split into the public catalog and the current
/// library. No steps, notes, attribution, preferences or brew history are read.
class DiscoveryCatalog {
  DiscoveryCatalog(this.db, this.publish, {this.personal}) {
    personal?.addListener(_preferenceChanged);
  }

  final PersonalRecipeDiscovery? personal;
  int _revision = 0;

  void _preferenceChanged() {
    final locale = _locale;
    suspend();
    if (locale != null) configure(locale, _hidden);
  }

  final AppDatabase db;
  final Future<void> Function(Map<String, Object>) publish;
  StreamSubscription<List<Map<String, Object>>>? _subscription;
  String? _locale;
  Set<String> _hidden = const {};
  String? _published;
  bool _publishing = false;
  bool _retry = false;
  Map<String, Object>? _pending;

  void configure(String locale, Set<String> hiddenMethods) {
    if (!_retry && _locale == locale && setEquals(_hidden, hiddenMethods)) {
      return;
    }
    _retry = false;
    final revision = ++_revision;
    _locale = locale;
    _hidden = Set.unmodifiable(hiddenMethods);
    unawaited(_subscription?.cancel());
    _pending = null;
    _subscription = watch(locale, _hidden).listen(
      (recipes) {
        if (revision != _revision ||
            db.accountScope?.isLocalLibraryActive == false) {
          return;
        }
        final catalog = <Map<String, Object>>[];
        final library = <Map<String, Object>>[];
        for (final recipe in recipes) {
          final isPersonal = SystemDiscovery.isPersonalId(
            recipe['id'] as String,
          );
          (isPersonal ? library : catalog).add(recipe);
        }
        _pending = {
          'locale': locale,
          'recipes': catalog,
          'personalRecipes': library,
        };
        unawaited(_publishLatest());
      },
      onError: (Object _) {
        if (revision != _revision) return;
        suspend(); // Reconnect on the next foreground refresh.
        if (db.accountScope?.isLocalLibraryActive == true) {
          unawaited(personal?.clear());
        }
        AppLogger.warning('System recipe catalog unavailable');
      },
    );
  }

  /// Serialize native writes so a slow Spotlight update cannot leave stale
  /// results after the user changes language or hides a brewing method.
  Future<void> _publishLatest() async {
    if (_publishing) return;
    _publishing = true;
    try {
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        if (db.accountScope?.isLocalLibraryActive == false) return;
        final revision = _revision;
        final signature = jsonEncode(next);
        if (signature == _published) continue;
        try {
          await publish(next);
          _published = revision == _revision ? signature : null;
        } catch (_) {
          _published = null;
          if (revision == _revision) _retry = true;
          AppLogger.warning('Could not update system recipe catalog');
        }
      }
    } finally {
      _publishing = false;
    }
  }

  void dispose() {
    personal?.removeListener(_preferenceChanged);
    suspend();
  }

  void suspend() {
    ++_revision;
    _locale = null;
    _published = null;
    _pending = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  Stream<List<Map<String, Object>>> watch(String locale, Set<String> hidden) {
    final owner = personal?.ownerFor(db);
    final vendor = owner == null ? null : 'usr-$owner';
    final personalFilter = owner != null && db.accountScope?.isShared == true
        ? "(r.id LIKE 'usr-%' AND ?2 IS NOT NULL)"
        : 'r.vendor_id = ?2';
    // The recipe detail DAO uses the first stored translation for a personal
    // recipe. Guests and imports may have no translation in the app locale.
    final rows = db.customSelect(
      '''
      SELECT r.id, r.vendor_id, r.brewing_method_id, r.coffee_amount, r.water_amount,
             r.water_temp, r.brew_time, m.brewing_method, l.name, en.name AS english
      FROM recipes r
      INNER JOIN brewing_methods m ON m.brewing_method_id = r.brewing_method_id
      INNER JOIN recipe_localizations l ON l.recipe_id = r.id
        AND (l.locale = ?1 OR $personalFilter)
      LEFT JOIN recipe_localizations en ON en.recipe_id = r.id AND en.locale = 'en'
        AND r.vendor_id = 'timercoffee'
      WHERE NOT r.is_deleted AND ($personalFilter OR (
        r.vendor_id = 'timercoffee' AND NOT r.is_imported
        AND r.import_id IS NULL AND r.original_author_id IS NULL))
      ORDER BY r.id, l.rowid, en.id
      ''',
      variables: [Variable.withString(locale), Variable<String>(vendor)],
      readsFrom: {db.recipes, db.brewingMethods, db.recipeLocalizations},
    );
    return rows.watch().map((rows) {
      final result = <String, Map<String, Object>>{};
      for (final row in rows) {
        final id = row.read<String>('id');
        final method = row.read<String>('brewing_method_id');
        final vendorId = row.readNullable<String>('vendor_id');
        final isPersonal = canUseLocalRecipe(db, id, vendorId, owner);
        if (!isPersonal && vendorId != 'timercoffee') continue;
        final name = row.read<String>('name').trim();
        final methodName = row.read<String>('brewing_method').trim();
        final coffee = row.read<double>('coffee_amount');
        final water = row.read<double>('water_amount');
        final temperature = row.read<double>('water_temp');
        final seconds = row.read<int>('brew_time');
        if (hidden.contains(method) ||
            !(isPersonal
                ? SystemDiscovery.validMethod(method)
                : SystemDiscovery.validCatalogIds(id, method)) ||
            name.isEmpty ||
            methodName.isEmpty ||
            seconds < 0 ||
            !coffee.isFinite ||
            coffee <= 0 ||
            !water.isFinite ||
            water <= 0 ||
            !temperature.isFinite ||
            temperature < 0) {
          continue;
        }
        final english = row.readNullable<String>('english')?.trim();
        result[id] ??= {
          'id': isPersonal ? PersonalRecipeDiscovery.identifier(db, id) : id,
          'name': name,
          'methodId': method,
          'methodName': methodName,
          'coffee': coffee,
          'water': water,
          'temperature': temperature,
          'seconds': seconds,
          'aliases': [
            if (english != null && english.isNotEmpty && english != name)
              english,
            ...?_methodAliases[method],
          ],
        };
      }
      return result.values.toList(growable: false);
    });
  }

  static const _methodAliases = {
    'aeropress': ['Aero Press'],
    'v60': ['V 60', 'V sixty', 'pour over'],
    'frenchpress': ['cafetière', 'press pot'],
    'batchbrew': ['batch brewer', 'drip coffee'],
    'switch': ['Hario immersion'],
  };
}
