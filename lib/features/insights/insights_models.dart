// Phase 1 of AI insights: plain data types for the insights engine.
//
// The engine is read-only and pure. It never touches the database, the
// waterfall formula or any balance. All money is whole paise (int).

/// The figures of one month, copied from the numbers the app already shows.
class MonthFigures {
  const MonthFigures({
    required this.label,
    required this.openingPaise,
    required this.incomePaise,
    required this.adjustmentsPaise,
    required this.spendingPaise,
    required this.protectionPaise,
    required this.savingPaise,
    required this.reservesPaise,
    required this.remainingPaise,
    this.spendByCategory = const {},
    this.isPartial = false,
  });

  /// e.g. "Nov 2026".
  final String label;

  /// Opening balance plus last month's reserves (same as the waterfall's
  /// first bar).
  final int openingPaise;
  final int incomePaise;

  /// Signed: can be negative.
  final int adjustmentsPaise;
  final int spendingPaise;
  final int protectionPaise;
  final int savingPaise;
  final int reservesPaise;
  final int remainingPaise;

  /// Spending per category name, in paise.
  final Map<String, int> spendByCategory;

  /// True while the month is still running (not closed and not in the past).
  final bool isPartial;

  /// False for a month with nothing entered at all.
  bool get hasActivity =>
      incomePaise != 0 ||
      adjustmentsPaise != 0 ||
      spendingPaise != 0 ||
      protectionPaise != 0 ||
      savingPaise != 0;
}

/// One spending entry, reduced to what the duplicate check needs.
/// Notes and receipts are deliberately not included.
class EntryLite {
  const EntryLite({
    required this.categoryName,
    required this.amountPaise,
    required this.date,
  });

  final String categoryName;
  final int amountPaise;
  final DateTime date;
}

enum InsightTone { info, good, watch }

/// One sentence of an insight, with every number that was used to write it.
class InsightLine {
  const InsightLine({
    required this.text,
    required this.tone,
    this.paise = const [],
    this.percents = const [],
    this.ratesBps = const [],
  });

  final String text;
  final InsightTone tone;

  /// Every rupee amount in [text], as absolute paise.
  final List<int> paise;

  /// Every whole-number percentage in [text].
  final List<int> percents;

  /// Every percentage written with decimals (for example 42.5%), as basis
  /// points (4250).
  final List<int> ratesBps;
}

/// A titled group of lines.
class InsightReport {
  const InsightReport({required this.title, required this.lines});

  final String title;
  final List<InsightLine> lines;

  bool get isEmpty => lines.isEmpty;

  Set<int> get allowedPaise => {for (final l in lines) ...l.paise};
  Set<int> get allowedPercents => {for (final l in lines) ...l.percents};
  Set<int> get allowedRatesBps => {for (final l in lines) ...l.ratesBps};
}
