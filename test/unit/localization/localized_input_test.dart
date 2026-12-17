import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/widgets/new_beans/optional_details/sections/inventory_section.dart';
import 'package:coffee_timer/widgets/fields/otp_code_field.dart';
import 'package:coffee_timer/services/resolved_app_locale.dart';
import 'package:coffee_timer/utils/bean_amount_format.dart';
import 'package:coffee_timer/widgets/fields/localized_input_formatters.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Bokmål resolves to the same code for recipes and notifications', () {
    for (final tag in ['nb', 'nb-NO', 'NB_no', 'no']) {
      expect(ResolvedAppLocale.primaryCode(tag), 'no');
    }
    expect(ResolvedAppLocale.primaryCode('zh-Hans'), 'zh');
    expect(ResolvedAppLocale.primaryCode('pt_PT'), 'pt');
    expect(ResolvedAppLocale.primaryCode(''), isNull);
  });
  test('bean amounts use app digits, precision and translated units', () {
    expect(
      lookupAppLocalizations(const Locale('fr')).grams(250.5),
      '250,5\u00a0g',
    );
    expect(
      lookupAppLocalizations(const Locale('ru')).milliliters(250),
      '250\u00a0мл',
    );
    expect(
      lookupAppLocalizations(const Locale('fa')).grams(12.5),
      '\u2066۱۲٫۵\u2069\u00a0g',
    );
  });
  test('a malformed paste cannot truncate or multiply an amount', () {
    const old = TextEditingValue(text: '15');
    final formatter = localizedNumberInput(decimal: true);
    for (final text in ['1,234.56', '1.2.3', '۱۲٫۵٫۰', '25 g', '-2']) {
      expect(
        formatter.formatEditUpdate(old, TextEditingValue(text: text)),
        old,
      );
    }
    const input = TextEditingValue(
      text: '۲۵۰٫۵',
      selection: TextSelection.collapsed(offset: 4),
    );
    expect(
      formatter.formatEditUpdate(old, input),
      input.copyWith(text: '250.5'),
    );
    expect(
      localizedNumberInput(decimal: false).formatEditUpdate(old, input),
      old,
    );
  });
  test('method and recipe names survive as a single localized message', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final loc = lookupAppLocalizations(locale);
      const name = 'V60 4:6';
      expect(loc.finishmsg(name).split(name), hasLength(2));
      expect(
        loc.finishmsg(name),
        isNot(contains('\n')),
        reason: locale.toString(),
      );
      expect(loc.lastrecipe(name).split(name), hasLength(2));
      expect(loc.lastrecipe(name), isNot(contains(':V60')));
    }
  });

  test('Finish keeps the method inline in the released English wording', () {
    final loc = lookupAppLocalizations(const Locale('en'));
    expect(
      loc.finishmsg('Origami Dripper'),
      'Thanks for using Timer.Coffee! Enjoy your Origami Dripper!',
    );
  });

  testWidgets('Inventory change callback', (tester) async {
    for (final lang in ['fr', 'es', 'it', 'en', 'ar', 'fa']) {
      for (final type in ['typing', 'paste']) {
        double? value;
        final input =
            {'fa': '۲۵۰٫۵', 'ar': '٢٥٠٫٥', 'en': '250.5'}[lang] ?? '250,5';
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale(lang),
            home: Scaffold(
              body: InventorySection(
                packageWeightGrams: null,
                onPackageWeightGramsChanged: (v) => value = v,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(EditableText);
        for (final char in type == 'typing' ? input.split('') : [input]) {
          final text = tester.widget<EditableText>(field).controller.text;
          await tester.enterText(field, text + char);
          await tester.pump();
        }
        expect(value, 250.5, reason: '$lang $input $type');
      }
    }
  });
  testWidgets('Login code', (tester) async {
    for (final code in ['۰۱۲۳۴۵', '٠١٢٣٤٥', '012345', '۰۱ ۲-٣٤٥']) {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      String? completed;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: OtpCodeField(
              controller: controller,
              onCompleted: (code) => completed = code,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), code);
      await tester.pump();
      expect(controller.text, '012345');
      expect(completed, '012345');
    }
  });
}
