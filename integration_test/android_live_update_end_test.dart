import 'dart:async';
import 'dart:io';

import 'package:coffee_timer/services/android_live_update_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'a queued end removes its own notification before the next start',
    (tester) async {
      const channel = MethodChannel('com.coffee.timer/live_updates');
      final messenger = tester.binding.defaultBinaryMessenger;
      final started = Completer<void>();
      final reply = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isSupported') return true;
        calls.add(call.method);
        if (call.method == 'startBrewing' && !started.isCompleted) {
          started.complete();
          await reply.future;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = AndroidLiveUpdateService.instance;
      Future<void> start() => service.startBrewingActivity(
        recipeName: 'Coffee',
        stepDescription: 'Brew',
        channelName: 'Brew',
        channelDescription: 'Timer',
        contentText: 'Brewing',
        currentStep: 1,
        totalSteps: 1,
        stepElapsedSeconds: 0,
        stepTotalSeconds: 60,
        isPaused: false,
      );
      final first = start();
      await started.future;
      final end = service.endBrewingActivity();
      final second = start();
      reply.complete();
      await Future.wait([first, end, second]);
      await service.endBrewingActivity();
      expect(calls, [
        'startBrewing',
        'endBrewing',
        'startBrewing',
        'endBrewing',
      ]);
    },
    skip: !Platform.isAndroid,
  );
}
