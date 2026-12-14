import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';

extension BeanAmountFormat on AppLocalizations {
  String grams(num amount) => _amount(amount, 1, unitGramsShort);
  String milliliters(num amount) => _amount(amount, 0, unitMillilitersShort);

  String _amount(num amount, int precision, String unit) {
    final format = NumberFormat.decimalPattern(localeName)
      ..turnOffGrouping()
      ..minimumFractionDigits = precision
      ..maximumFractionDigits = precision;
    final value = format.format(amount);
    // Keep the number together with its unit in mixed-direction brew rows.
    final number = Bidi.isRtlLanguage(localeName)
        ? '\u2066$value\u2069'
        : value;
    return '$number\u00a0$unit';
  }
}
