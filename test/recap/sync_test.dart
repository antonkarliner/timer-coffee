import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/album_reset.dart';
import 'package:coffee_timer/recap/album_sync.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/earn.dart';
import 'package:coffee_timer/recap/letters.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/recap_screen.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Session, User;
import 'letters_test.dart' show winterAlbum, addBag, addBrew;
import 'story_test.dart' show harness;

class Replica {
  final rows = <String, Map<String, dynamic>>{};
  int generation = 0;
  final batches = <dynamic>[];
  String? resetDetails;
  void reset() {
    generation++;
    rows.clear();
  }

  bool offline = false, oldSchema = false;
  int requests = 0;
  Future<void> Function()? pause;
  Future<http.Response> call(http.Request r) async {
    requests++;
    expect(r.url.path, endsWith('/rpc/sync_recap_prints'));
    if (offline) return http.Response('', 503, request: r);
    final payload = jsonDecode(r.body)['p_changes'];
    batches.add(payload);
    if (generation == 0) expect(payload, isA<List>());
    if (generation != 0 &&
        (payload is! Map || payload['generation'] != generation)) {
      await pause?.call();
      return http.Response(
        jsonEncode({
          'code': 'WB001',
          'message': 'Wild Brews reset required',
          'details':
              resetDetails ??
              jsonEncode({'owner': 'user', 'generation': generation}),
        }),
        400,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    }
    final changes = (payload is List ? payload : payload['changes']) as List;
    expect(changes.length, lessThanOrEqualTo(256));
    if (oldSchema && changes.any((c) => c['edition_key'].contains(':read.'))) {
      return http.Response(
        '{"code":"23514","message":"old shape"}',
        400,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    }
    for (final op in changes) {
      final key = op['edition_key'] as String;
      expect(op.containsKey('user_id'), false);
      expect(key, isNot(contains('reservation')));
      expect(key, isNot(AlbumReset.key));
      final prior = rows[key];
      if (prior == null) {
        rows[key] = {
          'edition_key': key,
          'snapshot': op['snapshot'],
          'pinned': op['pinned'],
          'revision': 1,
        };
      } else if (op['base_revision'] == prior['revision']) {
        expect(op.containsKey('snapshot'), false);
        prior['pinned'] = op['pinned'];
        prior['revision']++;
      }
    }
    await pause?.call();
    return http.Response(
      jsonEncode(rows.values.toList()),
      200,
      request: r,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Replica remote;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    remote = Replica();
  });
  AppDatabase phone({bool guest = false, bool Function()? active}) {
    final scope = AccountDatabaseScope(
      userId: 'user',
      partitionId: 'user',
      supabaseUrl: 'https://example.invalid',
      supabaseKey: 'mock',
      localPartitionIsActive: active,
      currentSession: () => Session(
        accessToken: 'mock',
        tokenType: 'bearer',
        user: User(
          id: 'user',
          aud: 'authenticated',
          appMetadata: const {},
          userMetadata: const {},
          createdAt: '',
          isAnonymous: guest,
        ),
      ),
      httpClient: MockClient(remote.call),
    );
    final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    addTearDown(scope.client.dispose);
    return db;
  }

  Album regular(AppDatabase db) => Album(
    db,
    Diary(
      [
        Cup(DateTime(2024, 2, 29), 'v60', 'recipe24', 16, 240),
        Cup(DateTime(2025, 3, 14), 'chemex', 'recipe25', 30, 500),
        for (int i = 1; i <= 53; i++)
          Cup(DateTime(2026, 1, i, 7), 'v60', 'house', 15, 250),
      ],
      [],
      DateTime(2026, 12, 16),
    ),
    {},
    {},
    {},
    false,
  );
  group('account reset', () {
    setUp(() {
      LocalNotificationSchedulerService.testMode = true;
      addTearDown(() {
        LocalNotificationSchedulerService.resetTestState();
        LocalNotificationSchedulerService.testMode = false;
      });
    });

    testWidgets(
      'a signed-in reset replaces the open album and rejects stale actions',
      (tester) async {
        // The signed-in client's teardown runs outside the widget test clock.
        final db = (await tester.runAsync(() async => phone()))!;
        LocalNotificationSchedulerService.resetTestState();
        await regular(db).collect();
        await tester.pumpWidget(harness(db, const RecapScreen(album: true)));
        await tester.pumpAndSettle();
        final collection = find.byType(Collection);
        final old = tester.widget<Collection>(collection).album;
        expect(old.signedIn, isTrue);
        expect(old.cards, isNotEmpty);
        await old.pin(old.cards.keys.first);
        await tester.pumpAndSettle();
        expect(tester.widget<Collection>(collection).album, same(old));

        remote.reset();
        expect(await AlbumSync.run(db), isTrue);
        expect(await AlbumReset.generation(db), 1);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(old.active, isFalse);
        expect(collection, findsNothing);
        expect(find.text('Come inside'), findsOneWidget);
        final story = find.byType(CafeStory);
        final fresh = tester.widget<CafeStory>(story).album;
        expect(fresh.active, isTrue);
        expect(fresh.cards, isEmpty);

        await old.collect();
        await tester.pumpAndSettle();
        expect(remote.rows, isEmpty);
        final marker = await db.select(db.recapPrints).getSingle();
        expect(marker.editionKey, AlbumReset.key);
        expect(tester.widget<CafeStory>(story).album, same(fresh));
      },
    );

    test(
      'all three packs reset once, preserving the sources for a new opening',
      () async {
        final db = phone();
        await addBag(db, DateTime(2026, 1, 1));
        for (final year in [2024, 2025, 2026]) {
          await addBrew(db, DateTime(year, 2, 1));
        }
        final brews = await db.select(db.userStats).get();
        final beans = await db.select(db.coffeeBeans).get();
        final recipes = await db.select(db.recipes).get();
        final old = regular(db);
        for (final year in [2026, 2025, 2024]) {
          await old.collect(year: year);
          expect(remote.rows, contains('$year:opened'));
        }
        await old.reserve('recipe');
        remote.offline = true;
        await old.pin(old.cards.keys.first);
        expect(old.pins, isNotEmpty);
        remote.reset();
        expect(await AlbumSync.run(db), isFalse);
        expect(await AlbumReset.generation(db), 0);
        remote.offline = false;
        expect(await AlbumSync.run(db), isTrue);
        expect(remote.batches.last, {'generation': 1, 'changes': []});
        expect(remote.rows, isEmpty);
        final marker = await db.select(db.recapPrints).getSingle();
        expect(marker.editionKey, AlbumReset.key);
        expect(marker.snapshot, 'done');
        expect(marker.cloudRevision, 1);
        await old.collect();
        await old.reserve('recipe');
        expect(old.active, isFalse);
        expect(await db.select(db.recapPrints).get(), [marker]);
        expect(await db.select(db.userStats).get(), brews);
        expect(await db.select(db.coffeeBeans).get(), beans);
        expect(await db.select(db.recipes).get(), recipes);
        final fresh = await Album.load(db, 'en', today: DateTime(2026, 12, 25));
        expect(fresh.cards, isEmpty);
        expect(fresh.openedArchives, isEmpty);
        expect(fresh.opened || fresh.kept, isFalse);
        expect(fresh.booking, isNull);
        await fresh.collect();
        expect(remote.rows, contains(Album.openKey));
        expect(fresh.confirmed, isTrue);
        expect(await AlbumSync.run(db), isTrue);
        expect(remote.rows, contains(Album.openKey));
        remote.reset();
        expect(await AlbumSync.run(db), isTrue);
        expect(await AlbumReset.generation(db), 2);
        expect(remote.rows, isEmpty);
      },
    );

    test(
      'a returning offline device pulls the new pack and drops only its old queue',
      () async {
        final first = phone(), second = phone();
        final stale = winterAlbum(second);
        remote.offline = true;
        await stale.collect();
        await stale.pin(109);
        expect(stale.pins, contains(109));
        remote.reset();
        remote.offline = false;
        expect(await AlbumSync.run(first), isTrue);
        await regular(first).collect(keep: true);
        final keys = remote.rows.keys.toSet();
        expect(keys, contains(Album.keptKey));
        expect(keys, isNot(contains(Album.openKey)));
        expect(await AlbumSync.run(second), isTrue);
        expect(remote.batches.last, {'generation': 1, 'changes': []});
        expect(remote.rows.keys, unorderedEquals(keys));
        final local = await second.select(second.recapPrints).get();
        expect(
          local.map((r) => r.editionKey),
          unorderedEquals([...keys, AlbumReset.key]),
        );
        expect(local.any((r) => r.pinned || r.pinEdit != null), isFalse);
        await stale.pin(109);
        expect(stale.active, isFalse);
        expect(remote.rows.values.any((r) => r['pinned'] == true), isFalse);
      },
    );

    test(
      'malformed, wrong-owner and inactive replies leave the album intact',
      () async {
        var active = true;
        final db = phone(active: () => active);
        await regular(db).collect();
        final rows = await db.select(db.recapPrints).get();
        remote.reset();
        for (final details in [
          'invalid',
          '{"owner":"different","generation":1}',
          '{"owner":"user","generation":"1"}',
          '{"owner":"user","generation":0}',
          '{"owner":"user","generation":9007199254740992}',
        ]) {
          remote.resetDetails = details;
          expect(await AlbumSync.run(db), isFalse);
          expect(await db.select(db.recapPrints).get(), rows);
        }
        remote.resetDetails = null;
        remote.pause = () async {
          active = false;
        };
        expect(await AlbumSync.run(db), isFalse);
        expect(await db.select(db.recapPrints).get(), rows);
      },
    );

    test(
      'delayed success cannot cross a reset and interrupted cleanup resumes',
      () async {
        final db = phone();
        await regular(db).collect();
        remote.pause = () async {
          await db.delete(db.recapPrints).go();
          await db
              .into(db.recapPrints)
              .insert(
                RecapPrintsCompanion.insert(
                  editionKey: AlbumReset.key,
                  snapshot: 'pending',
                  cloudRevision: const Value(1),
                ),
              );
        };
        expect(await AlbumSync.run(db), isFalse);
        expect(
          (await db.select(db.recapPrints).getSingle()).snapshot,
          'pending',
        );
        remote.pause = null;
        remote.reset();
        expect(await AlbumSync.run(db), isTrue);
        expect((await db.select(db.recapPrints).getSingle()).snapshot, 'done');
        expect(remote.batches.last, {'generation': 1, 'changes': []});
      },
    );
  });

  test(
    'first collection waits for startup history without locking it',
    () async {
      final db = phone();
      final restore = Completer<void>();
      db.accountScope!.initialHistorySync = restore.future;
      final a = await Album.load(db, 'en', today: DateTime(2026, 12, 25));
      final opening = a.collect();
      await Future<void>.delayed(Duration.zero);
      await addBrew(db, DateTime(2026, 4, 7));
      expect(await db.select(db.recapPrints).get(), isEmpty);
      restore.complete();
      await opening;
      expect(a.opened, isTrue);
      expect(a.diary.cups, hasLength(1));
      expect(a.confirmed, isTrue);
    },
  );

  test(
    'the first wrapper includes a diary restored during the story',
    () async {
      final db = phone();
      final now = DateTime(2026, 12, 25);
      final story = await Album.load(db, 'en', today: now);
      expect(story.diary.empty, isTrue);
      for (var i = 1; i <= 180; i++) {
        await addBrew(db, DateTime(2026, 1, i, 7));
      }
      await story.collect();
      final reopened = await Album.load(db, 'en', today: now);
      final expected = earn(reopened.diary);
      expect(expected, hasLength(13));
      expect(story.diary.cups, hasLength(180));
      await reopened.collect();
      final replica = await Album.load(phone(), 'fr', today: now);
      expect(replica.diary.empty, isTrue);
      for (final a in [story, reopened, replica]) {
        expect(a.confirmed, isTrue);
        expect(a.cards.keys, unorderedEquals(expected.keys));
        expect(a.cards[110]!.trail, hasLength(180));
        expect(a.letterCount, greaterThan(0));
      }
    },
  );
  test(
    'an offline seal uses the latest bags and survives a stale story',
    () async {
      remote.offline = true;
      final db = phone();
      final now = DateTime(2026, 12, 25);
      final a = await Album.load(db, 'en', today: now);
      final stale = await Album.load(db, 'en', today: now);
      for (var i = 1; i <= 24; i++) {
        await addBag(db, DateTime(2026, 1, i));
      }
      await a.collect(keep: true);
      expect(a.confirmed, isFalse);
      expect(a.cards.keys, unorderedEquals([109, 110, 152]));
      await addBrew(db, DateTime(2026, 3));
      await stale.collect();
      expect(stale.opening.map((e) => e.no), a.opening.map((e) => e.no));
      expect(stale.envelope!.ids, [111]);
      remote.offline = false;
      final resumed = await Album.load(db, 'en', today: now);
      final other = await Album.load(phone(), 'en', today: now);
      for (final album in [resumed, other]) {
        expect(album.confirmed, isTrue);
        expect(album.opened, isTrue);
        expect(album.visible.map((e) => e.no), unorderedEquals(a.cards.keys));
        expect(album.envelope!.ids, [111]);
        expect(album.cards[110]!.encode(), a.cards[110]!.encode());
      }
    },
  );
  test(
    'new guest keeps a small opening even after later history arrives',
    () async {
      final db = phone(guest: true);
      final now = DateTime(2026, 12, 25);
      final a = await Album.load(db, 'en', today: now);
      await a.collect();
      await addBrew(db, DateTime(2026, 1, 1));
      final reopened = await Album.load(db, 'en', today: now);
      await reopened.collect();
      expect(reopened.opening.map((e) => e.no), [109, 110]);
      expect(reopened.visible.map((e) => e.no), unorderedEquals([109, 110]));
      expect(reopened.envelope!.ids, [111]);
      expect(remote.requests, 0);
    },
  );
  test(
    'a December postscript survives offline replay, tear and restore',
    () async {
      final db = phone();
      final now = DateTime(2026, 12, 18);
      final original = await Album.load(db, 'en', today: now);
      await original.collect();
      await original.pin(110);
      final frozen = remote.rows[FigPost.hostKey]!['snapshot'];
      final second = phone();
      await Album.load(second, 'en', today: now);
      remote.offline = true;
      for (final device in [db, second]) {
        await addBrew(device, DateTime(2026, 12, device == db ? 21 : 22));
      }
      final a = await Album.load(db, 'en', today: DateTime(2026, 12, 23));
      final b = await Album.load(second, 'fr', today: DateTime(2026, 12, 23));
      expect(a.envelope!.ids, [111]);
      expect(b.envelope!.ids, [111]);
      await b.openLetter(b.nextLetter!);
      await b.sync();
      remote.offline = false;
      await a.sync();
      final unopened = await Album.load(phone(), 'de', today: DateTime(2027));
      expect(unopened.envelope!.ids, [111]);
      expect(unopened.showFinalNote, isFalse);
      await b.sync();
      await a.sync();
      final other = await Album.load(phone(), 'de', today: DateTime(2027));
      expect(other.confirmed, isTrue);
      expect(other.envelope, isNull);
      expect(other.showFinalNote, isTrue);
      expect(other.visible.map((e) => e.no), unorderedEquals([109, 110, 111]));
      expect(other.pins, {110});
      expect(other.cards[111]!.at, DateTime(2026, 12, 21));
      expect(remote.rows[FigPost.hostKey]!['snapshot'], frozen);
      expect(remote.rows.keys.where(FigPost.ordinal), isEmpty);
      expect(remote.rows.keys.where((k) => k.startsWith('2026:seen.')), [
        FigPost.seen(111),
      ]);
    },
  );
  test(
    'an offline letter cannot unseal a different remote letter at the same index',
    () async {
      final member = winterAlbum(phone());
      await member.collect();
      final sealed = member.contents(0);
      final first = member.opening.map((e) => e.no).toList();
      remote.offline = true;
      final db = phone();
      final other = Album(
        db,
        Diary(
          [
            for (final m in brewerCards.keys.take(12))
              for (int i = 1; i <= 5; i++)
                Cup(DateTime(2026, 1, i, 7, brewerCards[m]!), m, m, 15, 250),
          ],
          [],
          DateTime(2026, 12, 24),
        ),
        {},
        {},
        {},
        false,
      );
      await other.collect();
      final letter = await other.openLetter(0);
      await other.sync();
      expect(letter, isNotEmpty);
      expect(letter.toSet().intersection(sealed.toSet()), isEmpty);
      remote.offline = false;
      await other.sync();
      expect(other.confirmed, isTrue);
      expect(remote.rows.containsKey(FigPost.mark('read', 0)), isFalse);
      for (final a in [other, await Album.load(phone(), 'en')]) {
        expect(a.opening.map((e) => e.no), first);
        expect(a.nextLetter, 0);
        expect(a.visible.map((e) => e.no), containsAll(letter));
        expect(
          a.visible.map((e) => e.no).toSet().intersection(sealed.toSet()),
          isEmpty,
        );
      }
    },
  );
  test(
    'a previously opened print survives in a partially overlapping envelope',
    () async {
      final member = winterAlbum(phone());
      await member.collect();
      final first = member.contents(0);
      expect(first, contains(2));
      remote.offline = true;
      final other = Album(
        phone(),
        Diary(
          [
            for (int i = 1; i <= 10; i++)
              Cup(DateTime(2026, 1, i, 21), 'v60', 'late', 15, 250),
          ],
          [],
          DateTime(2026, 12, 24),
        ),
        {},
        {},
        {},
        false,
      );
      await other.collect();
      expect(other.opening.map((e) => e.no), contains(2));
      remote.offline = false;
      await other.sync();
      expect(other.confirmed, true);
      final restored = await Album.load(phone(), 'en');
      expect(restored.visible.map((e) => e.no), contains(2));
      expect(restored.nextLetter, 0);
      expect(restored.contents(0), first.where((n) => n != 2));
      expect(await restored.openLetter(0), first.where((n) => n != 2));
      await restored.sync();
    },
  );
  test(
    'fresh install restores sealed originals and two independent back issues without a diary',
    () async {
      final first = regular(phone());
      await first.reserve('device-local');
      await first.collect(keep: true);
      expect(first.confirmed, true);
      final second = await Album.load(phone(), 'fr');
      expect(second.diary.empty, true);
      expect(second.booking, isNull);
      expect(second.kept, true);
      expect(second.opened, false);
      expect(second.archives, [2025, 2024]);
      expect(second.openedArchives, isEmpty);
      await second.collect();
      await second.collect(year: 2025);
      await second.pin(154);
      final third = await Album.load(phone(), 'uk');
      expect(third.opened, true);
      expect(third.openedArchives, {2025});
      expect(third.pins, {154});
      expect(third.cards[154]!.at, DateTime(2025, 3, 14));
      expect(third.cards[121]!.at, DateTime(2026, 1, 50));
      expect(
        {for (final a in third.cards.values) a.no: a.encode()},
        {for (final a in first.cards.values) a.no: a.encode()},
      );
      await third.collect(year: 2024);
      await first.sync();
      expect(first.openedArchives, {2024, 2025});
      expect(first.cards[153]!.at, DateTime(2024, 2, 29));
    },
  );
  test(
    'offline pins survive restart, stale clients cannot resurrect cleared pins',
    () async {
      final db = phone(), a = regular(db);
      await a.collect();
      final b = await Album.load(phone(), 'en');
      remote.offline = true;
      await a.pin(110);
      expect(a.confirmed, false);
      expect(a.pins, {110});
      remote.offline = false;
      final resumed = await Album.load(db, 'en');
      expect(resumed.pins, {110});
      await resumed.pin(110);
      await b.pin(110);
      expect(b.pins, isEmpty);
      expect(remote.rows['2026:wb.110']!['revision'], 3);
      final duplicate = Album(
        phone(),
        Diary([], [], DateTime(2027)),
        {},
        {},
        {},
        false,
      );
      await duplicate.collect();
      expect(duplicate.cards[110]!.trail, hasLength(53));
      expect(duplicate.pins, isEmpty);
    },
  );
  test('mail, stamps and a pin restore on an empty second phone', () async {
    final db = phone();
    final a = winterAlbum(db);
    await a.collect();
    await a.openLetter(0);
    await a.pin(1);
    for (int i = 1; i <= 10; i++) {
      await addBrew(db, DateTime(2027, 1, i, 7));
    }
    final first = await Album.load(db, 'en', today: DateTime(2027, 2));
    final second = await Album.load(phone(), 'fr', today: DateTime(2027, 2));
    expect(second.diary.empty, true);
    expect(second.nextLetter, 1);
    expect(second.ready(1), true);
    expect(
      second.visible.map((e) => e.no),
      unorderedEquals(first.visible.map((e) => e.no)),
    );
    expect(second.opening.map((e) => e.no), a.opening.map((e) => e.no));
    expect(second.stamps[1]!.single.at, DateTime(2027, 1, 10));
    expect(second.pins, {1});
    await second.openLetter(1);
    await second.sync();
    await first.sync();
    expect(first.nextLetter, 2);
  });
  test('an older server accepts pins while mail waits for upgrade', () async {
    final a = winterAlbum(phone());
    await a.collect();
    remote.oldSchema = true;
    await a.openLetter(0);
    await a.pin(1);
    expect(a.confirmed, false);
    expect(remote.rows['2026:wb.001']!['pinned'], true);
    expect(remote.rows.containsKey('2026:read.01'), false);
    remote.oldSchema = false;
    await a.sync();
    expect(a.confirmed, true);
    expect(remote.rows.containsKey('2026:read.01'), true);
  });
  test(
    'offline mail clears the tick and a second phone can read it after sync',
    () async {
      final db = phone();
      final a = winterAlbum(db);
      await a.collect();
      await a.openLetter(0);
      await a.sync();
      expect(a.confirmed, isTrue);
      final delivered = Completer<void>(), read = Completer<void>();
      void changed() {
        if (a.envelope?.index == 1 && !delivered.isCompleted) {
          delivered.complete();
        }
        if (a.nextLetter == 2 && !read.isCompleted) read.complete();
      }

      a.addListener(changed);
      addTearDown(() => a.removeListener(changed));
      remote.offline = true;
      final now = DateTime(2026, 12, 26);
      await addBrew(db, DateTime(2026, 12, 25));
      final mail = await Album.checkMail(db, now);
      await AlbumSync.run(db, refresh: true);
      await delivered.future.timeout(const Duration(seconds: 3));
      expect(a.envelope?.key, mail.letter?.key);
      expect(a.confirmed, isFalse);
      remote.offline = false;
      await a.sync();
      expect(a.confirmed, isTrue);
      final other = await Album.load(phone(), 'fr', today: now);
      expect(other.envelope?.key, mail.letter?.key);
      await other.openLetter(1);
      await other.sync();
      await AlbumSync.run(db);
      await read.future.timeout(const Duration(seconds: 3));
      expect(a.envelope, isNull);
    },
  );
  Future<void> doubleTap(
    Album a, {
    bool loseReply = false,
    bool disconnect = false,
  }) async {
    final initial = a.pins.contains(109);
    final entered = Completer<void>(), release = Completer<void>();
    remote.pause = () {
      entered.complete();
      return release.future;
    };
    final first = a.pin(109);
    await entered.future;
    expect(remote.rows[FigPost.hostKey]!['pinned'], !initial);
    final second = a.pin(109);
    await a.db
        .select(a.db.recapPrints)
        .watch()
        .firstWhere(
          (rows) => rows.any(
            (r) =>
                r.editionKey == FigPost.hostKey &&
                r.pinned == initial &&
                r.pinEdit != null,
          ),
        );
    remote.pause = null;
    remote.offline = disconnect;
    if (loseReply) {
      release.completeError(Exception('lost response'));
    } else {
      release.complete();
    }
    await Future.wait([first, second]);
  }

  for (final lost in [false, true]) {
    test('a second tap survives upload, lost reply: $lost', () async {
      final a = regular(phone());
      await a.collect();
      await doubleTap(a, loseReply: lost);
      expect(a.pins, isEmpty);
      expect(a.confirmed, isTrue);
      await a.sync(refresh: true);
      expect(remote.rows[FigPost.hostKey]!['pinned'], false);
      expect(remote.rows[FigPost.hostKey]!['revision'], 3);
      expect((await Album.load(phone(), 'en')).pins, isEmpty);
    });
  }
  test(
    'a pending repin survives a lost unpin reply and offline restart',
    () async {
      final db = phone();
      final a = regular(db);
      await a.collect();
      await a.pin(109);
      await doubleTap(a, loseReply: true, disconnect: true);
      expect(a.pins, {109});
      expect(a.confirmed, isFalse);
      remote.offline = false;
      final resumed = await Album.load(db, 'en');
      expect(resumed.confirmed, isTrue);
      expect(resumed.pins, {109});
      expect(remote.rows[FigPost.hostKey]!['revision'], 4);
      expect((await Album.load(phone(), 'en')).pins, {109});
    },
  );
  test(
    'an unpin after the lost call finished survives an offline reopen',
    () async {
      final db = phone();
      final a = regular(db);
      await a.collect();
      remote.pause = () async => throw Exception('lost response');
      await a.pin(109);
      expect(a.confirmed, isFalse);
      expect(remote.rows[FigPost.hostKey]!['revision'], 2);
      remote.pause = null;
      remote.offline = true;
      final reopened = await Album.load(db, 'en');
      await reopened.pin(109);
      expect(reopened.pins, isEmpty);
      expect(reopened.confirmed, isFalse);
      remote.offline = false;
      await reopened.sync(refresh: true);
      expect(reopened.confirmed, isTrue);
      expect(reopened.pins, isEmpty);
      expect(remote.rows[FigPost.hostKey]!['revision'], 3);
      expect((await Album.load(phone(), 'en')).pins, isEmpty);
    },
  );
  test(
    'a rejected offline tap cannot authorize overriding a different phone',
    () async {
      final a = regular(phone());
      await a.collect();
      final b = await Album.load(phone(), 'en');
      remote.offline = true;
      await a.pin(109);
      await a.pin(109);
      remote.offline = false;
      await b.pin(109);
      await a.sync(refresh: true);
      expect(a.pins, {109});
      expect(a.confirmed, isTrue);
      expect(remote.rows[FigPost.hostKey]!['revision'], 2);
    },
  );
  test(
    'a newer revision from another phone wins over a lost-reply retry',
    () async {
      final a = regular(phone());
      await a.collect();
      await doubleTap(a, loseReply: true, disconnect: true);
      expect(a.confirmed, isFalse);
      remote.offline = false;
      final other = await Album.load(phone(), 'en');
      await other.pin(109);
      await other.pin(109);
      await a.sync(refresh: true);
      expect(a.pins, {109});
      expect(a.confirmed, isTrue);
      expect(remote.rows[FigPost.hostKey]!['revision'], 4);
    },
  );
  test(
    'guest cannot upload, a changed session never accepts an old response',
    () async {
      final a = regular(phone(guest: true));
      await a.collect();
      await a.pin(110);
      expect(remote.requests, 0);
      await regular(phone()).collect();
      bool active = true;
      final db = phone(active: () => active);
      remote.pause = () async {
        active = false;
      };
      expect(await AlbumSync.run(db), false);
      expect(await db.select(db.recapPrints).get(), isEmpty);
    },
  );
  test(
    'upgrading a v42 album keeps the original print and pin pending upload',
    () async {
      final snapshot = Award(
        110,
        DateTime(2026, 12, 15),
        '143',
        trail: [1, 2, 3],
      ).encode();
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE recap_prints (edition_key TEXT PRIMARY KEY, snapshot TEXT NOT NULL, pinned INTEGER NOT NULL)',
            );
            raw.execute('INSERT INTO recap_prints VALUES (?, ?, ?)', [
              '2026:wb.110',
              snapshot,
              1,
            ]);
            raw.execute('PRAGMA user_version=42');
          },
        ),
      );
      addTearDown(db.close);
      final row = await db.select(db.recapPrints).getSingle();
      expect(row.snapshot, snapshot);
      expect(row.pinned, true);
      expect(row.cloudRevision, isNull);
      expect(row.pinEdit, isNull);
    },
  );
}
