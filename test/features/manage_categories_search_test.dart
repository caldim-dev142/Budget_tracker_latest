import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/core/constants/category_seed.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/settings/presentation/settings_screen.dart';

void main() {
  testWidgets('Manage Categories sheet filters seeded categories by search text',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    await db.categoryDao.upsertAll(
      buildSeedCategories('local')
          .map(
            (c) => CategoriesTableCompanion.insert(
              id: c.id,
              householdId: c.householdId,
              kind: c.kind.name,
              groupCode: Value(c.groupCode),
              name: c.name,
              needOrWant: Value(c.needOrWant?.name),
              isDeduction: Value(c.isDeduction),
              isSystem: Value(c.isSystem),
              sortOrder: Value(c.sortOrder),
            ),
          )
          .toList(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const MaterialApp(
          home: SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Manage Categories'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Manage Categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Categories'));
    await tester.pumpAndSettle();

    expect(find.text('Household Categories'), findsOneWidget);
    final searchField = find.widgetWithText(TextField, 'Search categories...');
    expect(searchField, findsOneWidget);

    await tester.enterText(searchField, 'Electricity');
    await tester.pumpAndSettle();
    expect(find.text('Electricity Bill 1'), findsOneWidget);
    expect(find.text('Hotel/Restaurant Food'), findsNothing);

    await tester.enterText(searchField, 'zzznomatchzzz');
    await tester.pumpAndSettle();
    expect(find.text('No categories match "zzznomatchzzz"'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('No categories match "zzznomatchzzz"'), findsNothing);

    await db.close();
  });
}
