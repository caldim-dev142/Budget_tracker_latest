import 'package:budget_tracker/features/cashflow/cash_flow_engine.dart';
import 'package:budget_tracker/features/insights/insights_cross_engine.dart';
import 'package:budget_tracker/features/insights/insights_models.dart';
import 'package:budget_tracker/features/insights/line_builder.dart';
import 'package:budget_tracker/features/insights/number_guard.dart';
import 'package:flutter_test/flutter_test.dart';

int r(int rupees) => rupees * 100;

List<String> texts(InsightReport rep) => [for (final l in rep.lines) l.text];

void expectAllVerified(InsightReport rep) {
  for (final l in rep.lines) {
    expect(
      NumberGuard.unmatched(
        l.text,
        allowedPaise: l.paise.toSet(),
        allowedPercents: l.percents.toSet(),
        allowedRatesBps: l.ratesBps.toSet(),
      ),
      isEmpty,
      reason: l.text,
    );
  }
}

CashEvent ev(DateTime d, int paise, [CashEventKind k = CashEventKind.bill]) =>
    CashEvent(date: d, title: 'x', amountPaise: paise, kind: k);

ForecastFigures fc({
  int start = 0,
  List<CashEvent> events = const [],
  int avg = 0,
  bool emi = false,
  List<String> noDue = const [],
}) =>
    forecastFiguresFrom(
      startBalancePaise: start,
      today: DateTime(2026, 12, 9),
      events: events,
      avgDailySpendPaise: avg,
      loanEmiAssumed: emi,
      cardsWithoutDueDay: noDue,
    );

void main() {
  group('LineBuilder.rate', () {
    test('writes whole percentages as whole numbers and records them', () {
      final b = LineBuilder();
      expect(b.rate(4200), '42%');
      final line = b.build('x', InsightTone.info);
      expect(line.percents, [42]);
      expect(line.ratesBps, isEmpty);
    });

    test('keeps up to two decimals and records basis points', () {
      final b = LineBuilder();
      expect(b.rate(4250), '42.5%');
      expect(b.rate(975), '9.75%');
      expect(b.rate(905), '9.05%');
      expect(b.rate(1050), '10.5%');
      expect(b.build('x', InsightTone.info).ratesBps, [4250, 975, 905, 1050]);
    });
  });

  group('NumberGuard decimals', () {
    test('reads decimal percentages as basis points, not as whole ones', () {
      expect(NumberGuard.ratesIn('10.5% and 9.75% and 60%'), [1050, 975]);
      expect(NumberGuard.percentsIn('10.5% and 9.75% and 60%'), [60]);
    });

    test('checks decimal percentages against the allowed set', () {
      expect(
        NumberGuard.isSafe('Rate is 42.5%',
            allowedPaise: {}, allowedRatesBps: {4250}),
        isTrue,
      );
      expect(
        NumberGuard.isSafe('Rate is 42.5%',
            allowedPaise: {}, allowedRatesBps: {4200}),
        isFalse,
      );
    });
  });

  group('cash-flow outlook', () {
    test('warns on the first day the balance goes below zero', () {
      final f = fc(start: r(10000), events: [ev(DateTime(2026, 12, 12), -r(20000))]);
      final rep = CrossInsights.cashFlow(f);
      expect(
        rep.lines.first.text,
        'Your balance is projected to go below zero on 12 Dec, and to reach '
        '₹10,000 below zero on 12 Dec.',
      );
      expect(rep.lines.first.tone, InsightTone.watch);
    });

    test('everyday spending can cause a low day', () {
      // 1,000 start, 400 a day from tomorrow: below zero on day 3 (12 Dec).
      final f = fc(start: r(1000), avg: r(400));
      final rep = CrossInsights.cashFlow(f);
      expect(
        rep.lines.first.text,
        'Your balance is projected to go below zero on 12 Dec, and to reach '
        '₹11,000 below zero on 8 Jan.',
      );
    });

    test('says so when no low-balance day is projected', () {
      final f = fc(start: r(50000), events: [ev(DateTime(2026, 12, 10), -r(1000))]);
      final rep = CrossInsights.cashFlow(f);
      expect(
        rep.lines.first.text,
        'No low-balance day is projected in the next 30 days. The lowest '
        'projected balance is ₹49,000 on 10 Dec.',
      );
      expect(rep.lines.first.tone, InsightTone.good);
    });

    test('summarises the next 7 days and ignores later events', () {
      final f = fc(start: r(50000), events: [
        ev(DateTime(2026, 12, 10), -r(500)),
        ev(DateTime(2026, 12, 15), -r(300), CashEventKind.cardDue),
        ev(DateTime(2026, 12, 11), r(20000), CashEventKind.income),
        ev(DateTime(2026, 12, 30), -r(999)),
      ]);
      expect(f.nextWeekOutPaise, r(800));
      expect(f.nextWeekOutCount, 2);
      expect(f.nextWeekInPaise, r(20000));
      final rep = CrossInsights.cashFlow(f);
      expect(
        texts(rep),
        contains('In the next 7 days: ₹800 going out across 2 payments and '
            '₹20,000 coming in.'),
      );
    });

    test('uses the singular for one payment and leaves out an empty week', () {
      final one = fc(start: r(50000), events: [ev(DateTime(2026, 12, 10), -r(500))]);
      expect(texts(CrossInsights.cashFlow(one)),
          contains('In the next 7 days: ₹500 going out across 1 payment.'));
      final none = fc(start: r(50000));
      expect(
          texts(CrossInsights.cashFlow(none)).any((s) => s.startsWith('In the next 7 days')),
          isFalse);
    });

    test('states what the estimate assumes', () {
      final f = fc(start: r(100000), avg: r(400), emi: true);
      expect(
        texts(CrossInsights.cashFlow(f)),
        contains('This is an estimate. It assumes about ₹400 a day of '
            'everyday spending and loan EMIs falling on the 5th of each month.'),
      );
      final none = fc(start: r(100000));
      expect(
          texts(CrossInsights.cashFlow(none)).any((s) => s.startsWith('This is an estimate')),
          isFalse);
    });

    test('lists cards that are missing from the forecast', () {
      final one = CrossInsights.cashFlow(fc(start: r(1000), noDue: ['HDFC']));
      expect(
        texts(one),
        contains('1 card owes money but has no due day set, so its bill is '
            'missing from the forecast: HDFC.'),
      );
      final two = CrossInsights.cashFlow(fc(start: r(1000), noDue: ['A', 'B']));
      expect(
        texts(two),
        contains('2 cards owe money but have no due day set, so their bills '
            'are missing from the forecast: A, B.'),
      );
    });

    test('every sentence passes the number check', () {
      expectAllVerified(CrossInsights.cashFlow(fc(
        start: r(1000),
        avg: r(400),
        emi: true,
        noDue: ['A'],
        events: [ev(DateTime(2026, 12, 10), -r(500)), ev(DateTime(2026, 12, 11), r(300))],
      )));
    });
  });

  group('debts', () {
    const cardA = DebtFigure(
      name: 'Card A',
      balancePaise: 5000000,
      annualRateBps: 4200,
      minPaymentPaise: 250000,
    );
    const loan = DebtFigure(
      name: 'Loan',
      balancePaise: 20000000,
      annualRateBps: 1050,
      minPaymentPaise: 1000000,
    );

    test('nothing to report', () {
      final rep = CrossInsights.debts(const []);
      expect(rep.lines.single.text, 'No card or loan balances are being tracked.');
    });

    test('totals, monthly interest, highest rate and minimums', () {
      final rep = CrossInsights.debts(const [cardA, loan]);
      expect(texts(rep), [
        'You owe ₹2,50,000 across 2 cards and loans.',
        'That costs about ₹3,500 a month in interest.',
        'The highest rate is Card A: 42% a year on ₹50,000.',
        'Minimum payments add up to ₹12,500 a month.',
      ]);
      expectAllVerified(rep);
    });

    test('keeps decimals in the rate', () {
      final rep = CrossInsights.debts(const [loan]);
      expect(texts(rep), contains('The highest rate is Loan: 10.5% a year on ₹2,00,000.'));
      expect(texts(rep).first, 'You owe ₹2,00,000 across 1 card or loan.');
      expectAllVerified(rep);
    });

    test('with equal rates the larger balance is named first', () {
      const a = DebtFigure(name: 'Small', balancePaise: 100000, annualRateBps: 2400, minPaymentPaise: 0);
      const b = DebtFigure(name: 'Big', balancePaise: 900000, annualRateBps: 2400, minPaymentPaise: 0);
      final rep = CrossInsights.debts(const [a, b]);
      expect(texts(rep), contains('The highest rate is Big: 24% a year on ₹9,000.'));
    });

    test('skips interest and rate lines for interest-free debts', () {
      const free = DebtFigure(name: 'Friend', balancePaise: 500000, annualRateBps: 0, minPaymentPaise: 0);
      final rep = CrossInsights.debts(const [free]);
      expect(texts(rep), ['You owe ₹5,000 across 1 card or loan.']);
    });

    test('ignores debts with no balance', () {
      const paid = DebtFigure(name: 'Paid', balancePaise: 0, annualRateBps: 4200, minPaymentPaise: 0);
      expect(CrossInsights.debts(const [paid]).lines.single.text,
          'No card or loan balances are being tracked.');
    });

    test('lists cards that need an interest rate', () {
      final only = CrossInsights.debts(const [], cardsMissingDetails: ['Axis']);
      expect(
        only.lines.single.text,
        '1 card owes money but has no interest rate or minimum payment, so '
        'it is left out of the debt plan: Axis.',
      );
      final two = CrossInsights.debts(const [cardA],
          cardsMissingDetails: ['Axis', 'ICICI']);
      expect(
        texts(two).last,
        '2 cards owe money but have no interest rate or minimum payment, so '
        'they are left out of the debt plan: Axis, ICICI.',
      );
    });
  });

  group('saving goals', () {
    final now = DateTime(2026, 12, 9);

    GoalFigure goal(
      String name, {
      int? target,
      int saved = 0,
      int monthly = 0,
      DateTime? date,
    }) =>
        GoalFigure(
          name: name,
          targetPaise: target,
          savedPaise: saved,
          monthlyBudgetPaise: monthly,
          targetDate: date,
        );

    test('no goal with a target', () {
      final rep = CrossInsights.goals([goal('Idea')], now: now);
      expect(rep.lines.single.text, 'No saving goal has a target amount yet.');
    });

    test('behind: says what is needed each month', () {
      final rep = CrossInsights.goals([
        goal('Trip',
            target: r(120000),
            saved: r(20000),
            monthly: r(5000),
            date: DateTime(2027, 12, 15)),
      ], now: now);
      expect(
        rep.lines.single.text,
        'Trip needs ₹7,693 a month to save the remaining ₹1,00,000 by '
        'Dec 2027, but the monthly budget is ₹5,000.',
      );
      expect(rep.lines.single.tone, InsightTone.watch);
    });

    test('on track', () {
      final rep = CrossInsights.goals([
        goal('Trip',
            target: r(120000),
            saved: r(20000),
            monthly: r(10000),
            date: DateTime(2027, 12, 15)),
      ], now: now);
      expect(
        rep.lines.single.text,
        'Trip is on track: ₹1,00,000 to go by Dec 2027, which needs ₹7,693 a '
        'month.',
      );
      expect(rep.lines.single.tone, InsightTone.good);
    });

    test('reached', () {
      final rep = CrossInsights.goals(
          [goal('Car', target: r(50000), saved: r(60000))], now: now);
      expect(rep.lines.single.text, 'Car: target reached, ₹50,000 saved.');
    });

    test('overdue', () {
      final rep = CrossInsights.goals([
        goal('Old', target: r(10000), saved: r(4000), date: DateTime(2026, 10, 1)),
      ], now: now);
      expect(rep.lines.single.text,
          'Old: the target date (Oct 2026) has passed with ₹6,000 still to save.');
    });

    test('no date: shows when it finishes at the current budget', () {
      final rep = CrossInsights.goals(
          [goal('Fund', target: r(12000), monthly: r(3000))], now: now);
      expect(rep.lines.single.text,
          'Fund: ₹12,000 to go. At ₹3,000 a month it finishes in Mar 2027.');
    });

    test('no date and no budget', () {
      final rep = CrossInsights.goals([goal('Fund', target: r(12000))], now: now);
      expect(rep.lines.single.text,
          'Fund: ₹12,000 to go, and no monthly budget is set.');
    });

    test('goals that need attention come first, finished ones last', () {
      final rep = CrossInsights.goals([
        goal('Done', target: r(1000), saved: r(1000)),
        goal('Zed', target: r(12000), monthly: r(3000)),
        goal('Late',
            target: r(120000),
            saved: r(20000),
            monthly: r(100),
            date: DateTime(2027, 12, 15)),
        goal('Fine',
            target: r(120000),
            saved: r(20000),
            monthly: r(10000),
            date: DateTime(2027, 12, 15)),
      ], now: now);
      final t = texts(rep);
      expect(t[0], startsWith('Late needs'));
      expect(t[1], startsWith('Zed:'));
      expect(t[2], startsWith('Fine is on track'));
      expect(t[3], startsWith('Done:'));
    });

    test('shows at most six goals', () {
      final many = [
        for (var i = 0; i < 8; i++)
          goal('G$i', target: r(1000), saved: r(1000)),
      ];
      expect(CrossInsights.goals(many, now: now).lines.length, 6);
    });

    test('every sentence passes the number check', () {
      expectAllVerified(CrossInsights.goals([
        goal('Trip',
            target: r(120000),
            saved: r(20000),
            monthly: r(5000),
            date: DateTime(2027, 12, 15)),
        goal('Car', target: r(50000), saved: r(60000)),
        goal('Old', target: r(10000), saved: r(4000), date: DateTime(2026, 10, 1)),
        goal('Fund', target: r(12000), monthly: r(3000)),
      ], now: now));
    });
  });
}
