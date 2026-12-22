import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/core/constants/category_seed.dart';
import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/domain/entities/entry.dart';

void main() {
  group('User-friendly Adjustment category labels', () {
    test('buildSeedCategories gives clear (+) / (-) labels and preserves 4 add / 2 subtract', () {
      final adj = buildSeedCategories('hh-1')
          .where((c) => c.kind == EntryKind.adjustment)
          .toList();
      expect(adj, hasLength(6));
      expect(adj.where((c) => !c.isDeduction).map((c) => c.id), [
        'adj-01',
        'adj-02',
        'adj-03',
        'adj-04',
      ]);
      expect(adj.where((c) => c.isDeduction).map((c) => c.id), [
        'adj-05',
        'adj-06',
      ]);
      for (final c in adj.where((c) => !c.isDeduction)) {
        expect(c.name, endsWith('(+)'));
      }
      for (final c in adj.where((c) => c.isDeduction)) {
        expect(c.name, endsWith('(-)'));
      }
    });

    test('AppInitService upgrades legacy adjustment names while keeping custom edits', () async {
      final db = AppDatabase(NativeDatabase.memory());
      const hh = 'hh-upgrade';

      await db.categoryDao.upsertAll([
        CategoriesTableCompanion.insert(
          id: '$hh-adj-01',
          householdId: hh,
          kind: 'adjustment',
          name: 'Custom Card Note',
          isDeduction: const Value(false),
        ),
        CategoriesTableCompanion.insert(
          id: '$hh-adj-02',
          householdId: hh,
          kind: 'adjustment',
          name: 'Borrow/Return(-)',
          isDeduction: const Value(false),
        ),
        CategoriesTableCompanion.insert(
          id: '$hh-adj-05',
          householdId: hh,
          kind: 'adjustment',
          name: 'Lending/Return(-)',
          isDeduction: const Value(false),
        ),
        CategoriesTableCompanion.insert(
          id: '$hh-adj-06',
          householdId: hh,
          kind: 'adjustment',
          name: 'Others(Outflow)',
          isDeduction: const Value(false),
        ),
      ]);

      await AppInitService.ensureUserHouseholdSeed(db, hh);

      final rows = await db.categoryDao.getAllActive(householdId: hh);
      final byId = {for (final r in rows) r.id: r};

      expect(byId['$hh-adj-01']!.name, 'Custom Card Note');
      expect(byId['$hh-adj-02']!.name, 'Borrowed / Received Back (+)');
      expect(byId['$hh-adj-02']!.isDeduction, isFalse);
      expect(byId['$hh-adj-05']!.name, 'Lent Out / Repaid (-)');
      expect(byId['$hh-adj-05']!.isDeduction, isTrue);
      expect(byId['$hh-adj-06']!.name, 'Other Deductions (-)');
      expect(byId['$hh-adj-06']!.isDeduction, isTrue);

      await db.close();
    });
  });
}
