import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../networth/balance_sheet.dart';
import 'debt_planner.dart';

/// One credit card as the planner sees it: outstanding is the SAME figure the
/// Dashboard / Net Worth show (previous outstanding + card transactions).
class CardDebtInput {
  const CardDebtInput({required this.card, required this.outstandingPaise});
  final CreditCardsTableData card;
  final int outstandingPaise;

  bool get hasPlannerFields => card.annualRateBps != null && (card.minPaymentPaise ?? 0) > 0;
}

class DebtInputs {
  const DebtInputs({required this.cards, required this.loans});
  final List<CardDebtInput> cards;
  final List<LoansTableData> loans;

  /// Cards owing money but missing rate / minimum: not in the plan until set.
  List<CardDebtInput> get cardsNeedingDetails =>
      cards.where((c) => c.outstandingPaise > 0 && !c.hasPlannerFields).toList();

  /// Everything the planner can use.
  List<Debt> get debts => [
        for (final c in cards)
          if (c.outstandingPaise > 0 && c.hasPlannerFields)
            Debt(
              id: 'card:${c.card.id}',
              name: c.card.name,
              kind: DebtKind.card,
              balancePaise: c.outstandingPaise,
              annualRateBps: c.card.annualRateBps!,
              minPaymentPaise: c.card.minPaymentPaise!,
            ),
        for (final l in loans)
          if (l.outstandingPaise > 0)
            Debt(
              id: 'loan:${l.id}',
              name: l.name,
              kind: DebtKind.loan,
              balancePaise: l.outstandingPaise,
              annualRateBps: l.annualRateBps,
              minPaymentPaise: l.emiPaise,
            ),
      ];
}

Future<DebtInputs> loadDebtInputs(AppDatabase db, String householdId) async {
  final sheet = await loadBalanceSheet(db, householdId);
  final outstanding = {for (final c in sheet.cards) c.id: c.amountPaise};
  final cards = await db.cardDao.watchActiveCards(householdId: householdId).first;
  final loans = await (db.select(db.loansTable)
        ..where((l) => l.householdId.equals(householdId) & l.deletedAt.isNull() & l.isActive.equals(true)))
      .get();
  loans.sort((a, b) => a.name.compareTo(b.name));
  return DebtInputs(
    cards: [
      for (final c in cards) CardDebtInput(card: c, outstandingPaise: outstanding[c.id] ?? c.previousOutstandingPaise),
    ],
    loans: loans,
  );
}

final debtInputsProvider = StreamProvider.autoDispose<DebtInputs>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.customSelect('SELECT 1', readsFrom: {
    db.creditCardsTable,
    db.cardTransactionsTable,
    db.loansTable,
  }).watch().asyncMap((_) => loadDebtInputs(db, householdId));
});

/// "42", "3.5", "9.75" → basis points, exact (no floating point). Null if not
/// a number with at most 2 decimals.
int? parsePercentToBps(String raw) {
  final s = raw.trim().replaceAll('%', '').trim();
  final m = RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return null;
  final whole = int.parse(m.group(1)!);
  final frac = (m.group(2) ?? '').padRight(2, '0');
  return whole * 100 + int.parse(frac);
}

/// 4200 → "42", 975 → "9.75".
String formatBps(int bps) {
  final whole = bps ~/ 100;
  final frac = bps % 100;
  if (frac == 0) return '$whole';
  return '$whole.${frac.toString().padLeft(2, '0').replaceFirst(RegExp(r'0$'), '')}';
}
