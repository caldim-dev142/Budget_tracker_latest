import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/core/utils/month.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/dashboard/providers/dashboard_providers.dart';

void main() {
  group('Planning reserveLinesTable integration with Dashboard', () {
    late AppDatabase db;
    late ProviderContainer container;
    const householdId = 'local';
    const ym = YearMonth(2026, 12);

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      await AppInitService.seed(db);
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('Reserve line reduces Remaining on Dashboard and combines with Sinking Funds', () async {
      const incomeCat = 'inc-01';
      const spendCat = 'spd-01';
      await db.categoryDao.upsertAll([
        CategoriesTableCompanion.insert(
          id: incomeCat,
          householdId: householdId,
          kind: 'income',
          name: 'Salary',
        ),
        CategoriesTableCompanion.insert(
          id: spendCat,
          householdId: householdId,
          kind: 'spending',
          name: 'Groceries',
        ),
      ]);
      final now = DateTime(2026, 12, 10, 12);

      await db.entryDao.insertEntry(
        EntriesTableCompanion.insert(
          id: 'ent-inc-1',
          householdId: householdId,
          categoryId: incomeCat,
          kind: 'income',
          entryDate: now,
          amountPaise: 500000, // ₹5,000
          createdBy: 'user-1',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.entryDao.insertEntry(
        EntriesTableCompanion.insert(
          id: 'ent-spd-1',
          householdId: householdId,
          categoryId: spendCat,
          kind: 'spending',
          entryDate: now,
          amountPaise: 500000, // ₹5,000
          createdBy: 'user-1',
          createdAt: now,
          updatedAt: now,
        ),
      );

      Future<DashboardVM> waitForReserves(int expectedPaise) {
        final completer = Completer<DashboardVM>();
        late final ProviderSubscription<AsyncValue<DashboardVM>> sub;
        sub = container.listen(
          dashboardProvider((ym, householdId)),
          (_, next) {
            final vm = next.valueOrNull;
            if (vm != null &&
                vm.waterfall.reserves.paise == expectedPaise &&
                !completer.isCompleted) {
              completer.complete(vm);
            }
          },
          fireImmediately: true,
        );
        return completer.future
            .timeout(const Duration(seconds: 3))
            .whenComplete(sub.close);
      }

      final before = await waitForReserves(0);
      expect(before.waterfall.reserves.paise, 0);
      expect(before.waterfall.remaining.paise, 0);

      // Add ₹1,000 manual reserve line in Planning -> Reserves for 2026-12
      await db.into(db.reserveLinesTable).insert(
        ReserveLinesTableCompanion.insert(
          id: 'rl-1',
          householdId: householdId,
          yearMonth: '2026-12',
          name: 'Emergency Reserve',
          amountPaise: 100000, // ₹1,000
          source: const Value('manual'),
        ),
      );

      final afterManual = await waitForReserves(100000);
      expect(afterManual.waterfall.reserves.paise, 100000); // ₹1,000
      expect(afterManual.waterfall.remaining.paise, -100000); // -₹1,000

      // Add ₹2,000 Sinking Fund opening reserve -> should combine cleanly (₹3,000)
      await db.fundDao.upsertFund(
        SinkingFundsTableCompanion.insert(
          id: 'sf-1',
          householdId: householdId,
          name: 'Medical Buffer',
          openingReservePaise: const Value(200000),
        ),
      );

      final afterBoth = await waitForReserves(300000);
      expect(afterBoth.waterfall.reserves.paise, 300000); // ₹3,000
      expect(afterBoth.waterfall.remaining.paise, -300000); // -₹3,000
    });

    test('Reserve line for another month does not affect current month Dashboard', () async {
      await db.into(db.reserveLinesTable).insert(
        ReserveLinesTableCompanion.insert(
          id: 'rl-other',
          householdId: householdId,
          yearMonth: '2026-11',
          name: 'Nov Reserve',
          amountPaise: 250000,
          source: const Value('manual'),
        ),
      );

      final decVm = await container.read(dashboardProvider((ym, householdId)).future);
      expect(decVm.waterfall.reserves.paise, 0);
      expect(decVm.waterfall.remaining.paise, 0);
    });
  });
}
