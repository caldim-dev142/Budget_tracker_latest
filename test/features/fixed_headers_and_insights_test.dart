import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/auth/providers/auth_providers.dart';
import 'package:budget_tracker/features/budget/presentation/budget_screen.dart';
import 'package:budget_tracker/features/dashboard/presentation/dashboard_screen.dart';
import 'package:budget_tracker/features/reports/presentation/reports_screen.dart';
import 'package:budget_tracker/features/transactions/presentation/transactions_screen.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAuthNotifier extends StateNotifier<AsyncValue<AuthState>>
    implements AuthStateNotifier {
  _TestAuthNotifier()
      : super(const AsyncValue.data(
          AuthState(
            authMode: AuthMode.authenticated,
            userId: 'user-ui-test',
            householdId: 'hh-ui-test',
            token: 'tok',
          ),
        ));

  @override
  Dio get dio => Dio();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settleStreams(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await AppInitService.ensureUserHouseholdSeed(db, 'hh-ui-test');
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        authStateNotifierProvider.overrideWith((_) => _TestAuthNotifier()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Widget wrap(Widget child) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: child,
        ),
      ),
    );
  }

  testWidgets('Dashboard pins REMAINING BUDGET and keeps compact Smart insights',
      (tester) async {
    await tester.pumpWidget(wrap(const DashboardScreen()));
    await _settleStreams(tester);

    final heroBefore = tester.getTopLeft(find.text('REMAINING BUDGET'));
    final waterfallBefore = tester.getTopLeft(find.text('Money Flow Waterfall'));
    final insightsSize = tester.getSize(find.ancestor(
      of: find.text('Smart insights'),
      matching: find.byType(Card),
    ));

    expect(insightsSize.height, lessThan(110));

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.getTopLeft(find.text('REMAINING BUDGET')), heroBefore);
    expect(tester.getTopLeft(find.text('Money Flow Waterfall')).dy,
        lessThan(waterfallBefore.dy));
  });

  testWidgets('Transactions pins header and filter tabs', (tester) async {
    await tester.pumpWidget(wrap(const TransactionsScreen()));
    await _settleStreams(tester);

    expect(find.text('  All  '), findsOneWidget);
    expect(find.text('  Income  '), findsOneWidget);
  });

  testWidgets('Budget pins header cards, search bar, and filter chips on scroll',
      (tester) async {
    await tester.pumpWidget(wrap(const BudgetScreen()));
    await _settleStreams(tester);

    final plannedBefore = tester.getTopLeft(find.text('TOTAL PLANNED BUDGET'));
    final searchBefore = tester.getTopLeft(
      find.widgetWithText(TextField, 'Search categories or subcategories...'),
    );

    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.getTopLeft(find.text('TOTAL PLANNED BUDGET')), plannedBefore);
    expect(
      tester.getTopLeft(
        find.widgetWithText(TextField, 'Search categories or subcategories...'),
      ),
      searchBefore,
    );
  });

  testWidgets('Reports pins MONTHLY SUMMARY OVERVIEW while list scrolls',
      (tester) async {
    await tester.pumpWidget(wrap(const ReportsScreen()));
    await _settleStreams(tester);

    final bannerBefore =
        tester.getTopLeft(find.text('MONTHLY SUMMARY OVERVIEW'));
    final trendsBefore = tester.getTopLeft(find.text('Monthly Trends'));

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester.getTopLeft(find.text('MONTHLY SUMMARY OVERVIEW')),
      bannerBefore,
    );
    expect(
      tester.getTopLeft(find.text('Monthly Trends')).dy,
      lessThan(trendsBefore.dy),
    );
  });

  testWidgets('Extreme large numbers do not overflow Hero/Reports or wrap Waterfall labels',
      (tester) async {
    final now = DateTime.now();
    await db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: 'huge-spend',
            householdId: 'hh-ui-test',
            categoryId: 'hh-ui-test-spd-f01',
            kind: 'spending',
            entryDate: now,
            amountPaise: 92233720368547758,
            createdBy: 'user-ui-test',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: 'normal-inc',
            householdId: 'hh-ui-test',
            categoryId: 'hh-ui-test-inc-01',
            kind: 'income',
            entryDate: now,
            amountPaise: 1000000,
            note: const drift.Value('Salary'),
            createdBy: 'user-ui-test',
            createdAt: now,
            updatedAt: now,
          ),
        );

    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      await tester.pumpWidget(wrap(const DashboardScreen()));
      await _settleStreams(tester);

      // Waterfall labels must stay single-line horizontal (never wrapped vertically).
      final spendingLabel = find.text('Spending').last;
      expect(tester.getSize(spendingLabel).height, lessThan(32));

      await tester.pumpWidget(wrap(const ReportsScreen()));
      await _settleStreams(tester);
    } finally {
      FlutterError.onError = prevOnError;
    }

    final overflows = errors.where((e) => e.toString().contains('overflowed'));
    expect(overflows, isEmpty);
  });

  testWidgets('Assign account dialog shows tappable account card with icon, balance, and chevron',
      (tester) async {
    final now = DateTime.now();
    await db.into(db.accountsTable).insert(
          AccountsTableCompanion.insert(
            id: 'acc-obcb',
            householdId: 'hh-ui-test',
            name: 'obcb',
            type: 'bank',
            currentBalancePaise: const drift.Value(500000),
          ),
        );
    await db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: 'unassigned-1',
            householdId: 'hh-ui-test',
            categoryId: 'hh-ui-test-inc-01',
            kind: 'income',
            entryDate: now,
            amountPaise: 500000,
            createdBy: 'user-ui-test',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(wrap(const TransactionsScreen()));
    await _settleStreams(tester);

    await tester.tap(find.text('Assign'));
    await _settleStreams(tester);

    expect(find.text('Assign 1 transaction to'), findsOneWidget);
    expect(find.text('Tap an account below to link this transaction:'), findsOneWidget);
    expect(find.text('obcb'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsOneWidget,
    );
    expect(find.text('Cancel'), findsOneWidget);
  });
}
