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
  // Only for the in-memory envelope selector. Never write these indices
  // to the scheduled read/ready keys, even when a device is offline.
  static bool isPostscript(int index) => index >= maxLetters;
  static const hostKey = '2026:wb.109';
  static bool canSend(int no) =>
      edition[no]?.year == 2026 && !const {109, 110, 112}.contains(no);
  late final originals = {...first, ...letters.expand((l) => l)};

  /// New awards ride in their own immutable snapshots. A batch is named
  /// after its first design, never by its position in a device's queue.
  Map<String, String> additions(Iterable<Award> earned, Map<int, Award> owned) {
    final batches = <DateTime, int>{};
    return {
      for (final a in earned)
        if (canSend(a.no) &&
            !owned.containsKey(a.no) &&
            !originals.contains(a.no))
          a.design.key: a.encode(
            envelope: batches.putIfAbsent(a.at, () => a.no),
          ),
    };
  }

  /// A restored diary can be empty, partial or edited. Reconstruct the
  /// envelopes solely from the accepted prints and per-card receipts.
  List<List<int>> postscripts(Iterable<Award> cards) {
    final groups = <int, List<Award>>{};
    for (final a in cards) {
      final group = a.postscript;
      if (group == null ||
          !canSend(group) ||
          !canSend(a.no) ||
          originals.contains(a.no)) {
        continue;
      }
      groups.putIfAbsent(group, () => []).add(a);
    }
    final batches = groups.values.toList();
    for (final batch in batches) {
      batch.sort(
        (a, b) => a.design.gold == b.design.gold
            ? a.no.compareTo(b.no)
            : a.design.gold
            ? -1
            : 1,
      );
    }
    batches.sort((a, b) {
      final day = a.first.at.compareTo(b.first.at);
      return day != 0 ? day : a.first.no.compareTo(b.first.no);
    });
    return [
      for (final batch in batches) [for (final a in batch) a.no],
    ];
  }

  static String seen(int no) => '2026:seen.${edition[no]!.number}';
  static bool ordinal(String key) =>
      key.startsWith('2026:read.') || key.startsWith('2026:ready.');

  static bool marker(String key, String snapshot) {
    if (RegExp(r'^2026:seen\.[0-9]{3}$').hasMatch(key)) {
      final no = int.parse(key.substring(key.length - 3));
      return snapshot == '1' && canSend(no);
    }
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
    // A small opening must also survive a later union with a larger diary.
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

  /// Progress belongs to the contents of the accepted Host, never just
  /// its letter number. A partial overlap must not unseal the other cards.
  static Map<String, String> transfer(
    Map<String, String> incoming,
    String? retained,
  ) {
    final original = incoming[hostKey];
    if (retained == null || original == retained) {
      return {
        for (final e in incoming.entries)
          if (marker(e.key, e.value)) e.key: e.value,
      };
    }
    final target = fromHost(retained);
    if (target == null || original == null) return {};
    final source = fromHost(original);
    final opened = <int>{
      if (incoming['2026:opened'] == '1')
        if (source != null)
          ...source.first
        else
          for (final d in edition.values)
            if (incoming.containsKey(d.key)) d.no,
      for (final n in edition.keys)
        if (incoming[seen(n)] == '1') n,
    };
    final ready = <String, String>{};
    String identity(List<int> ids) => (ids.toList()..sort()).join(',');
    if (source != null) {
      for (int i = 0; i < source.letters.length; i++) {
        final contents = source.letters[i];
        if (incoming[mark('read', i)] == '1') opened.addAll(contents);
        final key = mark('ready', i);
        final at = incoming[key];
        if (at != null && marker(key, at)) ready[identity(contents)] = at;
      }
    }
    // A small original pack may have no scheduled letters but still have
    // postscripts. Receipts for those must survive a guest/member handoff.
    final result = <String, String>{
      for (final n in opened)
        if (canSend(n) && !target.originals.contains(n)) seen(n): '1',
    };
    for (int i = 0; i < target.letters.length; i++) {
      final contents = target.letters[i];
      if (contents.every(opened.contains)) {
        result[mark('read', i)] = '1';
      } else {
        for (final n in contents.where(opened.contains)) {
          result[seen(n)] = '1';
        }
      }
      final at = ready[identity(contents)];
      if (i > 0 && at != null) result[mark('ready', i)] = at;
    }
    return result;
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
      if (first.length < 2 ||
          first.length > 8 ||
          (letters.isNotEmpty && first.length != 8) ||
          first.first != 109 ||
          first.last != 110 ||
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
