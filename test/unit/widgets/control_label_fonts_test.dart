import 'package:coffee_timer/providers/theme_provider.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('web controls use bundled fonts', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeProvider(ThemeMode.light).lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              AppElevatedButton(
                label: 'Add step',
                icon: Icons.add,
                onPressed: () {},
              ),
              const AppElevatedButton(label: 'Save', onPressed: null),
              AppTextButton(label: 'Diary', onPressed: () {}),
              AppTextButton(
                label: 'Details',
                textStyle: AppTextStyles.caption,
                onPressed: () {},
              ),
              const Chip(
                label: Text('15 g'),
                labelStyle: AppTextStyles.caption,
              ),
              FilterChip(
                label: const Text('All'),
                selected: true,
                onSelected: (_) {},
              ),
              const Directionality(
                textDirection: TextDirection.rtl,
                child: ChoiceChip(label: Text('متوازن'), selected: true),
              ),
            ],
          ),
        ),
      ),
    );

    final labels = [
      'Add step',
      'Save',
      'Diary',
      'Details',
      '15 g',
      'All',
      'متوازن',
    ];
    for (final label in labels) {
      final text = tester.widget<RichText>(
        find.descendant(of: find.text(label), matching: find.byType(RichText)),
      );
      final style = text.text.style!;
      expect(style.fontFamily, kIsWeb ? 'Inter' : null, reason: label);
      expect(
        style.fontFamilyFallback,
        kIsWeb ? ['ProviderLabelSans'] : null,
        reason: label,
      );
    }
    expect(
      Directionality.of(tester.element(find.text('متوازن'))),
      TextDirection.rtl,
    );
  });
}
