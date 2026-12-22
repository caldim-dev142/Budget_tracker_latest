// "Ask CalBudget": the things a question can be turned into.
//
// A typed question is only ever mapped to one of these intents (plus an
// optional month and category). The app then works out the answer itself from
// the user's own data. Neither the local matcher nor the optional AI answers a
// budget question.

import '../../core/utils/month.dart';

enum AskIntent {
  explainRemaining,
  monthSummary,
  categorySpend,
  topCategories,
  compareSpending,
  cashFlow,
  debts,
  goals,
  unusualSpending,
  duplicates,
  largestExpense,
  smallestExpense,
  periodSpend,
  incomeTotal,
  recurringOverview,
  totalSpend,
  totalSaved,
  accountBalances,
  unknown,
}

const Map<String, AskIntent> _wireNames = {
  'explain_remaining': AskIntent.explainRemaining,
  'month_summary': AskIntent.monthSummary,
  'category_spend': AskIntent.categorySpend,
  'top_categories': AskIntent.topCategories,
  'compare_spending': AskIntent.compareSpending,
  'cash_flow': AskIntent.cashFlow,
  'debts': AskIntent.debts,
  'goals': AskIntent.goals,
  'unusual_spending': AskIntent.unusualSpending,
  'duplicates': AskIntent.duplicates,
  'largest_expense': AskIntent.largestExpense,
  'smallest_expense': AskIntent.smallestExpense,
  'period_spend': AskIntent.periodSpend,
  'income_total': AskIntent.incomeTotal,
  'recurring_overview': AskIntent.recurringOverview,
  'unknown': AskIntent.unknown,
};

/// The previous question as the plain JSON the server understands (intent,
/// month, category, days, account). It never contains a figure.
Map<String, Object?> previousContext(AskRequest r) {
  String? wire;
  for (final e in _wireNames.entries) {
    if (e.value == r.intent) wire = e.key;
  }
  return {
    'intent': wire ?? 'unknown',
    'month': r.month?.toApiString(),
    'category': r.category,
    'days': r.days,
    'account': r.account,
  };
}

/// A question turned into something the app can answer.
class AskRequest {
  const AskRequest(this.intent,
      {this.month, this.category, this.days, this.account});

  final AskIntent intent;

  /// The month asked about; null means the current month.
  final YearMonth? month;

  /// For [AskIntent.categorySpend]; optional for the entry/period questions.
  final String? category;

  /// Only for [AskIntent.periodSpend]: the last N days (1 to 366).
  final int? days;

  /// Optional account name to limit entry/period questions to.
  final String? account;

  bool get isKnown => intent != AskIntent.unknown;

  static const AskRequest unknown = AskRequest(AskIntent.unknown);
}

final RegExp _yearMonth = RegExp(r'^(20[0-9]{2})-(0[1-9]|1[0-2])$');

/// 'current', 'previous' or 'YYYY-MM' -> a month. Anything else -> null.
YearMonth? parseMonthParam(String raw, YearMonth now) {
  final m = raw.trim().toLowerCase();
  if (m == 'current') return now;
  if (m == 'previous') return now.previous;
  final hit = _yearMonth.firstMatch(m);
  if (hit == null) return null;
  return YearMonth(int.parse(hit.group(1)!), int.parse(hit.group(2)!));
}

/// Checks what the server (the AI) sent back. Anything that is not a known
/// intent with sensible values becomes [AskRequest.unknown]. The server already
/// checks this too; the app does not trust it blindly.
AskRequest parseInterpretation(Object? json, YearMonth now) {
  if (json is! Map) return AskRequest.unknown;

  final rawIntent = json['intent'];
  final intent = rawIntent is String ? _wireNames[rawIntent] : null;
  if (intent == null || intent == AskIntent.unknown) return AskRequest.unknown;

  YearMonth? month;
  final rawMonth = json['month'];
  if (rawMonth is String) month = parseMonthParam(rawMonth, now);

  String? clean(Object? raw) {
    if (raw is! String) return null;
    var c = raw.replaceAll(RegExp(r'[\u0000-\u001f]'), ' ');
    c = c.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (c.length > 60) c = c.substring(0, 60);
    return c.isEmpty ? null : c;
  }

  String? category;
  String? account;
  int? days;
  if (intent == AskIntent.categorySpend) {
    category = clean(json['category']);
    if (category == null) return AskRequest.unknown;
  } else if (intent == AskIntent.largestExpense ||
      intent == AskIntent.smallestExpense ||
      intent == AskIntent.periodSpend) {
    category = clean(json['category']);
    account = clean(json['account']);
    if (intent == AskIntent.periodSpend) {
      final rawDays = json['days'];
      if (rawDays is int && rawDays >= 1 && rawDays <= 366) days = rawDays;
      if (days == null) return AskRequest.unknown;
    }
  }

  return AskRequest(intent,
      month: month, category: category, days: days, account: account);
}
