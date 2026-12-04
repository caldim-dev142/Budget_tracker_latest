import 'package:budget_tracker/features/saving/goal_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 4);

  test('no target -> noTarget', () {
    final p = planGoal(targetPaise: null, savedPaise: 0, monthlyBudgetPaise: 500000, targetDate: DateTime(2027, 6, 1), now: now);
    expect(p.status, GoalPlanStatus.noTarget);
  });

  test('reached when saved >= target', () {
    final p = planGoal(targetPaise: 100000, savedPaise: 100000, monthlyBudgetPaise: 0, targetDate: null, now: now);
    expect(p.status, GoalPlanStatus.reached);
    expect(p.remainingPaise, 0);
  });

  test('needed per month counts this month and rounds UP to whole rupees', () {
    // ₹1,00,000 remaining, Dec 2026..Feb 2027 = 3 months -> 33,333.33.. -> ₹33,334
    final p = planGoal(
      targetPaise: 10000000,
      savedPaise: 0,
      monthlyBudgetPaise: 0,
      targetDate: DateTime(2027, 2, 15, 12),
      now: now,
    );
    expect(p.monthsLeft, 3);
    expect(p.neededPerMonthPaise, 3333400);
    expect(p.neededPerMonthPaise! * 3 >= 10000000, isTrue);
    expect(p.status, GoalPlanStatus.behind);
  });

  test('onTrack when monthly budget covers the need', () {
    final p = planGoal(
      targetPaise: 1200000,
      savedPaise: 0,
      monthlyBudgetPaise: 100000,
      targetDate: DateTime(2027, 11, 30, 12), // 12 months incl. Dec 2026
      now: now,
    );
    expect(p.monthsLeft, 12);
    expect(p.neededPerMonthPaise, 100000);
    expect(p.status, GoalPlanStatus.onTrack);
  });

  test('target in the current month -> 1 month left', () {
    final p = planGoal(targetPaise: 50000, savedPaise: 20000, monthlyBudgetPaise: 0, targetDate: DateTime(2026, 12, 31, 12), now: now);
    expect(p.monthsLeft, 1);
    expect(p.neededPerMonthPaise, 30000);
  });

  test('past target month and not reached -> overdue', () {
    final p = planGoal(targetPaise: 50000, savedPaise: 0, monthlyBudgetPaise: 10000, targetDate: DateTime(2026, 11, 30, 12), now: now);
    expect(p.status, GoalPlanStatus.overdue);
    expect(p.remainingPaise, 50000);
  });

  test('projected finish month at current budget (crosses the year)', () {
    // 25,000 left at 10,000/mo -> 3 months: Dec, Jan, Feb -> Feb 2027
    final p = planGoal(targetPaise: 30000, savedPaise: 5000, monthlyBudgetPaise: 10000, targetDate: null, now: now);
    expect(p.status, GoalPlanStatus.noDate);
    expect(p.projectedFinish, DateTime(2027, 2, 1));
  });

  test('no monthly budget and no date -> no projection', () {
    final p = planGoal(targetPaise: 30000, savedPaise: 0, monthlyBudgetPaise: 0, targetDate: null, now: now);
    expect(p.projectedFinish, isNull);
  });

  test('monthsInclusive', () {
    expect(monthsInclusive(DateTime(2026, 12, 31), DateTime(2026, 12, 1)), 1);
    expect(monthsInclusive(DateTime(2026, 12, 1), DateTime(2027, 1, 1)), 2);
    expect(monthsInclusive(DateTime(2026, 12, 1), DateTime(2026, 11, 30)), 0);
  });
}
