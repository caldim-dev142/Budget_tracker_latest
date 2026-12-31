import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _hh = 'hh-repay';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await AppInitService.ensureUserHouseholdSeed(db, _hh);
  });
  tearDown(() => db.close());

  Future<List<EntriesTableData>> live() =>
      (db.select(db.entriesTable)..where((e) => e.deletedAt.isNull())).get();

  group('lent money: repay in parts', () {
    test('a part lowers what is left and records the part', () async {
      await db.borrowLendDao
          .upsertReceivable(householdId: _hh, id: 'r1', personName: 'Ravi', amountPaise: 100000);
      await db.borrowLendDao.repayReceivablePart('r1', 30000);

      final rec = await db.borrowLendDao.getReceivable('r1');
      expect(rec!.amountPaise, 70000);
      expect(rec.status, 'open');

      final entries = await live();
      final lent = entries.firstWhere((e) => e.id == rec.entryId);
      expect(lent.amountPaise, 70000);
      final back = entries.where((e) => (e.note ?? '').contains('Returned by: Ravi (part)')).toList();
      expect(back, hasLength(1));
      expect(back.single.amountPaise, 30000);
    });

    test('paying everything that is left settles it', () async {
      await db.borrowLendDao
          .upsertReceivable(householdId: _hh, id: 'r2', personName: 'Ravi', amountPaise: 100000);
      await db.borrowLendDao.repayReceivablePart('r2', 30000);
      await db.borrowLendDao.repayReceivablePart('r2', 70000);

      final rec = await db.borrowLendDao.getReceivable('r2');
      expect(rec!.status, 'returned');
      final returned = (await live()).where((e) => (e.note ?? '').startsWith('Returned by: Ravi'));
      expect(returned.fold<int>(0, (s, e) => s + e.amountPaise), 100000);
    });

    test('more than what is left is refused and nothing changes', () async {
      await db.borrowLendDao
          .upsertReceivable(householdId: _hh, id: 'r3', personName: 'Ravi', amountPaise: 50000);
      await expectLater(db.borrowLendDao.repayReceivablePart('r3', 50001), throwsArgumentError);
      await expectLater(db.borrowLendDao.repayReceivablePart('r3', 0), throwsArgumentError);
      expect((await db.borrowLendDao.getReceivable('r3'))!.amountPaise, 50000);
    });
  });

  group('borrowed money: repay in parts', () {
    test('a part lowers what is left and records the payment', () async {
      await db.borrowLendDao
          .upsertPlannedBill(householdId: _hh, id: 'b1', name: 'Mani', amountPaise: 200000);
      await db.borrowLendDao.repayPlannedBillPart('b1', 50000);

      final bill = await db.borrowLendDao.getBill('b1');
      expect(bill!.amountPaise, 150000);
      expect(bill.isPaid, isFalse);
      final paid = (await live()).where((e) => (e.note ?? '') == 'Paid: Mani (part)').toList();
      expect(paid, hasLength(1));
      expect(paid.single.amountPaise, 50000);
      expect(paid.single.kind, 'spending');
    });

    test('paying everything that is left marks it paid', () async {
      await db.borrowLendDao
          .upsertPlannedBill(householdId: _hh, id: 'b2', name: 'Mani', amountPaise: 200000);
      await db.borrowLendDao.repayPlannedBillPart('b2', 50000);
      await db.borrowLendDao.repayPlannedBillPart('b2', 150000);
      expect((await db.borrowLendDao.getBill('b2'))!.isPaid, isTrue);
    });
  });
}
