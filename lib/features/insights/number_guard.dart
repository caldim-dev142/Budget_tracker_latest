// Phase 1 of AI insights: the "number guard".
//
// It finds every rupee amount and percentage written in a piece of text and
// checks that each one is in the list of figures the engine produced. Today
// it checks the engine's own sentences. In Phase 2 the same check will block
// any AI-written sentence that contains a number the engine did not give it.

class NumberGuard {
  NumberGuard._();

  // ₹1,55,419 or ₹1,55,419.50 (a leading minus is ignored: amounts are
  // compared as absolute values).
  static final RegExp _money =
      RegExp(r'₹\s*([0-9][0-9,]*)(?:\.([0-9]{1,2}))?');
  // Whole-number percentages (60%). The lookbehind stops "42.5%" from being
  // read as 5%. (\s also matches a non-breaking space.)
  static final RegExp _percent = RegExp(r'(?<![0-9.])([0-9]{1,6})\s*%');

  // Percentages with decimals (42.5%), read as basis points.
  static final RegExp _rate =
      RegExp(r'(?<![0-9.])([0-9]{1,3})\.([0-9]{1,2})\s*%');

  /// Every rupee amount in [text], as absolute paise, without using doubles.
  static List<int> moneyIn(String text) {
    final out = <int>[];
    for (final m in _money.allMatches(text)) {
      final rupees = int.parse(m.group(1)!.replaceAll(',', ''));
      final fraction = m.group(2);
      final paise = fraction == null ? 0 : int.parse(fraction.padRight(2, '0'));
      out.add(rupees * 100 + paise);
    }
    return out;
  }

  /// Every percentage in [text].
  static List<int> percentsIn(String text) =>
      [for (final m in _percent.allMatches(text)) int.parse(m.group(1)!)];

  /// Every decimal percentage in [text], as basis points (42.5% -> 4250).
  static List<int> ratesIn(String text) => [
        for (final m in _rate.allMatches(text))
          int.parse(m.group(1)!) * 100 + int.parse(m.group(2)!.padRight(2, '0')),
      ];

  /// The numbers in [text] that are NOT in the allowed sets. An empty list
  /// means every number in the text came from the engine.
  static List<String> unmatched(
    String text, {
    required Set<int> allowedPaise,
    Set<int> allowedPercents = const {},
    Set<int> allowedRatesBps = const {},
  }) {
    final bad = <String>[];
    for (final p in moneyIn(text)) {
      if (!allowedPaise.contains(p)) bad.add('paise:$p');
    }
    for (final p in percentsIn(text)) {
      if (!allowedPercents.contains(p)) bad.add('percent:$p');
    }
    for (final r in ratesIn(text)) {
      if (!allowedRatesBps.contains(r)) bad.add('rate:$r');
    }
    return bad;
  }

  /// True when every number in [text] is allowed.
  static bool isSafe(
    String text, {
    required Set<int> allowedPaise,
    Set<int> allowedPercents = const {},
    Set<int> allowedRatesBps = const {},
  }) =>
      unmatched(text,
              allowedPaise: allowedPaise,
              allowedPercents: allowedPercents,
              allowedRatesBps: allowedRatesBps)
          .isEmpty;
}
