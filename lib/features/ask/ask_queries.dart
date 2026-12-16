// "Ask CalBudget": answers about individual entries and date ranges (largest
// and smallest expense, spending over the last N days, income). Pure Dart,
// read-only, whole paise. Every number is recorded on its line so NumberGuard
// can re-check the sentence. No notes or receipts are used.

import '../insights/insights_models.dart';
import '../insights/line_builder.dart';
import '../recurring/presentation/subscription_summary.dart';
import 'ask_answers.dart';

/// One spending entry, reduced to what these answers need.
class QueryEntry {
  const QueryEntry({
    required this.category,
    required this.amountPaise,
    required this.date,
    this.account,
  });

  final String category;
  final int amountPaise;
  final DateTime date;

  /// Account name, or null when the entry is not tied to an account.
  final String? account;
}

String _on(DateTime d) => dayMonth(d);

bool _accountMatches(String? entryAccount, String wanted) {
  if (entryAccount == null) return false;
  final a = entryAccount.toLowerCase();
  final w = wanted.trim().toLowerCase();
  return w.isNotEmpty && (a == w || a.contains(w) || w.contains(a));
}

class AskQueries {
  AskQueries._();

  static List<QueryEntry> _filter(
    List<QueryEntry> all, {
    String? category,
    String? account,
  }) {
    var list = all.where((e) => e.amountPaise > 0).toList();
    if (category != null) {
      final names = list.map((e) => e.category).toSet();
      final name = findCategory(category, names);
      list = name == null
          ? <QueryEntry>[]
          : list.where((e) => e.category == name).toList();
    }
    if (account != null) {
      list = list.where((e) => _accountMatches(e.account, account)).toList();
    }
    return list;
  }

  static InsightReport _none(String title, String text) => InsightReport(
        title: title,
        lines: [InsightLine(text: text, tone: InsightTone.info)],
      );

  /// The biggest (or smallest) expenses of a month, up to three.
  static InsightReport extremeExpenses(
    List<QueryEntry> monthEntries,
    String label, {
    bool smallest = false,
    String? category,
    String? account,
  }) {
    final title = smallest ? 'Smallest expenses' : 'Largest expenses';
    final list = _filter(monthEntries, category: category, account: account)
      ..sort((a, b) {
        final c = smallest
            ? a.amountPaise.compareTo(b.amountPaise)
            : b.amountPaise.compareTo(a.amountPaise);
        return c != 0 ? c : b.date.compareTo(a.date);
      });
    if (list.isEmpty) {
      return _none(title, 'I found no matching expenses in $label.');
    }
    final lines = <InsightLine>[];
    for (var i = 0; i < list.length && i < 3; i++) {
      final e = list[i];
      final b = LineBuilder();
      final lead = i == 0
          ? (smallest
              ? 'Your smallest expense in $label was'
              : 'Your largest expense in $label was')
          : (i == 1 ? 'Next was' : 'Then');
      lines.add(b.build(
        '$lead ${b.m(e.amountPaise)} on ${e.category}, on ${_on(e.date)}.',
        InsightTone.info,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }

  /// Spending over the last [days] days, ending today.
  static InsightReport periodSpend(
    List<QueryEntry> entries, {
    required int days,
    required DateTime today,
    String? category,
    String? account,
  }) {
    const title = 'Spending over a period';
    final end = DateTime(today.year, today.month, today.day);
    final start = end.subtract(Duration(days: days - 1));
    final tomorrow = end.add(const Duration(days: 1));
    final inRange = entries
        .where((e) => !e.date.isBefore(start) && e.date.isBefore(tomorrow))
        .toList();
    final list = _filter(inRange, category: category, account: account);
    final span = '${_on(start)} to ${_on(end)}';
    final what = [
      if (category != null) 'on $category',
      if (account != null) 'from $account',
    ].join(' ');
    if (list.isEmpty) {
      return _none(
          title,
          'I found no spending${what.isEmpty ? '' : ' $what'} between '
          '$span.');
    }
    final total = list.fold<int>(0, (s, e) => s + e.amountPaise);
    final b = LineBuilder();
    final count = list.length;
    final lines = <InsightLine>[
      b.build(
        'Between $span you spent ${b.m(total)}${what.isEmpty ? '' : ' $what'} '
        'across $count ${count == 1 ? 'entry' : 'entries'}.',
        InsightTone.info,
      ),
    ];

    final byCategory = <String, int>{};
    for (final e in list) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amountPaise;
    }
    if (category == null && byCategory.length > 1) {
      final top = byCategory.entries.toList()
        ..sort((a, c) {
          final r = c.value.compareTo(a.value);
          return r != 0 ? r : a.key.compareTo(c.key);
        });
      final t = LineBuilder();
      lines.add(t.build(
        'The biggest category in that period was ${top.first.key} '
        '(${t.m(top.first.value)}).',
        InsightTone.info,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }

  /// What repeats every month and what is charged next, from the Recurring
  /// rules the user already set up.
  static InsightReport recurringOverview(List<SubInput> items, DateTime today) {
    const title = 'Recurring payments';
    final active = items.where((i) => i.amountPaise > 0).toList();
    if (active.isEmpty) {
      return _none(title, 'You have no recurring payments set up yet.');
    }
    final totals = summarise(active, today);
    final b = LineBuilder();
    final lines = <InsightLine>[
      b.build(
        'You have ${totals.count} recurring '
        '${totals.count == 1 ? 'payment' : 'payments'} costing ${b.m(totals.monthlyPaise)} '
        'a month, about ${b.m(totals.yearlyPaise)} over the next 12 months.',
        InsightTone.info,
      ),
    ];
    final upcoming = active.where((i) => i.next != null).take(3).toList();
    for (var k = 0; k < upcoming.length; k++) {
      final i = upcoming[k];
      final c = LineBuilder();
      lines.add(c.build(
        '${k == 0 ? 'Next up is' : 'Then'} ${i.title}: ${c.m(i.amountPaise)} on ${_on(i.next!)}.',
        InsightTone.info,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }

  /// Income recorded in one month.
  static InsightReport incomeTotal(MonthFigures cur) {
    const title = 'Income';
    if (!cur.hasActivity) {
      return _none(title, 'There are no entries for ${cur.label} yet.');
    }
    if (cur.incomePaise <= 0) {
      return _none(title, 'No income is recorded for ${cur.label}.');
    }
    final b = LineBuilder();
    return InsightReport(title: title, lines: [
      b.build(
        'Your income in ${cur.label} is ${b.m(cur.incomePaise)}'
        '${cur.isPartial ? ' so far' : ''}.',
        InsightTone.info,
      ),
    ]);
  }
}
