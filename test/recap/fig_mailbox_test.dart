import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/finish_letter.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/recap/fig_letter.dart';
import 'package:coffee_timer/recap/fig_mailbox.dart';
import 'package:coffee_timer/recap/fig_reminders.dart';
import 'package:coffee_timer/recap/letters.dart';
import 'package:coffee_timer/widgets/app_switch_list_tile.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'letters_test.dart' show addBag, addBrew, winterAlbum;
import 'story_test.dart' show harness;

class MailRouter extends RootStackRouter {
  MailRouter(this.home);
  final Widget home;
  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/',
      page: PageInfo('Finish', builder: (_) => home),
    ),
    AutoRoute(path: '/yearly_stats_story_26', page: RecapRoute.page),
  ];
}

class Alerts extends FigAlerts {
  final masterSwitch = StreamController<bool>.broadcast();
  bool permitted = false,
      grant = true,
      on = true,
      supported = true,
      accept = true;
  int asks = 0, cancellations = 0;
  final scheduled = <DateTime>[];
  @override
  bool get available => supported;
  @override
  Stream<bool> get changes => masterSwitch.stream;
  @override
  Future<bool> get master async => on;
  @override
  Future<bool> get allowed async => permitted;
  @override
  Future<bool> ask() async {
    asks++;
    return permitted = grant;
  }

  @override
  Future<void> cancel() async {
    cancellations++;
  }

  @override
  Future<bool> schedule(DateTime when) async {
    scheduled.add(when);
    return accept;
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  late DateTime now;
  late Alerts api;
  late FigMailbox box;
  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 25, 11);
    db = AppDatabase(NativeDatabase.memory());
    api = Alerts();
    box = FigMailbox(db, prefs, alerts: api, clock: () => now);
    await box.refresh();
    addTearDown(() async {
      box.dispose();
      await FigReminders.inOrder(() async {});
      await api.masterSwitch.close();
      await db.close();
    });
  }

  test('guest mail counts a brew between sealing and opening', () async {
    await start();
    await winterAlbum(db).collect(keep: true);
    await addBrew(db, now);
    final a = await Album.load(db, 'en', today: now);
    await a.collect();
    await box.refresh();
    await a.openLetter(0);
    await box.refresh();
    expect(box.letter?.index, 1);
    expect(a.envelope?.key, box.letter?.key);
  });

  test(
    'an open guest album follows delivery, re-entry and local refresh',
    () async {
      await start();
      final a = winterAlbum(db);
      await a.collect();
      await a.openLetter(0);
      await box.refresh();
      expect(a.envelope, isNull);

      Future<void> watchDelivery(int index, Future<void> Function() act) async {
        final delivered = Completer<void>();
        void changed() {
          if (a.envelope?.index == index && !delivered.isCompleted) {
            delivered.complete();
          }
        }

        a.addListener(changed);
        try {
          await act();
          await delivered.future.timeout(const Duration(seconds: 3));
          expect(a.envelope?.key, box.letter?.key);
        } finally {
          a.removeListener(changed);
        }
      }

      await watchDelivery(1, () async {
        await addBrew(db, now);
        await box.refresh();
      });
      await a.openLetter(1);
      now = now.add(const Duration(hours: 1));
      await addBag(db, now);
      await box.refresh();
      expect(box.letter?.index, 2);
      await watchDelivery(2, () async {});
      await a.openLetter(2);
      now = now.add(const Duration(hours: 1));
      await addBrew(db, now);
      await box.refresh();
      await a.sync(refresh: true);
      expect(box.letter?.index, 3);
      expect(a.envelope?.key, box.letter?.key);
      expect(a.confirmed, isFalse);
    },
  );

  test(
    'More badge follows local activity and synced reads, even without reopening the album',
    () async {
      await start();
      final a = winterAlbum(db);
      await a.collect(keep: true);
      await box.refresh();
      expect(box.letter, isNull);
      expect(box.offerReminders, isFalse);
      Future<void> watch(Future<void> Function() act) async {
        final ready = Completer<void>();
        void changed() {
          if (!ready.isCompleted) ready.complete();
        }

        box.addListener(changed);
        await act();
        await ready.future.timeout(const Duration(seconds: 3));
        box.removeListener(changed);
      }

      await watch(() async {
        await a.collect();
      });
      expect(box.letter?.index, 0);
      expect(box.offerReminders, isFalse);
      expect(await box.toggle(true), isFalse);
      await watch(() async {
        await a.openLetter(0);
      });
      expect(box.letter, isNull);
      expect(box.offerReminders, isTrue);
      expect(api.asks, 0);
      await watch(() => addBag(db, now.subtract(const Duration(hours: 2))));
      expect(box.letter?.index, 1);
      expect(api.scheduled, isEmpty);
      expect(await box.toggle(true), isTrue);
      expect(api.asks, 1);
      expect(api.scheduled, [now.add(const Duration(hours: 48))]);
      await watch(() async {
        await db
            .into(db.recapPrints)
            .insert(
              RecapPrintsCompanion.insert(
                editionKey: FigPost.mark('read', 1),
                snapshot: '1',
              ),
            );
      });
      await box.refresh();
      expect(box.letter, isNull);
      expect(api.cancellations, 1);
      await watch(() => addBrew(db, now));
      expect(box.letter?.index, 2);
      await box.refresh();
      expect(api.scheduled, hasLength(2));
      expect(await box.toggle(false), isTrue);
      expect(api.cancellations, 2);
      expect(box.letter?.index, 2);
    },
  );

  test(
    'only saved brews after issue can show a surprise, once per letter and per 24 hours',
    () async {
      await start();
      final a = winterAlbum(db);
      await a.collect();
      await addBrew(db, DateTime(2026, 12, 20));
      expect(
        await box.forBrew(DateTime(2026, 12, 20).toIso8601String()),
        isNull,
      );
      expect(await box.forBrew('failed'), isNull);
      await addBrew(db, now);
      final first = (await box.forBrew(now.toIso8601String()))!;
      expect(first.index, 0);
      await box.shown(first);
      expect(await box.forBrew(now.toIso8601String()), isNull);
      await a.openLetter(0);
      now = now.add(const Duration(hours: 23));
      await addBrew(db, now);
      expect(await box.forBrew(now.toIso8601String()), isNull);
      box.dispose();
      box = FigMailbox(db, prefs, alerts: api, clock: () => now);
      expect(await box.forBrew(now.toIso8601String()), isNull);
      now = now.add(const Duration(hours: 1));
      await addBrew(db, now);
      expect((await box.forBrew(now.toIso8601String()))?.index, 1);
      box.request(first);
      expect(box.takeRequest(box.letter!), isFalse);
      expect(api.asks, 0);
    },
  );

  test(
    'one device alarm survives restart, never repeats a letter and spaces subsequent ones by seven days',
    () async {
      await start();
      final plan = FigReminders(prefs, 'library', api);
      await plan.reconcile('a', now);
      expect(api.asks, 0);
      expect(api.scheduled, isEmpty);
      expect(await plan.setEnabled(true), isTrue);
      await plan.reconcile('a', now);
      final due = now.add(const Duration(hours: 48));
      expect(api.scheduled, [due]);
      final again = FigReminders(prefs, 'library', api);
      await again.reconcile(
        'a',
        now.add(const Duration(hours: 12)),
        restore: true,
      );
      expect(api.scheduled, [due, due]);
      await again.reconcile('a', due);
      await again.reconcile('a', due.add(const Duration(hours: 1)));
      expect(api.cancellations, 0);
      expect(api.scheduled, hasLength(2));
      await again.reconcile('b', due.add(const Duration(hours: 2)));
      expect(api.scheduled.last, due.add(const Duration(days: 7)));
      final other = FigReminders(prefs, 'other', api);
      final old = api.cancellations;
      await other.reconcile('b', due.add(const Duration(hours: 3)));
      expect(api.cancellations, old + 1);
      expect(other.enabled, isFalse);
      expect(api.asks, 1);
    },
  );

  test(
    'no permission on passive entry, denial, disabled master, unavailable platforms and rejected schedules',
    () async {
      await start();
      final plan = FigReminders(prefs, 'local', api);
      api.supported = false;
      expect(await plan.setEnabled(true), isFalse);
      api.supported = true;
      api.on = false;
      expect(await plan.setEnabled(true), isFalse);
      expect(api.asks, 0);
      api.on = true;
      api.grant = false;
      expect(await plan.setEnabled(true), isFalse);
      expect(plan.enabled, isFalse);
      api.permitted = true;
      expect(await plan.setEnabled(true), isTrue);
      api.accept = false;
      await plan.reconcile('a', now);
      api.accept = true;
      await plan.reconcile('a', now.add(const Duration(hours: 4)));
      expect(api.scheduled, [
        now.add(const Duration(hours: 48)),
        now.add(const Duration(hours: 48)),
      ]);
      api.on = false;
      await plan.reconcile('a', now);
      expect(api.cancellations, 1);
      expect(api.asks, 1);
    },
  );

  test(
    'removal cancels only the alarm belonging to the removed library',
    () async {
      await start();
      final a = FigReminders(prefs, 'libraryA', api);
      final b = FigReminders(prefs, 'libraryB', api);
      await a.setEnabled(true);
      await b.setEnabled(true);
      await a.reconcile('1', now);
      await b.forgetLibrary();
      expect(b.enabled, isFalse);
      expect(a.enabled, isTrue);
      expect(api.cancellations, 0);
      await a.forgetLibrary();
      expect(a.enabled, isFalse);
      expect(api.cancellations, 1);
      expect(prefs.getKeys().where((k) => k.startsWith('libraryA.')), isEmpty);
    },
  );

  testWidgets(
    'a Finish tap leads to the tear, then the postscript and a separate opt-in',
    (t) async {
      t.view.physicalSize = const Size(320, 670);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await start();
      await t.runAsync(() => AnalyticsService.initialize(prefs));
      final analytics = AnalyticsService.instance;
      addTearDown(AnalyticsService.resetForTesting);
      final a = winterAlbum(db);
      await a.collect();
      await box.refresh();
      final router = MailRouter(Scaffold(body: FinishLetter(box, box.letter!)));
      addTearDown(router.dispose);
      await t.pumpWidget(
        MultiProvider(
          providers: [
            Provider.value(value: db),
            ChangeNotifierProvider.value(value: box),
            ChangeNotifierProvider(create: (_) => DateTimeFormatService()),
          ],
          child: MaterialApp.router(
            routerConfig: router.config(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('I sat on this one\nto keep it warm.'), findsOneWidget);
      await t.tap(find.text('Open the letter'));
      await t.pumpAndSettle();
      expect(find.byType(SealedLetter), findsOneWidget);
      expect(find.byType(AppSwitchListTile), findsNothing);
      await t.tap(find.text('Tear open the envelope'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.close));
      await t.pumpAndSettle();
      expect(find.textContaining('P.S.'), findsOneWidget);
      expect(
        analytics.bufferedEventsForTesting
            .where((e) => e['event_name'] == 'wild_brews_mail')
            .map((e) => e['properties']),
        [
          {'action': 'finish_shown'},
          {'action': 'finish_tapped'},
          {'action': 'opened'},
        ],
      );
      expect(find.text('Letters from Fig'), findsOneWidget);
      expect(api.asks, 0);
      await t.ensureVisible(find.text('Letters from Fig'));
      await t.pumpAndSettle();
      await t.tap(find.text('Letters from Fig'));
      await t.pumpAndSettle();
      expect(api.asks, 1);
      expect(box.reminders.enabled, isTrue);
      expect(api.scheduled, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Finish stationery fits narrow screens in every language and gold gets its own line',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await start();
      for (final locale in AppLocalizations.supportedLocales) {
        await t.pumpWidget(
          harness(
            db,
            Scaffold(
              body: SingleChildScrollView(
                child: FigLetter(
                  index: 0,
                  total: 6,
                  ids: [121],
                  ready: true,
                  finish: true,
                  onOpen: () {},
                ),
              ),
            ),
            locale: locale.languageCode,
          ),
        );
        await t.pumpAndSettle();
        final l = AppLocalizations.of(t.element(find.byType(FigLetter)))!;
        expect(find.text(l.wbHeavy), findsOneWidget);
        expect(t.takeException(), isNull, reason: locale.languageCode);
      }
    },
  );
}
