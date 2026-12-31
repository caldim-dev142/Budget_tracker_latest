// "Ask CalBudget": the suggestion chips. Pure Dart. The chips above the
// keyboard are ranked by what the user is typing, and a question that cannot be
// answered gets the closest few as tappable replies.

class AskSuggestion {
  const AskSuggestion(this.text, this.words);

  /// The question that is sent when the chip is tapped.
  final String text;

  /// Extra words that should bring this chip up (synonyms, related words).
  final List<String> words;
}

const List<AskSuggestion> kAskPool = [
  AskSuggestion('Why is my Remaining low?', ['remaining', 'low', 'why', 'explain', 'short', 'left']),
  AskSuggestion('Summarise this month', ['summary', 'summarise', 'overview', 'month', 'report']),
  AskSuggestion('Where did my money go?', ['category', 'categories', 'top', 'biggest', 'spend', 'where', 'money']),
  AskSuggestion('Compare with last month', ['compare', 'versus', 'difference', 'last', 'previous', 'month']),
  AskSuggestion('Any unusual spending?', ['unusual', 'spike', 'duplicate', 'twice', 'charged']),
  AskSuggestion('Will I run low on cash?', ['cash', 'flow', 'forecast', 'upcoming', 'bill', 'bills', 'due', 'low', 'balance']),
  AskSuggestion('How are my debts?', ['debt', 'debts', 'loan', 'emi', 'owe', 'credit', 'card', 'cards', 'outstanding', 'bill', 'dues']),
  AskSuggestion('Am I on track with my goals?', ['goal', 'goals', 'target', 'track']),
  AskSuggestion('Where do I find the PDF report?', ['pdf', 'report', 'find', 'where', 'how']),
  AskSuggestion('How much did I spend this month?', ['spend', 'spent', 'expense', 'expenses', 'total', 'spending', 'month']),
  AskSuggestion('How much did I save?', ['save', 'saved', 'saving', 'savings']),
  AskSuggestion('What are my account balances?', ['balance', 'balances', 'account', 'accounts', 'bank', 'cash', 'money']),
  AskSuggestion('Which bills are upcoming?', ['bill', 'bills', 'upcoming', 'due', 'pending', 'unpaid', 'coming']),
  AskSuggestion('How much do I owe on my credit cards?', ['credit', 'card', 'cards', 'owe', 'due', 'dues', 'bill', 'debt']),
  AskSuggestion('What was my biggest expense?', ['biggest', 'largest', 'highest', 'expense', 'purchase']),
  AskSuggestion('How much income did I get?', ['income', 'salary', 'earned', 'received', 'earn']),
  AskSuggestion('Which subscriptions repeat?', ['subscription', 'subscriptions', 'recurring', 'repeat', 'autopay']),
  AskSuggestion('How do I add a missed bank alert?', ['bank', 'alert', 'alerts', 'missed', 'missing', 'sms', 'message', 'hidden']),
  AskSuggestion('Can I stop CalBudget reading my SMS?', ['sms', 'read', 'reading', 'message', 'privacy', 'notification', 'access']),
];

/// Shown when nothing in the pool fits what was typed.
const List<String> _generic = [
  'Summarise this month',
  'How much did I spend this month?',
  'Where did my money go?',
];

List<String> _tokens(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.length >= 2)
    .toList();

String _singular(String w) => w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;

int _score(AskSuggestion s, List<String> typed) {
  final textWords = _tokens(s.text).map(_singular).toSet();
  final words = {...textWords, ...s.words.map(_singular)};
  var score = 0;
  for (final t in typed) {
    final ts = _singular(t);
    if (words.contains(ts)) {
      score += 3;
    } else if (ts.length >= 2 && words.any((w) => w.startsWith(ts))) {
      score += 2;
    } else {
      continue;
    }
    // A word in the question itself counts a little more than a related word.
    if (textWords.any((w) => w == ts || w.startsWith(ts))) score += 1;
  }
  return score;
}

/// Every pool question in the given order, best fit first. With nothing typed
/// the list is the pool as it is. [limit] caps the list when something is typed.
List<String> rankSuggestions(String typed, {int limit = 8}) {
  final t = _tokens(typed);
  if (t.isEmpty) return [for (final s in kAskPool) s.text];
  final scored = <(int, int, String)>[];
  for (var i = 0; i < kAskPool.length; i++) {
    final sc = _score(kAskPool[i], t);
    if (sc > 0) scored.add((sc, i, kAskPool[i].text));
  }
  if (scored.isEmpty) return [for (final s in kAskPool.take(limit)) s.text];
  scored.sort((a, b) => b.$1 != a.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  return [for (final e in scored.take(limit)) e.$3];
}

/// The two or three questions closest to something that could not be answered.
List<String> closestQuestions(String question, {int count = 3}) {
  final t = _tokens(question);
  final scored = <(int, int, String)>[];
  for (var i = 0; i < kAskPool.length; i++) {
    final sc = _score(kAskPool[i], t);
    if (sc > 0) scored.add((sc, i, kAskPool[i].text));
  }
  if (scored.isEmpty) return _generic.take(count).toList();
  scored.sort((a, b) => b.$1 != a.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  final out = [for (final e in scored.take(count)) e.$3];
  // Always offer at least two.
  for (final g in _generic) {
    if (out.length >= 2) break;
    if (!out.contains(g)) out.add(g);
  }
  return out;
}
