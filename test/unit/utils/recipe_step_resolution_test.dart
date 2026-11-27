import 'package:coffee_timer/models/brew_step_model.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/utils/recipe_step_resolution.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _resolve(
  String? placeholder, {
  Duration time = Duration.zero,
  int? sweetness,
  int? strength,
  int? chronicler,
}) =>
    replaceTimePlaceholder(time, placeholder, sweetness, strength, chronicler);

void main() {
  group('replaceTimePlaceholder', () {
    test('sweetness slider resolves t1/t2 at every position', () {
      for (final position in [0, 1, 2]) {
        expect(
          _resolve('<t1>', sweetness: position),
          const Duration(seconds: 10),
        );
        expect(
          _resolve('<t2>', sweetness: position),
          const Duration(seconds: 35),
        );
      }
    });

    test('strength slider resolves t3–t6 per position', () {
      const expected = {
        // Light: every strength step is 0 s and stays unresolved (zero),
        // so the brewing screen and preview skip it.
        0: {'t3': 0, 't4': 0, 't5': 0, 't6': 0},
        1: {'t3': 10, 't4': 35, 't5': 0, 't6': 0},
        2: {'t3': 10, 't4': 35, 't5': 10, 't6': 35},
      };
      expected.forEach((position, values) {
        values.forEach((key, seconds) {
          expect(
            _resolve('<$key>', strength: position),
            Duration(seconds: seconds),
            reason: 'strength $position, $key',
          );
        });
      });
    });

    test('Coffee Chronicler slider resolves t7/t8 per position', () {
      const expected = {0: (30, 55), 1: (45, 70), 2: (75, 55)};
      expected.forEach((position, seconds) {
        expect(
          _resolve('<t7>', chronicler: position),
          Duration(seconds: seconds.$1),
        );
        expect(
          _resolve('<t8>', chronicler: position),
          Duration(seconds: seconds.$2),
        );
      });
    });

    test('a step with a real time is returned unchanged', () {
      const time = Duration(seconds: 42);
      expect(
        _resolve('<t2>', time: time, sweetness: 1, strength: 2, chronicler: 0),
        time,
      );
      expect(_resolve(null, time: time, sweetness: 1), time);
    });

    test('no placeholder, unknown key or missing slider stays zero', () {
      expect(_resolve(null, sweetness: 1, strength: 2), Duration.zero);
      expect(_resolve('<t9>', sweetness: 1, strength: 2), Duration.zero);
      expect(_resolve('<t7>', sweetness: 1, strength: 2), Duration.zero);
    });
  });

  group('layoutPreviewStepsFor on a slider recipe', () {
    RecipeModel recipe({required int strength}) => RecipeModel(
      id: 'slider',
      name: 'Slider recipe',
      brewingMethodId: 'method',
      coffeeAmount: 20,
      waterAmount: 300,
      grindSize: 'Medium',
      brewTime: const Duration(minutes: 3),
      shortDescription: 'Test',
      sweetnessSliderPosition: 1,
      strengthSliderPosition: strength,
      steps: [
        BrewStepModel(
          id: 'prep',
          order: 1,
          description: 'Rinse the filter',
          time: Duration.zero,
        ),
        BrewStepModel(
          id: 'p1',
          order: 2,
          description: 'First pour',
          time: Duration.zero,
          timePlaceholder: '<t1>',
        ),
        BrewStepModel(
          id: 'p2',
          order: 3,
          description: 'Second pour',
          time: Duration.zero,
          timePlaceholder: '<t2>',
        ),
        BrewStepModel(
          id: 'p3',
          order: 4,
          description: 'Strength pour',
          time: Duration.zero,
          timePlaceholder: '<t3>',
        ),
      ],
    );

    test('uses the first two slider-timed steps', () {
      final preview = layoutPreviewStepsFor(recipe(strength: 2));
      expect(preview.instruction, 'First pour');
      expect(preview.nextInstruction, 'Second pour');
      expect(preview.stepSeconds, 10);
    });

    test('Light strength drops the 0 s strength step only', () {
      final preview = layoutPreviewStepsFor(recipe(strength: 0));
      expect(preview.instruction, 'First pour');
      expect(preview.nextInstruction, 'Second pour');
    });
  });
}
