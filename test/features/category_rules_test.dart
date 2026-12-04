// Auto-categorisation rules (Tier 2 #11).
// Run: flutter test test/features/category_rules_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/categorize/category_rules.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_parser.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_service.dart';

CategoryRulesTableData rule(String id, String pattern, String kind, String cat, {DateTime? updated, DateTime? deleted}) =>
    CategoryRulesTableData(
      id: id,
      householdId: 'hh',
      pattern: pattern,
      kind: kind,
      categoryId: cat,
      updatedAt: updated ?? DateTime.utc(2026, 12, 1),
      deletedAt: deleted,
    );

void main() {
  group('matching (pure)', () {
    test('normalisation and validation', () {
      expect(normalizeForMatch('  SWIGGY   Instamart '), 'swiggy instamart');
      expect(validatePattern('ab'), isNotNull);
      expect(validatePattern('uber'), isNull);
      expect(validatePattern('x' * 61), isNotNull);
    });

    test('case-insensitive contains, kind must match', () {
      final m = CategoryMatcher([rule('1', 'swiggy', 'spending', 'food')]);
      expect(m.match('UPI-SWIGGY-BLR-123', 'spending')?.categoryId, 'food');
      expect(m.match('UPI-SWIGGY-BLR-123', 'income'), isNull);
      expect(m.match('', 'spending'), isNull);
      expect(m.match(null, 'spending'), isNull);
    });

    test('longest pattern wins; newest wins a tie; deleted rules ignored', () {
      final m = CategoryMatcher([
        rule('1', 'swiggy', 'spending', 'food'),
        rule('2', 'swiggy instamart', 'spending', 'groceries'),
        rule('3', 'uber', 'spending', 'travel', updated: DateTime.utc(2026, 1, 1)),
        rule('4', 'uber', 'spending', 'office', updated: DateTime.utc(2026, 6, 1)),
        rule('5', 'zomato', 'spending', 'food', deleted: DateTime.utc(2026, 6, 1)),
      ]);
      expect(m.match('Swiggy Instamart order', 'spending')?.categoryId, 'groceries');
      expect(m.match('swiggy dinner', 'spending')?.categoryId, 'food');
      expect(m.match('UBER TRIP', 'spending')?.categoryId, 'office');
      expect(m.match('zomato', 'spending'), isNull);
    });

    test('rules pointing at archived / missing categories are ignored', () {
      final m = CategoryMatcher([rule('1', 'swiggy', 'spending', 'gone')], validCategoryIds: {'food'});
      expect(m.isEmpty, isTrue);
      expect(m.match('swiggy', 'spending'), isNull);
    });
  });

  group('storage', () {
    late AppDatabase db;
    setUp(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
      for (final c in [('food', 'spending'), ('travel', 'spending'), ('misc', 'spending'), ('salary', 'income')]) {
        await db.into(db.categoriesTable).insert(
              CategoriesTableCompanion.insert(id: c.$1, householdId: 'hh', kind: c.$2, name: c.$1),
            );
      }
    });
    tearDown(() => db.close());

    test('save normalises, same text+kind retargets instead of duplicating', () async {
      final a = await saveCategoryRule(db, householdId: 'hh', pattern: ' Swiggy ', kind: 'spending', categoryId: 'food');
      final b = await saveCategoryRule(db, householdId: 'hh', pattern: 'SWIGGY', kind: 'spending', categoryId: 'travel');
      expect(b, a);
      final rules = await loadCategoryRules(db, 'hh');
      expect(rules, hasLength(1));
      expect(rules.single.pattern, 'swiggy');
      expect(rules.single.categoryId, 'travel');
    });

    test('editing a rule into the text of another merges them', () async {
      final a = await saveCategoryRule(db, householdId: 'hh', pattern: 'uber', kind: 'spending', categoryId: 'travel');
      final b = await saveCategoryRule(db, householdId: 'hh', pattern: 'ola', kind: 'spending', categoryId: 'misc');
      final kept = await saveCategoryRule(db, householdId: 'hh', id: b, pattern: 'uber', kind: 'spending', categoryId: 'misc');
      expect(kept, a);
      final live = await loadCategoryRules(db, 'hh');
      expect(live, hasLength(1));
      expect(live.single.categoryId, 'misc');
    });

    test('invalid input is refused', () async {
      await expectLater(
        saveCategoryRule(db, householdId: 'hh', pattern: 'a', kind: 'spending', categoryId: 'food'),
        throwsA(isA<RuleValidationException>()),
      );
      await expectLater(
        saveCategoryRule(db, householdId: 'hh', pattern: 'swiggy', kind: 'saving', categoryId: 'food'),
        throwsA(isA<RuleValidationException>()),
      );
    });

    test('delete is soft (syncs) and undo restores', () async {
      final id = await saveCategoryRule(db, householdId: 'hh', pattern: 'swiggy', kind: 'spending', categoryId: 'food');
      await deleteCategoryRule(db, id);
      expect(await loadCategoryRules(db, 'hh'), isEmpty);
      final row = await (db.select(db.categoryRulesTable)..where((r) => r.id.equals(id))).getSingle();
      expect(row.deletedAt, isNotNull);
      await restoreCategoryRule(db, id);
      expect(await loadCategoryRules(db, 'hh'), hasLength(1));
    });

    test('pull merge is last-write-wins on updatedAt', () async {
      final id = await saveCategoryRule(db, householdId: 'hh', pattern: 'swiggy', kind: 'spending', categoryId: 'food',
          now: DateTime.utc(2026, 12, 4, 10));
      // Older server copy: ignored.
      await mergePulledCategoryRules(db, 'hh', [
        {'id': id, 'pattern': 'swiggy', 'kind': 'spending', 'categoryId': 'travel', 'updatedAt': '2026-12-04T09:00:00.000Z'},
      ]);
      expect((await loadCategoryRules(db, 'hh')).single.categoryId, 'food');
      // Newer deletion from another phone: applied.
      await mergePulledCategoryRules(db, 'hh', [
        {'id': id, 'pattern': 'swiggy', 'kind': 'spending', 'categoryId': 'food', 'updatedAt': '2026-12-04T11:00:00.000Z',
         'deletedAt': '2026-12-04T11:00:00.000Z'},
      ]);
      expect(await loadCategoryRules(db, 'hh'), isEmpty);
    });

    test('CSV import uses the rule category per row, default for the rest', () async {
      await saveCategoryRule(db, householdId: 'hh', pattern: 'swiggy', kind: 'spending', categoryId: 'food');
      final matcher = await loadCategoryMatcher(db, 'hh');
      final service = CsvImportService(db);
      final rows = mapRows(
        parseCsv('Date,Desc,Amount\n12/10/2026,UPI SWIGGY 123,-450\n13/10/2026,Hardware store,-200\n14/10/2026,Salary,50000'),
        const CsvMapping(
          hasHeader: true,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.dmy,
          layout: AmountLayout.signed,
          amountCol: 2,
        ),
      );
      final preview = await service.annotate(rows, householdId: 'hh', matcher: matcher);
      expect(preview[0].ruleCategoryId, 'food');
      expect(preview[1].ruleCategoryId, isNull);
      await service.import(
        rows: preview,
        householdId: 'hh',
        userId: 'u',
        spendingCategoryId: 'misc',
        incomeCategoryId: 'salary',
      );
      final entries = await db.select(db.entriesTable).get();
      expect(entries.firstWhere((e) => e.note == 'UPI SWIGGY 123').categoryId, 'food');
      expect(entries.firstWhere((e) => e.note == 'Hardware store').categoryId, 'misc');
      expect(entries.firstWhere((e) => e.note == 'Salary').categoryId, 'salary');
      // Amounts are untouched by categorisation.
      expect(entries.firstWhere((e) => e.note == 'UPI SWIGGY 123').amountPaise, 45000);
    });
  });
}
