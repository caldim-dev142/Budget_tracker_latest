/// Decides which section a bank / UPI alert belongs to (Income, Savings,
/// Protection or Expense) from its wording, and suggests a category NAME in
/// that section. Pure Dart. It only suggests: the user reviews and saves.
library;

class AlertClass {
  const AlertClass(this.kind, [this.categoryName]);

  /// 'spending' | 'income' | 'saving' | 'protection'
  final String kind;

  /// Name of a seeded category in that section, or null when we are not sure
  /// (the user then picks it; nothing is guessed).
  final String? categoryName;
}

RegExp _w(String words) => RegExp('\\b(?:$words)\\b', caseSensitive: false);

// Insurance / premiums. A bare "premium" is NOT enough (YouTube Premium, ...).
final _protection = _w(
  r'insurance|insurer|mediclaim|ulip|lic|policy|renewal premium|insurance premium|premium due|'
  r'hdfc life|sbi life|max life|icici pru\w*|tata aia|star health|niva bupa|care health|bajaj allianz|acko',
);

// Investments / savings.
final _saving = _w(
  r'mutual funds?|sip|nav|amc|zerodha|groww|kuvera|coin|et ?money|nse|bse|iccl|stocks?|demat|folio|'
  r'rd|fd|fixed deposit|recurring deposit|ppf|epf|nps|gold bond|sgb|upstox|angel one|smallcase|indmoney|'
  r'paytm money|cams|kfintech',
);

final _ppfEpf = _w(r'ppf|epf');
final _nps = _w(r'nps');

/// [direction] is what the parser read: 'income' (money in), 'spending'
/// (money out) or null (unknown).
AlertClass classifyAlert(String text, {String? direction}) {
  if (direction == 'income') {
    if (_w(r'salary|payroll|stipend|allowance').hasMatch(text)) {
      return const AlertClass('income', 'Person 1 Salary & Allowance');
    }
    if (_w('bonus').hasMatch(text)) return const AlertClass('income', 'Bonus');
    if (_w('pension').hasMatch(text)) return const AlertClass('income', 'Parents Pension');
    if (_w(r'dividend').hasMatch(text)) return const AlertClass('income', 'Dividend');
    if (_w(r'interest|int\.? ?pd').hasMatch(text)) return const AlertClass('income', 'Bank Interest');
    if (_w(r'cashback|refund|reversal|reversed').hasMatch(text)) return const AlertClass('income', 'Cashbacks');
    if (_w('rent').hasMatch(text)) return const AlertClass('income', 'Rental Income');
    if (_protection.hasMatch(text)) return const AlertClass('income', 'Income from Insurance');
    if (_saving.hasMatch(text)) return const AlertClass('income', 'Income from Investments');
    return const AlertClass('income');
  }

  // Money out (or unknown): the more specific section wins.
  if (_protection.hasMatch(text)) return const AlertClass('protection', 'Spending for Insurance');
  if (_saving.hasMatch(text)) {
    if (_ppfEpf.hasMatch(text)) return const AlertClass('saving', 'EPF/PPF Contribution');
    if (_nps.hasMatch(text)) return const AlertClass('saving', 'NPS Contribution');
    return const AlertClass('saving', 'Other Investment 1');
  }
  return const AlertClass('spending');
}

/// Short label for a section, for cards.
String kindLabel(String kind) => switch (kind) {
      'income' => 'Income',
      'saving' => 'Savings',
      'protection' => 'Protection',
      _ => 'Expense',
    };
