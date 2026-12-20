import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import '../../database/account_database_scope.dart';
import '../auth/project_session_storage.dart';
import 'result.dart';

part 'merge_plan.dart';

typedef SharedRecovery = ({LegacyImportStatus status, String partition});

Future<RecoveryPreview> previewAccountRecovery(
  AccountDatabaseScope scope,
  bool guest,
  String query, {
  String? restoreToken,
}) async {
  final folder = await getApplicationDocumentsDirectory();
  if (Platform.isAndroid) {
    await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
  }
  final prefs = await SharedPreferences.getInstance();
  final user = scope.currentUser;
  if (user == null ||
      user.isAnonymous != guest ||
      !scope.isLocalLibraryActive ||
      scope.partitionId != AccountDatabaseScope.userPartition(user.id) ||
      prefs.getBool('removeLocalLibrary.${user.id}') == true ||
      prefs.getBool('removeSharedLibrary.${user.id}') == true) {
    return (
      text: 'Recovery unavailable: session changed.',
      token: null,
      applied: false,
    );
  }
  final prefix = 'pendingRecipeDeletion:${user.id}:';
  final member = guest
      ? null
      : (
          owner: user.id,
          // Automatic adoption was installation-wide and recorded no account ID.
          // Explicit recovery can claim unscoped rows even after that migration.
          includePrivateRows:
              prefs.getBool(ProjectSessionStorage.ambiguousLegacyDataKey) !=
              true,
          pendingDeletions: prefs
              .getKeys()
              .where((key) => key.startsWith(prefix))
              .map((key) => key.substring(prefix.length))
              .toSet(),
        );
  // Read this again on restore. A preview issued before a successful retry
  // must not allow the same records to be copied into the shared file.
  final shared = scope.isShared
      ? (
          status:
              scope.legacyImportStatus?.call() ?? LegacyImportStatus.unknown,
          partition: scope.partitionId,
        )
      : null;
  return _runOnWorker(
    folder,
    scope.databaseName,
    query,
    restoreToken,
    member,
    shared,
  );
}

Future<RecoveryPreview> _runOnWorker(
  Directory folder,
  String current,
  String query,
  String? restoreToken,
  MemberRecovery? member,
  SharedRecovery? shared,
) {
  return Isolate.run(
    () => runGuestRecovery(
      folder,
      current,
      query,
      restoreToken: restoreToken,
      member: member,
      shared: shared,
    ),
  );
}

typedef _Record = ({bool deleted, String content});
typedef _Rows = Map<String, _Record>;

typedef _BrewLink = ({String recipe, String? bag, bool numericBagOnly});

class _Library {
  _Library(this.categories, this.matches, this.brewLinks);
  final Map<String, _Rows> categories;
  final Set<String>? matches;
  final Map<String, _BrewLink> brewLinks;

  _Record? recipe(String id) =>
      categories[id.startsWith('usr-')
          ? 'Custom recipes'
          : 'Built-in recipes']![id];
}

// A missing parent, a tombstone or a conflicting parent needs review before
// carrying a legacy brew across. A numeric-only bag link is partition-local.
bool _needsReview(_Record? source, _Record? target) {
  if (source == null) return target == null || target.deleted;
  if (source.deleted) return true;
  return target != null && (target.deleted || source.content != target.content);
}

int _brewsToReview(_Library legacy, _Library guest) {
  var count = 0;
  for (final entry in legacy.brewLinks.entries) {
    if (guest.categories['Brews']!.containsKey(entry.key)) continue;
    final link = entry.value;
    if (link.numericBagOnly ||
        _needsReview(legacy.recipe(link.recipe), guest.recipe(link.recipe)) ||
        (link.bag != null &&
            _needsReview(
              legacy.categories['Bags']![link.bag],
              guest.categories['Bags']![link.bag],
            ))) {
      count++;
    }
  }
  return count;
}

// Call with the database name bound to the active session.
// Resolve only these two exact files. Do not enumerate account partitions.
RecoveryPreview runGuestRecovery(
  Directory folder,
  String current,
  String query, {
  String? restoreToken,
  MemberRecovery? member,
  SharedRecovery? shared,
}) {
  RecoveryPreview status(String text) =>
      (text: text, token: null, applied: false);
  if (current != AccountDatabaseScope.sharedName &&
      !RegExp(r'^account-[A-Za-z0-9_=-]+\.sqlite$').hasMatch(current)) {
    return status('Recovery preview unavailable: no distinct guest library.');
  }
  if (member != null &&
      (member.owner.isEmpty ||
          current != AccountDatabaseScope.sharedName &&
              current !=
                  AccountDatabaseScope.databaseNameFor(
                    AccountDatabaseScope.userPartition(member.owner),
                  ))) {
    return status('Recovery unavailable: account changed.');
  }
  final diagnosticsOnly =
      current == AccountDatabaseScope.sharedName &&
      shared?.status != LegacyImportStatus.failed;
  final restoring = restoreToken != null && !diagnosticsOnly;
  final destination = member == null ? 'Guest' : 'Account';
  final sourcePath = p.join(folder.path, 'db.sqlite');
  final targetPath = p.join(folder.path, current);
  for (final (label, path) in [
    ('Legacy', sourcePath),
    (destination, targetPath),
  ]) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return status(
        'Recovery preview unavailable: $label database missing or not a regular file.',
      );
    }
  }
  Database? source;
  Database? target;
  File? snapshot;
  try {
    source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
    target = sqlite3.open(
      targetPath,
      mode: restoring ? OpenMode.readWrite : OpenMode.readOnly,
    );
    source.execute('BEGIN');
    target.execute('PRAGMA foreign_keys=ON');
    target.execute('PRAGMA busy_timeout=2000');
    target.execute(restoring ? 'BEGIN IMMEDIATE' : 'BEGIN');
    // 42 added recap_prints and 43 extended it. Neither changed recovery data.
    const supportedVersions = {41, 42, 43};
    for (final (label, db) in [('Legacy', source), (destination, target)]) {
      final version = db.select('PRAGMA user_version').single.values.first;
      if (!supportedVersions.contains(version)) {
        return status(
          'Recovery preview unavailable: unsupported $label schema ($version).',
        );
      }
    }
    final legacy = _readLibrary(source, query.trim());
    final guest = _readLibrary(target, query.trim());
    if (diagnosticsOnly) {
      return status(
        _summary(
          legacy,
          guest,
          null,
          member,
          completed: shared?.status == LegacyImportStatus.completed,
        ),
      );
    }
    final plan = _plan(source, target, legacy, guest, member);
    final summary = _summary(legacy, guest, plan, member);
    final token = plan.token(
      shared == null ? current : '$current/${shared.partition}',
      summary,
    );
    if (restoreToken == null) {
      return (text: summary, token: token, applied: false);
    }
    if (token != restoreToken) {
      return status('Library changed. Prepare a new preview before restoring.');
    }
    // The IMMEDIATE lock prevents guest writes while a second read-only
    // connection takes a consistent, WAL-aware backup of the pre-merge guest.
    final backups = Directory(p.join(folder.path, 'recovery-backups'))
      ..createSync();
    snapshot = File(
      p.join(
        backups.path,
        '${current}_${DateTime.now().microsecondsSinceEpoch}.bak',
      ),
    );
    final reader = sqlite3.open(targetPath, mode: OpenMode.readOnly);
    try {
      reader.execute('VACUUM INTO ?', [snapshot.path]);
    } finally {
      reader.dispose();
    }
    final check = sqlite3.open(snapshot.path, mode: OpenMode.readOnly);
    try {
      if (check.select('PRAGMA quick_check').single.values.first != 'ok') {
        throw const FormatException();
      }
    } finally {
      check.dispose();
    }
    plan.apply(target);
    target.execute('COMMIT');
    snapshot = null; // Retain the successful pre-merge backup on the device.
    return (
      text:
          'Restored to the ${destination.toLowerCase()} library: ${_countsText(plan.ready)}. '
          'Skipped among legacy-only records: ${_countsText(plan.held)}. '
          'Existing records and conflicts were kept.',
      token: null,
      applied: true,
    );
  } on SqliteException {
    return status(
      'Could not complete the library check or merge. No changes were saved.',
    );
  } on FormatException {
    return status('Invalid library records. No changes were saved.');
  } finally {
    target?.dispose(); // Rolls back an uncommitted transaction.
    source?.dispose();
    if (snapshot != null && snapshot.existsSync()) snapshot.deleteSync();
  }
}

String _countsText(Map<String, int> counts) => counts.isEmpty
    ? 'none'
    : counts.entries.map((entry) => '${entry.key}: ${entry.value}').join(', ');

String _summary(
  _Library legacy,
  _Library guest,
  _MergePlan? plan,
  MemberRecovery? member, {
  bool completed = false,
}) {
  final label = member == null ? 'guest' : 'account';
  final lines = [
    'Read-only recovery preview (legacy → current $label)',
    if (plan == null)
      completed
          ? 'Automatic legacy import completed. Manual restore disabled. Transferred recipes may have new IDs.'
          : 'No failed legacy import recorded. Manual restore disabled.',
    'Legacy only = IDs absent from the current library. ${member == null ? 'Guest' : 'Account'} only = keep. '
        'Different = same ID with different stored data. '
        'Deletion conflict = active in one library and marked deleted in the other.',
    for (final category in legacy.categories.keys)
      '$category: ${_compare(legacy.categories[category]!, guest.categories[category]!, label)}',
    'Legacy-only brews with recipe or bag links to review: ${_brewsToReview(legacy, guest)}.',
    if (legacy.matches != null)
      'Matching active recipe titles: legacy ${legacy.matches!.length}, $label ${guest.matches!.length}; '
          'legacy matches with no $label record: ${legacy.matches!.where((id) => guest.recipe(id) == null).length}.',
    if (member != null && plan != null) ...[
      'Only custom recipes owned by this account are eligible. Conflicting IDs, pending deletions and unsafe links are skipped.',
      if (!member.includePrivateRows)
        'Bags, brews and preferences held because multiple legacy sessions were found.',
      'This check is local. Normal sync may transfer restored records. Eligible private recipes are included even if they predate the last sync.',
    ],
    if (plan == null)
      'Ready to add: none.'
    else ...[
      'Ready to add: ${_countsText(plan.ready)}.',
      'Held for review among legacy-only records: ${_countsText(plan.held)}.',
    ],
    'The preview has made no changes.',
  ];
  return lines.join('\n');
}

_Library _readLibrary(Database db, String query) {
  // Include localized content and instructions in the parent recipe comparison.
  // Stable ordering prevents insertion order from producing false conflicts.
  final brewLinks = <String, _BrewLink>{};
  final children = <String, List<Object?>>{};
  for (final table in ['recipe_localizations', 'steps']) {
    for (final row in _selectRows(db, table)) {
      children.putIfAbsent(row['recipe_id'] as String, () => []).add([
        table,
        _orderedFields(row),
      ]);
    }
  }
  final custom = <String, _Record>{};
  final catalog = <String, _Record>{};
  final categories = {'Custom recipes': custom, 'Built-in recipes': catalog};
  for (final (table, label) in [
    ('recipes', 'Recipes'),
    ('coffee_beans', 'Bags'),
    ('user_stats', 'Brews'),
    ('user_recipe_preferences', 'Recipe preferences (including favorites)'),
  ]) {
    final key = _tables[table]!.key;
    final rows = <String, _Record>{};
    for (final row in _selectRows(db, table)) {
      final id = row[key];
      if (id is! String || id.isEmpty) throw const FormatException();
      final destination = table == 'recipes'
          ? (id.startsWith('usr-') ? custom : catalog)
          : rows;
      if (destination.containsKey(id)) throw const FormatException();
      if (table == 'user_stats' && row['is_deleted'] == 0) {
        brewLinks[id] = (
          recipe: row['recipe_id'] as String,
          bag: row['coffee_beans_uuid'] as String?,
          numericBagOnly:
              row['coffee_beans_uuid'] == null &&
              row['coffee_beans_id'] != null,
        );
      }
      destination[id] = (
        deleted: row['is_deleted'] == 1,
        content: jsonEncode([
          _orderedFields(row),
          if (table == 'recipes') children[id] ?? [],
        ]),
      );
    }
    if (table != 'recipes') categories[label] = rows;
  }
  final matches = query.isEmpty
      ? null
      : db
            .select(
              'SELECT DISTINCT r.id FROM recipes r '
              'JOIN recipe_localizations l ON l.recipe_id = r.id '
              'WHERE r.is_deleted = 0 AND instr(lower(l.name), lower(?)) > 0',
              [query],
            )
            .map((row) => row['id'] as String)
            .toSet();
  return _Library(categories, matches, brewLinks);
}

Map<String, Object?> _orderedFields(Row row) => {
  for (final key in row.keys.toList()..sort()) key: row[key],
};

String _compare(_Rows legacy, _Rows guest, String label) {
  int additions = 0, keep = 0, same = 0, different = 0, deletions = 0;
  for (final id in {...legacy.keys, ...guest.keys}) {
    final old = legacy[id];
    final current = guest[id];
    if (old == null) {
      if (!current!.deleted) keep++;
    } else if (current == null) {
      if (!old.deleted) additions++;
    } else if (old.deleted != current.deleted) {
      deletions++;
    } else if (!old.deleted) {
      if (old.content == current.content) {
        same++;
      } else {
        different++;
      }
    }
  }
  return 'legacy only $additions, $label only $keep, identical $same, '
      'different $different, deletion conflict $deletions.';
}
