import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/data/repositories/entry_repository_impl.dart';
import 'package:budget_tracker/features/debt/loans_repo.dart';
import 'package:budget_tracker/features/networth/balance_sheet.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _hh = 'hh-audit';

Future<void> _cat(AppDatabase db, String id, String kind, String name,
    {bool deduction = false, bool system = false}) {
  return db.into(db.categoriesTable).insertOnConflictUpdate(
        CategoriesTableCompanion.insert(
          id: id,
          householdId: _hh,
          kind: kind,
          name: name,
          isDeduction: drift.Value(deduction),
          isSystem: drift.Value(system),
        ),
      );
}

Future<void> _entry(AppDatabase db, String id, String cat, String kind,
    int paise, {String? note, String? account}) {
  final now = DateTime.now();
  return db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
        id: id,
        householdId: _hh,
        categoryId: cat,
        kind: kind,
        entryDate: now,
        amountPaise: paise,
        note: drift.Value(note),
        accountId: drift.Value(account),
        createdBy: 'tester',
        createdAt: now,
        updatedAt: now,
      ));
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  group('system category ids survive app start', () {
    test('seed() no longer rewrites lend/borrow/bill-pay category ids', () async {
      await AppInitService.ensureUserHouseholdSeed(db, _hh);
      await _entry(db, 'e1', 'lend-system-cat-$_hh', 'adjustment', 5000,
          note: 'Lent to: Ravi');
      await AppInitService.seed(db); // runs at every app start
      final e = await db.entryDao.getById('e1');
      expect(e!.categoryId, 'lend-system-cat-$_hh');
    });

    test('entries already corrupted to cat-<household> are restored', () async {
      await AppInitService.ensureUserHouseholdSeed(db, _hh);
      // The corrupted id points at a category row that older versions left behind.
      await _cat(db, 'cat-$_hh', 'spending', 'Old category');
      await _entry(db, 'lent', 'cat-$_hh', 'adjustment', 5000, note: 'Lent to: Ravi');
      await _entry(db, 'borrowed', 'cat-$_hh', 'adjustment', 7000, note: 'Borrowed: Asha');
      await _entry(db, 'paid', 'cat-$_hh', 'spending', 900, note: 'Paid: Rent');
      await _entry(db, 'other', 'cat-$_hh', 'spending', 100, note: 'something else');
      await AppInitService.ensureUserHouseholdSeed(db, _hh);
      expect((await db.entryDao.getById('lent'))!.categoryId, 'lend-system-cat-$_hh');
      expect((await db.entryDao.getById('borrowed'))!.categoryId, 'borrow-system-cat-$_hh');
      expect((await db.entryDao.getById('paid'))!.categoryId, 'bill-pay-system-cat-$_hh');
      // Not identifiable by its note: left alone, never guessed.
      expect((await db.entryDao.getById('other'))!.categoryId, 'cat-$_hh');
    });
  });

  group('borrow / lend mirroring', () {
    test('only lend and borrow entries are mirrored', () async {
      await _cat(db, 'lend-system-cat-$_hh', 'adjustment', 'Money Lent Out',
          deduction: true, system: true);
      await _cat(db, 'borrow-system-cat-$_hh', 'adjustment', 'Borrowed Money', system: true);
      await _cat(db, 'return-received-system-cat-$_hh', 'adjustment', 'Money Returned Back',
          system: true);
      await _cat(db, 'adj-plain', 'adjustment', 'Plain adjustment');
      await _entry(db, 'lend', 'lend-system-cat-$_hh', 'adjustment', 1000, note: 'Ravi');
      await _entry(db, 'borrow', 'borrow-system-cat-$_hh', 'adjustment', 2000, note: 'Asha');
      await _entry(db, 'ret', 'return-received-system-cat-$_hh', 'adjustment', 300);
      await _entry(db, 'plain', 'adj-plain', 'adjustment', 400);

      await EntryRepositoryImpl(db).syncAllVaults();

      final recs = await db.select(db.receivablesTable).get();
      final bills = await db.select(db.plannedBillsTable).get();
      expect(recs.map((r) => r.entryId), ['lend']);
      expect(bills.map((b) => b.entryId), ['borrow']);
    });

    test('bills wrongly mirrored by older versions are removed', () async {
      await _cat(db, 'adj-plain', 'adjustment', 'Plain adjustment');
      await _entry(db, 'plain', 'adj-plain', 'adjustment', 400);
      await db.into(db.plannedBillsTable).insert(PlannedBillsTableCompanion.insert(
            id: 'bogus',
            householdId: _hh,
            name: 'Plain adjustment',
            amountPaise: 400,
            entryId: const drift.Value('plain'),
          ));
      await EntryRepositoryImpl(db).syncAllVaults();
      expect(await db.select(db.plannedBillsTable).get(), isEmpty);
    });
  });

  group('deleting an entry updates the account balance', () {
    test('softDeleteLocal recalculates balances', () async {
      await _cat(db, 'inc', 'income', 'Salary');
      await db.into(db.accountsTable).insert(AccountsTableCompanion.insert(
            id: 'acc', householdId: _hh, name: 'Bank', type: 'bank'));
      await _entry(db, 'a', 'inc', 'income', 10000, account: 'acc');
      await _entry(db, 'b', 'inc', 'income', 2500, account: 'acc');
      await db.accountDao.recalculateAllAccountBalances();
      expect((await (db.select(db.accountsTable)).getSingle()).currentBalancePaise, 12500);

      await EntryRepositoryImpl(db).softDeleteLocal('b');
      expect((await (db.select(db.accountsTable)).getSingle()).currentBalancePaise, 10000);
    });
  });

  group('loans', () {
    test('saving the same new loan twice does not create a second loan', () async {
      Future<String> add() => saveLoan(db,
          householdId: _hh,
          name: 'Car loan',
          loanType: 'vehicle',
          outstandingPaise: 500000,
          annualRateBps: 900,
          emiPaise: 25000);
      final a = await add();
      final b = await add();
      expect(b, a);
      expect((await db.select(db.loansTable).get()).length, 1);
    });

    test('a different loan is still created', () async {
      await saveLoan(db,
          householdId: _hh, name: 'Car loan', loanType: 'vehicle',
          outstandingPaise: 500000, annualRateBps: 900, emiPaise: 25000);
      await saveLoan(db,
          householdId: _hh, name: 'Car loan', loanType: 'vehicle',
          outstandingPaise: 500000, annualRateBps: 900, emiPaise: 26000);
      expect((await db.select(db.loansTable).get()).length, 2);
    });

    test('active loans count as liabilities in net worth', () async {
      await db.into(db.accountsTable).insert(AccountsTableCompanion.insert(
          id: 'acc', householdId: _hh, name: 'Bank', type: 'bank',
          currentBalancePaise: const drift.Value(1000000)));
      await saveLoan(db,
          householdId: _hh, name: 'Home loan', loanType: 'home',
          outstandingPaise: 400000, annualRateBps: 850, emiPaise: 30000);
      final sheet = await loadBalanceSheet(db, _hh);
      expect(sheet.loansPaise, 400000);
      expect(sheet.liabilitiesPaise, 400000);
      expect(sheet.netWorthPaise, 600000);
    });

    test('a deleted loan is not counted', () async {
      final id = await saveLoan(db,
          householdId: _hh, name: 'Old loan', loanType: 'other',
          outstandingPaise: 100000, annualRateBps: 0, emiPaise: 5000);
      await deleteLoan(db, id);
      final sheet = await loadBalanceSheet(db, _hh);
      expect(sheet.loansPaise, 0);
    });
  });
}
