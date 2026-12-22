// Responsive smoke test: opens every main screen of the real app (real router,
// in-memory database, seeded household) at several phone and tablet sizes and
// at larger text sizes, and fails on any layout error (RenderFlex overflow,
// unbounded constraints, etc.).
//
// Run alone:  flutter test test/qa_pass/responsive_smoke_test.dart
//
// What this proves: no screen throws a layout error at these sizes with this
// sample data. What it does NOT prove: that the screens look good, that taps
// work, or anything about real devices. Look at the phone for that.
import 'package:budget_tracker/app.dart';
import 'package:budget_tracker/core/router/app_router.dart';
import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/auth/providers/auth_providers.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Device {
  const _Device(this.name, this.width, this.height, this.dpr);
  final String name;
  final double width;
  final double height;
  final double dpr;
}

const _devices = <_Device>[
  _Device('small phone 320x568', 320, 568, 2),
  _Device('phone 360x640', 360, 640, 3),
  _Device('phone 390x844', 390, 844, 3),
  _Device('large phone 412x915', 412, 915, 2.6),
  _Device('small tablet 600x960', 600, 960, 2),
  _Device('tablet 768x1024', 768, 1024, 2),
];

const _textScales = <double>[1.0, 1.6];

const _routes = <String>[
  '/dashboard',
  '/transactions',
  '/transactions/add',
  '/budget',
  '/reports',
  '/reports/range',
  '/more',
  '/notifications',
  '/more/protection',
  '/more/saving',
  '/more/cards',
  '/more/accounts',
  '/more/planning',
  '/settings',
  '/more/borrow-lending',
  '/more/recurring',
  '/more/subscriptions',
  '/more/import-csv',
  '/more/reminders',
  '/more/net-worth',
  '/more/category-rules',
  '/more/debt-planner',
  '/more/financial-calendar',
  '/more/cash-flow-forecast',
  '/more/ask',
  '/more/explain-month',
  '/more/pdf-report',
  '/more/sms-capture',
  '/guide',
];

const _household = 'hh-responsive-test';
const _user = 'user-responsive-test';

bool _isLayoutError(String text) =>
    text.contains('overflowed') ||
    text.contains('RenderFlex') ||
    text.contains('unbounded') ||
    text.contains('RenderBox was not laid out') ||
    text.contains('BoxConstraints forces an infinite') ||
    text.contains('A RenderFlex');

Future<void> _seedEntries(AppDatabase db) async {
  final cats = await (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(_household)))
      .get();
  final income = cats.firstWhere((c) => c.kind.contains('inc'),
      orElse: () => cats.first);
  final expenses = cats.where((c) => c.kind.contains('exp')).take(4).toList();
  if (expenses.isEmpty) return; // Unknown category kinds: skip sample data.
  final now = DateTime.now();
  var n = 0;
  Future<void> add(String kind, String catId, int paise, int daysAgo,
      {String? note}) async {
    n++;
    await db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
          id: 'resp-$n',
          amountPaise: paise,
          entryDate: DateTime(now.year, now.month, now.day)
              .subtract(Duration(days: daysAgo)),
          categoryId: catId,
          kind: kind,
          householdId: _household,
          createdBy: _user,
          createdAt: now,
          updatedAt: now,
          note: drift.Value(note),
        ));
  }

  await add('income', income.id, 8500000, 3, note: 'Salary');
  for (var i = 0; i < expenses.length; i++) {
    await add('expense', expenses[i].id, 125000 + i * 73333, 1 + i,
        note: 'A fairly long note to test how text wraps on narrow screens $i');
  }
}

/// Routes are tested in small groups so no single test can run long enough to
/// hit the test timeout.
const _groupSize = 5;

List<List<String>> _routeGroups() => [
      for (var i = 0; i < _routes.length; i += _groupSize)
        _routes.sublist(i, (i + _groupSize).clamp(0, _routes.length)),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final scale in _textScales) {
    for (final d in _devices) {
      for (final routes in _routeGroups()) {
      testWidgets('layout: ${d.name}, text x$scale, ${routes.first}..${routes.last}',
          timeout: const Timeout(Duration(minutes: 5)), (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'access_token': 'test-token',
          'auth_email': 'tester@example.com',
          'auth_user_id': _user,
          'auth_household_id': _household,
          'has_completed_onboarding': 'true',
          'splash_video_seen': '1',
          'app_guide_seen_$_user': 'true',
        });

        tester.view.physicalSize = Size(d.width * d.dpr, d.height * d.dpr);
        tester.view.devicePixelRatio = d.dpr;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.platformDispatcher.clearAllTestValues();
        });

        final db = AppDatabase(NativeDatabase.memory());
        await AppInitService.ensureUserHouseholdSeed(db, _household);
        await _seedEntries(db);

        final layoutErrors = <String>[];
        final otherErrors = <String>[];
        var current = 'startup';
        final originalOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          final text = details.exceptionAsString();
          final first = text.split('\n').first;
          // Say WHERE the overflow is: the source line of the widget that
          // caused it, or failing that the start of its creator chain.
          var where = '';
          try {
            final extra = details.informationCollector?.call().map((n) => n.toString()).join(' ') ?? '';
            final all = '$text $extra ${details.toDiagnosticsNode().toStringDeep()}';
            final loc = RegExp(r'lib[\\/][A-Za-z0-9_\\/.-]+\.dart:\d+:\d+').firstMatch(all);
            final creator = RegExp(r'creator: ([^\n]{0,160})').firstMatch(all);
            where = loc != null ? ' @ ${loc.group(0)}' : (creator != null ? ' @ ${creator.group(1)}' : '');
          } catch (_) {}
          final line = '$current: $first$where';
          if (_isLayoutError(text)) {
            if (!layoutErrors.contains(line)) layoutErrors.add(line);
          } else if (!otherErrors.contains(line)) {
            otherErrors.add(line);
          }
        };

        try {
          await tester.pumpWidget(ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              // No server in this test: stops the 72 pointless sync attempts (and HTTP 400 noise).
              serverUrlProvider.overrideWith((_) => ''),
            ],
            child: const BudgetTrackerApp(),
          ));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }

          final container =
              ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
          final router = container.read(appRouterProvider);

          for (final route in routes) {
            current = route;
            router.go(route);
            for (var i = 0; i < 8; i++) {
              await tester.pump(const Duration(milliseconds: 150));
            }
          }

          // Tear the app down so no timers outlive the test.
          current = 'teardown';
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
          await db.close();
        } finally {
          // Must be restored before the test body ends.
          FlutterError.onError = originalOnError;
        }

        if (otherErrors.isNotEmpty) {
          debugPrint('Non-layout messages (${d.name}, x$scale), for information:\n'
              '${otherErrors.map((e) => '  $e').join('\n')}');
        }
        expect(layoutErrors, isEmpty,
            reason: 'Layout errors on ${d.name} at text x$scale:\n'
                '${layoutErrors.join('\n')}');
      });
      }
    }
  }
}
