import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/month.dart';
import '../../../data/local/database.dart';

const _uuid = Uuid();

/// One budget line that can be copied into the target month.
class BudgetCopyCandidate {
  const BudgetCopyCandidate({
    required this.categoryId,
    required this.categoryName,
    required this.kind,
    required this.sourcePaise,
    required this.targetExistingPaise,
  });

  final String categoryId;
  final String categoryName;
  final String kind;

  /// Amount budgeted in the source month.
  final int sourcePaise;

  /// Amount already budgeted for this category in the target month (null = none).
  final int? targetExistingPaise;

  bool get targetHasBudget => targetExistingPaise != null;
}

class BudgetCopyResult {
  const BudgetCopyResult({required this.inserted, required this.updated, required this.skipped});
  final int inserted;
  final int updated;
  final int skipped;
}

class BudgetCopyException implements Exception {
  BudgetCopyException(this.message);
  final String message;
  @override
  String toString() => message;
}

final budgetCopyServiceProvider = Provider<BudgetCopyService>(
  (ref) => BudgetCopyService(ref.watch(appDatabaseProvider)),
);

/// Copies budget AMOUNTS between months. It never creates or copies
/// transactions and never touches a closed month.
class BudgetCopyService {
  BudgetCopyService(this._db);

  final AppDatabase _db;

  /// Most recent month BEFORE [target] that has at least one budget > 0.
  Future<YearMonth?> latestSourceMonth(String householdId, YearMonth target) async {
    final rows = await (_db.select(_db.budgetsTable)
          ..where((b) =>
              b.householdId.equals(householdId) &
              b.yearMonth.isSmallerThanValue(target.toString()) &
              b.amountPaise.isBiggerThanValue(0))
          ..orderBy([(b) => OrderingTerm.desc(b.yearMonth)])
          ..limit(1))
        .get();
    if (rows.isEmpty) return null;
    return YearMonth.parse(rows.first.yearMonth);
  }

  /// Months (newest first) before [target] that have budgets, for "Copy from another month".
  Future<List<YearMonth>> sourceMonths(String householdId, YearMonth target) async {
    final rows = await (_db.select(_db.budgetsTable)
          ..where((b) =>
              b.householdId.equals(householdId) &
              b.yearMonth.isNotValue(target.toString()) &
              b.amountPaise.isBiggerThanValue(0)))
        .get();
    final months = rows.map((r) => r.yearMonth).toSet().map(YearMonth.parse).toList()
      ..sort((a, b) => b.isBefore(a) ? -1 : (a.isBefore(b) ? 1 : 0));
    return months;
  }

  /// Lines from [source] that can be copied into [target]. Archived or missing
  /// categories are left out. Each line reports whether [target] already has a
  /// budget for that category.
  Future<List<BudgetCopyCandidate>> candidates({
    required String householdId,
    required YearMonth source,
    required YearMonth target,
  }) async {
    final sourceRows = await (_db.select(_db.budgetsTable)
          ..where((b) =>
              b.householdId.equals(householdId) &
              b.yearMonth.equals(source.toString()) &
              b.amountPaise.isBiggerThanValue(0)))
        .get();
    if (sourceRows.isEmpty) return const [];

    final targetRows = await (_db.select(_db.budgetsTable)
          ..where((b) => b.householdId.equals(householdId) & b.yearMonth.equals(target.toString())))
        .get();
    final targetMap = {for (final t in targetRows) t.categoryId: t.amountPaise};

    final catIds = sourceRows.map((r) => r.categoryId).toSet();
    final cats = await (_db.select(_db.categoriesTable)
          ..where((c) => c.id.isIn(catIds) & c.archivedAt.isNull()))
        .get();
    final catMap = {for (final c in cats) c.id: c};

    final result = <BudgetCopyCandidate>[];
    for (final r in sourceRows) {
      final cat = catMap[r.categoryId];
      if (cat == null) continue; // archived or missing category
      result.add(BudgetCopyCandidate(
        categoryId: r.categoryId,
        categoryName: cat.name,
        kind: cat.kind,
        sourcePaise: r.amountPaise,
        targetExistingPaise: targetMap[r.categoryId],
      ));
    }
    result.sort((a, b) {
      final k = a.kind.compareTo(b.kind);
      return k != 0 ? k : a.categoryName.toLowerCase().compareTo(b.categoryName.toLowerCase());
    });
    return result;
  }

  /// Writes [amounts] (categoryId → paise) into [target].
  /// Categories that already have a budget in [target] are skipped unless
  /// [replaceExisting] is true. Amounts <= 0 are ignored. Never creates a
  /// second budget row for the same category and month.
  Future<BudgetCopyResult> apply({
    required String householdId,
    required YearMonth target,
    required Map<String, int> amounts,
    bool replaceExisting = false,
  }) async {
    final open = await _db.snapshotDao.isMonthOpen(target.toString(), householdId: householdId);
    if (!open) {
      throw BudgetCopyException('${target.toDisplayString()} is closed. Reopen it to change its budget.');
    }

    var inserted = 0, updated = 0, skipped = 0;
    await _db.transaction(() async {
      for (final e in amounts.entries) {
        if (e.value <= 0) {
          skipped++;
          continue;
        }
        final existing = await (_db.select(_db.budgetsTable)
              ..where((b) =>
                  b.householdId.equals(householdId) &
                  b.categoryId.equals(e.key) &
                  b.yearMonth.equals(target.toString())))
            .getSingleOrNull();
        if (existing != null) {
          if (!replaceExisting || existing.amountPaise == e.value) {
            skipped++;
            continue;
          }
          await (_db.update(_db.budgetsTable)..where((b) => b.id.equals(existing.id)))
              .write(BudgetsTableCompanion(amountPaise: Value(e.value)));
          updated++;
        } else {
          await _db.into(_db.budgetsTable).insert(
                BudgetsTableCompanion.insert(
                  id: _uuid.v4(),
                  householdId: householdId,
                  categoryId: e.key,
                  yearMonth: target.toString(),
                  amountPaise: Value(e.value),
                ),
              );
          inserted++;
        }
      }
    });
    return BudgetCopyResult(inserted: inserted, updated: updated, skipped: skipped);
  }
}
