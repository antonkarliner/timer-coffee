import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/coffee_beans_provider.dart';
import '../../providers/database_provider.dart';

class BeanSelection {
  final String? uuid;
  final String? name;
  final String? originalLogoUrl;
  final String? mirrorLogoUrl;
  final String? grindSize;

  const BeanSelection({
    required this.uuid,
    required this.name,
    required this.originalLogoUrl,
    required this.mirrorLogoUrl,
    this.grindSize,
  });

  BeanSelection copyWith({
    String? uuid,
    String? name,
    String? originalLogoUrl,
    String? mirrorLogoUrl,
    String? grindSize,
  }) {
    return BeanSelection(
      uuid: uuid ?? this.uuid,
      name: name ?? this.name,
      originalLogoUrl: originalLogoUrl ?? this.originalLogoUrl,
      mirrorLogoUrl: mirrorLogoUrl ?? this.mirrorLogoUrl,
      grindSize: grindSize ?? this.grindSize,
    );
  }

  static const empty = BeanSelection(
    uuid: null,
    name: null,
    originalLogoUrl: null,
    mirrorLogoUrl: null,
    grindSize: null,
  );
}

/// Centralizes bean selection side-effects (SharedPreferences + provider lookups)
/// so multiple screens can reuse the behavior consistently.
class BeanSelectionService {
  const BeanSelectionService();

  /// A brew review can read a specific bag without changing the remembered
  /// selection. A missing source bag must never fall back to another bag.
  Future<BeanSelection> loadSelectedBean(
    BuildContext context, {
    String? sourceUuid,
    bool clearMissing = true,
  }) async {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    final databaseProvider = Provider.of<DatabaseProvider>(
      context,
      listen: false,
    );
    final prefs = await SharedPreferences.getInstance();
    final uuid = sourceUuid ?? prefs.getString('selectedBeanUuid');
    if (uuid == null) return BeanSelection.empty;

    final bean = await coffeeBeansProvider.fetchCoffeeBeansByUuid(uuid);

    if (bean == null) {
      if (sourceUuid == null && clearMissing) {
        await prefs.remove('selectedBeanUuid');
      }
      return BeanSelection.empty;
    }

    String? originalUrl;
    String? mirrorUrl;

    final logoUrls = await databaseProvider.fetchCachedRoasterLogoUrls(
      bean.roaster,
    );
    originalUrl = logoUrls['original'];
    mirrorUrl = logoUrls['mirror'];

    return BeanSelection(
      uuid: uuid,
      name: bean.name,
      originalLogoUrl: originalUrl,
      mirrorLogoUrl: mirrorUrl,
      grindSize: bean.grindSize,
    );
  }

  /// Updates the selection to the given uuid, persists it,
  /// and returns enriched selection details.
  Future<BeanSelection> updateSelectedBean(
    BuildContext context,
    String uuid,
  ) async {
    final coffeeBeansProvider = Provider.of<CoffeeBeansProvider>(
      context,
      listen: false,
    );
    final databaseProvider = Provider.of<DatabaseProvider>(
      context,
      listen: false,
    );
    await persistSelection(uuid);

    final bean = await coffeeBeansProvider.fetchCoffeeBeansByUuid(uuid);

    String? originalUrl;
    String? mirrorUrl;

    if (bean != null) {
      final logoUrls = await databaseProvider.fetchCachedRoasterLogoUrls(
        bean.roaster,
      );
      originalUrl = logoUrls['original'];
      mirrorUrl = logoUrls['mirror'];
    }

    return BeanSelection(
      uuid: uuid,
      name: bean?.name,
      originalLogoUrl: originalUrl,
      mirrorLogoUrl: mirrorUrl,
      grindSize: bean?.grindSize,
    );
  }

  /// Clears the current selection from SharedPreferences and returns empty.
  Future<BeanSelection> clearSelectedBean(BuildContext context) async {
    await persistSelection(null);
    return BeanSelection.empty;
  }

  /// Remembers the default for future recipes. Active brews keep their own bag.
  Future<void> persistSelection(String? uuid) async {
    final prefs = await SharedPreferences.getInstance();
    if (uuid == null) {
      await prefs.remove('selectedBeanUuid');
    } else {
      await prefs.setString('selectedBeanUuid', uuid);
    }
  }
}
