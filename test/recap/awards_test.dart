import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/earn.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions, Value;
import 'package:coffee_timer/recap/scene_art.dart' show Sky;
import 'package:coffee_timer/recap/sound.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final end = DateTime(2026, 12, 31, 23, 59);
Cup cup(
  int day, {
  int hour = 7,
  int minute = 1,
  String method = 'v60',
  String recipe = 'house',
  String? bag = 'lot',
  double dose = 15,
  double water = 240,
  int? balance,
  bool custom = false,
}) => Cup(
  DateTime(2026, 1, day, hour, minute),
  method,
  recipe,
  dose,
  water,
  bag: bag,
  balance: balance,
  custom: custom,
);
Map<int, Award> cards(List<Cup> cups) => earn(Diary(cups, [], end));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    '41 to 43 adds an empty syncable album without replacing existing data',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute('CREATE TABLE kept (n INTEGER PRIMARY KEY)');
            raw.execute('INSERT INTO kept VALUES(11)');
            raw.execute('PRAGMA user_version=41');
          },
        ),
      );
      addTearDown(db.close);
      expect(await db.select(db.recapPrints).get(), isEmpty);
      expect(
        (await db.customSelect('SELECT n FROM kept').getSingle()).read<int>(
          'n',
        ),
        11,
      );
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        43,
      );
    },
  );
  test('a sealed pack survives reopening and keeps its first foil', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final before = Album(db, Diary([cup(9)], [], end), {}, {}, {}, false);
    await before.collect(keep: true);
    final after = await Album.load(db, 'en', today: end);
    expect(after.kept, isTrue);
    expect(after.opened, isFalse);
    await after.collect();
    expect(after.opened, isTrue);
    expect(after.cards[110]!.trail, [8]);
    expect(after.cards[111]!.at, DateTime(2026, 1, 9));
  });
  test(
    'every 2026 brewer has a unique fifth-brew award, including custom-only Stagg',
    () {
      expect(edition.length, 63);
      expect(edition.values.map((d) => d.key).toSet().length, 63);
      expect(brewerCards.length, 31);
      for (final entry in brewerCards.entries) {
        final five = List.generate(
          5,
          (i) => cup(i + 1, method: entry.key, custom: true),
        );
        expect(cards(five.take(4).toList()), isNot(contains(entry.value)));
        expect(cards(five)[entry.value]!.at, five.last.at);
      }
      expect(
        cards(List.generate(5, (i) => cup(i + 1, method: 'fellowstagg'))),
        isNot(contains(151)),
      );
    },
  );
  test('no history, partial years and back issues', () {
    expect(cards([]).keys, unorderedEquals([109, 110]));
    final c = cards([
      cup(0),
      Cup(DateTime(2024, 2, 29), 'a', 'b', 10, 130),
      cup(366),
    ]);
    expect(c.keys, unorderedEquals([109, 110, 113, 114, 153, 154]));
    expect(highlights(c.values).map((a) => a.no), [109, 110]);
  });
  test('all cadence thresholds use first brews and civil dates', () {
    final cups = [
      for (int i = 1; i <= 110; i++)
        for (final h in [i % 7 == 3 || i % 7 == 4 ? 10 : 7, 12, 15, 21])
          cup(i, hour: h),
      cup(111, hour: 0),
      cup(111, hour: 4),
      cup(111, hour: 16),
    ];
    final c = cards(cups.reversed.toList());
    expect(
      c.keys,
      containsAll([1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 25, 121, 122, 126]),
    );
    expect(c[121]!.at, DateTime(2026, 1, 50, 7, 1));
    expect(c[122]!.trail.length, 100);
    expect(c[1]!.trail.length, 10);
    expect(cards([for (var i = 1; i < 30; i++) cup(1)]), isNot(contains(1)));
    expect(cards([for (var i = 0; i < 10; i++) cup(3 + 7 * i)]), contains(9));
    expect(cards([for (var i = 1; i <= 250; i++) cup(i)]), contains(123));
    expect(
      cards([
        for (var i = 1; i <= 50; i++)
          if (i != 20) cup(i),
        cup(51),
      ]),
      isNot(contains(121)),
    );
  });
  test('one bag, recipe, ratio and ordering really matter', () {
    final c = cards([
      cup(1, balance: -1),
      cup(2, dose: 16),
      cup(3, dose: 17, balance: 0),
      cup(4, method: 'aeropress'),
      cup(5, method: 'chemex'),
      cup(6, dose: 30, water: 480),
      for (int i = 1; i <= 10; i++) cup(6 + i, bag: 'b$i'),
    ]);
    expect(c.keys, containsAll([40, 41, 42, 43, 46, 49]));
    expect(c[42]!.refs.length, 5);
    expect(c[49]!.refs.length, 10);
    expect(
      cards([
        cup(1, dose: 15, balance: 0),
        cup(2, dose: 15.9, balance: 1),
        cup(3, dose: 30, water: 470),
      ]).keys,
      isNot(anyElement(isIn([40, 43, 46]))),
    );
    expect(
      cards([cup(1, bag: null, balance: -1), cup(2, bag: null, balance: 0)]),
      isNot(contains(46)),
    );
    expect(
      cards([cup(1, balance: 1), cup(1, balance: 0)]),
      isNot(contains(46)),
    );
    final pack = highlights(c.values);
    expect(pack.length, 8);
    expect(pack.first.no, 109);
    expect(pack.last.no, 110);
  });
  test('UUIDv7 only, distinct bags, frozen 24th addition with no brews', () {
    final day = DateTime(2026, 3, 14, 9);
    final t = day.millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
    final id = '${t.substring(0, 8)}-${t.substring(8)}-7000-8000-0123456789ab';
    expect(bagDate(id), day);
    expect(bagDate(id.replaceFirst('-7', '-4')), isNull);
    final bags = [
      for (int i = 0; i < 26; i++)
        (id: 'bag$i', at: day.add(Duration(days: i)), roaster: 'Sample'),
    ];
    final d = Diary([], bags.reversed.followedBy(bags), end);
    final c = earn(d);
    expect(d.shelf, isTrue);
    expect(c[152]!.at, bags[23].at);
    expect(c[152]!.refs, bags.take(24).map((b) => b.id));
    expect(highlights(c.values).map((a) => a.no), [109, 152, 110]);
  });
  test(
    'verified library copy preserves frozen awards and unions pins, public copy never does',
    () async {
      AppDatabase make(String id) => AppDatabase(
        NativeDatabase.memory(),
        accountScope: AccountDatabaseScope(
          userId: id,
          partitionId: id,
          supabaseUrl: 'https://example.invalid',
          supabaseKey: 'mock',
          currentSession: () => null,
          localPartitionIsActive: () => true,
        ),
      );
      final guest = make('guest'), member = make('member');
      addTearDown(guest.close);
      addTearDown(member.close);
      final a = await Album.load(guest, 'en', today: DateTime(2026, 12, 12));
      await a.collect();
      await Album.discoverScout(guest, visible: () => true);
      await a.pin(109);
      final b = await Album.load(member, 'en', today: DateTime(2026, 12, 1));
      await b.collect();
      Future<void> transfer(bool private) => copyAccountData(
        source: guest,
        destination: member,
        sourceUserId: 'guest',
        destinationUserId: 'member',
        includePrivateRows: private,
      );
      await transfer(false);
      expect((await Album.load(member, 'en')).cards, isNot(contains(112)));
      await transfer(true);
      await transfer(true);
      final merged = await Album.load(member, 'en');
      expect(merged.cards.length, 3);
      expect(merged.pins, contains(109));
      expect(merged.cards[109]!.at, DateTime(2026, 12, 1));
      expect(merged.opened, isTrue);
      await merged.collect();
      expect(merged.cards[109]!.at, DateTime(2026, 12, 1));
    },
  );

  test('every dose label uses the frozen tenths, including reversed pairs', () {
    final c = cards([
      cup(1, dose: 30.7, water: 491.2),
      cup(2, dose: 15.35, water: 245.6),
      cup(3, dose: 16.35),
      cup(4, dose: 17.35),
    ]);
    expect(c[43]!.value, '15.4 · 30.7 g · 1∶16');
    expect(c[43]!.trail, [154, 307]);
    final scales = cards([
      cup(1, dose: 15.35),
      cup(2, dose: 16.35),
      cup(3, dose: 17.35),
    ]);
    expect(scales[40]!.value, '15.4 · 16.4 · 17.4 g');
    for (final m in brewerCards.entries) {
      final a = cards([
        for (int i = 1; i <= 5; i++)
          cup(i, dose: 15.35, method: m.key, custom: true),
      ])[m.value]!;
      expect(a.trail, everyElement(154));
      expect(a.value, endsWith('15.4 g'));
    }
  });

  test('even the outer points of the foil sky stay inside the circle', () {
    for (final u in [0.0, 0.9, 1.0]) {
      for (int i = 0; i <= 365; i++) {
        final p = Sky.foilPoint(u, i / 365);
        expect(
          (p - const Offset(.5, .5)).distance + 3 * 2.8 / 340,
          lessThan(.5),
        );
      }
    }
  });

  test('one cup and two cups on the same day have different endpoints', () {
    final c = Cup(DateTime(2024, 1, 1), 'v60', 'house', 15, 240);
    final one = Award.decode(cards([c])[153]!.encode())!;
    final two = cards([c, c])[153]!;
    expect(one.singleShift, true);
    expect(two.singleShift, false);
    expect(RecapCue.forAward(one), RecapCue.singleCup);
    expect(RecapCue.forAward(two), RecapCue.firstShift);
  });
  test(
    'guest copy keeps a pinned Podium linked to its renamed recipe',
    () async {
      final scope = AccountDatabaseScope(
        userId: 'guest',
        partitionId: 'guest',
        supabaseUrl: 'https://example.invalid',
        supabaseKey: 'mock',
        currentSession: () => null,
        localPartitionIsActive: () => true,
      );
      final guest = AppDatabase(NativeDatabase.memory(), accountScope: scope);
      final member = AppDatabase(NativeDatabase.memory());
      addTearDown(scope.client.dispose);
      addTearDown(guest.close);
      addTearDown(member.close);
      const id = 'usr-guest-brew';
      await guest
          .into(guest.brewingMethods)
          .insert(
            BrewingMethodsCompanion.insert(
              brewingMethodId: 'v60',
              brewingMethod: 'V60',
            ),
          );
      await guest
          .into(guest.supportedLocales)
          .insert(
            SupportedLocalesCompanion.insert(
              locale: 'en',
              localeName: 'English',
            ),
          );
      await guest
          .into(guest.recipes)
          .insert(
            RecipesCompanion.insert(
              id: id,
              brewingMethodId: 'v60',
              coffeeAmount: 15,
              waterAmount: 225,
              waterTemp: 94,
              brewTime: 180,
              vendorId: const Value('usr-guest'),
            ),
          );
      await guest
          .into(guest.recipeLocalizations)
          .insert(
            RecipeLocalizationsCompanion.insert(
              id: 'label',
              recipeId: id,
              locale: 'en',
              name: 'January',
              grindSize: 'medium',
              shortDescription: '',
            ),
          );
      final a = Album(
        guest,
        Diary([Cup(DateTime(2024, 1, 2), 'v60', id, 15, 225)], [], end),
        {},
        {},
        {},
        false,
      );
      await a.collect();
      await a.collect(year: 2024);
      await a.pin(113);
      await copyAccountData(
        source: guest,
        destination: member,
        sourceUserId: 'guest',
        destinationUserId: 'member',
        includePrivateRows: true,
      );
      final b = await Album.load(member, 'en', today: end);
      expect(b.pins, contains(113));
      expect(b.cards[113]!.refs.single, 'usr-member-brew');
      expect(b.labels[b.cards[113]!.refs.single], 'January');
      expect(b.cards[113]!.trail, a.cards[113]!.trail);
    },
  );

  test(
    'guest mail never reveals a different member letter or changes a small opening',
    () async {
      final scope = AccountDatabaseScope(
        userId: 'guest',
        partitionId: 'guest',
        supabaseUrl: 'https://example.invalid',
        supabaseKey: 'mock',
        currentSession: () => null,
        localPartitionIsActive: () => true,
      );
      final guest = AppDatabase(NativeDatabase.memory(), accountScope: scope);
      addTearDown(scope.client.dispose);
      addTearDown(guest.close);
      final a = Album(
        guest,
        Diary(
          [
            for (final m in brewerCards.keys.take(12))
              for (int i = 1; i <= 5; i++)
                cup(i, method: m, recipe: m, bag: null),
          ],
          [],
          end,
        ),
        {},
        {},
        {},
        false,
      );
      await a.collect();
      final opened = await a.openLetter(0);
      expect(opened, isNotEmpty);
      for (final small in [true, false]) {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final b = Album(
          db,
          Diary(
            small
                ? [cup(1)]
                : [
                    for (int i = 1; i <= 105; i++)
                      for (final h in [7, 12, 15, 21]) cup(i, hour: h),
                  ],
            [],
            end,
          ),
          {},
          {},
          {},
          false,
        );
        await b.collect();
        final first = b.opening.map((e) => e.no).toList();
        final sealed = small ? <int>[] : b.contents(0);
        expect(opened.toSet().intersection(sealed.toSet()), isEmpty);
        await copyAccountData(
          source: guest,
          destination: db,
          sourceUserId: 'guest',
          destinationUserId: 'member',
          includePrivateRows: true,
        );
        final after = await Album.load(db, 'en', today: end);
        expect(after.opening.map((e) => e.no), first);
        expect(after.visible.map((e) => e.no), containsAll(opened));
        if (!small) {
          expect(after.nextLetter, 0);
          expect(after.contents(0), sealed);
          expect(
            after.visible.map((e) => e.no).toSet().intersection(sealed.toSet()),
            isEmpty,
          );
        }
      }
    },
  );
}
