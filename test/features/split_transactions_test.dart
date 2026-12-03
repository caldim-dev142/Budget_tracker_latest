// Split transactions (Tier 1 Feature 2).
// Run: flutter test test/features/split_transactions_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/transactions/split/split_service.dart';

AppDatabase _db() => AppDatabase(DatabaseConnection(NativeDatabase.memory()));

Future<void> _cat(AppDatabase db, String id, {String kind = 'spending'}) =>
    db.into(db.categoriesTable).insertOnConflictUpdate(
          CategoriesTableCompanion.insert(id: id, householdId: 'hh-1', kind: kind, name: id),
        );

Future<void> _entry(
  AppDatabase db,
  String id, {
  int amount = 100000,
  String kind = 'spending',
  String cat = 'groceries',
  DateTime? date,
}) =>
    db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: id,
            householdId: 'hh-1',
            categoryId: cat,
            kind: kind,
            entryDate: date ?? DateTime(2026, 10, 12, 18),
            amountPaise: amount,
            note: const Value('Supermarket'),
            createdBy: 'user-1',
            createdAt: DateTime(2026, 10, 12, 18),
            updatedAt: DateTime(2026, 10, 12, 18),
          ),
        );

/// Sum of live entries of a kind — what every total in the app is built from.
Future<int> _total(AppDatabase db, {String kind = 'spending'}) async {
  final rows = await (db.select(db.entriesTable)
        ..where((e) => e.kind.equals(kind) & e.deletedAt.isNull()))
      .get();
  return rows.fold<int>(0, (s, e) => s + e.amountPaise);
}

Future<Map<String, int>> _byCategory(AppDatabase db) async {
  final rows = await (db.select(db.entriesTable)..where((e) => e.deletedAt.isNull())).get();
  final m = <String, int>{};
  for (final r in rows) {
    m[r.categoryId] = (m[r.categoryId] ?? 0) + r.amountPaise;
  }
  return m;
}

void main() {
  late AppDatabase db;
  late SplitService service;

  setUp(() async {
    db = _db();
    service = SplitService(db);
    for (final c in ['groceries', 'household', 'personal']) {
      await _cat(db, c);
    }
  });
  tearDown(() => db.close());

  group('validate', () {
    test('needs two parts, positive amounts and an exact total', () {
      expect(SplitService.validate([const SplitLine(categoryId: 'a', amountPaise: 100)], 100), isNotNull);
      expect(
        SplitService.validate(const [
          SplitLine(categoryId: 'a', amountPaise: 60),
          SplitLine(categoryId: 'b', amountPaise: 0),
        ], 60),
        isNotNull,
      );
      expect(
        SplitService.validate(const [
          SplitLine(categoryId: 'a', amountPaise: 60),
          SplitLine(categoryId: '', amountPaise: 40),
        ], 100),
        isNotNull,
      );
      expect(
        SplitService.validate(const [
          SplitLine(categoryId: 'a', amountPaise: 60),
          SplitLine(categoryId: 'b', amountPaise: 39),
        ], 100),
        isNotNull,
      );
      expect(
        SplitService.validate(const [
          SplitLine(categoryId: 'a', amountPaise: 60),
          SplitLine(categoryId: 'b', amountPaise: 40),
        ], 100),
        isNull,
      );
    });
  });

  test('₹1,000 → 600 / 250 / 150: total unchanged, each category counted once', () async {
    await _entry(db, 'e1');
    expect(await _total(db), 100000);

    await service.saveSplit(entryId: 'e1', lines: const [
      SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
      SplitLine(categoryId: 'household', amountPaise: 25000),
      SplitLine(categoryId: 'personal', amountPaise: 15000),
    ]);

    expect(await _total(db), 100000, reason: 'no double counting');
    expect(await _byCategory(db), {'groceries': 60000, 'household': 25000, 'personal': 15000});

    final group = (await service.loadGroup('e1'))!;
    expect(group.children.length, 2);
    expect(group.totalPaise, 100000);
    for (final c in group.children) {
      expect(c.parentId, 'e1');
      expect(c.entryDate, group.anchor.entryDate);
      expect(c.note, 'Supermarket');
      expect(c.kind, 'spending');
    }
  });

  test('loadGroup works from a part as well as the anchor', () async {
    await _entry(db, 'e1');
    await service.saveSplit(entryId: 'e1', lines: const [
      SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 70000),
      SplitLine(categoryId: 'household', amountPaise: 30000),
    ]);
    final child = (await service.loadGroup('e1'))!.children.single;
    final fromChild = (await service.loadGroup(child.id))!;
    expect(fromChild.anchor.id, 'e1');
    expect(fromChild.totalPaise, 100000);
  });

  test('editing a split updates, adds and removes parts', () async {
    await _entry(db, 'e1');
    await service.saveSplit(entryId: 'e1', lines: const [
      SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
      SplitLine(categoryId: 'household', amountPaise: 25000),
      SplitLine(categoryId: 'personal', amountPaise: 15000),
    ]);
    final g = (await service.loadGroup('e1'))!;
    final household = g.children.firstWhere((c) => c.categoryId == 'household');

    // Drop "personal", give its 150 to household.
    await service.saveSplit(entryId: 'e1', lines: [
      const SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
      SplitLine(entryId: household.id, categoryId: 'household', amountPaise: 40000),
    ]);
    expect(await _total(db), 100000);
    expect(await _byCategory(db), {'groceries': 60000, 'household': 40000});
    final after = (await service.loadGroup('e1'))!;
    expect(after.children.single.id, household.id, reason: 'existing part kept its id');
  });

  test('rejects parts that do not add up and leaves data untouched', () async {
    await _entry(db, 'e1');
    await expectLater(
      service.saveSplit(entryId: 'e1', lines: const [
        SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
        SplitLine(categoryId: 'household', amountPaise: 30000),
      ]),
      throwsA(isA<SplitException>()),
    );
    expect(await _byCategory(db), {'groceries': 100000});
  });

  test('closed month refuses split', () async {
    await _entry(db, 'e1');
    await db.into(db.monthSnapshotsTable).insert(MonthSnapshotsTableCompanion.insert(
          id: 'snap-1',
          householdId: 'hh-1',
          yearMonth: '2026-10',
          status: const Value('closed'),
        ));
    await expectLater(
      service.saveSplit(entryId: 'e1', lines: const [
        SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 50000),
        SplitLine(categoryId: 'household', amountPaise: 50000),
      ]),
      throwsA(isA<SplitException>()),
    );
  });

  test('only expense and income can be split', () async {
    await _cat(db, 'sip', kind: 'saving');
    await _entry(db, 's1', kind: 'saving', cat: 'sip');
    await expectLater(
      service.saveSplit(entryId: 's1', lines: const [
        SplitLine(entryId: 's1', categoryId: 'sip', amountPaise: 50000),
        SplitLine(categoryId: 'sip', amountPaise: 50000),
      ]),
      throwsA(isA<SplitException>()),
    );
  });

  test('remove split merges back into one transaction', () async {
    await _entry(db, 'e1');
    await service.saveSplit(entryId: 'e1', lines: const [
      SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
      SplitLine(categoryId: 'household', amountPaise: 40000),
    ]);
    await service.removeSplit('e1');
    expect(await _byCategory(db), {'groceries': 100000});
    expect((await service.loadGroup('e1'))!.isSplit, isFalse);
  });

  test('deleting the anchor deletes its parts (no orphan keeps counting)', () async {
    await _entry(db, 'e1');
    await _entry(db, 'other', amount: 5000);
    await service.saveSplit(entryId: 'e1', lines: const [
      SplitLine(entryId: 'e1', categoryId: 'groceries', amountPaise: 60000),
      SplitLine(categoryId: 'household', amountPaise: 40000),
    ]);
    await db.entryDao.softDelete('e1');
    expect(await _total(db), 5000);
  });

  test('normal entries are unaffected', () async {
    await _entry(db, 'n1', amount: 12345);
    final g = (await service.loadGroup('n1'))!;
    expect(g.isSplit, isFalse);
    expect(g.totalPaise, 12345);
  });
}
