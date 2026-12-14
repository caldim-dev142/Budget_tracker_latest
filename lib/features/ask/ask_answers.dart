// "Ask CalBudget": answers for the questions that need more than the existing
// insights (one category, top categories, comparing two months). Pure Dart,
// whole paise, read-only. Every number is recorded on the line so NumberGuard
// can re-check the sentence.

import '../insights/insights_models.dart';
import '../insights/line_builder.dart';

int _pct(int part, int whole) =>
    whole <= 0 ? 0 : (part * 100 + whole ~/ 2) ~/ whole;

/// Finds [wanted] among [names]: exact (ignoring case) first, then a name that
/// contains it or is contained by it. Null if nothing fits.
String? findCategory(String wanted, Iterable<String> names) {
  final w = wanted.trim().toLowerCase();
  if (w.isEmpty) return null;
  for (final n in names) {
    if (n.toLowerCase() == w) return n;
  }
  String? best;
  for (final n in names) {
    final l = n.toLowerCase();
    if (l.contains(w) || (l.length >= 3 && w.contains(l))) {
      if (best == null || n.length < best.length) best = n;
    }
  }
  return best;
}

class AskAnswers {
  AskAnswers._();

  static InsightReport categorySpend(
    MonthFigures cur,
    String category, {
    MonthFigures? previous,
  }) {
    const title = 'Spending in one category';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final names = {
      ...cur.spendByCategory.keys,
      if (previous != null) ...previous.spendByCategory.keys,
    };
    final name = findCategory(category, names);
    if (name == null) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'I could not find a category called "$category" in '
              '${cur.label}.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final spent = cur.spendByCategory[name] ?? 0;
    if (spent <= 0) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'You have not spent anything on $name in ${cur.label}.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final lines = <InsightLine>[];
    final b = LineBuilder();
    final share = cur.spendingPaise > 0 ? _pct(spent, cur.spendingPaise) : 0;
    final shareText = share > 0
        ? ', which is ${b.p(share)} of your spending'
        : '';
    lines.add(b.build(
      'You spent ${b.m(spent)} on $name in ${cur.label}$shareText.',
      InsightTone.info,
    ));

    if (previous != null) {
      final before = previous.spendByCategory[name] ?? 0;
      final c = LineBuilder();
      if (before <= 0) {
        lines.add(c.build(
          'You spent nothing on $name in ${previous.label}.',
          InsightTone.info,
        ));
      } else if (spent == before) {
        lines.add(c.build(
          'That is the same as ${previous.label} (${c.m(before)}).',
          InsightTone.info,
        ));
      } else {
        final diff = (spent - before).abs();
        final word = spent > before ? 'more' : 'less';
        lines.add(c.build(
          'That is ${c.m(diff)} $word than ${previous.label} '
          '(${c.m(before)}).',
          spent > before ? InsightTone.watch : InsightTone.good,
        ));
      }
    }
    return InsightReport(title: title, lines: lines);
  }

  static InsightReport topCategories(MonthFigures cur, {int count = 3}) {
    const title = 'Where the money went';
    final entries = cur.spendByCategory.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    if (entries.isEmpty) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There is no spending recorded for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final lines = <InsightLine>[];
    final top = entries.take(count).toList();
    final total = cur.spendingPaise;
    for (var i = 0; i < top.length; i++) {
      final b = LineBuilder();
      final e = top[i];
      final share = total > 0 ? _pct(e.value, total) : 0;
      final shareText = share > 0 ? ' (${b.p(share)} of spending)' : '';
      final lead = i == 0
          ? 'Your biggest category in ${cur.label} is'
          : i == 1
              ? 'Next is'
              : 'Then';
      lines.add(b.build(
        '$lead ${e.key}: ${b.m(e.value)}$shareText.',
        InsightTone.info,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }

  static InsightReport compareSpending(
    MonthFigures cur,
    MonthFigures? previous,
  ) {
    const title = 'This month compared with last';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    if (previous == null) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for the month before ${cur.label}, so '
              'there is nothing to compare with.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final lines = <InsightLine>[];

    final s = LineBuilder();
    if (cur.spendingPaise == previous.spendingPaise) {
      lines.add(s.build(
        'Spending in ${cur.label} was ${s.m(cur.spendingPaise)}, the same as '
        '${previous.label}.',
        InsightTone.info,
      ));
    } else {
      final up = cur.spendingPaise > previous.spendingPaise;
      final diff = (cur.spendingPaise - previous.spendingPaise).abs();
      lines.add(s.build(
        'Spending in ${cur.label} was ${s.m(cur.spendingPaise)}, '
        '${s.m(diff)} ${up ? 'higher' : 'lower'} than ${previous.label} '
        '(${s.m(previous.spendingPaise)}).',
        up ? InsightTone.watch : InsightTone.good,
      ));
    }

    final i = LineBuilder();
    if (cur.incomePaise == previous.incomePaise) {
      lines.add(i.build(
        'Income was the same in both months (${i.m(cur.incomePaise)}).',
        InsightTone.info,
      ));
    } else {
      final up = cur.incomePaise > previous.incomePaise;
      final diff = (cur.incomePaise - previous.incomePaise).abs();
      lines.add(i.build(
        'Income was ${i.m(cur.incomePaise)}, ${i.m(diff)} '
        '${up ? 'higher' : 'lower'} than ${previous.label} '
        '(${i.m(previous.incomePaise)}).',
        InsightTone.info,
      ));
    }

    // The category that moved the most.
    final names = {...cur.spendByCategory.keys, ...previous.spendByCategory.keys};
    String? mover;
    var moverDiff = 0;
    for (final n in names.toList()..sort()) {
      final d = (cur.spendByCategory[n] ?? 0) - (previous.spendByCategory[n] ?? 0);
      if (d.abs() > moverDiff.abs()) {
        mover = n;
        moverDiff = d;
      }
    }
    if (mover != null && moverDiff != 0) {
      final m = LineBuilder();
      lines.add(m.build(
        'The biggest change was $mover, ${m.m(moverDiff.abs())} '
        '${moverDiff > 0 ? 'more' : 'less'} than ${previous.label}.',
        moverDiff > 0 ? InsightTone.watch : InsightTone.good,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }
}
