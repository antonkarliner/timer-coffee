import 'dart:async';
import 'dart:typed_data' show Endian;

import 'package:audio_session/audio_session.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/sound.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements AudioSession {
  final interruptions = StreamController<AudioInterruptionEvent>.broadcast(
    sync: true,
  );
  final unplug = StreamController<void>.broadcast(sync: true);

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      interruptions.stream;
  @override
  Stream<void> get becomingNoisyEventStream => unplug.stream;
}

class _Player extends Fake implements AudioPlayer {
  final played = <String>[];
  String? current;
  bool active = false;
  bool disposed = false;
  Completer<void>? loading;

  @override
  Future<Duration?> setAsset(
    String assetPath, {
    String? package,
    bool preload = true,
    Duration? initialPosition,
    dynamic tag,
  }) async {
    current = assetPath;
    await loading?.future;
    return null;
  }

  @override
  Future<void> play() async {
    played.add(current!);
    active = true;
  }

  @override
  Future<void> pause() async => active = false;
  @override
  Future<void> dispose() async {
    active = false;
    disposed = true;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('Control Group plays one audible tick per bag', () async {
    // The local renderer writes mono, signed 16-bit PCM, 44-byte WAV header.
    final wave = await rootBundle.load(RecapCue.ability(42).asset);
    final rate = wave.getUint32(24, Endian.little);
    final samples = wave.buffer.asInt16List(
      wave.offsetInBytes + 44,
      (wave.lengthInBytes - 44) ~/ 2,
    );
    final peak = samples.fold<int>(0, (p, s) => s.abs() > p ? s.abs() : p);
    final gap = (rate * .15).round();
    int ticks = 0, last = -gap;
    for (var i = 0; i < samples.length; i++) {
      if (samples[i].abs() < peak * .4) continue;
      if (i - last >= gap) ticks++;
      last = i;
    }
    expect(ticks, 5);
  });

  test(
    'every cue has a bundled PCM file and every edition can play an ability',
    () async {
      final assets = RecapCue.values.map((c) => c.asset).toSet();
      expect(assets.length, RecapCue.values.length);
      for (final asset in assets) {
        final data = await rootBundle.load(asset);
        expect(
          String.fromCharCodes(data.buffer.asUint8List(data.offsetInBytes, 4)),
          'RIFF',
        );
        expect(
          data.lengthInBytes,
          inInclusiveRange(4096, 44 + 24000 * 2 * 215 ~/ 100),
        );
      }
      expect(
        edition.keys.map(RecapCue.ability).toSet().length,
        greaterThan(10),
      );
      expect(RecapCue.ability(1), RecapCue.dawn);
      expect(RecapCue.ability(18), RecapCue.espresso);
      expect(RecapCue.ability(25), RecapCue.regular);
      expect(RecapCue.ability(42), RecapCue.lineup);
      expect(RecapCue.ability(11), RecapCue.woodpecker);
      expect(RecapCue.ability(13), RecapCue.fineStream);
      expect(RecapCue.ability(15), RecapCue.frenchPress);
      expect(RecapCue.ability(17), RecapCue.moka);
      expect(RecapCue.ability(24), RecapCue.phin);
      expect([1, 10, 111].map(RecapCue.ability).toSet(), hasLength(3));
      expect({
        for (int n = 1; n <= 12; n++) RecapCue.ability(n),
      }, hasLength(12));
      expect(RecapCue.ability(113), RecapCue.podium);
      expect(RecapCue.ability(114), RecapCue.postmark);
      expect(RecapCue.ability(153), RecapCue.firstShift);
      expect(RecapCue.ability(154), RecapCue.stamp);
      expect(RecapCue.ability(110), RecapCue.goodnight);
      final newVoices = [
        8,
        14,
        21,
        40,
        46,
        110,
        114,
        121,
        133,
        138,
        141,
        151,
        152,
        153,
      ].map(RecapCue.ability);
      expect(newVoices.toSet(), hasLength(14));
      expect(
        newVoices,
        isNot(anyElement(isIn([RecapCue.pin, RecapCue.turn, RecapCue.slide]))),
      );
      expect([121, 122, 123, 126, 152].map(RecapCue.ability), [
        RecapCue.lamplight,
        RecapCue.sunCrown,
        RecapCue.forest,
        RecapCue.binding,
        RecapCue.cabinet,
      ]);
    },
  );

  group('route audio', () {
    late _Session session;
    late _Player player;
    late RecapSound sound;
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    late SharedPreferences prefs;
    RecapSound visit() => RecapSound(
      prefs: prefs,
      player: () => player,
      session: () async => session,
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      session = _Session();
      player = _Player();
      sound = visit();
    });

    tearDown(() async {
      sound.dispose();
      await session.interruptions.close();
      await session.unplug.close();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('new visits restore both choices without ringing the bell', () async {
      expect(sound.enabled, isFalse);
      sound.toggle();
      sound.dispose();
      await prefs.reload();
      sound = visit();
      await settle();
      expect(sound.enabled, isTrue);
      expect(player.played, isEmpty);
      sound.play(RecapCue.toast);
      await settle();
      expect(player.played, [RecapCue.toast.asset]);

      sound.toggle();
      sound.dispose();
      await prefs.reload();
      sound = visit();
      expect(sound.enabled, isFalse);
    });

    test(
      'opt in plays the bell, muting stops it, and muted actions are silent',
      () async {
        var updates = 0;
        sound.addListener(() => updates++);
        sound.play(RecapCue.toast);
        await settle();
        expect(session.unplug.hasListener, isFalse);
        expect(player.played, isEmpty);
        sound.toggle();
        await settle();
        expect(player.active, isTrue);
        sound.toggle();
        sound.play(RecapCue.purr);
        await settle();
        expect(player.active, isFalse);
        expect(player.played, [RecapCue.bell.asset]);
        expect(updates, 2);
      },
    );

    test(
      'only the latest request wins, including during a slow load',
      () async {
        player.loading = Completer();
        sound.toggle();
        await settle();
        expect(player.current, RecapCue.bell.asset);
        sound.play(RecapCue.tear);
        sound.play(RecapCue.gold);
        player.loading!.complete();
        await settle();
        expect(player.played, [RecapCue.gold.asset]);
        sound.stop();
        expect(player.active, isFalse);
      },
    );

    test('leaving the foreground cancels a load without resuming it', () async {
      player.loading = Completer();
      sound.toggle();
      await settle();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      sound.play(RecapCue.purr);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      player.loading!.complete();
      await settle();
      expect(player.played, isEmpty);
      sound.play(RecapCue.pin);
      await settle();
      expect(player.active, isTrue);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(player.active, isFalse);
    });

    test('interruptions and unplugging stop cues without resuming', () async {
      sound.toggle();
      await settle();
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      sound.play(RecapCue.pour);
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      await settle();
      expect(player.played, [RecapCue.bell.asset]);
      expect(player.active, isFalse);
      sound.play(RecapCue.pin);
      await settle();
      expect(player.active, isTrue);
      session.unplug.add(null);
      expect(player.active, isFalse);
    });

    test('a fresh opt-in can recover after permanent loss of focus', () async {
      sound.toggle();
      await settle();
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      sound.play(RecapCue.tear);
      await settle();
      expect(player.active, isFalse);
      sound.toggle();
      sound.toggle();
      await settle();
      expect(player.played, [RecapCue.bell.asset, RecapCue.bell.asset]);
    });

    test(
      'disposal cancels listeners and invalidates outstanding work',
      () async {
        player.loading = Completer();
        sound.toggle();
        await settle();
        sound.dispose();
        player.loading!.complete();
        sound.play(RecapCue.wings);
        await settle();
        expect(player.played, isEmpty);
        expect(player.disposed, isTrue);
        expect(session.interruptions.hasListener, isFalse);
        expect(session.unplug.hasListener, isFalse);
      },
    );
  });
}
