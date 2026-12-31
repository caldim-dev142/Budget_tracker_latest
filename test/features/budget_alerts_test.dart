// Budget alerts (80% / 100%) and the weekly reminder.
// Run: flutter test test/features/budget_alerts_test.dart

import 'package:budget_tracker/features/reminders/budget_alerts.dart';
import 'package:budget_tracker/features/reminders/reminder_planner.dart';
import 'package:flutter_test/flutter_test.dart';

BudgetUsage _u(String id, int budget, int spent) =>
    BudgetUsage(categoryId: id, name: id.toUpperCase(), budgetPaise: budget, spentPaise: spent);

void main() {
  const ym = '2026-12';
  final now = DateTime(2026, 12, 9, 10, 0);

  group('which categories are flagged', () {
    test('below 80 percent: nothing', () {
      expect(budgetAlertCandidates([_u('food', 100000, 79999)], ym), isEmpty);
    });

    test('exactly 80 percent is level 80', () {
      final c = budgetAlertCandidates([_u('food', 100000, 80000)], ym).single;
      expect(c.level, 80);
      expect(c.percent, 80);
      expect(c.key, '2026-12|food|80');
    });

    test('exactly 100 percent and over are level 100, only that level', () {
      final list = budgetAlertCandidates([_u('a', 100000, 100000), _u('b', 100000, 150000)], ym);
      expect(list.map((c) => c.level), [100, 100]);
      expect(list.last.percent, 150);
    });

    test('no budget, zero budget or no spending is ignored', () {
      expect(budgetAlertCandidates([_u('a', 0, 500), _u('b', 100000, 0)], ym), isEmpty);
    });
  });

  group('when to alert', () {
    test('a new alert is scheduled shortly and remembered', () {
      final c = budgetAlertCandidates([_u('food', 100000, 85000)], ym);
      final r = resolveBudgetAlerts(candidates: c, state: {}, now: now, yearMonth: ym);
      expect(r.due.single.when, now.add(const Duration(seconds: 45)));
      expect(r.state.keys, ['2026-12|food|80']);
    });

    test('recalculating before it fires keeps the same time (no duplicate, no loss)', () {
      final c = budgetAlertCandidates([_u('food', 100000, 85000)], ym);
      final first = resolveBudgetAlerts(candidates: c, state: {}, now: now, yearMonth: ym);
      final again = resolveBudgetAlerts(
        candidates: c,
        state: first.state,
        now: now.add(const Duration(seconds: 10)),
        yearMonth: ym,
      );
      expect(again.due.single.when, first.due.single.when);
    });

    test('after its time has passed it is not shown again', () {
      final c = budgetAlertCandidates([_u('food', 100000, 85000)], ym);
      final first = resolveBudgetAlerts(candidates: c, state: {}, now: now, yearMonth: ym);
      final later = resolveBudgetAlerts(
        candidates: c,
        state: first.state,
        now: now.add(const Duration(minutes: 5)),
        yearMonth: ym,
      );
      expect(later.due, isEmpty);
    });

    test('going from 80 to 100 gives one more alert', () {
      final at80 = resolveBudgetAlerts(
        candidates: budgetAlertCandidates([_u('food', 100000, 85000)], ym),
        state: {},
        now: now,
        yearMonth: ym,
      );
      final at100 = resolveBudgetAlerts(
        candidates: budgetAlertCandidates([_u('food', 100000, 101000)], ym),
        state: at80.state,
        now: now.add(const Duration(hours: 3)),
        yearMonth: ym,
      );
      expect(at100.due.single.candidate.level, 100);
    });

    test('memory of other months is dropped', () {
      final r = resolveBudgetAlerts(
        candidates: const [],
        state: {'2026-11|food|80': '2026-11-20T10:00:00.000', '2026-12|x|80': '2026-12-01T10:00:00.000'},
        now: now,
        yearMonth: ym,
      );
      expect(r.state.keys, ['2026-12|x|80']);
    });
  });

  group('in the reminder plan', () {
    const on = ReminderSettings(enabled: true);
    final c = budgetAlertCandidates([_u('food', 100000, 85000), _u('fun', 50000, 60000)], ym);
    final due = resolveBudgetAlerts(candidates: c, state: {}, now: now, yearMonth: ym).due;

    test('texts say the category, percent and amounts', () {
      final plan = buildReminderPlan(settings: on, now: now, budgetAlertsDue: due, currentMonthClosed: true);
      final titles = plan.map((p) => p.title).toList();
      expect(titles, contains('FOOD budget is 85% used'));
      expect(titles, contains('FUN budget is used up'));
      final food = plan.firstWhere((p) => p.title.startsWith('FOOD'));
      expect(food.body, '₹850 of ₹1,000 spent this month');
      expect(food.route, '/budget');
    });

    test('the budget switch turns them off', () {
      final plan = buildReminderPlan(
        settings: on.copyWith(budgetAlerts: false),
        now: now,
        budgetAlertsDue: due,
        currentMonthClosed: true,
      );
      expect(plan, isEmpty);
    });

    test('the master switch turns everything off', () {
      final plan = buildReminderPlan(
        settings: const ReminderSettings(enabled: false),
        now: now,
        budgetAlertsDue: due,
      );
      expect(plan, isEmpty);
    });
  });

  group('weekly reminder', () {
    test('is off by default', () {
      expect(const ReminderSettings().weeklySummary, isFalse);
      final plan = buildReminderPlan(settings: const ReminderSettings(enabled: true), now: now, currentMonthClosed: true);
      expect(plan.where((p) => p.type == ReminderType.weekly), isEmpty);
    });

    test('when on: the next Sundays at the reminder time, with no amounts', () {
      // 9 Dec 2026 is a Wednesday, so the next Sundays are 13, 20, 27 Dec and 3 Jan.
      final plan = buildReminderPlan(
        settings: const ReminderSettings(enabled: true, weeklySummary: true),
        now: now,
        currentMonthClosed: true,
      );
      final weekly = plan.where((p) => p.type == ReminderType.weekly).toList();
      expect(weekly.map((p) => p.when), [
        DateTime(2026, 12, 13, 9),
        DateTime(2026, 12, 20, 9),
        DateTime(2026, 12, 27, 9),
        DateTime(2027, 1, 3, 9),
      ]);
      expect(weekly.every((p) => !p.body.contains('₹')), isTrue);
      expect(weekly.every((p) => p.route == '/dashboard'), isTrue);
    });
  });

  test('new settings survive encode and decode', () {
    final s = const ReminderSettings(enabled: true).copyWith(budgetAlerts: false, weeklySummary: true);
    final back = ReminderSettings.decode(s.encode());
    expect(back.budgetAlerts, isFalse);
    expect(back.weeklySummary, isTrue);
    // Old saved settings (without the new keys) get the defaults.
    final old = ReminderSettings.decode('{"enabled":true}');
    expect(old.budgetAlerts, isTrue);
    expect(old.weeklySummary, isFalse);
  });
}
