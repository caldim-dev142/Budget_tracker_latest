// "Ask CalBudget": the local question matcher. It works offline, costs nothing
// and sends nothing anywhere. It recognises common ways of asking by keywords.
// Questions it cannot place are either handed to the optional AI (if the user
// turned that on) or answered with "I can't answer that yet".

import '../../core/utils/month.dart';
import 'ask_intents.dart';

String _normalise(String s) {
  final lower = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ');
  return ' ${lower.replaceAll(RegExp(r'\s+'), ' ').trim()} ';
}

/// Words the matcher looks for. A mistyped word that is exactly one letter away
/// from exactly one of these is read as that word ("spnet" -> "spent"). Only
/// longer words are corrected, and an ambiguous one is left alone.
const Set<String> _vocab = {
  'spent', 'spend', 'spending', 'expense', 'expenses', 'income', 'salary',
  'earned', 'received', 'biggest', 'largest', 'highest', 'smallest', 'lowest',
  'cheapest', 'minimum', 'maximum', 'category', 'categories', 'compare',
  'compared', 'summary', 'overview', 'balance', 'remaining', 'forecast',
  'duplicate', 'duplicates', 'unusual', 'recurring', 'subscription',
  'subscriptions', 'purchase', 'purchases', 'payment', 'payments',
  'transaction', 'transactions', 'month', 'yesterday', 'january', 'february',
  'march', 'april', 'june', 'july', 'august', 'september', 'october',
  'november', 'december', 'goals', 'loans', 'debts', 'explain', 'upcoming',
};

bool _oneEditApart(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length == b.length) {
      i++;
      j++;
    } else if (a.length > b.length) {
      i++;
    } else {
      j++;
    }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}

String _fixWord(String w) {
  if (w.length < 5 || _vocab.contains(w) || RegExp(r'[0-9-]').hasMatch(w)) return w;
  String? found;
  for (final v in _vocab) {
    if (_oneEditApart(w, v)) {
      if (found != null) return w; // ambiguous: leave it
      found = v;
    }
  }
  return found ?? w;
}

/// Like [_normalise], but also repairs one-letter typos in known words. Used
/// for recognising what is being asked, never for matching category names.
String _normaliseFixed(String s) {
  final tokens = _normalise(s).trim().split(' ');
  return ' ${tokens.map(_fixWord).join(' ')} ';
}

/// True if any of [words] is in [q]. A word ending in '*' matches any word
/// that starts with it ('compar*' matches "compare" and "compared").
bool _any(String q, List<String> words) {
  for (final w in words) {
    if (w.endsWith('*')) {
      if (q.contains(' ${w.substring(0, w.length - 1)}')) return true;
    } else if (q.contains(' $w ')) {
      return true;
    }
  }
  return false;
}

const List<String> _monthNames = [
  'january', 'february', 'march', 'april', 'may', 'june',
  'july', 'august', 'september', 'october', 'november', 'december',
];

final RegExp _isoMonth = RegExp(r'\b(20[0-9]{2})-(0[1-9]|1[0-2])\b');

/// The month a question refers to, or null if it names none.
YearMonth? matchMonth(String question, YearMonth now) {
  final q = _normaliseFixed(question);
  if (_any(q, ['last month', 'previous month', 'prev month', 'past month'])) {
    return now.previous;
  }
  if (_any(q, ['this month', 'current month'])) return now;

  final iso = _isoMonth.firstMatch(q);
  if (iso != null) {
    return YearMonth(int.parse(iso.group(1)!), int.parse(iso.group(2)!));
  }

  final tokens = q.trim().split(' ');
  for (var i = 0; i < tokens.length; i++) {
    final t = tokens[i];
    var index = -1;
    for (var m = 0; m < 12; m++) {
      final full = _monthNames[m];
      final short = full.substring(0, 3);
      if (t == full || t == short || (m == 8 && t == 'sept')) {
        index = m;
        break;
      }
    }
    if (index < 0) continue;

    final next = i + 1 < tokens.length ? tokens[i + 1] : '';
    final prev = i > 0 ? tokens[i - 1] : '';
    final hasYear = RegExp(r'^20[0-9]{2}$').hasMatch(next);
    // "may" is also an ordinary word: only treat it as a month in a clear spot.
    if (t == 'may' && !hasYear && !const ['in', 'for', 'of', 'during'].contains(prev)) {
      continue;
    }

    final month = index + 1;
    final int year;
    if (hasYear) {
      year = int.parse(next);
    } else {
      // The most recent such month that is not in the future.
      year = month > now.month ? now.year - 1 : now.year;
    }
    return YearMonth(year, month);
  }
  return null;
}

/// Words that never name a category or account, so "how much did I spend this
/// month" cannot match something called "Month" or "Spend".
const Set<String> _nameStop = {
  'the', 'and', 'for', 'you', 'your', 'our', 'any', 'all', 'are', 'was', 'were',
  'has', 'have', 'had', 'did', 'does', 'done', 'can', 'could', 'would', 'should',
  'will', 'who', 'what', 'when', 'where', 'why', 'which', 'how', 'much', 'many',
  'this', 'that', 'these', 'those', 'with', 'from', 'into', 'about', 'than',
  'more', 'less', 'most', 'least', 'top', 'show', 'tell', 'give', 'list', 'get',
  'got', 'last', 'week', 'year', 'next', 'total', 'amount', 'money', 'paid',
  'pay', 'cost', 'spendings', 'again', 'also', 'just', 'only', 'other', 'some',
  'there', 'then', 'them', 'their', 'mine', 'out', 'off', 'per', 'but', 'not',
  'its', 'let', 'see', 'now', 'today', 'days', 'day',
};

List<String> _words(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
    .split(RegExp(r'[\s-]+'))
    .where((w) => w.isNotEmpty)
    .toList();

/// True if the typed word [w] is the name word [t], its plural, or (for four
/// letters or more) the start of it.
bool wordFitsName(String w, String t) =>
    w == t || t == '${w}s' || w == '${t}s' || (w.length >= 4 && t.startsWith(w));

/// A single typed word that names part of a category ("food" for "Hotel /
/// Restaurant Food", "electricity" for "Electricity Bill 1"), or null.
String? _partialName(String question, List<String> names) {
  final nameWords = [for (final n in names) _words(n)];
  String? best;
  for (final w in _words(question)) {
    if (w.length < 3 || RegExp(r'^[0-9]+$').hasMatch(w)) continue;
    if (_nameStop.contains(w) || _vocab.contains(w)) continue;
    if (best != null && w.length <= best.length) continue;
    final fits = nameWords.any((tokens) => tokens.any((t) => t.length >= 3 && wordFitsName(w, t)));
    if (fits) best = w;
  }
  return best;
}

/// The longest known category name that appears in the question. When no full
/// name is typed, a single word that is part of a name is returned instead
/// ("food", "electricity"); the answer then covers every category it fits.
String? matchCategory(String question, List<String> categoryNames) {
  final q = _normalise(question);
  String? best;
  for (final name in categoryNames) {
    final n = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (n.length < 3) continue;
    if (q.contains(' $n ') || q.contains(' ${n}s ')) {
      if (best == null || name.length > best.length) best = name;
    }
  }
  return best ?? _partialName(question, categoryNames);
}

/// The longest known account name that appears in the question.
String? matchAccount(String question, List<String> accountNames) =>
    matchCategory(question, accountNames);

final RegExp _lastDays = RegExp(r'\b(?:last|past|previous) (\d{1,3}) days?\b');

/// "last 30 days", "past week", "last fortnight", "today": how many days back
/// a question looks (1 to 366), or null. Calendar-style words that would need
/// guessing ("this week") are not recognised on purpose.
int? matchDays(String question) {
  final q = _normaliseFixed(question);
  final m = _lastDays.firstMatch(q);
  if (m != null) {
    final n = int.parse(m.group(1)!);
    return n >= 1 && n <= 366 ? n : null;
  }
  if (_any(q, ['last week', 'past week', 'previous week', 'last 7 days'])) return 7;
  if (_any(q, ['fortnight'])) return 14;
  if (_any(q, ['today'])) return 1;
  return null;
}

const Set<AskIntent> _entryIntents = {
  AskIntent.largestExpense,
  AskIntent.smallestExpense,
  AskIntent.periodSpend,
};

/// A short follow-up that depends on the previous question: "and last month?",
/// "what about October?", "and food?". Returns null if it is not one.
AskRequest? matchFollowUp(
  String question, {
  required AskRequest last,
  required YearMonth now,
  List<String> categoryNames = const [],
  List<String> accountNames = const [],
}) {
  final q = _normaliseFixed(question);
  if (q.trim().split(' ').length > 7) return null;
  final month = matchMonth(question, now);
  final category = matchCategory(question, categoryNames);
  final account = matchAccount(question, accountNames);
  final days = matchDays(question);

  // Follow-ups on a period or an entry question keep that kind of question.
  if (_entryIntents.contains(last.intent)) {
    if (last.intent == AskIntent.periodSpend && days != null) {
      return AskRequest(AskIntent.periodSpend,
          days: days,
          category: category ?? last.category,
          account: account ?? last.account);
    }
    if (category != null || account != null || month != null) {
      return AskRequest(last.intent,
          month: month ?? last.month,
          days: last.days,
          category: category ?? last.category,
          account: account ?? last.account);
    }
  }

  if (category != null) {
    return AskRequest(AskIntent.categorySpend,
        month: month ?? last.month, category: category);
  }
  if (month != null) {
    const monthly = {
      AskIntent.explainRemaining,
      AskIntent.monthSummary,
      AskIntent.categorySpend,
      AskIntent.topCategories,
      AskIntent.compareSpending,
      AskIntent.unusualSpending,
      AskIntent.duplicates,
      AskIntent.incomeTotal,
      AskIntent.totalSpend,
      AskIntent.totalSaved,
    };
    if (!monthly.contains(last.intent)) return null;
    return AskRequest(last.intent, month: month, category: last.category);
  }
  return null;
}

/// Turns a question into a request, or null if the matcher does not recognise it.
AskRequest? matchQuestion(
  String question, {
  required YearMonth now,
  List<String> categoryNames = const [],
  List<String> accountNames = const [],
}) {
  final q = _normaliseFixed(question);
  if (q.trim().isEmpty) return null;
  final month = matchMonth(question, now);

  if (_any(q, ['duplicate*', 'twice', 'repeated', 'double charged'])) {
    return AskRequest(AskIntent.duplicates, month: month);
  }
  if (_any(q, ['unusual', 'sudden', 'spike*', 'overspen*', 'abnormal', 'more than usual', 'higher than usual'])) {
    return AskRequest(AskIntent.unusualSpending, month: month);
  }
  if (_any(q, ['recurring', 'subscription*', 'subscribed', 'standing instruction*', 'regular payment*', 'auto debit*', 'autopay']) &&
      !_any(q, ['categor*'])) {
    return const AskRequest(AskIntent.recurringOverview);
  }
  if (_any(q, [
    'forecast', 'low balance', 'run out', 'cash flow', 'cashflow', 'upcoming',
    'coming days', 'next week', 'next 7 days', 'next 30 days', 'bills due', 'due soon',
    'run low', 'running low', 'enough cash', 'short of cash',
    'upcoming bill*', 'pending bill*', 'unpaid bill*', 'next bill*', 'my bills', 'bills coming',
    'bills are coming', 'bills this week', 'due bills', 'bill due*', 'what bills',
  ])) {
    return const AskRequest(AskIntent.cashFlow);
  }
  if (_any(q, ['debt*', 'owe', 'loan*', 'emi', 'emis', 'outstanding', 'interest', 'credit card*',
    'card due*', 'card bill*', 'cards due', 'card payment*'])) {
    return const AskRequest(AskIntent.debts);
  }
  if (_any(q, ['goal*', 'on track', 'target*'])) {
    return const AskRequest(AskIntent.goals);
  }
  final spendWord0 = _any(q, ['spend*', 'spent', 'expense*']);
  // Account balances: "balance", "how much cash do I have".
  if (_any(q, [
        'account balance*', 'bank balance*', 'cash balance', 'cash do i have',
        'how much cash', 'cash in hand', 'cash in bank', 'money in my account*',
        'money in my bank', 'money do i have', 'my cash', 'balances',
      ]) ||
      (_any(q, ['balance*']) &&
          !_any(q, ['why', 'low', 'short', 'remaining', 'left', 'explain', 'month*', 'forecast', 'compar*']))) {
    return const AskRequest(AskIntent.accountBalances);
  }
  // Total saved: "how much did I save", "my savings".
  if (_any(q, ['sav*']) &&
      !spendWord0 &&
      !_any(q, ['goal*', 'categor*', 'why', 'explain', 'compar*', 'rate', 'low']) &&
      _any(q, ['much', 'total', 'my', 'did', 'have', 'how', 'what', 'show'])) {
    return AskRequest(AskIntent.totalSaved, month: month);
  }
  final category0 = matchCategory(question, categoryNames);
  final account0 = matchAccount(question, accountNames);
  final spendWord = _any(q, ['spend*', 'spent', 'expense*', 'paid', 'cost', 'purchase*', 'payment*']);
  final days0 = matchDays(question);
  if (days0 != null && spendWord && !_any(q, ['compar*'])) {
    return AskRequest(AskIntent.periodSpend,
        days: days0, category: category0, account: account0);
  }
  final entryWord = _any(q, [
    'expense*', 'purchase*', 'transaction*', 'payment*', 'spend', 'entry', 'entries',
  ]);
  if (entryWord && !_any(q, ['categor*'])) {
    if (_any(q, ['smallest', 'lowest', 'cheapest', 'minimum', 'least'])) {
      return AskRequest(AskIntent.smallestExpense,
          month: month, category: category0, account: account0);
    }
    if (_any(q, ['biggest', 'largest', 'highest', 'most expensive', 'maximum', 'costliest'])) {
      return AskRequest(AskIntent.largestExpense,
          month: month, category: category0, account: account0);
    }
  }
  if (_any(q, ['income', 'salary', 'earned', 'earn*', 'received']) &&
      _any(q, ['much', 'total', 'what', 'show', 'how']) &&
      !_any(q, ['why', 'low', 'explain', 'compar*'])) {
    return AskRequest(AskIntent.incomeTotal, month: month);
  }

  if (_any(q, ['compar*', 'versus', 'vs', 'than last month', 'than previous month', 'difference'])) {
    // "Compare with last month" means this month against last month, so a
    // relative word is not a request to move the comparison back. Only a
    // named month ("compare October") changes it.
    final relative = _any(q, [
      'last month', 'previous month', 'prev month', 'past month',
      'this month', 'current month',
    ]);
    return AskRequest(AskIntent.compareSpending, month: relative ? null : month);
  }

  final category = matchCategory(question, categoryNames);
  if (category != null &&
      _any(q, ['spend*', 'spent', 'cost', 'paid', 'pay', 'expense*', 'much', 'total'])) {
    return AskRequest(AskIntent.categorySpend, month: month, category: category);
  }

  if (_any(q, ['where did my money go', 'where does my money go', 'where is my money going', 'where my money went'])) {
    return AskRequest(AskIntent.topCategories, month: month);
  }
  if (_any(q, ['top', 'biggest', 'largest', 'highest', 'most']) &&
      _any(q, ['categor*', 'spend*', 'spent', 'expense*'])) {
    return AskRequest(AskIntent.topCategories, month: month);
  }
  // Total spending: "how much did I spend this month", "total expenses".
  // "...on <something>" is left alone: it is a question about that thing.
  final onSomething = RegExp(r' (on|for|at|towards) (?!this |last |the month|my |all |everything|the year|me )').hasMatch(q);
  if (!onSomething &&
      !_any(q, [
        'why', 'explain', 'remaining', 'left', 'low', 'short', 'top', 'biggest', 'largest',
        'highest', 'smallest', 'lowest', 'cheapest', 'most', 'least', 'categor*', 'compar*',
        'income', 'earned',
      ]) &&
      (_any(q, ['total expense*', 'total spend*', 'all expenses', 'my spending', 'my expense*', 'my spend']) ||
          (spendWord0 && _any(q, ['much', 'total', 'my', 'what', 'show', 'how', 'all'])))) {
    return AskRequest(AskIntent.totalSpend, month: month);
  }
  if (_any(q, ['why', 'remaining', 'left', 'low', 'short', 'balance', 'explain'])) {
    return AskRequest(AskIntent.explainRemaining, month: month);
  }
  if (_any(q, ['summary', 'summar*', 'overview', 'report', 'how was', 'how did'])) {
    return AskRequest(AskIntent.monthSummary, month: month);
  }
  return null;
}
