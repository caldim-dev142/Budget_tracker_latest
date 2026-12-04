/// Tier 2 #10 - Saving goal target date + "needed per month".
///
/// Pure, integer-paise helper. It only DESCRIBES a goal; it never changes the
/// goal's monthly budget, the waterfall or any balance. The UI may offer the
/// user a button to adopt the suggested amount, which is an explicit edit.
library;

enum GoalPlanStatus {
  /// No target amount set - nothing to plan.
  noTarget,

  /// Target amount set but no date - we can only show the finish month at the
  /// current monthly budget.
  noDate,

  /// Already saved the target (or more).
  reached,

  /// Target date's month is already over and the target is not reached.
  overdue,

  /// Current monthly budget is enough to reach the target by the date.
  onTrack,

  /// Current monthly budget is NOT enough.
  behind,
}

class GoalPlan {
  const GoalPlan({
    required this.status,
    required this.remainingPaise,
    this.monthsLeft,
    this.neededPerMonthPaise,
    this.projectedFinish,
  });

  final GoalPlanStatus status;

  /// target - saved, never negative. 0 when there is no target.
  final int remainingPaise;

  /// Months from the current month up to and INCLUDING the target month.
  final int? monthsLeft;

  /// remaining / monthsLeft, rounded UP to the next rupee so the goal is
  /// never missed by rounding.
  final int? neededPerMonthPaise;

  /// Month (1st of month) in which the goal is reached if the user keeps
  /// saving the current monthly budget. Null when monthly budget is 0.
  final DateTime? projectedFinish;
}

/// Number of calendar months from [from]'s month to [to]'s month, inclusive.
/// Same month => 1. Earlier month => 0 or negative.
int monthsInclusive(DateTime from, DateTime to) =>
    (to.year * 12 + to.month) - (from.year * 12 + from.month) + 1;

int _ceilDiv(int a, int b) => (a + b - 1) ~/ b;

GoalPlan planGoal({
  required int? targetPaise,
  required int savedPaise,
  required int monthlyBudgetPaise,
  required DateTime? targetDate,
  required DateTime now,
}) {
  if (targetPaise == null || targetPaise <= 0) {
    return const GoalPlan(status: GoalPlanStatus.noTarget, remainingPaise: 0);
  }
  final remaining = targetPaise - savedPaise;
  if (remaining <= 0) {
    return const GoalPlan(status: GoalPlanStatus.reached, remainingPaise: 0);
  }

  DateTime? finish;
  if (monthlyBudgetPaise > 0) {
    final months = _ceilDiv(remaining, monthlyBudgetPaise);
    // This month counts as month 1.
    finish = DateTime(now.year, now.month + months - 1, 1);
  }

  if (targetDate == null) {
    return GoalPlan(
      status: GoalPlanStatus.noDate,
      remainingPaise: remaining,
      projectedFinish: finish,
    );
  }

  final monthsLeft = monthsInclusive(now, targetDate);
  if (monthsLeft <= 0) {
    return GoalPlan(
      status: GoalPlanStatus.overdue,
      remainingPaise: remaining,
      monthsLeft: 0,
      projectedFinish: finish,
    );
  }

  // Round up to whole rupees: never suggest a figure that falls short.
  final rawNeeded = _ceilDiv(remaining, monthsLeft);
  final needed = _ceilDiv(rawNeeded, 100) * 100;

  return GoalPlan(
    status: monthlyBudgetPaise >= rawNeeded ? GoalPlanStatus.onTrack : GoalPlanStatus.behind,
    remainingPaise: remaining,
    monthsLeft: monthsLeft,
    neededPerMonthPaise: needed,
    projectedFinish: finish,
  );
}
