import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plural contract for `formattedBrewingMethodCount` in Croatian: two to
/// four take one form, five and more another, and CLDR `one` also covers 21
/// and 101. Until 2026-12-16 every count but 1 read "N načini pripreme".
void main() {
  test('hr follows the number: način, načina, načina, način at 21', () {
    final hr = lookupAppLocalizations(const Locale('hr'));
    expect(hr.formattedBrewingMethodCount(1), '1 način pripreme');
    expect(hr.formattedBrewingMethodCount(2), '2 načina pripreme');
    expect(hr.formattedBrewingMethodCount(4), '4 načina pripreme');
    expect(hr.formattedBrewingMethodCount(5), '5 načina pripreme');
    // `one` also covers 21 and 101: the noun is singular there, the count real.
    expect(hr.formattedBrewingMethodCount(21), '21 način pripreme');
    expect(hr.formattedBrewingMethodCount(101), '101 način pripreme');
  });
}
