import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/services/haptics_service.dart';
import 'package:coffee_timer/widgets/app_switch_list_tile.dart';
import 'package:coffee_timer/widgets/brew_diary/diary_field_editors.dart';
import 'package:coffee_timer/widgets/brewing/layout_preview_cards.dart';
import 'package:coffee_timer/widgets/recipe_detail/slider_chronicler_1002.dart';
import 'package:coffee_timer/widgets/recipe_detail/sliders_106.dart';
import 'package:coffee_timer/widgets/roaster_profile/star_rating.dart';
import 'package:coffee_timer/widgets/roaster_profile/taste_profile_sliders.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Object?> recordedHaptics;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppHaptics.instance.resetForTesting();
    recordedHaptics = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        recordedHaptics.add(call.arguments);
      }
      return null;
    });
  });

  tearDown(() {
    AppHaptics.instance.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Widget wrap(Widget child) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(body: Center(child: child)),
      );

  group('AppHaptics service', () {
    test('defaults to enabled and maps semantic methods to platform haptics',
        () {
      AppHaptics.instance.platformOverrideForTesting = true;
      expect(AppHaptics.instance.isEnabled, isTrue);

      AppHaptics.tick();
      AppHaptics.tap();
      AppHaptics.confirm();
      AppHaptics.thud();

      expect(recordedHaptics, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.heavyImpact',
      ]);
    });

    test('suppresses all haptics when disabled or on unsupported platforms',
        () async {
      AppHaptics.instance.platformOverrideForTesting = false;
      AppHaptics.tick();
      AppHaptics.tap();
      AppHaptics.confirm();
      AppHaptics.thud();
      expect(recordedHaptics, isEmpty);

      AppHaptics.instance.platformOverrideForTesting = true;
      await AppHaptics.instance.setEnabled(false);
      AppHaptics.tick();
      AppHaptics.tap();
      AppHaptics.confirm();
      AppHaptics.thud();
      expect(recordedHaptics, isEmpty);
    });

    test('persists enabled preference and restores via load / loadFromPrefs',
        () async {
      await AppHaptics.instance.setEnabled(false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AppHaptics.prefsKey), isFalse);

      AppHaptics.instance.resetForTesting();
      expect(AppHaptics.instance.isEnabled, isTrue);

      await AppHaptics.instance.load();
      expect(AppHaptics.instance.isEnabled, isFalse);

      AppHaptics.instance.resetForTesting();
      AppHaptics.instance.loadFromPrefs(prefs);
      expect(AppHaptics.instance.isEnabled, isFalse);
    });
  });

  group('Tactile controls', () {
    testWidgets('AppToggleSwitch fires lightImpact when toggled and respects opt-out',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      var value = false;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => AppSwitchListTile(
              title: 'Toggle me',
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Toggle me'));
      await tester.pumpAndSettle();
      expect(value, isTrue);
      expect(recordedHaptics, ['HapticFeedbackType.lightImpact']);

      // When haptics are disabled globally, toggling stays silent.
      recordedHaptics.clear();
      await AppHaptics.instance.setEnabled(false);
      await tester.tap(find.text('Toggle me'));
      await tester.pumpAndSettle();
      expect(value, isFalse);
      expect(recordedHaptics, isEmpty);
    });

    testWidgets('SweetnessStrengthSliders and CoffeeChroniclerSizeSlider tick on notch change',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      var sweetness = 0;
      var strength = 0;
      var size = 0;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SweetnessStrengthSliders(
                  sweetnessPosition: sweetness,
                  strengthPosition: strength,
                  onSweetnessChanged: (v) => setState(() => sweetness = v),
                  onStrengthChanged: (v) => setState(() => strength = v),
                ),
                CoffeeChroniclerSizeSlider(
                  position: size,
                  onChanged: (v) => setState(() => size = v),
                ),
              ],
            ),
          ),
        ),
      );

      final sliders = find.byType(Slider);
      expect(sliders, findsNWidgets(3));

      // Drag sweetness slider from 0 to right edge (2).
      await tester.drag(sliders.at(0), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(sweetness, 2);
      expect(recordedHaptics, contains('HapticFeedbackType.selectionClick'));

      // Drag chronicler size slider from 0 to right edge (2).
      recordedHaptics.clear();
      await tester.drag(sliders.at(2), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(size, 2);
      expect(recordedHaptics, contains('HapticFeedbackType.selectionClick'));
    });

    testWidgets('TasteProfileSliders fires lightImpact on first touch and selectionClick on notches',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      double? sweetness;
      final interacted = <String>{};

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => TasteProfileSliders(
              sweetness: sweetness,
              readOnly: false,
              interactedKeys: interacted,
              onSliderInteracted: (key) => setState(() => interacted.add(key)),
              onChanged: (values) =>
                  setState(() => sweetness = values['sweetness']),
            ),
          ),
        ),
      );

      final firstSlider = find.byType(Slider).first;
      await tester.drag(firstSlider, const Offset(150, 0));
      await tester.pumpAndSettle();

      expect(interacted, contains('sweetness'));
      expect(recordedHaptics.first, 'HapticFeedbackType.lightImpact');
    });

    testWidgets('DiaryTasteEditor ticks only when switching chips',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      int? selected;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => DiaryTasteEditor(
              value: selected,
              labels: const ['Sour', 'Balanced', 'Bitter'],
              onChanged: (v) => setState(() => selected = v),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Balanced'));
      await tester.pumpAndSettle();
      expect(selected, 0);
      expect(recordedHaptics, ['HapticFeedbackType.selectionClick']);

      // Re-tapping the already-selected chip emits no extra tick.
      await tester.tap(find.text('Balanced'));
      await tester.pumpAndSettle();
      expect(recordedHaptics, ['HapticFeedbackType.selectionClick']);
    });

    testWidgets('StarRating fires selectionClick for 1-4 stars and lightImpact for 5 stars',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      var rating = 0.0;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => StarRating(
              value: rating,
              interactive: true,
              onChanged: (v) => setState(() => rating = v),
            ),
          ),
        ),
      );

      final stars = find.byType(Icon);
      await tester.tap(stars.at(2)); // 3 stars
      await tester.pump();
      expect(rating, 3.0);
      expect(recordedHaptics, ['HapticFeedbackType.selectionClick']);

      await tester.tap(stars.at(4)); // 5 stars
      await tester.pump();
      expect(rating, 5.0);
      expect(recordedHaptics, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
      ]);
    });

    testWidgets('LayoutPreviewCards ticks only when selecting the other layout',
        (tester) async {
      AppHaptics.instance.platformOverrideForTesting = true;
      var current = LayoutChoice.classic;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutPreviewCards(
                current: current,
                onSelected: (choice) => setState(() => current = choice),
                instruction: 'Bloom with 50 g',
                nextInstruction: 'Pour to 250 g',
                stepSeconds: 45,
              ),
            ),
          ),
        ),
      );

      // Tapping already-selected Classic stays silent.
      await tester.tap(find.bySemanticsIdentifier('layoutChoiceClassicCard'));
      await tester.pump();
      expect(recordedHaptics, isEmpty);

      // Switching to Immersive fires a tick.
      await tester.tap(find.bySemanticsIdentifier('layoutChoiceImmersiveCard'));
      await tester.pump();
      expect(current, LayoutChoice.pour);
      expect(recordedHaptics, ['HapticFeedbackType.selectionClick']);
    });
  });
}
