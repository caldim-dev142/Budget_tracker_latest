// Custom date range reports (Tier 1 Feature 7).
// Run: flutter test test/features/range_report_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/reports/range/range_report.dart';

void main() {
  test('kind totals follow dashboard rules; net flow excludes opening balance', () {
    final r = computeRangeReport(
      const [
        RangeEntry(kind: 'income', categoryId: 'sal', amountPaise: 10000000),
        RangeEntry(kind: 'incomeDeduction', categoryId: 'tds', amountPaise: 1000000),
        RangeEntry(kind: 'spending', categoryId: 'food', amountPaise: 300000),
        RangeEntry(kind: 'spending', categoryId: 'food', amountPaise: 200000),
        RangeEntry(kind: 'spending', categoryId: 'rent', amountPaise: 2000000),
        RangeEntry(kind: 'protection', categoryId: 'ins', amountPaise: 500000),
        RangeEntry(kind: 'saving', categoryId: 'sip', amountPaise: 1000000),
        RangeEntry(kind: 'adjustment', categoryId: 'lend', amountPaise: 100000),
        RangeEntry(kind: 'adjustment', categoryId: 'refund', amountPaise: 50000),
      ],
      const {
        'food': RangeCategory(name: 'Food', isDeduction: false),
        'rent': RangeCategory(name: 'Rent', isDeduction: false),
        'lend': RangeCategory(name: 'Lent', isDeduction: true),
        'refund': RangeCategory(name: 'Refund', isDeduction: false),
      },
    );
    expect(r.netIncomePaise, 9000000);
    expect(r.spendingPaise, 2500000);
    expect(r.protectionPaise, 500000);
    expect(r.savingPaise, 1000000);
    expect(r.adjustmentsPaise, -50000);
    expect(r.netFlowPaise, 9000000 - 50000 - 2500000 - 500000 - 1000000);
    expect(r.entryCount, 9);

    final spending = r.byKind['spending']!;
    expect(spending.first.name, 'Rent');
    expect(spending.last.paise, 500000);
    expect(spending.last.count, 2);
  });

  test('range is inclusive and crosses month and year boundaries', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
    addTearDown(db.close);
    await db.into(db.categoriesTable).insert(
        CategoriesTableCompanion.insert(id: 'food', householdId: 'hh', kind: 'spending', name: 'Food'));
    var n = 0;
    Future<void> add(DateTime d, int paise, {String hh = 'hh', DateTime? deleted}) =>
        db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
              id: 'e${n++}',
              householdId: hh,
              categoryId: 'food',
              kind: 'spending',
              entryDate: d,
              amountPaise: paise,
              createdBy: 'u',
              createdAt: d,
              updatedAt: d,
              deletedAt: Value(deleted),
            ));

    await add(DateTime(2026, 12, 14, 23, 59), 1); // before
    await add(DateTime(2026, 12, 15, 0, 0), 10); // first day, midnight
    await add(DateTime(2026, 12, 31, 20), 100); // year end
    await add(DateTime(2027, 1, 15, 23, 59), 1000); // last day, late
    await add(DateTime(2027, 1, 16, 0, 0), 10000); // after
    await add(DateTime(2027, 1, 1, 12), 100000, deleted: DateTime(2027, 1, 2)); // deleted
    await add(DateTime(2027, 1, 1, 12), 1000000, hh: 'other'); // other household

    final r = await loadRangeReport(db, 'hh', DateRange(DateTime(2026, 12, 15), DateTime(2027, 1, 15)));
    expect(r.spendingPaise, 1110);
    expect(r.entryCount, 3);
  });
}
