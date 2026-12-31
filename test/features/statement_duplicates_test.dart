import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_parser.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_service.dart';
import 'package:budget_tracker/features/transactions/csv_import/statement_hints.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _hh = 'hh-dup';

MappedRow _row(int line, DateTime d, String desc, int paise, String kind) => MappedRow(
      line: line,
      date: d,
      description: desc,
      amountPaise: paise,
      kind: kind,
      errors: const [],
    );

void main() {
  late AppDatabase db;
  late CsvImportService svc;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    svc = CsvImportService(db);
    await db.into(db.categoriesTable).insertOnConflictUpdate(
          CategoriesTableCompanion.insert(id: 'c1', householdId: _hh, kind: 'spending', name: 'Food'),
        );
  });
  tearDown(() => db.close());

  Future<void> addEntry(String id, DateTime d, int paise, String kind, String? note, {String? account}) {
    final now = DateTime.now();
    return db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
          id: id,
          householdId: _hh,
          categoryId: 'c1',
          kind: kind,
          entryDate: DateTime(d.year, d.month, d.day, 12),
          amountPaise: paise,
          note: drift.Value(note),
          accountId: drift.Value(account),
          createdBy: 'tester',
          createdAt: now,
          updatedAt: now,
        ));
  }

  group('duplicates against existing entries', () {
    test('same day, amount, type and text is an exact duplicate', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 25000, 'spending', 'UPI-SWIGGY-123');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 5), 'UPI-SWIGGY-123', 25000, 'spending')],
        householdId: _hh,
      );
      expect(out.single.duplicate, DuplicateLevel.exact);
      expect(out.single.include, isFalse);
    });

    test('bank posts one day later with a different note: possible duplicate with the matching entry shown', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 25000, 'spending', 'Lunch');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 6), 'UPI-SWIGGY-123', 25000, 'spending')],
        householdId: _hh,
      );
      expect(out.single.duplicate, DuplicateLevel.possible);
      expect(out.single.matchNote, 'Lunch');
      expect(out.single.include, isFalse);
    });

    test('three days apart is not a duplicate', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 25000, 'spending', 'Lunch');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 8), 'UPI-SWIGGY-123', 25000, 'spending')],
        householdId: _hh,
      );
      expect(out.single.duplicate, DuplicateLevel.none);
    });

    test('different amount or different type is not a duplicate', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 25000, 'spending', 'Lunch');
      final out = await svc.annotate(
        [
          _row(2, DateTime(2026, 12, 5), 'A', 25100, 'spending'),
          _row(3, DateTime(2026, 12, 5), 'B', 25000, 'income'),
        ],
        householdId: _hh,
      );
      expect(out.map((p) => p.duplicate), [DuplicateLevel.none, DuplicateLevel.none]);
    });

    test('one existing entry explains only one statement row', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 5000, 'spending', 'Tea');
      final out = await svc.annotate(
        [
          _row(2, DateTime(2026, 12, 5), 'UPI-TEA-AAA', 5000, 'spending'),
          _row(3, DateTime(2026, 12, 5), 'UPI-TEA-BBB', 5000, 'spending'),
        ],
        householdId: _hh,
      );
      expect(out[0].duplicate, DuplicateLevel.possible);
      expect(out[1].duplicate, DuplicateLevel.none);
    });

    test('an exact match is not stolen by an earlier possible match', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 5000, 'spending', 'UPI-TEA-BBB');
      final out = await svc.annotate(
        [
          _row(2, DateTime(2026, 12, 5), 'UPI-TEA-AAA', 5000, 'spending'),
          _row(3, DateTime(2026, 12, 5), 'UPI-TEA-BBB', 5000, 'spending'),
        ],
        householdId: _hh,
      );
      expect(out[0].duplicate, DuplicateLevel.none);
      expect(out[1].duplicate, DuplicateLevel.exact);
    });

    test('the same row twice inside the file is flagged', () async {
      final out = await svc.annotate(
        [
          _row(2, DateTime(2026, 12, 5), 'UPI-X-1', 9900, 'spending'),
          _row(3, DateTime(2026, 12, 5), 'UPI-X-1', 9900, 'spending'),
        ],
        householdId: _hh,
      );
      expect(out[0].duplicate, DuplicateLevel.none);
      expect(out[1].duplicate, DuplicateLevel.inFile);
    });

    test('an entry in a different account does not count as a duplicate', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 25000, 'spending', 'Lunch', account: 'acc-other');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 5), 'UPI-SWIGGY-1', 25000, 'spending')],
        householdId: _hh,
        accountId: 'acc-main',
      );
      expect(out.single.duplicate, DuplicateLevel.none);
    });
  });

  group('transfer detection', () {
    test('same amount going the other way in another account is a transfer and is not ticked', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 1000000, 'income', 'From savings', account: 'acc-sav');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 6), 'NEFT-RANDOM-REF', 1000000, 'spending')],
        householdId: _hh,
        accountId: 'acc-main',
      );
      expect(out.single.hint?.hint, StatementHint.transfer);
      expect(out.single.include, isFalse);
      expect(out.single.importable, isTrue); // user may still tick it
    });

    test('no other account entry means no transfer hint', () async {
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 6), 'NEFT-RANDOM-REF', 1000000, 'spending')],
        householdId: _hh,
        accountId: 'acc-main',
      );
      expect(out.single.hint, isNull);
      expect(out.single.include, isTrue);
    });
  });

  group('hintFor', () {
    test('words that mean a transfer, saving, insurance or EMI', () {
      expect(hintFor('NEFT to self HDFC', 'spending')?.hint, StatementHint.transfer);
      expect(hintFor('UPI-GROWW-SIP-123', 'spending')?.hint, StatementHint.saving);
      expect(hintFor('LIC OF INDIA PREMIUM', 'spending')?.hint, StatementHint.protection);
      expect(hintFor('ACH D- HDFC BANK LOAN EMI 4411', 'spending')?.hint, StatementHint.emi);
    });

    test('whole words only', () {
      expect(hintFor('PUBLIC LIBRARY FEE', 'spending'), isNull); // "lic" inside "public"
      expect(hintFor('KEYBOARD STORE', 'spending'), isNull);
      expect(hintFor('SWIGGY ORDER', 'spending'), isNull);
    });

    test('saving, insurance and EMI hints apply to debits only', () {
      expect(hintFor('SIP REDEMPTION CREDIT', 'income'), isNull);
    });
  });

  group('duplicates ignore the money-out type', () {
    test('a SIP already entered as Saving is recognised as a duplicate of the bank debit', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 500000, 'saving', 'SIP');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 5), 'UPI-GROWW-SIP-9', 500000, 'spending')],
        householdId: _hh,
      );
      expect(out.single.duplicate, DuplicateLevel.possible);
      expect(out.single.matchNote, 'SIP');
    });

    test('a bank credit does not match a money-out entry of the same amount', () async {
      await addEntry('e1', DateTime(2026, 12, 5), 500000, 'saving', 'SIP');
      final out = await svc.annotate(
        [_row(2, DateTime(2026, 12, 5), 'REFUND', 500000, 'income')],
        householdId: _hh,
      );
      expect(out.single.duplicate, DuplicateLevel.none);
    });
  });

  group('monthly payments', () {
    RepeatInput r(int i, int month, String desc, int paise, {String kind = 'spending'}) =>
        (index: i, kind: kind, date: DateTime(2026, month, 5), amountPaise: paise, description: desc);

    test('same merchant and amount in 3 months is found, with its latest date', () {
      final found = detectMonthly([
        r(0, 9, 'UPI-NETFLIX-ABC123', 64900),
        r(1, 10, 'UPI-NETFLIX-ZZZ999', 64900),
        r(2, 11, 'UPI-NETFLIX-QQQ111', 64900),
        r(3, 11, 'UPI-SWIGGY-111', 25000),
      ]);
      expect(found.keys.toSet(), {0, 1, 2});
      expect(found[0]!.months, 3);
      expect(found[0]!.latestDate, DateTime(2026, 11, 5));
    });

    test('only 2 months is not enough', () {
      expect(detectMonthly([r(0, 9, 'NETFLIX', 64900), r(1, 10, 'NETFLIX', 64900)]), isEmpty);
    });

    test('very different amounts are not one subscription', () {
      expect(
        detectMonthly([r(0, 9, 'SWIGGY', 25000), r(1, 10, 'SWIGGY', 90000), r(2, 11, 'SWIGGY', 40000)]),
        isEmpty,
      );
    });

    test('three payments in the same month do not count as three months', () {
      expect(
        detectMonthly([r(0, 9, 'SWIGGY', 25000), r(1, 9, 'SWIGGY', 25000), r(2, 9, 'SWIGGY', 25000)]),
        isEmpty,
      );
    });

    test('annotate marks the rows', () async {
      final out = await svc.annotate(
        [
          _row(2, DateTime(2026, 9, 5), 'UPI-NETFLIX-A1', 64900, 'spending'),
          _row(3, DateTime(2026, 10, 5), 'UPI-NETFLIX-B2', 64900, 'spending'),
          _row(4, DateTime(2026, 11, 5), 'UPI-NETFLIX-C3', 64900, 'spending'),
        ],
        householdId: _hh,
      );
      expect(out.every((p) => p.repeat != null && p.repeat!.months == 3), isTrue);
    });
  });

  group('import with types', () {
    Future<void> cat(String id, String kind, String name) => db.into(db.categoriesTable).insertOnConflictUpdate(
          CategoriesTableCompanion.insert(id: id, householdId: _hh, kind: kind, name: name),
        );

    Future<CsvImportSummary> run(List<PreviewRow> rows, {bool withSystemCats = true, String? saving = 'cs', String? protection = 'cp'}) async {
      await cat('cinc', 'income', 'Salary');
      await cat('cs', 'saving', 'Investments');
      await cat('cp', 'protection', 'Insurance');
      if (withSystemCats) {
        await cat('lend-system-cat-$_hh', 'adjustment', 'Lent');
        await cat('borrow-system-cat-$_hh', 'adjustment', 'Borrowed');
      }
      return svc.import(
        rows: rows,
        householdId: _hh,
        userId: 'u1',
        spendingCategoryId: 'c1',
        incomeCategoryId: 'cinc',
        savingCategoryId: saving,
        protectionCategoryId: protection,
      );
    }

    PreviewRow pr(int line, String desc, int paise, String kind) =>
        PreviewRow(row: _row(line, DateTime(2026, 12, 5), desc, paise, kind), duplicate: DuplicateLevel.none, monthClosed: false);

    test('a row set to Saving is saved as a saving entry in the saving category', () async {
      final p = pr(2, 'SIP', 500000, 'spending')..setType('saving');
      final s = await run([p]);
      expect(s.imported, 1);
      final e = (await db.select(db.entriesTable).get()).single;
      expect(e.kind, 'saving');
      expect(e.categoryId, 'cs');
      expect(e.amountPaise, 500000);
    });

    test('a row set to Protection is saved as a protection entry', () async {
      final p = pr(2, 'LIC', 120000, 'spending')..setType('protection');
      await run([p]);
      final e = (await db.select(db.entriesTable).get()).single;
      expect(e.kind, 'protection');
      expect(e.categoryId, 'cp');
    });

    test('setType back to the row own kind clears the override', () {
      final p = pr(2, 'X', 100, 'spending')..setType('saving');
      expect(p.effectiveKind, 'saving');
      p.setType('spending');
      expect(p.effectiveKind, 'spending');
      expect(p.kindOverride, isNull);
    });

    test('Saving without a saving category fails the row instead of saving it wrongly', () async {
      final p = pr(2, 'SIP', 500000, 'spending')..setType('saving');
      final s = await run([p], saving: null);
      expect(s.imported, 0);
      expect(s.failed, 1);
      expect(await db.select(db.entriesTable).get(), isEmpty);
    });

    test('a lent row creates the lend entry and an open receivable', () async {
      final p = pr(2, 'UPI-RAVI', 300000, 'spending')..setPerson('Ravi');
      final s = await run([p]);
      expect(s.imported, 1);
      final e = (await db.select(db.entriesTable).get()).single;
      expect(e.kind, 'adjustment');
      expect(e.categoryId, 'lend-system-cat-$_hh');
      expect(e.note, 'Lent to: Ravi');
      final rec = (await db.select(db.receivablesTable).get()).single;
      expect(rec.personName, 'Ravi');
      expect(rec.amountPaise, 300000);
      expect(rec.status, 'open');
      expect(rec.entryId, e.id);
    });

    test('a borrowed row creates the borrow entry and a planned bill', () async {
      final p = pr(2, 'UPI-MOM', 200000, 'income')..setPerson('Mom');
      final s = await run([p]);
      expect(s.imported, 1);
      final e = (await db.select(db.entriesTable).get()).single;
      expect(e.kind, 'adjustment');
      expect(e.categoryId, 'borrow-system-cat-$_hh');
      expect(e.note, 'Borrowed: Mom');
      final bill = (await db.select(db.plannedBillsTable).get()).single;
      expect(bill.name, 'Mom');
      expect(bill.isPaid, isFalse);
      expect(bill.entryId, e.id);
    });

    test('lent rows fail cleanly when the system category is missing', () async {
      final p = pr(2, 'UPI-RAVI', 300000, 'spending')..setPerson('Ravi');
      final s = await run([p], withSystemCats: false);
      expect(s.imported, 0);
      expect(s.failed, 1);
      expect(await db.select(db.receivablesTable).get(), isEmpty);
    });

    test('plain rows still import as spending and income', () async {
      final s = await run([pr(2, 'A', 100, 'spending'), pr(3, 'B', 200, 'income')]);
      expect(s.imported, 2);
      final kinds = (await db.select(db.entriesTable).get()).map((e) => e.kind).toSet();
      expect(kinds, {'spending', 'income'});
    });
  });

  test('dayDistance ignores time of day', () {
    expect(dayDistance(DateTime(2026, 12, 5, 23, 59), DateTime(2026, 12, 6, 0, 1)), 1);
    expect(dayDistance(DateTime(2026, 12, 31), DateTime(2027, 1, 2)), 2);
  });
}
