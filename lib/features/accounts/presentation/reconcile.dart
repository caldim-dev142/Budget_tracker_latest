// Account reconciliation: compare the balance CalBudget shows for an account
// with the balance the bank (or wallet) shows. Read-only: nothing here writes
// to the database or changes any balance. Whole paise only.

enum ReconcileStatus { matched, bankHigher, bankLower }

class ReconcileResult {
  const ReconcileResult({
    required this.status,
    required this.appPaise,
    required this.bankPaise,
    required this.differencePaise,
  });

  final ReconcileStatus status;
  final int appPaise;
  final int bankPaise;

  /// Always zero or positive.
  final int differencePaise;

  bool get matches => status == ReconcileStatus.matched;
}

ReconcileResult reconcile({required int appPaise, required int bankPaise}) {
  final diff = bankPaise - appPaise;
  return ReconcileResult(
    status: diff == 0
        ? ReconcileStatus.matched
        : (diff > 0 ? ReconcileStatus.bankHigher : ReconcileStatus.bankLower),
    appPaise: appPaise,
    bankPaise: bankPaise,
    differencePaise: diff.abs(),
  );
}

final RegExp _rupees = RegExp(r'^-?\d{1,12}(\.\d{1,2})?$');

/// "1,55,419.50", "₹ 500", "-1200.5" -> paise. Anything that is not a plain
/// amount (letters, two dots, more than two decimals, empty) -> null. Uses
/// integer arithmetic only, so there is no rounding drift.
int? parseRupeesToPaise(String raw) {
  final s = raw.replaceAll(',', '').replaceAll('₹', '').replaceAll(' ', '').trim();
  if (!_rupees.hasMatch(s)) return null;
  final negative = s.startsWith('-');
  final body = negative ? s.substring(1) : s;
  final parts = body.split('.');
  final rupees = int.parse(parts[0]);
  var paise = 0;
  if (parts.length == 2) {
    paise = int.parse(parts[1].padRight(2, '0'));
  }
  final total = rupees * 100 + paise;
  return negative ? -total : total;
}
