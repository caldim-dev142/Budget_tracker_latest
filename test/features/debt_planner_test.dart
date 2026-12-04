// Debt payoff planner (Tier 2 #9).
// Run: flutter test test/features/debt_planner_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/debt/debt_inputs.dart';
import 'package:budget_tracker/features/debt/debt_planner.dart';
import 'package:budget_tracker/features/debt/loans_repo.dart';
import 'package:budget_tracker/features/networth/balance_sheet.dart';

Debt d(String id, int balance, int bps, int min) =>
    Debt(id: id, name: id, kind: DebtKind.loan, balancePaise: balance, annualRateBps: bps, minPaymentPaise: min);

void main() {
  group('maths (pure, integer paise)', () {
    test('monthly interest rounds half up', () {
      // ₹1,00,000 at 12% a year = ₹1,000 a month.
      expect(monthlyInterestPaise(10000000, 1200), 100000);
      // 1 paisa balance at 42%: 0.035 paise -> 0
      expect(monthlyInterestPaise(1, 4200), 0);
      expect(monthlyInterestPaise(0, 4200), 0);
      expect(monthlyInterestPaise(10000, 0), 0);
    });

    test('zero-interest debt pays off in ceil(balance / payment) months', () {
      final p = simulatePayoff([d('a', 100000, 0, 30000)], 30000, PayoffStrategy.avalanche);
      expect(p.ok, isTrue);
      expect(p.months, 4);
      expect(p.totalInterestPaise, 0);
      expect(p.totalPaidPaise, 100000);
    });

    test('total paid = balances + interest (no money lost or created)', () {
      final debts = [d('card', 5000000, 4200, 250000), d('car', 30000000, 950, 800000)];
      final p = simulatePayoff(debts, 1500000, PayoffStrategy.avalanche);
      expect(p.ok, isTrue);
      expect(p.totalPaidPaise, 35000000 + p.totalInterestPaise);
      expect(p.payoffs, hasLength(2));
    });

    test('avalanche never pays more interest than snowball', () {
      final debts = [
        d('small-low', 1000000, 1000, 50000),
        d('big-high', 5000000, 3600, 150000),
        d('mid', 2500000, 1800, 80000),
      ];
      final av = simulatePayoff(debts, 600000, PayoffStrategy.avalanche);
      final sn = simulatePayoff(debts, 600000, PayoffStrategy.snowball);
      expect(av.totalInterestPaise <= sn.totalInterestPaise, isTrue);
      // Snowball clears the smallest balance first.
      expect(sn.payoffs.first.debt.id, 'small-low');
    });

    test('paying more than minimums finishes sooner with less interest', () {
      final debts = [d('card', 5000000, 4200, 250000)];
      final min = simulatePayoff(debts, sumMinimums(debts), PayoffStrategy.avalanche);
      final more = simulatePayoff(debts, 500000, PayoffStrategy.avalanche);
      expect(more.months < min.months, isTrue);
      expect(more.totalInterestPaise < min.totalInterestPaise, isTrue);
    });

    test('budget below minimums is refused', () {
      final p = simulatePayoff([d('a', 100000, 1200, 5000), d('b', 100000, 1200, 5000)], 9999, PayoffStrategy.snowball);
      expect(p.problem, PlanProblem.budgetBelowMinimums);
      expect(p.minimumsPaise, 10000);
    });

    test('payment not covering interest -> neverPaysOff, flagged as not shrinking', () {
      final debt = d('a', 10000000, 3600, 300000); // interest ₹3,000 = payment
      expect(simulatePayoff([debt], 300000, PayoffStrategy.avalanche).problem, PlanProblem.neverPaysOff);
      expect(debtsNotShrinking([debt]).single.id, 'a');
    });

    test('no debts', () {
      expect(simulatePayoff([d('a', 0, 1000, 100)], 100, PayoffStrategy.avalanche).problem, PlanProblem.noDebts);
    });

    test('percent parsing is exact', () {
      expect(parsePercentToBps('42'), 4200);
      expect(parsePercentToBps('3.5'), 350);
      expect(parsePercentToBps('9.75 %'), 975);
      expect(parsePercentToBps('9.755'), isNull);
      expect(parsePercentToBps('abc'), isNull);
      expect(formatBps(975), '9.75');
      expect(formatBps(950), '9.5');
      expect(formatBps(4200), '42');
    });
  });

  group('inputs use the same card outstanding as the Dashboard', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(DatabaseConnection(NativeDatabase.memory())));
    tearDown(() => db.close());

    test('cards need rate + minimum; loans are included; deleted loans are not', () async {
      await db.into(db.creditCardsTable).insert(CreditCardsTableCompanion.insert(
          id: 'c1', householdId: 'hh', name: 'HDFC', previousOutstandingPaise: const Value(100000)));
      await db.into(db.creditCardsTable).insert(CreditCardsTableCompanion.insert(
          id: 'c2', householdId: 'hh', name: 'Axis', previousOutstandingPaise: const Value(50000)));
      await db.into(db.cardTransactionsTable).insert(CardTransactionsTableCompanion.insert(
          id: 't1', cardId: 'c1', txnDate: DateTime(2026, 12, 1), description: 'Shop', amountPaise: 25000));
      await saveCardPlannerFields(db, cardId: 'c1', annualRateBps: 4200, minPaymentPaise: 5000);
      final loanId = await saveLoan(db,
          householdId: 'hh', name: 'Car', loanType: 'vehicle', outstandingPaise: 500000, annualRateBps: 950, emiPaise: 20000);
      await saveLoan(db,
          householdId: 'hh', name: 'Old', loanType: 'other', outstandingPaise: 1000, annualRateBps: 100, emiPaise: 100)
          .then((id) => deleteLoan(db, id));

      final inputs = await loadDebtInputs(db, 'hh');
      final sheet = await loadBalanceSheet(db, 'hh');
      final c1 = inputs.cards.firstWhere((c) => c.card.id == 'c1');
      expect(c1.outstandingPaise, sheet.cards.firstWhere((i) => i.id == 'c1').amountPaise);
      expect(c1.outstandingPaise, 125000);
      expect(inputs.cardsNeedingDetails.map((c) => c.card.id), ['c2']);
      expect(inputs.debts.map((x) => x.id).toSet(), {'card:c1', 'loan:$loanId'});
    });

    test('loan validation', () async {
      await expectLater(
        saveLoan(db, householdId: 'hh', name: ' ', loanType: 'home', outstandingPaise: 1, annualRateBps: 1, emiPaise: 1),
        throwsA(isA<LoanValidationException>()),
      );
      await expectLater(
        saveLoan(db, householdId: 'hh', name: 'X', loanType: 'home', outstandingPaise: 1, annualRateBps: 20001, emiPaise: 1),
        throwsA(isA<LoanValidationException>()),
      );
    });

    test('loan pull merge is last-write-wins', () async {
      final id = await saveLoan(db,
          householdId: 'hh', name: 'Car', loanType: 'vehicle', outstandingPaise: 500000, annualRateBps: 950, emiPaise: 20000,
          now: DateTime.utc(2026, 12, 4, 10));
      await mergePulledLoans(db, 'hh', [
        {'id': id, 'name': 'Car', 'outstandingPaise': 1, 'annualRateBps': 950, 'emiPaise': 20000, 'updatedAt': '2026-12-04T09:00:00.000Z'},
      ]);
      var row = await (db.select(db.loansTable)..where((l) => l.id.equals(id))).getSingle();
      expect(row.outstandingPaise, 500000);
      await mergePulledLoans(db, 'hh', [
        {'id': id, 'name': 'Car', 'outstandingPaise': 450000, 'annualRateBps': 950, 'emiPaise': 20000, 'updatedAt': '2026-12-04T11:00:00.000Z'},
      ]);
      row = await (db.select(db.loansTable)..where((l) => l.id.equals(id))).getSingle();
      expect(row.outstandingPaise, 450000);
    });
  });
}
