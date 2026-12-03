import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database.dart';
import '../../auth/providers/auth_providers.dart';

/// Inclusive local-date range.
class DateRange {
  const DateRange(this.from, this.to);
  final DateTime from;
  final DateTime to;

  /// Start of [from] (00:00 local).
  DateTime get start => DateTime(from.year, from.month, from.day);

  /// Start of the day AFTER [to] (exclusive bound).
  DateTime get endExclusive => DateTime(to.year, to.month, to.day + 1);

  @override
  bool operator ==(Object other) =>
      other is DateRange && other.start == start && other.endExclusive == endExclusive;

  @override
  int get hashCode => Object.hash(start, endExclusive);
}

class CategoryTotal {
  const CategoryTotal({required this.categoryId, required this.name, required this.paise, required this.count});
  final String categoryId;
  final String name;
  final int paise;
  final int count;
}

/// Totals for an arbitrary period, using the same per-kind rules as the
/// Dashboard: income net of income deductions; adjustments signed by the
/// category's isDeduction flag; spending / protection / saving summed.
///
/// "Remaining" needs a month's opening balance and reserves, which do not
/// exist for an arbitrary range, so it is NOT computed. [netFlowPaise] is the
/// period's net flow: net income + adjustments − spending − protection − saving.
class RangeReport {
  const RangeReport({
    required this.grossIncomePaise,
    required this.incomeDeductionPaise,
    required this.adjustmentsPaise,
    required this.spendingPaise,
    required this.protectionPaise,
    required this.savingPaise,
    required this.entryCount,
    required this.byKind,
  });

  final int grossIncomePaise;
  final int incomeDeductionPaise;
  final int adjustmentsPaise;
  final int spendingPaise;
  final int protectionPaise;
  final int savingPaise;
  final int entryCount;

  /// kind ('income' | 'spending' | 'protection' | 'saving' | 'adjustment') → categories, largest first.
  final Map<String, List<CategoryTotal>> byKind;

  int get netIncomePaise => grossIncomePaise - incomeDeductionPaise;
  int get netFlowPaise => netIncomePaise + adjustmentsPaise - spendingPaise - protectionPaise - savingPaise;
}

class RangeEntry {
  const RangeEntry({required this.kind, required this.categoryId, required this.amountPaise});
  final String kind;
  final String categoryId;
  final int amountPaise;
}

class RangeCategory {
  const RangeCategory({required this.name, required this.isDeduction});
  final String name;
  final bool isDeduction;
}

/// Pure computation (unit-tested).
RangeReport computeRangeReport(List<RangeEntry> entries, Map<String, RangeCategory> categories) {
  var gross = 0, deductions = 0, adjustments = 0, spending = 0, protection = 0, saving = 0;
  final sums = <String, Map<String, (int, int)>>{};

  void addCat(String kind, String catId, int amount) {
    final m = sums.putIfAbsent(kind, () => {});
    final cur = m[catId] ?? (0, 0);
    m[catId] = (cur.$1 + amount, cur.$2 + 1);
  }

  for (final e in entries) {
    final cat = categories[e.categoryId];
    switch (e.kind) {
      case 'income':
        gross += e.amountPaise;
        addCat('income', e.categoryId, e.amountPaise);
      case 'incomeDeduction':
        deductions += e.amountPaise;
        addCat('income', e.categoryId, -e.amountPaise);
      case 'adjustment':
        final signed = (cat?.isDeduction ?? false) ? -e.amountPaise : e.amountPaise;
        adjustments += signed;
        addCat('adjustment', e.categoryId, signed);
      case 'spending':
        spending += e.amountPaise;
        addCat('spending', e.categoryId, e.amountPaise);
      case 'protection':
        protection += e.amountPaise;
        addCat('protection', e.categoryId, e.amountPaise);
      case 'saving':
        saving += e.amountPaise;
        addCat('saving', e.categoryId, e.amountPaise);
    }
  }

  final byKind = <String, List<CategoryTotal>>{};
  sums.forEach((kind, m) {
    final list = [
      for (final e in m.entries)
        CategoryTotal(
          categoryId: e.key,
          name: categories[e.key]?.name ?? 'Uncategorized',
          paise: e.value.$1,
          count: e.value.$2,
        ),
    ]..sort((a, b) => b.paise.abs().compareTo(a.paise.abs()));
    byKind[kind] = list;
  });

  return RangeReport(
    grossIncomePaise: gross,
    incomeDeductionPaise: deductions,
    adjustmentsPaise: adjustments,
    spendingPaise: spending,
    protectionPaise: protection,
    savingPaise: saving,
    entryCount: entries.length,
    byKind: byKind,
  );
}

/// Loads entries in [range] (inclusive, local dates, across month/year
/// boundaries) and computes the report.
Future<RangeReport> loadRangeReport(AppDatabase db, String householdId, DateRange range) async {
  final rows = await (db.select(db.entriesTable)
        ..where((e) =>
            e.householdId.equals(householdId) &
            e.deletedAt.isNull() &
            e.entryDate.isBiggerOrEqualValue(range.start) &
            e.entryDate.isSmallerThanValue(range.endExclusive)))
      .get();
  final cats = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(householdId))).get();
  return computeRangeReport(
    [for (final r in rows) RangeEntry(kind: r.kind, categoryId: r.categoryId, amountPaise: r.amountPaise)],
    {for (final c in cats) c.id: RangeCategory(name: c.name, isDeduction: c.isDeduction)},
  );
}

final rangeReportProvider = StreamProvider.autoDispose.family<RangeReport, DateRange>((ref, range) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db
      .customSelect('SELECT 1', readsFrom: {db.entriesTable, db.categoriesTable})
      .watch()
      .asyncMap((_) => loadRangeReport(db, householdId, range));
});
