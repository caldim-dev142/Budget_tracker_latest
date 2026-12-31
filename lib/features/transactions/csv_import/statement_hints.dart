/// Plain-words hints for statement rows that are probably NOT ordinary
/// spending or income (money moved between own accounts, SIP / deposits,
/// insurance, loan EMIs). Pure Dart, no database.
///
/// Hints never change the entry type or any amount. They only tell the user
/// what a row looks like so they can decide; the import still writes the same
/// kinds ('spending' / 'income') it always did.
library;

import 'statement_categorizer.dart';

enum StatementHint { transfer, saving, protection, emi }

/// Result of looking at one description.
class HintMatch {
  const HintMatch(this.hint, this.label);
  final StatementHint hint;

  /// Short text for the preview line.
  final String label;
}

/// Word-boundary match so "rd" does not hit "board" and "lic" does not hit
/// "public".
bool _hasWord(String text, String word) =>
    RegExp(r'(^|[^a-z0-9])' + RegExp.escape(word) + r'($|[^a-z0-9])').hasMatch(text);

bool _hasAny(String text, List<String> words) => words.any((w) => _hasWord(text, w));

const _transferWords = <String>[
  'self transfer',
  'own account',
  'to self',
  'from self',
  'transfer to own',
];

const _savingWords = <String>[
  'sip',
  'mutual fund',
  'mf',
  'ppf',
  'nps',
  'recurring deposit',
  'rd instalment',
  'rd installment',
  'fixed deposit',
  'fd booking',
  'fd creation',
  'bse star',
  'groww',
  'zerodha coin',
  'smallcase',
];

const _protectionWords = <String>[
  'insurance',
  'lic',
  'life insurance',
  'policy premium',
  'insurance premium',
  'hdfc life',
  'sbi life',
  'icici pru',
  'star health',
  'care health',
  'max life',
  'bajaj allianz',
];

const _emiWords = <String>[
  'emi',
  'loan repayment',
  'loan emi',
  'loan instalment',
  'loan installment',
  'loan recovery',
  'home loan',
  'car loan',
  'personal loan',
];

/// Looks at one statement description. Returns null when nothing stands out.
/// [kind] is the row's mapped kind: 'spending' (debit) or 'income' (credit).
HintMatch? hintFor(String description, String kind) {
  final t = description.toLowerCase();
  if (t.trim().isEmpty) return null;

  if (_hasAny(t, _transferWords)) {
    return const HintMatch(StatementHint.transfer, 'Looks like a transfer between your own accounts');
  }
  if (kind != 'spending') return null;
  if (_hasAny(t, _emiWords)) {
    return const HintMatch(StatementHint.emi, 'Looks like a loan EMI');
  }
  if (_hasAny(t, _protectionWords)) {
    return const HintMatch(StatementHint.protection, 'Looks like insurance (Protection)');
  }
  if (_hasAny(t, _savingWords)) {
    return const HintMatch(StatementHint.saving, 'Looks like a saving or investment (Saving)');
  }
  return null;
}

/// How close two dates must be to be called "the same payment": banks often
/// post a day or two after the date the user typed.
const int duplicateDayWindow = 2;

/// Whole-day distance between two dates, ignoring the time of day.
int dayDistance(DateTime a, DateTime b) {
  final da = DateTime.utc(a.year, a.month, a.day);
  final db = DateTime.utc(b.year, b.month, b.day);
  return da.difference(db).inDays.abs();
}

/// A payment that shows up every month at about the same amount.
class RepeatInfo {
  const RepeatInfo({required this.months, required this.latestDate, required this.latestAmountPaise});

  /// How many different months it appears in.
  final int months;

  /// Date and amount of its most recent occurrence in the statement. A
  /// recurring rule made from it starts there, so months already in the
  /// statement are never created a second time.
  final DateTime latestDate;
  final int latestAmountPaise;
}

/// One statement line for [detectMonthly].
typedef RepeatInput = ({int index, String kind, DateTime date, int amountPaise, String description});

/// Finds payments that repeat in 3 or more different months at nearly the
/// same amount (within 5 percent, at least 1 rupee of room). Returns the
/// info keyed by [RepeatInput.index]. Pure and order-independent.
Map<int, RepeatInfo> detectMonthly(List<RepeatInput> rows, {int minMonths = 3}) {
  final groups = <String, List<RepeatInput>>{};
  for (final r in rows) {
    if (r.amountPaise <= 0) continue;
    final keys = merchantKeys(r.description);
    if (keys.isEmpty) continue;
    // The first word only: reference numbers after the name change every month.
    groups.putIfAbsent('${r.kind}|${keys.last}', () => []).add(r);
  }
  final out = <int, RepeatInfo>{};
  for (final g in groups.values) {
    if (g.length < minMonths) continue;
    final amounts = g.map((r) => r.amountPaise).toList()..sort();
    final median = amounts[amounts.length ~/ 2];
    final room = (median * 0.05).round() < 100 ? 100 : (median * 0.05).round();
    final near = g.where((r) => (r.amountPaise - median).abs() <= room).toList();
    final months = <String>{for (final r in near) '${r.date.year}-${r.date.month}'};
    if (months.length < minMonths) continue;
    var latest = near.first;
    for (final r in near) {
      if (r.date.isAfter(latest.date)) latest = r;
    }
    final info = RepeatInfo(months: months.length, latestDate: latest.date, latestAmountPaise: latest.amountPaise);
    for (final r in near) {
      out[r.index] = info;
    }
  }
  return out;
}
