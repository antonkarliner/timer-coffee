import 'dart:convert';

import 'diary.dart';
import 'edition.dart';

enum LetterTheme { rhythm, tools, notebook, gold }

LetterTheme themeOf(int no) => switch (edition[no]!.group) {
  'Daily rhythm' => LetterTheme.rhythm,
  'Brewers' => LetterTheme.tools,
  'Gold' => LetterTheme.gold,
  _ => LetterTheme.notebook,
};

bool repeats(int no) =>
    edition[no]?.year == 2026 && edition[no]!.group != 'Keepsakes';

String stampKey(Award card) => '${card.at.year}:stamp.${card.design.number}';

Award? readStamp(String key, String snapshot) {
  final a = Award.decode(snapshot);
  if (a == null ||
      !repeats(a.no) ||
      a.at.year < 2027 ||
      a.at.year > 2099 ||
      stampKey(a) != key ||
      a.refs.isNotEmpty ||
      a.trail.isNotEmpty) {
    return null;
  }
  return a;
}

/// The Host travels with the original manifest. A client with a different
/// diary, locale or highlight algorithm must never deal this pack again.
class FigPost {
  FigPost._(this.sent, this.first, this.letters);
  final DateTime sent;
  final List<int> first;
  final List<List<int>> letters;
  static const maxLetters = 20;
  static bool marker(String key, String snapshot) {
    if (RegExp(r'^2026:read\.(0[1-9]|1[0-9]|20)$').hasMatch(key)) {
      return snapshot == '1';
    }
    return RegExp(r'^2026:ready\.(0[2-9]|1[0-9]|20)$').hasMatch(key) &&
        RegExp(r'^[1-9][0-9]{12}$').hasMatch(snapshot);
  }

  static String mark(String action, int index) =>
      '2026:$action.${(index + 1).toString().padLeft(2, '0')}';

  static String seal(Map<int, Award> earned, DateTime now) {
    final host = earned[109]!.encode();
    final first = highlights(earned.values).map((a) => a.no).toList();
    final rounds = <List<List<int>>>[];
    final rest =
        earned.keys
            .where(
              (n) => edition[n]!.year == 2026 && n != 112 && !first.contains(n),
            )
            .toList()
          ..sort();
    if (rest.isEmpty) return host;
    for (final theme in LetterTheme.values) {
      final batch = rest.where((n) => themeOf(n) == theme).toList();
      var round = 0;
      // Spread five prints across two letters of three and two.
      while (batch.isNotEmpty) {
        final size = batch.length == 5 ? 3 : 4;
        final letter = batch.take(size).toList();
        if (round == rounds.length) rounds.add([]);
        rounds[round++].add(letter);
        batch.removeRange(0, letter.length);
      }
    }
    // A long run of one theme can wait until each other theme has a turn.
    final letters = rounds.expand((r) => r).toList();
    return jsonEncode({
      ...jsonDecode(host) as Map,
      'post': {
        'sent': now.millisecondsSinceEpoch,
        'first': first,
        'letters': letters,
      },
    });
  }

  static FigPost? fromHost(String snapshot) {
    try {
      final post = jsonDecode(snapshot)['post'];
      if (post == null) return null; // Original, fully visible albums.
      final sent = DateTime.fromMillisecondsSinceEpoch(post['sent'] as int);
      final first = List<int>.from(post['first']);
      final letters = [
        for (final v in post['letters'] as List) List<int>.from(v),
      ];
      final ids = [...first, ...letters.expand((e) => e)];
      if (first.length != 8 ||
          first.first != 109 ||
          first.last != 110 ||
          letters.isEmpty ||
          letters.length > maxLetters ||
          letters.any((e) => e.isEmpty || e.length > 4) ||
          ids.toSet().length != ids.length ||
          ids.any((n) => edition[n]?.year != 2026 || n == 112)) {
        return null;
      }
      return FigPost._(sent, first, letters);
    } catch (_) {
      // Unknown editions must fail open, never hide the owner's prints.
      return null;
    }
  }
}
