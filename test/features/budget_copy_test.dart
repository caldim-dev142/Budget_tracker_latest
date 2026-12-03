// Copy previous month's budget (Tier 1 Feature 3).
// Run: flutter test test/features/budget_copy_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/core/utils/month.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/budget/copy/budget_copy_service.dart';

AppDatabase _db() => AppDatabase(DatabaseConnection(NativeDatabase.memory()));

const hh = 'hh-1';
const oct = YearMonth(2026, 10);
const nov = YearMonth(2026, 11);

Future<void> _cat(AppDatabase db, String id, {DateTime? archivedAt}) =>
    db.into(db.categoriesTable).insertOnConflictUpdate(
          CategoriesTableCompanion.insert(
            id: id,
            householdId: hh,
            kind: 'spending',
            name: id,
            archivedAt: Value(archivedAt),
          ),
        );

Future<void> _budget(AppDatabase db, String cat, YearMonth ym, int paise) =>
    db.into(db.budgetsTable).insert(BudgetsTableCompanion.insert(
          id: '$cat-$ym',
          householdId: hh,
          categoryId: cat,
          yearMonth: ym.toString(),
          amountPaise: Value(paise),
        ));

Future<Map<String, int>> _month(AppDatabase db, YearMonth ym) async {
  final rows = await (db.select(db.budgetsTable)..where((b) => b.yearMonth.equals(ym.toString()))).get();
  return {for (final r in rows) r.categoryId: r.amountPaise};
}

void main() {
  late AppDatabase db;
  late BudgetCopyService service;

  setUp(() async {
    db = _db();
    service = BudgetCopyService(db);
    await _cat(db, 'rent');
    await _cat(db, 'groceries');
    await _cat(db, 'old', archivedAt: DateTime(2026, 9, 1));
    await _budget(db, 'rent', oct, 1500000);
    await _budget(db, 'groceries', oct, 800000);
    await _budget(db, 'old', oct, 100000);
  });
  tearDown(() => db.close());

  test('finds the latest earlier month with a budget', () async {
    expect(await service.latestSourceMonth(hh, nov), oct);
    expect(await service.latestSourceMonth(hh, oct), isNull);
  });

  test('candidates skip archived categories', () async {
    final c = await service.candidates(householdId: hh, source: oct, target: nov);
    expect(c.map((e) => e.categoryId).toSet(), {'rent', 'groceries'});
  });

  test('copies amounts with edits and creates no transactions', () async {
    final r = await service.apply(
      householdId: hh,
      target: nov,
      amounts: {'rent': 1500000, 'groceries': 900000},
    );
    expect(r.inserted, 2);
    expect(await _month(db, nov), {'rent': 1500000, 'groceries': 900000});
    expect(await db.select(db.entriesTable).get(), isEmpty);
    expect(await _month(db, oct), {'rent': 1500000, 'groceries': 800000, 'old': 100000},
        reason: 'source month unchanged');
  });

  test('existing target budgets are kept unless replace is on — never duplicated', () async {
    await _budget(db, 'rent', nov, 1600000);
    final keep = await service.apply(householdId: hh, target: nov, amounts: {'rent': 1500000, 'groceries': 800000});
    expect(keep.inserted, 1);
    expect(keep.skipped, 1);
    expect(await _month(db, nov), {'rent': 1600000, 'groceries': 800000});

    final replace = await service.apply(
      householdId: hh,
      target: nov,
      amounts: {'rent': 1500000},
      replaceExisting: true,
    );
    expect(replace.updated, 1);
    final rows = await (db.select(db.budgetsTable)..where((b) => b.yearMonth.equals('2026-11'))).get();
    expect(rows.where((b) => b.categoryId == 'rent').length, 1);
    expect(await _month(db, nov), {'rent': 1500000, 'groceries': 800000});
  });

  test('copying twice does not create duplicate rows', () async {
    await service.apply(householdId: hh, target: nov, amounts: {'rent': 1500000});
    await service.apply(householdId: hh, target: nov, amounts: {'rent': 1500000});
    final rows = await (db.select(db.budgetsTable)..where((b) => b.yearMonth.equals('2026-11'))).get();
    expect(rows.length, 1);
  });

  test('refuses to copy into a closed month', () async {
    await db.into(db.monthSnapshotsTable).insert(MonthSnapshotsTableCompanion.insert(
          id: 's-nov',
          householdId: hh,
          yearMonth: '2026-11',
          status: const Value('closed'),
        ));
    await expectLater(
      service.apply(householdId: hh, target: nov, amounts: {'rent': 1500000}),
      throwsA(isA<BudgetCopyException>()),
    );
    expect(await _month(db, nov), isEmpty);
  });
}
