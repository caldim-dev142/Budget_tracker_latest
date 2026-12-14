// Subscription tracking: a read-only summary of the recurring spending rules
// the user already has. Whole paise only. Nothing here writes to the database
// or changes any balance, the waterfall or a month.

/// One recurring spending rule, reduced to what the summary needs.
class SubInput {
  const SubInput({
    required this.title,
    required this.category,
    required this.amountPaise,
    required this.next,
    required this.occurrencesNext12Months,
  });

  final String title;
  final String category;
  final int amountPaise;

  /// The next scheduled date, or null if the rule has no more occurrences.
  final DateTime? next;

  /// How many times it will be charged in the next 12 months (0 to 12).
  final int occurrencesNext12Months;
}

class SubTotals {
  const SubTotals({
    required this.monthlyPaise,
    required this.yearlyPaise,
    required this.count,
    required this.dueSoon,
  });

  /// What the active rules charge in a typical month.
  final int monthlyPaise;

  /// What they will charge over the next 12 months.
  final int yearlyPaise;
  final int count;

  /// Charges in the next 7 days.
  final int dueSoon;
}

SubTotals summarise(List<SubInput> items, DateTime today) {
  final start = DateTime(today.year, today.month, today.day);
  final soonEnd = start.add(const Duration(days: 8)); // today + 7 whole days
  var monthly = 0;
  var yearly = 0;
  var soon = 0;
  for (final i in items) {
    if (i.amountPaise <= 0) continue;
    if (i.next != null || i.occurrencesNext12Months > 0) monthly += i.amountPaise;
    yearly += i.amountPaise * i.occurrencesNext12Months;
    final n = i.next;
    if (n != null) {
      final d = DateTime(n.year, n.month, n.day);
      if (!d.isBefore(start) && d.isBefore(soonEnd)) soon++;
    }
  }
  return SubTotals(
    monthlyPaise: monthly,
    yearlyPaise: yearly,
    count: items.length,
    dueSoon: soon,
  );
}

/// Whole days from [today] to [next] (0 = today), by calendar date.
int daysUntil(DateTime next, DateTime today) {
  final a = DateTime.utc(today.year, today.month, today.day);
  final b = DateTime.utc(next.year, next.month, next.day);
  return b.difference(a).inDays;
}

/// "Today", "Tomorrow", "in 5 days", "in 3 weeks", "in 2 months".
String renewsIn(int days) {
  if (days <= 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  if (days < 14) return 'in $days days';
  if (days < 60) return 'in ${days ~/ 7} weeks';
  return 'in ${days ~/ 30} months';
}

const List<String> _keywords = [
  'netflix', 'prime', 'hotstar', 'disney', 'sony liv', 'sonyliv', 'zee5',
  'spotify', 'gaana', 'wynk', 'youtube', 'apple', 'icloud', 'google one',
  'microsoft', 'office 365', 'adobe', 'canva', 'chatgpt', 'openai',
  'subscription', 'membership', 'ott', 'streaming', 'cloud storage', 'gym',
  'jio', 'airtel', 'broadband', 'recharge', 'dth', 'tata play',
  'news', 'kindle', 'audible', 'linkedin',
];

/// A guess only: true if the name or category contains a well-known service
/// or the word "subscription". The user can always view every recurring cost.
bool looksLikeSubscription(String title, String category) {
  final t = '${title.toLowerCase()} ${category.toLowerCase()}';
  return _keywordPatterns.any((re) => re.hasMatch(t));
}

final List<RegExp> _keywordPatterns = [
  for (final k in _keywords) RegExp('\\b${RegExp.escape(k.trim())}\\b'),
];
