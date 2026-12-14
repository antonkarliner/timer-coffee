import 'package:flutter/widgets.dart';

final RegExp _numberUnitWhitespace = RegExp(
  r'(\d)[ \t]+(?=[\p{L}°%])',
  unicode: true,
);

/// Keeps a number and its unit together when Flutter breaks text into lines.
///
/// Flutter's line breaker honours U+00A0, so the pair wraps as one unit.
///
/// Display-only: apply it where a string is handed to a `Text`, never to a
/// step description that is stored, sent to a Live Activity, or parsed by
/// `RecipeExpressionService` — its amount regexes expect ordinary spaces.
String keepNumbersWithUnits(String text) => text.replaceAllMapped(
  _numberUnitWhitespace,
  (match) => '${match[1]}\u00A0',
);

/// Let an inserted method or recipe name choose its own direction without
/// reordering the surrounding Arabic or Persian label and punctuation.
String isolateName(BuildContext context, String name) =>
    Directionality.of(context) == TextDirection.rtl
        ? '\u2068$name\u2069'
        : name;
