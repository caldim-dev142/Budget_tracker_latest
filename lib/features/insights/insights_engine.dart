// Phase 1 of AI insights: the rules-based insights engine.
//
// Read-only and pure: it takes figures the app already has and writes plain
// sentences from fixed templates. There is no AI model here, so there is
// nothing that can invent a number. Every figure used in a sentence is
// recorded on the [InsightLine] so it can be checked with [NumberGuard].
//
// It never changes any data, the waterfall formula or any balance.

import 'insights_models.dart';
import 'line_builder.dart';

/// Whole-number percentage of [part] in [whole] (rounded down). 0 if [whole]
/// is not positive.
int _percent(int part, int whole) {
  if (whole <= 0 || part <= 0) return 0;
  return (part * 100) ~/ whole;
}

/// One change in Remaining: which line moved, by how much, and what that did
/// to Remaining.
class _Driver {
  const _Driver(this.label, this.lineDelta, this.impact);

  final String label;
  final int lineDelta;
  final int impact;
}

class InsightsEngine {
  InsightsEngine._();

  // ---------------------------------------------------------------------
  // 1. Why is Remaining what it is?
  // ---------------------------------------------------------------------

  static InsightReport explainRemaining(
    MonthFigures cur, {
    MonthFigures? previous,
  }) {
    const title = 'Why is Remaining what it is?';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet, so there is '
              'nothing to explain.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final lines = <InsightLine>[];

    // Headline.
    final h = LineBuilder();
    if (cur.remainingPaise < 0) {
      lines.add(h.build(
        'Remaining for ${cur.label} is below zero, by ${h.m(cur.remainingPaise)}.',
        InsightTone.watch,
      ));
    } else {
      lines.add(h.build(
        'Remaining for ${cur.label} is ${h.m(cur.remainingPaise)}.',
        cur.remainingPaise == 0 ? InsightTone.info : InsightTone.good,
      ));
    }

    // Where the money came from.
    final w = LineBuilder();
    final start = cur.openingPaise >= 0
        ? 'You started with ${w.m(cur.openingPaise)} (opening balance plus '
            'last month\'s reserves)'
        : 'You started ${w.m(cur.openingPaise)} below zero (opening balance '
            'plus last month\'s reserves)';
    var came = '$start and received ${w.m(cur.incomePaise)} of income';
    if (cur.adjustmentsPaise > 0) {
      came += ', plus ${w.m(cur.adjustmentsPaise)} of adjustments';
    } else if (cur.adjustmentsPaise < 0) {
      came += ', less ${w.m(cur.adjustmentsPaise)} of adjustments';
    }
    lines.add(w.build('$came.', InsightTone.info));

    // Where it went.
    final outflows = <String, int>{
      'spending': cur.spendingPaise,
      'protection': cur.protectionPaise,
      'saving': cur.savingPaise,
      'reserves': cur.reservesPaise,
    };
    final outflowsOk = outflows.values.every((v) => v >= 0);
    if (outflowsOk) {
      final o = LineBuilder();
      lines.add(o.build(
        'Spending took ${o.m(cur.spendingPaise)}, protection '
        '${o.m(cur.protectionPaise)}, saving ${o.m(cur.savingPaise)} and '
        'reserves ${o.m(cur.reservesPaise)}.',
        InsightTone.info,
      ));

      final available =
          cur.openingPaise + cur.incomePaise + cur.adjustmentsPaise;
      String? biggestName;
      var biggest = 0;
      outflows.forEach((name, value) {
        if (value > biggest) {
          biggest = value;
          biggestName = name;
        }
      });
      if (biggestName != null && available > 0) {
        final b = LineBuilder();
        lines.add(b.build(
          'The biggest share went to $biggestName: ${b.m(biggest)}, '
          '${b.p(_percent(biggest, available))} of the ${b.m(available)} '
          'available.',
          InsightTone.info,
        ));
      }
    }

    // Compared with the previous month.
    if (previous != null && previous.hasActivity) {
      if (!cur.isPartial) {
        final c = _compareRemaining(cur, previous);
        if (c != null) lines.add(c);
      } else if (cur.spendingPaise > previous.spendingPaise &&
          !previous.isPartial) {
        final c = LineBuilder();
        lines.add(c.build(
          'Spending is already ${c.m(cur.spendingPaise)}, above the full '
          '${previous.label} total of ${c.m(previous.spendingPaise)}.',
          InsightTone.watch,
        ));
      }
    }

    if (cur.isPartial) {
      lines.add(const InsightLine(
        text: 'This month is still running, so these figures will change.',
        tone: InsightTone.info,
      ));
    }

    return InsightReport(title: title, lines: lines);
  }

  /// Compares Remaining with the previous month and names the lines that
  /// moved it most. Returns null if the pieces do not add up exactly (it will
  /// never show a comparison it cannot prove).
  static InsightLine? _compareRemaining(
    MonthFigures cur,
    MonthFigures prev,
  ) {
    final drivers = <_Driver>[
      _Driver('the opening balance', cur.openingPaise - prev.openingPaise,
          cur.openingPaise - prev.openingPaise),
      _Driver('income', cur.incomePaise - prev.incomePaise,
          cur.incomePaise - prev.incomePaise),
      _Driver('adjustments', cur.adjustmentsPaise - prev.adjustmentsPaise,
          cur.adjustmentsPaise - prev.adjustmentsPaise),
      _Driver('spending', cur.spendingPaise - prev.spendingPaise,
          -(cur.spendingPaise - prev.spendingPaise)),
      _Driver('protection', cur.protectionPaise - prev.protectionPaise,
          -(cur.protectionPaise - prev.protectionPaise)),
      _Driver('saving', cur.savingPaise - prev.savingPaise,
          -(cur.savingPaise - prev.savingPaise)),
      _Driver('reserves set aside', cur.reservesPaise - prev.reservesPaise,
          -(cur.reservesPaise - prev.reservesPaise)),
    ];

    final delta = cur.remainingPaise - prev.remainingPaise;
    final sum = drivers.fold<int>(0, (s, d) => s + d.impact);
    if (sum != delta) return null;

    final l = LineBuilder();
    if (delta == 0) {
      return l.build(
        'Remaining is the same as in ${prev.label}.',
        InsightTone.info,
      );
    }

    final moved = drivers.where((d) => d.impact != 0).toList()
      ..sort((a, b) => b.impact.abs().compareTo(a.impact.abs()));
    final top = moved.take(2).toList();

    final head = 'Compared with ${prev.label}, Remaining is ${l.m(delta)} '
        '${delta > 0 ? 'higher' : 'lower'}.';
    final reasons = [
      for (final d in top)
        '${d.label} was ${l.m(d.lineDelta)} ${d.lineDelta > 0 ? 'higher' : 'lower'}',
    ];
    final tail = reasons.isEmpty ? '' : ' Mainly, ${reasons.join(' and ')}.';
    return l.build(
      '$head$tail',
      delta < 0 ? InsightTone.watch : InsightTone.good,
    );
  }

  // ---------------------------------------------------------------------
  // 2. Monthly summary in plain words
  // ---------------------------------------------------------------------

  static InsightReport monthlySummary(
    MonthFigures cur, {
    MonthFigures? previous,
  }) {
    const title = 'Month summary';
    if (!cur.hasActivity) {
      return InsightReport(title: title, lines: [
        InsightLine(
          text: 'There are no entries for ${cur.label} yet.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final anyNegative = cur.incomePaise < 0 ||
        cur.spendingPaise < 0 ||
        cur.savingPaise < 0 ||
        cur.protectionPaise < 0;
    if (anyNegative) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'Some totals are negative this month (for example refunds or '
              'deductions), so the written summary is skipped. The figures '
              'below show the exact numbers.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final lines = <InsightLine>[];

    // What happened.
    final a = LineBuilder();
    final prefix = cur.isPartial ? 'So far in ${cur.label}' : 'In ${cur.label}';
    var sentence =
        '$prefix you received ${a.m(cur.incomePaise)} and spent ${a.m(cur.spendingPaise)}';
    if (cur.savingPaise > 0) {
      sentence += ', and saved ${a.m(cur.savingPaise)}';
    }
    if (cur.protectionPaise > 0) {
      sentence += ', with ${a.m(cur.protectionPaise)} put into protection';
    }
    lines.add(a.build('$sentence.', InsightTone.info));

    // Shares of income.
    if (cur.incomePaise > 0) {
      final s = LineBuilder();
      final spendPct = _percent(cur.spendingPaise, cur.incomePaise);
      var share = 'Spending ${cur.isPartial ? 'is' : 'was'} '
          '${s.p(spendPct)} of income';
      if (cur.savingPaise > 0) {
        share += ', and saving ${cur.isPartial ? 'is' : 'was'} '
            '${s.p(_percent(cur.savingPaise, cur.incomePaise))}';
      }
      lines.add(s.build(
        '$share.',
        cur.spendingPaise > cur.incomePaise
            ? InsightTone.watch
            : InsightTone.info,
      ));
    } else if (cur.spendingPaise > 0) {
      lines.add(const InsightLine(
        text: 'No income has been entered yet, so spending is not compared '
            'with income.',
        tone: InsightTone.info,
      ));
    }

    // Biggest categories.
    final cats = cur.spendByCategory.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((x, y) {
        final byValue = y.value.compareTo(x.value);
        return byValue != 0 ? byValue : x.key.compareTo(y.key);
      });
    if (cats.isNotEmpty) {
      final total = cats.fold<int>(0, (s, e) => s + e.value);
      final c = LineBuilder();
      final parts = [
        for (final e in cats.take(3))
          '${e.key} ${c.m(e.value)} (${c.p(_percent(e.value, total))})',
      ];
      lines.add(c.build(
        'Biggest spending: ${parts.join(', ')}.',
        InsightTone.info,
      ));
    }

    // Compared with the previous month (only when this month is complete).
    if (!cur.isPartial && previous != null && previous.hasActivity) {
      final d = LineBuilder();
      final clauses = <String>[];
      final spendDelta = cur.spendingPaise - previous.spendingPaise;
      final incomeDelta = cur.incomePaise - previous.incomePaise;
      if (spendDelta != 0) {
        clauses.add('spending was ${d.m(spendDelta)} '
            '${spendDelta > 0 ? 'higher' : 'lower'}');
      }
      if (incomeDelta != 0) {
        clauses.add('income was ${d.m(incomeDelta)} '
            '${incomeDelta > 0 ? 'higher' : 'lower'}');
      }
      if (clauses.isNotEmpty) {
        lines.add(d.build(
          'Compared with ${previous.label}, ${clauses.join(' and ')}.',
          spendDelta > 0 ? InsightTone.watch : InsightTone.info,
        ));
      }
    }

    // Remaining.
    final r = LineBuilder();
    lines.add(cur.remainingPaise < 0
        ? r.build('Remaining is below zero, by ${r.m(cur.remainingPaise)}.',
            InsightTone.watch)
        : r.build('Remaining is ${r.m(cur.remainingPaise)}.',
            cur.remainingPaise == 0 ? InsightTone.info : InsightTone.good));

    if (cur.isPartial) {
      lines.add(const InsightLine(
        text: 'This month is still running, so these figures will change.',
        tone: InsightTone.info,
      ));
    }

    return InsightReport(title: title, lines: lines);
  }

  // ---------------------------------------------------------------------
  // 3. Spending that looks unusual
  // ---------------------------------------------------------------------

  /// Smallest amount worth flagging (₹500).
  static const int minFlagPaise = 50000;

  /// Smallest increase over the usual amount worth flagging (₹1,000).
  static const int minIncreasePaise = 100000;

  static InsightReport unusualSpending(
    MonthFigures cur,
    List<MonthFigures> history,
  ) {
    const title = 'Spending that looks unusual';
    final hist = history.where((h) => h.hasActivity).toList();
    if (hist.length < 2) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'Unusual-spending checks start once there are two earlier '
              'months with entries.',
          tone: InsightTone.info,
        ),
      ]);
    }

    final flagged = <_Flag>[];
    cur.spendByCategory.forEach((name, value) {
      if (value < minFlagPaise) return;
      final past = <int>[
        for (final h in hist)
          if ((h.spendByCategory[name] ?? 0) > 0) h.spendByCategory[name]!,
      ];
      // Only categories you use regularly (at least two earlier months).
      if (past.length < 2) return;
      final avg = past.fold<int>(0, (s, v) => s + v) ~/ past.length;
      if (avg <= 0) return;
      final isHigh = value * 2 >= avg * 3; // at least 1.5 times the usual
      if (!isHigh || value - avg < minIncreasePaise) return;
      flagged.add(_Flag(name, value, avg, past.length));
    });

    if (flagged.isEmpty) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'Nothing looks unusual compared with your recent months.',
          tone: InsightTone.good,
        ),
      ]);
    }

    flagged.sort((a, b) {
      final byIncrease = (b.value - b.average).compareTo(a.value - a.average);
      return byIncrease != 0 ? byIncrease : a.name.compareTo(b.name);
    });

    final lines = <InsightLine>[];
    for (final f in flagged.take(5)) {
      final l = LineBuilder();
      final pct = ((f.value - f.average) * 100) ~/ f.average;
      lines.add(l.build(
        '${f.name} is ${l.m(f.value)} ${cur.isPartial ? 'so far' : 'this month'}, '
        '${l.p(pct)} above your usual ${l.m(f.average)} '
        '(average of ${f.months} earlier months).',
        InsightTone.watch,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }

  // ---------------------------------------------------------------------
  // 4. Possible duplicate entries
  // ---------------------------------------------------------------------

  /// Smallest amount worth checking (₹100).
  static const int minDuplicatePaise = 10000;

  static InsightReport duplicateCharges(List<EntryLite> entries) {
    const title = 'Possible duplicate entries';
    final groups = <String, List<EntryLite>>{};
    for (final e in entries) {
      if (e.amountPaise < minDuplicatePaise) continue;
      final key =
          '${e.categoryName}|${e.amountPaise}|${e.date.year}-${e.date.month}-${e.date.day}';
      groups.putIfAbsent(key, () => []).add(e);
    }
    final dupes = groups.values.where((g) => g.length >= 2).toList()
      ..sort((a, b) {
        final byDate = b.first.date.compareTo(a.first.date);
        if (byDate != 0) return byDate;
        final byAmount = b.first.amountPaise.compareTo(a.first.amountPaise);
        return byAmount != 0
            ? byAmount
            : a.first.categoryName.compareTo(b.first.categoryName);
      });

    if (dupes.isEmpty) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'No repeated same-day entries were found.',
          tone: InsightTone.good,
        ),
      ]);
    }

    final lines = <InsightLine>[];
    for (final g in dupes.take(5)) {
      final first = g.first;
      final l = LineBuilder();
      lines.add(l.build(
        '${first.categoryName}: ${g.length} entries of ${l.m(first.amountPaise)} '
        'on ${first.date.day} ${monthShort[first.date.month - 1]}. '
        'Check whether all of them are intended.',
        InsightTone.watch,
      ));
    }
    return InsightReport(title: title, lines: lines);
  }
}

class _Flag {
  const _Flag(this.name, this.value, this.average, this.months);

  final String name;
  final int value;
  final int average;
  final int months;
}
