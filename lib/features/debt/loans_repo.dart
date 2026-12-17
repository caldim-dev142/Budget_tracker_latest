/// Tier 2 #9 - Loans used by the debt payoff planner.
///
/// Loans are planner-only data: they do not create transactions, they do not
/// change account balances and they are not part of the waterfall. The user
/// keeps the outstanding amount up to date (the screen shows when it was last
/// updated).
library;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';

const _uuid = Uuid();

const loanTypes = <String, String>{
  'home': 'Home loan',
  'vehicle': 'Vehicle loan',
  'personal': 'Personal loan',
  'education': 'Education loan',
  'gold': 'Gold loan',
  'other': 'Other loan',
};

/// Upper bound for an interest rate the user can type (200% a year).
const maxRateBps = 20000;

class LoanValidationException implements Exception {
  LoanValidationException(this.message);
  final String message;
  @override
  String toString() => message;
}

String? validateLoan({
  required String name,
  required int outstandingPaise,
  required int annualRateBps,
  required int emiPaise,
}) {
  if (name.trim().isEmpty) return 'Enter a name for the loan.';
  if (outstandingPaise <= 0) return 'Outstanding amount must be more than ₹0.';
  if (annualRateBps < 0 || annualRateBps > maxRateBps) return 'Interest rate must be between 0% and 200%.';
  if (emiPaise <= 0) return 'EMI must be more than ₹0.';
  return null;
}

Stream<List<LoansTableData>> watchLoans(AppDatabase db, String householdId) {
  return (db.select(db.loansTable)
        ..where((l) => l.householdId.equals(householdId) & l.deletedAt.isNull() & l.isActive.equals(true))
        ..orderBy([(l) => OrderingTerm.asc(l.name)]))
      .watch();
}

Future<String> saveLoan(
  AppDatabase db, {
  required String householdId,
  String? id,
  required String name,
  required String loanType,
  required int outstandingPaise,
  required int annualRateBps,
  required int emiPaise,
  DateTime? now,
}) async {
  final problem = validateLoan(
    name: name,
    outstandingPaise: outstandingPaise,
    annualRateBps: annualRateBps,
    emiPaise: emiPaise,
  );
  if (problem != null) throw LoanValidationException(problem);
  if (id == null) {
    // Creating a loan twice (double tap on "Add loan" opening two sheets, or the
    // same save arriving twice) must not make a second identical loan: it would
    // count the EMI twice in the planner and the cash-flow forecast.
    final sameName = name.trim().toLowerCase();
    final existing = await (db.select(db.loansTable)
          ..where((l) =>
              l.householdId.equals(householdId) &
              l.deletedAt.isNull() &
              l.isActive.equals(true) &
              l.outstandingPaise.equals(outstandingPaise) &
              l.annualRateBps.equals(annualRateBps) &
              l.emiPaise.equals(emiPaise)))
        .get();
    for (final l in existing) {
      if (l.name.trim().toLowerCase() == sameName) return l.id;
    }
  }
  final loanId = id ?? _uuid.v4();
  await db.into(db.loansTable).insertOnConflictUpdate(LoansTableCompanion.insert(
        id: loanId,
        householdId: householdId,
        name: name.trim(),
        loanType: Value(loanTypes.containsKey(loanType) ? loanType : 'other'),
        outstandingPaise: outstandingPaise,
        annualRateBps: annualRateBps,
        emiPaise: emiPaise,
        isActive: const Value(true),
        updatedAt: (now ?? DateTime.now()).toUtc(),
        deletedAt: const Value(null),
      ));
  return loanId;
}

/// Soft delete so the deletion syncs; [restoreLoan] undoes it.
Future<void> deleteLoan(AppDatabase db, String id, {DateTime? now}) async {
  final stamp = (now ?? DateTime.now()).toUtc();
  await (db.update(db.loansTable)..where((l) => l.id.equals(id)))
      .write(LoansTableCompanion(deletedAt: Value(stamp), updatedAt: Value(stamp)));
}

Future<void> restoreLoan(AppDatabase db, String id, {DateTime? now}) async {
  final stamp = (now ?? DateTime.now()).toUtc();
  await (db.update(db.loansTable)..where((l) => l.id.equals(id)))
      .write(LoansTableCompanion(deletedAt: const Value(null), updatedAt: Value(stamp)));
}

/// Sets a card's planner fields (interest rate + minimum payment). Either may
/// be cleared with null. Does not touch the card's outstanding or ledger.
Future<void> saveCardPlannerFields(
  AppDatabase db, {
  required String cardId,
  required int? annualRateBps,
  required int? minPaymentPaise,
}) async {
  if (annualRateBps != null && (annualRateBps < 0 || annualRateBps > maxRateBps)) {
    throw LoanValidationException('Interest rate must be between 0% and 200%.');
  }
  if (minPaymentPaise != null && minPaymentPaise < 0) {
    throw LoanValidationException('Minimum payment cannot be negative.');
  }
  await (db.update(db.creditCardsTable)..where((c) => c.id.equals(cardId))).write(CreditCardsTableCompanion(
        annualRateBps: Value(annualRateBps),
        minPaymentPaise: Value(minPaymentPaise),
      ));
}

// ─── Sync helpers ────────────────────────────────────────────────────────────

Map<String, dynamic> loanToSyncPayload(LoansTableData l) => {
      'id': l.id,
      'name': l.name,
      'loanType': l.loanType,
      'outstandingPaise': l.outstandingPaise,
      'annualRateBps': l.annualRateBps,
      'emiPaise': l.emiPaise,
      'isActive': l.isActive,
      'updatedAt': l.updatedAt.toUtc().toIso8601String(),
      'deletedAt': l.deletedAt?.toUtc().toIso8601String(),
    };

Future<void> mergePulledLoans(AppDatabase db, String householdId, List<dynamic> rows) async {
  for (final raw in rows) {
    if (raw is! Map) continue;
    final id = raw['id'] as String?;
    final updatedRaw = raw['updatedAt'] as String?;
    if (id == null || updatedRaw == null) continue;
    final incoming = DateTime.parse(updatedRaw).toUtc();
    final local = await (db.select(db.loansTable)..where((l) => l.id.equals(id))).getSingleOrNull();
    if (local != null && !incoming.isAfter(local.updatedAt.toUtc())) continue;
    final deletedRaw = raw['deletedAt'] as String?;
    await db.into(db.loansTable).insertOnConflictUpdate(LoansTableCompanion.insert(
          id: id,
          householdId: householdId,
          name: (raw['name'] ?? 'Loan') as String,
          loanType: Value((raw['loanType'] ?? 'other') as String),
          outstandingPaise: (raw['outstandingPaise'] as num?)?.toInt() ?? 0,
          annualRateBps: (raw['annualRateBps'] as num?)?.toInt() ?? 0,
          emiPaise: (raw['emiPaise'] as num?)?.toInt() ?? 0,
          isActive: Value((raw['isActive'] as bool?) ?? true),
          updatedAt: incoming,
          deletedAt: Value(deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc()),
        ));
  }
}

// ─── Providers ───────────────────────────────────────────────────────────────

final loansProvider = StreamProvider<List<LoansTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return watchLoans(db, householdId);
});
