// Bulk "assign account" fix for transactions recorded without an account.
// Run: flutter test test/features/assign_account_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/transactions/providers/transactions_providers.dart';

void main() {
  test('links only account-less money entries and updates the balance', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
    addTearDown(db.close);
    for (final c in [('sal', 'income'), ('food', 'spending'), ('lend', 'adjustment')]) {
      await db.into(db.categoriesTable).insert(
          CategoriesTableCompanion.insert(id: c.$1, householdId: 'hh', kind: c.$2, name: c.$1));
    }
    await db.into(db.accountsTable).insert(
        AccountsTableCompanion.insert(id: 'hdfc', householdId: 'hh', name: 'HDFC', type: 'bank'));
    await db.into(db.accountsTable).insert(
        AccountsTableCompanion.insert(id: 'cash', householdId: 'hh', name: 'Cash', type: 'cash'));

    var n = 0;
    Future<void> add(String id, String kind, String cat, int paise, {String? account, String? card}) =>
        db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
              id: id,
              householdId: 'hh',
              categoryId: cat,
              kind: kind,
              accountId: Value(account),
              cardId: Value(card),
              entryDate: DateTime(2026, 12, 2 + n++),
              amountPaise: paise,
              createdBy: 'u',
              createdAt: DateTime(2026, 12, 1),
              updatedAt: DateTime(2026, 12, 1),
            ));

    await add('inc', 'income', 'sal', 2000000);
    await add('exp', 'spending', 'food', 100000);
    await add('already', 'spending', 'food', 50000, account: 'cash');
    await add('card', 'spending', 'food', 30000, card: 'c1');
    await add('adj', 'adjustment', 'lend', 70000);

    final count = await assignAccountToEntries(db, ['inc', 'exp', 'already', 'card', 'adj'], 'hdfc');
    expect(count, 2, reason: 'only income + spending without account/card');

    final hdfc = await (db.select(db.accountsTable)..where((a) => a.id.equals('hdfc'))).getSingle();
    expect(hdfc.currentBalancePaise, 2000000 - 100000);

    Future<String?> acct(String id) async => (await db.entryDao.getById(id))!.accountId;
    expect(await acct('already'), 'cash');
    expect(await acct('card'), isNull);
    expect(await acct('adj'), isNull);
  });
}
