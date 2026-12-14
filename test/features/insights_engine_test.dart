import 'package:budget_tracker/features/insights/insights_engine.dart';
import 'package:budget_tracker/features/insights/insights_models.dart';
import 'package:budget_tracker/features/insights/number_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rupees to paise.
int r(int rupees) => rupees * 100;

/// A month whose Remaining is worked out with the same formula as the
/// waterfall: opening + income + adjustments - spending - protection - saving
/// - reserves.
MonthFigures fig({
  String label = 'Dec 2026',
  int opening = 0,
  int income = 0,
  int adj = 0,
  int spend = 0,
  int prot = 0,
  int save = 0,
  int res = 0,
  Map<String, int> cats = const {},
  bool partial = false,
}) {
  return MonthFigures(
    label: label,
    openingPaise: opening,
    incomePaise: income,
    adjustmentsPaise: adj,
    spendingPaise: spend,
    protectionPaise: prot,
    savingPaise: save,
    reservesPaise: res,
    remainingPaise: opening + income + adj - spend - prot - save - res,
    spendByCategory: cats,
    isPartial: partial,
  );
}

List<String> texts(InsightReport rep) => [for (final l in rep.lines) l.text];

void main() {
  group('explainRemaining', () {
    test('an empty month has nothing to explain', () {
      final rep = InsightsEngine.explainRemaining(fig());
      expect(rep.lines.length, 1);
      expect(rep.lines.first.text, contains('no entries'));
      expect(rep.lines.first.paise, isEmpty);
    });

    test('writes the headline, where money came from and where it went', () {
      final rep = InsightsEngine.explainRemaining(
        fig(income: r(50000), spend: r(30000), prot: r(5000), save: r(5000)),
      );
      final t = texts(rep);
      expect(t[0], 'Remaining for Dec 2026 is ₹10,000.');
      expect(rep.lines[0].tone, InsightTone.good);
      expect(
        t[1],
        'You started with ₹0 (opening balance plus last month\'s reserves) '
        'and received ₹50,000 of income.',
      );
      expect(
        t[2],
        'Spending took ₹30,000, protection ₹5,000, saving ₹5,000 and '
        'reserves ₹0.',
      );
      expect(
        t[3],
        'The biggest share went to spending: ₹30,000, 60% of the ₹50,000 '
        'available.',
      );
    });

    test('adjustments are added or subtracted in words', () {
      final plus = InsightsEngine.explainRemaining(
          fig(income: r(10000), adj: r(2000), spend: r(1000)));
      expect(texts(plus)[1], contains('plus ₹2,000 of adjustments'));
      final minus = InsightsEngine.explainRemaining(
          fig(income: r(10000), adj: -r(2000), spend: r(1000)));
      expect(texts(minus)[1], contains('less ₹2,000 of adjustments'));
    });

    test('a negative opening balance is described as below zero', () {
      final rep = InsightsEngine.explainRemaining(
          fig(opening: -r(500), income: r(10000), spend: r(1000)));
      expect(texts(rep)[1], contains('You started ₹500 below zero'));
    });

    test('a negative Remaining is called out as below zero', () {
      final rep = InsightsEngine.explainRemaining(
          fig(income: r(10000), spend: r(15000)));
      expect(rep.lines[0].text,
          'Remaining for Dec 2026 is below zero, by ₹5,000.');
      expect(rep.lines[0].tone, InsightTone.watch);
    });

    test('compares with the previous month and names the one line that moved',
        () {
      final prev = fig(label: 'Nov 2026', income: r(50000), spend: r(20000));
      final cur = fig(income: r(50000), spend: r(30000));
      final rep = InsightsEngine.explainRemaining(cur, previous: prev);
      final cmp = texts(rep).firstWhere((s) => s.startsWith('Compared with'));
      expect(
        cmp,
        'Compared with Nov 2026, Remaining is ₹10,000 lower. '
        'Mainly, spending was ₹10,000 higher.',
      );
    });

    test('names the two biggest movers, biggest first', () {
      final prev = fig(label: 'Nov 2026', income: r(40000), spend: r(20000));
      final cur = fig(income: r(30000), spend: r(25000));
      final rep = InsightsEngine.explainRemaining(cur, previous: prev);
      final cmp = texts(rep).firstWhere((s) => s.startsWith('Compared with'));
      expect(
        cmp,
        'Compared with Nov 2026, Remaining is ₹15,000 lower. '
        'Mainly, income was ₹10,000 lower and spending was ₹5,000 higher.',
      );
    });

    test('says so when Remaining is unchanged', () {
      final prev = fig(label: 'Nov 2026', income: r(1000), spend: r(500));
      final cur = fig(income: r(1000), spend: r(500));
      final rep = InsightsEngine.explainRemaining(cur, previous: prev);
      expect(texts(rep), contains('Remaining is the same as in Nov 2026.'));
    });

    test('shows no comparison without a previous month', () {
      final rep = InsightsEngine.explainRemaining(
          fig(income: r(1000), spend: r(500)));
      expect(texts(rep).any((s) => s.startsWith('Compared with')), isFalse);
    });

    test('the pieces of a comparison always add up for real months', () {
      final cases = <List<MonthFigures>>[
        [
          fig(label: 'A', opening: r(100), income: r(900), adj: r(50), spend: r(700), prot: r(100), save: r(200), res: r(30)),
          fig(opening: r(300), income: r(800), adj: -r(20), spend: r(900), prot: r(50), save: r(100), res: r(60)),
        ],
        [
          fig(label: 'A', income: r(1), spend: r(2)),
          fig(opening: -r(5), income: r(10), spend: r(1), res: r(3)),
        ],
      ];
      for (final c in cases) {
        final rep = InsightsEngine.explainRemaining(c[1], previous: c[0]);
        final hasCompare =
            texts(rep).any((s) => s.startsWith('Compared with') || s.startsWith('Remaining is the same'));
        expect(hasCompare, isTrue);
      }
    });

    test('never shows a comparison that does not add up', () {
      final prev = fig(label: 'Nov 2026', income: r(50000), spend: r(20000));
      const wrong = MonthFigures(
        label: 'Dec 2026',
        openingPaise: 0,
        incomePaise: 5000000,
        adjustmentsPaise: 0,
        spendingPaise: 3000000,
        protectionPaise: 0,
        savingPaise: 0,
        reservesPaise: 0,
        remainingPaise: 123, // does not match the figures above
      );
      final rep = InsightsEngine.explainRemaining(wrong, previous: prev);
      expect(texts(rep).any((s) => s.startsWith('Compared with')), isFalse);
    });

    test('a running month only says "already above" when that is true', () {
      final prev = fig(label: 'Nov 2026', income: r(50000), spend: r(20000));
      final higher =
          fig(income: r(50000), spend: r(25000), partial: true);
      final rep = InsightsEngine.explainRemaining(higher, previous: prev);
      final t = texts(rep);
      expect(
        t,
        contains('Spending is already ₹25,000, above the full Nov 2026 '
            'total of ₹20,000.'),
      );
      expect(t.last, contains('still running'));
      expect(t.any((s) => s.startsWith('Compared with')), isFalse);

      final lower = fig(income: r(50000), spend: r(5000), partial: true);
      final rep2 = InsightsEngine.explainRemaining(lower, previous: prev);
      expect(texts(rep2).any((s) => s.contains('already')), isFalse);
    });

    test('skips the outflow lines when a total is negative', () {
      final rep = InsightsEngine.explainRemaining(
          fig(income: r(1000), spend: -r(100)));
      expect(texts(rep).any((s) => s.startsWith('Spending took')), isFalse);
      expect(texts(rep).any((s) => s.startsWith('The biggest share')), isFalse);
    });
  });

  group('monthlySummary', () {
    final cats = {'Food': r(18000), 'Rent': r(10000), 'Fuel': r(2000)};

    test('writes the summary, shares, top categories and Remaining', () {
      final rep = InsightsEngine.monthlySummary(fig(
        income: r(50000),
        spend: r(30000),
        save: r(5000),
        cats: cats,
      ));
      final t = texts(rep);
      expect(t[0],
          'In Dec 2026 you received ₹50,000 and spent ₹30,000, and saved ₹5,000.');
      expect(t[1], 'Spending was 60% of income, and saving was 10%.');
      expect(
        t[2],
        'Biggest spending: Food ₹18,000 (60%), Rent ₹10,000 (33%), '
        'Fuel ₹2,000 (6%).',
      );
      expect(t[3], 'Remaining is ₹15,000.');
    });

    test('uses present tense for a running month', () {
      final rep = InsightsEngine.monthlySummary(fig(
        income: r(50000),
        spend: r(30000),
        cats: cats,
        partial: true,
      ));
      final t = texts(rep);
      expect(t[0], startsWith('So far in Dec 2026'));
      expect(t[1], 'Spending is 60% of income.');
      expect(t.last, contains('still running'));
    });

    test('flags spending above income', () {
      final rep = InsightsEngine.monthlySummary(
          fig(income: r(10000), spend: r(12000)));
      expect(rep.lines[1].tone, InsightTone.watch);
      expect(rep.lines[1].text, 'Spending was 120% of income.');
    });

    test('does not compare spending with income when there is no income', () {
      final rep = InsightsEngine.monthlySummary(fig(spend: r(500)));
      expect(texts(rep)[1], contains('No income has been entered yet'));
    });

    test('compares with the previous month and leaves out unchanged lines',
        () {
      final prev = fig(label: 'Nov 2026', income: r(50000), spend: r(20000));
      final cur = fig(income: r(50000), spend: r(30000));
      final rep = InsightsEngine.monthlySummary(cur, previous: prev);
      expect(
        texts(rep),
        contains('Compared with Nov 2026, spending was ₹10,000 higher.'),
      );
    });

    test('skips the written summary when a total is negative', () {
      final rep = InsightsEngine.monthlySummary(
          fig(income: r(1000), spend: -r(50)));
      expect(rep.lines.length, 1);
      expect(rep.lines.first.text, contains('negative'));
    });

    test('an empty month says so', () {
      final rep = InsightsEngine.monthlySummary(fig());
      expect(rep.lines.single.text, 'There are no entries for Dec 2026 yet.');
    });
  });

  group('unusualSpending', () {
    MonthFigures hist(String label, Map<String, int> cats) => fig(
          label: label,
          income: r(50000),
          spend: cats.values.fold(0, (s, v) => s + v),
          cats: cats,
        );

    test('waits for two earlier months', () {
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(1000), spend: r(500), cats: {'Food': r(500)}),
        [hist('Nov 2026', {'Food': r(500)})],
      );
      expect(rep.lines.single.text, contains('two earlier months'));
    });

    test('flags a category well above its usual amount', () {
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(50000), spend: r(20000), cats: {'Food': r(20000)}),
        [
          hist('Nov 2026', {'Food': r(10000)}),
          hist('Oct 2026', {'Food': r(10000)}),
        ],
      );
      expect(
        rep.lines.single.text,
        'Food is ₹20,000 this month, 100% above your usual ₹10,000 '
        '(average of 2 earlier months).',
      );
      expect(rep.lines.single.tone, InsightTone.watch);
    });

    test('says "so far" for a running month', () {
      final rep = InsightsEngine.unusualSpending(
        fig(
            income: r(50000),
            spend: r(20000),
            cats: {'Food': r(20000)},
            partial: true),
        [
          hist('Nov 2026', {'Food': r(10000)}),
          hist('Oct 2026', {'Food': r(10000)}),
        ],
      );
      expect(rep.lines.single.text, contains('₹20,000 so far'));
    });

    test('does not flag a small rise', () {
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(50000), spend: r(12000), cats: {'Food': r(12000)}),
        [
          hist('Nov 2026', {'Food': r(10000)}),
          hist('Oct 2026', {'Food': r(10000)}),
        ],
      );
      expect(rep.lines.single.text,
          'Nothing looks unusual compared with your recent months.');
    });

    test('does not flag tiny amounts', () {
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(50000), spend: r(300), cats: {'Tea': r(300)}),
        [
          hist('Nov 2026', {'Tea': r(100)}),
          hist('Oct 2026', {'Tea': r(100)}),
        ],
      );
      expect(rep.lines.single.tone, InsightTone.good);
    });

    test('does not flag a rise under the minimum increase', () {
      // 900 is 1.5 times 600 but only 300 higher.
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(50000), spend: r(900), cats: {'Snacks': r(900)}),
        [
          hist('Nov 2026', {'Snacks': r(600)}),
          hist('Oct 2026', {'Snacks': r(600)}),
        ],
      );
      expect(rep.lines.single.tone, InsightTone.good);
    });

    test('ignores a category that appeared in only one earlier month', () {
      final rep = InsightsEngine.unusualSpending(
        fig(income: r(50000), spend: r(20000), cats: {'Travel': r(20000)}),
        [
          hist('Nov 2026', {'Travel': r(5000)}),
          hist('Oct 2026', {'Food': r(5000)}),
        ],
      );
      expect(rep.lines.single.tone, InsightTone.good);
    });

    test('shows at most five, biggest increase first', () {
      final names = ['A', 'B', 'C', 'D', 'E', 'F', 'G'];
      final histCats = {for (final n in names) n: r(10000)};
      // A rises by 10,000 ... G rises by 16,000.
      final curCats = {
        for (var i = 0; i < names.length; i++) names[i]: r(20000 + i * 1000),
      };
      final rep = InsightsEngine.unusualSpending(
        fig(
            income: r(500000),
            spend: curCats.values.fold(0, (s, v) => s + v),
            cats: curCats),
        [hist('Nov 2026', histCats), hist('Oct 2026', histCats)],
      );
      expect(rep.lines.length, 5);
      expect(rep.lines.first.text, startsWith('G is'));
      expect(rep.lines.last.text, startsWith('C is'));
    });
  });

  group('duplicateCharges', () {
    EntryLite e(String cat, int rupees, int day) => EntryLite(
        categoryName: cat, amountPaise: r(rupees), date: DateTime(2026, 12, day));

    test('finds the same amount twice in one category on one day', () {
      final rep = InsightsEngine.duplicateCharges(
          [e('Food', 250, 5), e('Food', 250, 5), e('Food', 400, 5)]);
      expect(
        rep.lines.single.text,
        'Food: 2 entries of ₹250 on 5 Dec. Check whether all of them are '
        'intended.',
      );
    });

    test('counts three the same', () {
      final rep = InsightsEngine.duplicateCharges(
          [e('Fuel', 500, 9), e('Fuel', 500, 9), e('Fuel', 500, 9)]);
      expect(rep.lines.single.text, contains('3 entries of ₹500 on 9 Dec'));
    });

    test('ignores different days, categories and small amounts', () {
      final rep = InsightsEngine.duplicateCharges([
        e('Food', 250, 5),
        e('Food', 250, 6),
        e('Fuel', 250, 5),
        e('Tea', 50, 5),
        e('Tea', 50, 5),
      ]);
      expect(rep.lines.single.text, 'No repeated same-day entries were found.');
    });

    test('shows at most five', () {
      final list = <EntryLite>[];
      for (var d = 1; d <= 7; d++) {
        list.add(e('Food', 200, d));
        list.add(e('Food', 200, d));
      }
      expect(InsightsEngine.duplicateCharges(list).lines.length, 5);
    });
  });

  group('NumberGuard', () {
    test('reads rupee amounts as exact paise', () {
      expect(NumberGuard.moneyIn('Pay ₹1,55,419 now'), [15541900]);
      expect(NumberGuard.moneyIn('₹1,234.5'), [123450]);
      expect(NumberGuard.moneyIn('₹1,234.56'), [123456]);
      expect(NumberGuard.moneyIn('₹0'), [0]);
      expect(NumberGuard.moneyIn('-₹500 and ₹20'), [50000, 2000]);
      expect(NumberGuard.moneyIn('no amounts here'), isEmpty);
    });

    test('reads percentages', () {
      expect(NumberGuard.percentsIn('60% and 5 %'), [60, 5]);
      expect(NumberGuard.percentsIn('none'), isEmpty);
    });

    test('accepts text whose numbers are all allowed', () {
      expect(
        NumberGuard.isSafe('Spent ₹500, that is 10%',
            allowedPaise: {50000}, allowedPercents: {10}),
        isTrue,
      );
    });

    test('rejects a changed amount or percentage', () {
      expect(
        NumberGuard.isSafe('Spent ₹501',
            allowedPaise: {50000}, allowedPercents: {}),
        isFalse,
      );
      expect(
        NumberGuard.isSafe('That is 11%',
            allowedPaise: {}, allowedPercents: {10}),
        isFalse,
      );
      expect(
        NumberGuard.unmatched('₹9 and 4%',
            allowedPaise: {900}, allowedPercents: {}),
        ['percent:4'],
      );
    });
  });

  group('every sentence passes its own number check', () {
    test('across all reports and several months', () {
      final prev = fig(
        label: 'Nov 2026',
        opening: r(1000),
        income: r(60000),
        adj: r(500),
        spend: r(20000),
        prot: r(3000),
        save: r(6000),
        res: r(1000),
        cats: {'Food': r(10000), 'Rent': r(10000)},
      );
      final older = fig(
        label: 'Oct 2026',
        income: r(55000),
        spend: r(21000),
        cats: {'Food': r(10500), 'Rent': r(10500)},
      );
      final cur = fig(
        opening: r(2000),
        income: r(58000),
        adj: -r(300),
        spend: r(35000),
        prot: r(2500),
        save: r(4000),
        res: r(1500),
        cats: {'Food': r(24000), 'Rent': r(10000), 'Fuel': r(1000)},
      );
      final entries = [
        EntryLite(categoryName: 'Food', amountPaise: r(240), date: DateTime(2026, 12, 3)),
        EntryLite(categoryName: 'Food', amountPaise: r(240), date: DateTime(2026, 12, 3)),
      ];

      final reports = [
        InsightsEngine.explainRemaining(cur, previous: prev),
        InsightsEngine.monthlySummary(cur, previous: prev),
        InsightsEngine.unusualSpending(cur, [prev, older]),
        InsightsEngine.duplicateCharges(entries),
      ];
      for (final rep in reports) {
        for (final l in rep.lines) {
          expect(
            NumberGuard.unmatched(
              l.text,
              allowedPaise: l.paise.toSet(),
              allowedPercents: l.percents.toSet(),
            ),
            isEmpty,
            reason: l.text,
          );
        }
      }
    });
  });
}
