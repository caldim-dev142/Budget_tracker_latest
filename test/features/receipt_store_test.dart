// Receipt attachments (Tier 1 Feature 8).
// Run: flutter test test/features/receipt_store_test.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/transactions/receipts/receipt_store.dart';

void main() {
  late Directory tmp;
  late ReceiptStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('receipts_test');
    store = ReceiptStore(baseDir: () async => tmp);
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

  test('save, find, replace and remove', () async {
    expect(await store.find('e1'), isNull);
    await store.save('e1', jpeg);
    final f = await store.find('e1');
    expect(f, isNotNull);
    expect(await f!.readAsBytes(), jpeg);

    await store.save('e1', Uint8List.fromList([9, 9]));
    expect(await (await store.find('e1'))!.readAsBytes(), [9, 9]);

    await store.remove('e1');
    expect(await store.find('e1'), isNull);
    await store.remove('e1'); // removing twice is safe
  });

  test('ids cannot escape the receipts folder', () async {
    expect(ReceiptStore.safeName('../../etc/passwd'), '______etc_passwd');
    final f = await store.save('../evil', jpeg);
    expect(f.parent.path.endsWith('receipts'), isTrue);
  });

  test('empty image is rejected', () async {
    await expectLater(store.save('e1', Uint8List(0)), throwsArgumentError);
  });

  test('cleanup removes receipts of deleted transactions only', () async {
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
    addTearDown(db.close);
    await db.into(db.categoriesTable).insert(
        CategoriesTableCompanion.insert(id: 'c', householdId: 'h', kind: 'spending', name: 'c'));
    Future<void> entry(String id, {DateTime? deleted}) => db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: id,
            householdId: 'h',
            categoryId: 'c',
            kind: 'spending',
            entryDate: DateTime(2026, 10, 1),
            amountPaise: 100,
            createdBy: 'u',
            createdAt: DateTime(2026, 10, 1),
            updatedAt: DateTime(2026, 10, 1),
            deletedAt: Value(deleted),
          ),
        );
    await entry('live');
    await entry('gone', deleted: DateTime(2026, 10, 2));
    for (final id in ['live', 'gone', 'not-synced-yet']) {
      await store.save(id, jpeg);
    }

    expect(await store.cleanOrphans(db), 1);
    expect(await store.find('live'), isNotNull);
    expect(await store.find('gone'), isNull);
    expect(await store.find('not-synced-yet'), isNotNull,
        reason: 'kept: its transaction may come back with the next sync');
  });
}
