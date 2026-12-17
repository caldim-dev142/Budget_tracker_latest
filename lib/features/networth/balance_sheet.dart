import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import '../../core/utils/money.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';

class BalanceSheetItem {
  const BalanceSheetItem({required this.id, required this.name, required this.amountPaise, this.detail});
  final String id;
  final String name;
  final int amountPaise;
  final String? detail;
}

/// Read-only balance sheet built from the SAME figures the Dashboard shows
/// (dashboard_providers.dart): active account balances, active card
/// outstanding (previous outstanding + card transactions), open receivables
/// and unpaid planned bills. No new balance calculation is introduced; a test
/// asserts these totals equal the Dashboard's.
class BalanceSheet {
  const BalanceSheet({
    required this.accounts,
    required this.receivables,
    required this.cards,
    required this.payables,
    this.loans = const [],
  });

  final List<BalanceSheetItem> accounts;
  final List<BalanceSheetItem> receivables;
  final List<BalanceSheetItem> cards;
  final List<BalanceSheetItem> payables;

  /// Active loans: principal still owed.
  final List<BalanceSheetItem> loans;

  static int _sum(List<BalanceSheetItem> l) => l.fold<int>(0, (s, i) => s + i.amountPaise);

  /// = Dashboard "Total available".
  int get accountsPaise => _sum(accounts);

  /// = Dashboard "Return awaited".
  int get receivablesPaise => _sum(receivables);

  /// = Dashboard "CC outstanding".
  int get cardsPaise => _sum(cards);

  /// = Dashboard "To be paid".
  int get payablesPaise => _sum(payables);

  /// Principal still owed on active loans (not shown on the Dashboard).
  int get loansPaise => _sum(loans);

  int get assetsPaise => accountsPaise + receivablesPaise;
  int get liabilitiesPaise => cardsPaise + payablesPaise + loansPaise;
  int get netWorthPaise => assetsPaise - liabilitiesPaise;
}

Future<BalanceSheet> loadBalanceSheet(AppDatabase db, String householdId) async {
  final accounts = await db.accountDao.watchActiveAccounts(householdId: householdId).first;
  final cards = await db.cardDao.watchActiveCards(householdId: householdId).first;

  final cardItems = <BalanceSheetItem>[];
  for (final card in cards) {
    final txns = await (db.select(db.cardTransactionsTable)..where((t) => t.cardId.equals(card.id))).get();
    final delta = txns.fold<int>(0, (s, t) => s + t.amountPaise);
    cardItems.add(BalanceSheetItem(id: card.id, name: card.name, amountPaise: card.previousOutstandingPaise + delta));
  }

  final receivables = await (db.select(db.receivablesTable)..where((r) => r.householdId.equals(householdId))).get();
  final bills = await (db.select(db.plannedBillsTable)..where((b) => b.householdId.equals(householdId))).get();

  final loans = await (db.select(db.loansTable)
        ..where((l) =>
            l.householdId.equals(householdId) &
            l.isActive.equals(true) &
            l.deletedAt.isNull()))
      .get();

  String? due(DateTime? d) {
    if (d == null) return null;
    final l = d.toLocal();
    return 'Due ${l.day}/${l.month}/${l.year}';
  }

  return BalanceSheet(
    accounts: [
      for (final a in accounts)
        BalanceSheetItem(id: a.id, name: a.name, amountPaise: a.currentBalancePaise, detail: a.type == 'cash' ? 'Cash' : 'Bank'),
    ],
    cards: cardItems,
    receivables: [
      for (final r in receivables)
        if (r.status == 'open')
          BalanceSheetItem(id: r.id, name: r.personName, amountPaise: r.amountPaise, detail: due(r.dueDate)),
    ],
    loans: [
      for (final l in loans)
        if (l.outstandingPaise > 0)
          BalanceSheetItem(id: l.id, name: l.name, amountPaise: l.outstandingPaise, detail: 'EMI ${MoneyFormatter.format(Money(l.emiPaise))} / month'),
    ],
    payables: [
      for (final b in bills)
        if (!b.isPaid) BalanceSheetItem(id: b.id, name: b.name, amountPaise: b.amountPaise, detail: due(b.dueDate)),
    ],
  );
}

/// Live balance sheet: recomputed whenever any source table changes.
final balanceSheetProvider = StreamProvider.autoDispose<BalanceSheet>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.customSelect(
    'SELECT 1',
    readsFrom: {
      db.accountsTable,
      db.creditCardsTable,
      db.cardTransactionsTable,
      db.receivablesTable,
      db.plannedBillsTable,
      db.loansTable,
      db.entriesTable,
    },
  ).watch().asyncMap((_) => loadBalanceSheet(db, householdId));
});
