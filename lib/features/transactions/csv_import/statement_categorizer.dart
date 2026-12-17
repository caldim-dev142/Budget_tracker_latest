// Suggests a category for a bank-statement line. Pure Dart (no Flutter / DB),
// so it is unit-tested directly.
//
// Order used by the import preview (first match wins):
//   1. the user's own auto-categorise rules (category_rules.dart)
//   2. what the user did with the same merchant before ("learned")
//   3. a built-in merchant list matched to the user's own category names
//      ("suggested")
//   4. the default category picked on the import screen
//
// It only PICKS a category. It never changes an amount, a date or a balance,
// and it never creates categories: if the user has no matching category the
// row simply keeps the default one.

class CatInfo {
  const CatInfo({required this.id, required this.name, required this.kind});
  final String id;
  final String name;

  /// 'spending' | 'income'
  final String kind;
}

class CategorySuggestion {
  const CategorySuggestion(this.categoryId, this.source);
  final String categoryId;

  /// 'learned' | 'suggested'
  final String source;
}

/// Strips the noise banks add so "UPI/412345678901/SWIGGY/swiggy@icici/Payment"
/// and "POS 4512XXXXXX1234 SWIGGY BANGALORE" both end up as "swiggy".
String cleanMerchant(String description) {
  var s = description.toLowerCase();
  // Channel prefixes.
  s = s.replaceAll(
    RegExp(r'\b(upi|imps|neft|rtgs|nach|ach|ecs|pos|ecom|atm|cash wdl|cash withdrawal|by transfer|to transfer|trf|txn|payment|paid to|sent to|received from|debit card|credit card|ref|refno|rrn|utr)\b'),
    ' ',
  );
  // UPI handles (name@bank).
  s = s.replaceAll(RegExp(r'[a-z0-9._-]+@[a-z]+'), ' ');
  // Long reference numbers and masked cards.
  s = s.replaceAll(RegExp(r'[x*]{2,}\d*'), ' ');
  s = s.replaceAll(RegExp(r'\d{4,}'), ' ');
  // Separators and leftover digits.
  s = s.replaceAll(RegExp(r'[^a-z\s]'), ' ');
  s = s.replaceAll(RegExp(r'\b\w\b'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Keys used to remember a merchant, most specific first: the first two
/// meaningful words, then the first word alone.
List<String> merchantKeys(String description) {
  final words = cleanMerchant(description).split(' ').where((w) => w.length >= 3).toList();
  if (words.isEmpty) return const [];
  return [if (words.length > 1) words.take(2).join(' '), words.first];
}

/// merchantKey+kind -> the category the user used most for it.
/// A merchant is learned only when at least [minCount] past entries agree and
/// that category has at least [minShare] of them.
Map<String, String> learnFromHistory(
  Iterable<({String note, String kind, String categoryId})> past, {
  int minCount = 2,
  double minShare = 0.7,
}) {
  final counts = <String, Map<String, int>>{};
  for (final p in past) {
    for (final k in merchantKeys(p.note)) {
      final m = counts.putIfAbsent('${p.kind}|$k', () => <String, int>{});
      m[p.categoryId] = (m[p.categoryId] ?? 0) + 1;
    }
  }
  final out = <String, String>{};
  counts.forEach((key, byCat) {
    final total = byCat.values.fold<int>(0, (a, b) => a + b);
    if (total < minCount) return;
    final best = byCat.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (best.value / total >= minShare) out[key] = best.key;
  });
  return out;
}

/// Built-in merchant words -> words that may appear in a user's category name.
/// Matched with word boundaries on the cleaned description.
const List<({List<String> words, List<String> categoryNames, String kind})> _builtIn = [
  // Spending
  (words: ['swiggy', 'zomato', 'dominos', 'domino', 'mcdonald', 'kfc', 'pizza', 'burger', 'restaurant', 'cafe', 'biryani', 'bakery', 'starbucks'], categoryNames: ['food', 'dining', 'restaurant', 'eating'], kind: 'spending'),
  (words: ['bigbasket', 'blinkit', 'zepto', 'instamart', 'dmart', 'reliance fresh', 'more retail', 'supermarket', 'grocery', 'groceries', 'vegetables', 'provision'], categoryNames: ['grocer', 'food', 'supermarket'], kind: 'spending'),
  (words: ['uber', 'rapido', 'metro', 'irctc', 'redbus', 'abhibus', 'fastag', 'parking', 'toll', 'cab'], categoryNames: ['transport', 'travel', 'commute', 'taxi'], kind: 'spending'),
  (words: ['petrol', 'fuel', 'indian oil', 'iocl', 'hpcl', 'bpcl', 'bharat petroleum', 'hindustan petroleum'], categoryNames: ['fuel', 'petrol', 'transport', 'vehicle'], kind: 'spending'),
  (words: ['amazon', 'flipkart', 'myntra', 'ajio', 'meesho', 'nykaa', 'shopping', 'lifestyle', 'westside', 'max fashion'], categoryNames: ['shopping', 'clothes', 'apparel'], kind: 'spending'),
  (words: ['netflix', 'hotstar', 'prime video', 'spotify', 'youtube', 'bookmyshow', 'pvr', 'inox', 'jiocinema', 'sony liv', 'zee5', 'gaana'], categoryNames: ['entertain', 'subscription', 'movie', 'leisure'], kind: 'spending'),
  (words: ['airtel', 'jio', 'vodafone', 'bsnl', 'recharge', 'broadband', 'act fibernet', 'tata play', 'dth'], categoryNames: ['mobile', 'phone', 'internet', 'recharge', 'utilit', 'bill'], kind: 'spending'),
  (words: ['electricity', 'tneb', 'tangedco', 'bescom', 'msedcl', 'water bill', 'gas bill', 'piped gas', 'indane', 'bharatgas', 'hp gas', 'municipal'], categoryNames: ['electric', 'utilit', 'bill', 'water', 'gas'], kind: 'spending'),
  (words: ['pharmacy', 'apollo', 'medplus', 'netmeds', 'pharmeasy', 'tata mg', 'hospital', 'clinic', 'diagnostic', 'doctor', 'medical'], categoryNames: ['health', 'medical', 'medicine', 'pharmacy'], kind: 'spending'),
  (words: ['school', 'college', 'tuition', 'udemy', 'coursera', 'byju', 'unacademy'], categoryNames: ['education', 'school', 'tuition', 'learning'], kind: 'spending'),
  (words: ['insurance', 'lic', 'hdfc life', 'icici prudential', 'star health', 'max life'], categoryNames: ['insurance'], kind: 'spending'),
  (words: ['rent', 'landlord', 'maintenance'], categoryNames: ['rent', 'housing', 'home'], kind: 'spending'),
  (words: ['emi', 'loan', 'bajaj finance', 'home credit'], categoryNames: ['emi', 'loan', 'debt'], kind: 'spending'),
  (words: ['makemytrip', 'goibibo', 'cleartrip', 'airline', 'indigo', 'air india', 'vistara', 'oyo'], categoryNames: ['travel', 'trip', 'holiday', 'vacation'], kind: 'spending'),
  // Income
  (words: ['salary', 'sal credit', 'payroll', 'wages'], categoryNames: ['salary', 'income', 'pay'], kind: 'income'),
  (words: ['interest', 'int pd', 'int credit'], categoryNames: ['interest', 'investment', 'income'], kind: 'income'),
  (words: ['dividend'], categoryNames: ['dividend', 'investment', 'income'], kind: 'income'),
  (words: ['refund', 'cashback', 'reversal'], categoryNames: ['refund', 'cashback', 'other income', 'income'], kind: 'income'),
];

bool _hasWord(String text, String word) =>
    RegExp('(^|\\s)${RegExp.escape(word)}(\\s|\$)').hasMatch(text);

class StatementCategorizer {
  StatementCategorizer(Iterable<CatInfo> categories, {Map<String, String> history = const {}})
      : _cats = categories.toList(),
        _history = history;

  final List<CatInfo> _cats;
  final Map<String, String> _history;

  bool get isEmpty => _cats.isEmpty && _history.isEmpty;

  /// Suggestion for [description] of [kind] ('spending' | 'income'), or null.
  CategorySuggestion? suggest(String description, String kind) {
    if (kind != 'spending' && kind != 'income') return null;
    final validIds = {for (final c in _cats.where((c) => c.kind == kind)) c.id};

    for (final key in merchantKeys(description)) {
      final learned = _history['$kind|$key'];
      if (learned != null && validIds.contains(learned)) {
        return CategorySuggestion(learned, 'learned');
      }
    }

    final cleaned = cleanMerchant(description);
    if (cleaned.isEmpty) return null;
    final mine = _cats.where((c) => c.kind == kind).toList();
    for (final rule in _builtIn.where((r) => r.kind == kind)) {
      if (!rule.words.any((w) => _hasWord(cleaned, w))) continue;
      for (final alias in rule.categoryNames) {
        for (final c in mine) {
          if (c.name.toLowerCase().contains(alias)) {
            return CategorySuggestion(c.id, 'suggested');
          }
        }
      }
    }
    return null;
  }
}
