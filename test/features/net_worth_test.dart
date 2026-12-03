// Net Worth (Tier 1 Feature 6).
// Run: flutter test test/features/net_worth_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/core/utils/month.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/dashboard/providers/dashboard_providers.dart';
import 'package:budget_tracker/features/networth/balance_sheet.dart';

const hh = 'hh-1';

Future<void> _seed(AppDatabase db) async {
  await db.into(db.accountsTable).insert(AccountsTableCompanion.insert(
      id: 'a1', householdId: hh, name: 'HDFC', type: 'bank', currentBalancePaise: const Value(5000000)));
  await db.into(db.accountsTable).insert(AccountsTableCompanion.insert(
      id: 'a2', householdId: hh, name: 'Cash', type: 'cash', currentBalancePaise: const Value(250000)));
  await db.into(db.accountsTable).insert(AccountsTableCompanion.insert(
      id: 'a3', householdId: hh, name: 'Closed', type: 'bank', currentBalancePaise: const Value(999900), isActive: const Value(false)));

  await db.into(db.creditCardsTable).insert(CreditCardsTableCompanion.insert(
      id: 'c1', householdId: hh, name: 'ICICI', previousOutstandingPaise: const Value(1000000)));
  await db.into(db.cardTransactionsTable).insert(CardTransactionsTableCompanion.insert(
      id: 't1', cardId: 'c1', txnDate: DateTime(2026, 10, 2), description: 'Spend', amountPaise: 300000));
  await db.into(db.cardTransactionsTable).insert(CardTransactionsTableCompanion.insert(
      id: 't2', cardId: 'c1', txnDate: DateTime(2026, 10, 5), description: 'Payment', amountPaise: -800000));

  await db.into(db.receivablesTable).insert(ReceivablesTableCompanion.insert(
      id: 'r1', householdId: hh, personName: 'Ravi', amountPaise: 200000));
  await db.into(db.receivablesTable).insert(ReceivablesTableCompanion.insert(
      id: 'r2', householdId: hh, personName: 'Paid back', amountPaise: 700000, status: const Value('returned')));

  await db.into(db.plannedBillsTable).insert(PlannedBillsTableCompanion.insert(
      id: 'b1', householdId: hh, name: 'Insurance', amountPaise: 1200000));
  await db.into(db.plannedBillsTable).insert(PlannedBillsTableCompanion.insert(
      id: 'b2', householdId: hh, name: 'Paid bill', amountPaise: 50000, isPaid: const Value(true)));
}

void main() {
  test('net worth = (accounts + receivables) − (card outstanding + bills); inactive/settled excluded', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
    addTearDown(db.close);
    await _seed(db);

    final sheet = await loadBalanceSheet(db, hh);
    expect(sheet.accountsPaise, 5250000);
    expect(sheet.receivablesPaise, 200000);
    expect(sheet.cardsPaise, 500000); // 10,000 + 3,000 − 8,000
    expect(sheet.payablesPaise, 1200000);
    expect(sheet.assetsPaise, 5450000);
    expect(sheet.liabilitiesPaise, 1700000);
    expect(sheet.netWorthPaise, 3750000);
    expect(sheet.accounts.map((a) => a.id), isNot(contains('a3')));
  });

  test('figures are identical to the Dashboard (no second calculation)', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
    addTearDown(db.close);
    await _seed(db);
    final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);

    final vm = await container.read(dashboardProvider((YearMonth.now(), hh)).future);
    final sheet = await loadBalanceSheet(db, hh);
    expect(sheet.accountsPaise, vm.totalAvailable.paise);
    expect(sheet.cardsPaise, vm.ccOutstanding.paise);
    expect(sheet.receivablesPaise, vm.returnAwaited.paise);
    expect(sheet.payablesPaise, vm.toBePaid.paise);
  });
}
