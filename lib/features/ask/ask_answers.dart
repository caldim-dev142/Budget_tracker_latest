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

/// One account and what it holds now, in paise.
class AccountBalance {
  const AccountBalance(this.name, this.paise);
  final String name;
  final int paise;
}

/// Every name that the typed text fits: an exact name (ignoring case) alone,
/// else every name with a word that is the typed word, its plural, or (four
/// letters or more) starts with it, else the single closest name from
/// [findCategory]. Empty if nothing fits. Sorted by name.
List<String> findCategories(String wanted, Iterable<String> names) {
  final w = wanted.trim().toLowerCase();
  if (w.isEmpty) return const [];
  for (final n in names) {
    if (n.toLowerCase() == w) return [n];
  }
  final wordsOfWanted = w.split(RegExp(r'[^a-z0-9]+')).where((x) => x.length >= 3).toList();
  final hits = <String>[];
  for (final n in names) {
    final tokens = n.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((x) => x.length >= 3);
    final fits = wordsOfWanted.isNotEmpty &&
        wordsOfWanted.every((ww) => tokens.any((t) =>
            ww == t || t == '${ww}s' || ww == '${t}s' || (ww.length >= 4 && t.startsWith(ww))));
    if (fits) hits.add(n);
  }
  if (hits.isNotEmpty) return hits..sort();
  final one = findCategory(wanted, names);
  return one == null ? const [] : [one];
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
    final matches = findCategories(category, names);
    if (matches.isEmpty) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'I could not find a category called "$category" in '
              '${cur.label}.',
          tone: InsightTone.info,
        ),
      ]);
    }

    int sum(MonthFigures f) =>
        matches.fold<int>(0, (t, n) => t + (f.spendByCategory[n] ?? 0));
    final spent = sum(cur);
    final label = matches.length == 1 ? matches.first : 'categories matching "$category"';
    if (spent <= 0) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: matches.length == 1
              ? 'You have not spent anything on $label in ${cur.label}.'
              : 'You have not spent anything in the $label in ${cur.label}.',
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
      matches.length == 1
          ? 'You spent ${b.m(spent)} on $label in ${cur.label}$shareText.'
          : 'You spent ${b.m(spent)} in the $label in ${cur.label}$shareText.',
      InsightTone.info,
    ));

    if (matches.length > 1) {
      final parts = matches
          .where((n) => (cur.spendByCategory[n] ?? 0) > 0)
          .toList()
        ..sort((a, z) => (cur.spendByCategory[z] ?? 0).compareTo(cur.spendByCategory[a] ?? 0));
      for (final n in parts.take(5)) {
        final d = LineBuilder();
        lines.add(d.build('$n: ${d.m(cur.spendByCategory[n] ?? 0)}.', InsightTone.info));
      }
    }

    if (previous != null) {
      final before = sum(previous);
      final c = LineBuilder();
      if (before <= 0) {
        lines.add(c.build(
          'You spent nothing on $label in ${previous.label}.',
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

  /// Everything spent in the month, in one sentence plus a comparison.
  static InsightReport totalSpend(MonthFigures cur, {MonthFigures? previous}) {
    const title = 'Total spending';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final spent = cur.spendingPaise;
    if (spent <= 0) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'You have not spent anything in ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final lines = <InsightLine>[];
    final b = LineBuilder();
    final sofar = cur.isPartial ? ' so far' : '';
    lines.add(b.build(
      'You spent ${b.m(spent)} in ${cur.label}$sofar.',
      InsightTone.info,
    ));
    if (cur.incomePaise > 0) {
      final d = LineBuilder();
      lines.add(d.build(
        'That is ${d.p(_pct(spent, cur.incomePaise))} of your income.',
        InsightTone.info,
      ));
    }
    if (previous != null && previous.spendingPaise > 0) {
      final before = previous.spendingPaise;
      final c = LineBuilder();
      if (spent == before) {
        lines.add(c.build(
          'That is the same as ${previous.label} (${c.m(before)}).',
          InsightTone.info,
        ));
      } else {
        final word = spent > before ? 'more' : 'less';
        lines.add(c.build(
          'That is ${c.m((spent - before).abs())} $word than ${previous.label} '
          '(${c.m(before)}).',
          spent > before ? InsightTone.watch : InsightTone.good,
        ));
      }
    }
    return InsightReport(title: title, lines: lines);
  }

  /// What went into Saving (and Protection) in the month.
  static InsightReport totalSaved(MonthFigures cur, {MonthFigures? previous}) {
    const title = 'Saved this month';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final saved = cur.savingPaise;
    final prot = cur.protectionPaise;
    if (saved <= 0 && prot <= 0) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'You have not put anything into Saving or Protection in '
              '${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final lines = <InsightLine>[];
    final b = LineBuilder();
    lines.add(saved > 0
        ? b.build('You put ${b.m(saved)} into Saving in ${cur.label}.', InsightTone.good)
        : b.build('You have not put anything into Saving in ${cur.label}.', InsightTone.info));
    if (prot > 0) {
      final d = LineBuilder();
      lines.add(d.build('You also put ${d.m(prot)} into Protection.', InsightTone.good));
    }
    if (previous != null && previous.savingPaise > 0 && saved > 0) {
      final before = previous.savingPaise;
      final c = LineBuilder();
      if (saved == before) {
        lines.add(c.build(
            'Saving is the same as ${previous.label} (${c.m(before)}).', InsightTone.info));
      } else {
        final word = saved > before ? 'more' : 'less';
        lines.add(c.build(
          'Saving is ${c.m((saved - before).abs())} $word than ${previous.label} '
          '(${c.m(before)}).',
          InsightTone.info,
        ));
      }
    }
    return InsightReport(title: title, lines: lines);
  }

  /// What each account holds today, and the total.
  static InsightReport accountBalances(List<AccountBalance> accounts) {
    const title = 'Account balances';
    if (accounts.isEmpty) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'You have not added any accounts yet. You can add one under '
              'More, then Accounts.',
          tone: InsightTone.info,
        ),
      ]);
    }
    final sorted = [...accounts]..sort((a, b) => b.paise.compareTo(a.paise));
    final total = sorted.fold<int>(0, (t, a) => t + a.paise);
    final lines = <InsightLine>[];
    final b = LineBuilder();
    lines.add(total < 0
        ? b.build('Your accounts are ${b.m(total)} below zero in total.', InsightTone.watch)
        : b.build('You have ${b.m(total)} across your accounts in total.', InsightTone.info));
    for (final a in sorted.take(6)) {
      final d = LineBuilder();
      lines.add(a.paise < 0
          ? d.build('${a.name} is ${d.m(a.paise)} below zero.', InsightTone.watch)
          : d.build('${a.name}: ${d.m(a.paise)}.', InsightTone.info));
    }
    if (sorted.length > 6) {
      lines.add(InsightLine(
        text: 'There are more accounts. Open Accounts to see them all.',
        tone: InsightTone.info,
      ));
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
