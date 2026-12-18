import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../database/database.dart';
import '../models/user_stat_model.dart';
import 'version_vector.dart';

/// Only the device's SQLite row carries pending edit metadata. An ordinary
/// VersionVector reader can still compare the counter in the same JSON.
String diaryCloudVersion(String stored) => stored.contains('"localBase"')
    ? VersionVector.fromString(stored).toString()
    : stored;

Map<String, dynamic> diaryEditInfo(String stored) =>
    stored.contains('"localBase"') ? jsonDecode(stored) : const {};

class DiaryConflict {
  const DiaryConflict(this.owner, this.local, this.cloud);

  final String owner;
  final UserStatsModel local;
  final UserStatsModel cloud;

  bool get affectsInventory =>
      local.coffeeBeansUuid != cloud.coffeeBeansUuid ||
      (local.coffeeBeansUuid != null &&
          local.coffeeAmount != cloud.coffeeAmount);
}

// Sign-in sync and the screen can use different providers over the same db.
// The review list belongs to that library and is rebuilt on each reconnect.
// The two durable versions remain in their respective rows until a choice.
final _reviews = Expando<ValueNotifier<Map<String, DiaryConflict>>>();

ValueNotifier<Map<String, DiaryConflict>> diaryReviews(AppDatabase db) =>
    _reviews[db] ??= ValueNotifier(const {});

void clearDiaryReviews(AppDatabase db) {
  _reviews[db]?.value = const {};
}
