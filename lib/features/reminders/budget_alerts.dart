// Pure planning of "budget is 80% / 100% used" phone alerts. No database or
// plugin access here, so it is fully unit-tested.
//
// An alert is identified by (month, category, level). It is created once: the
// first time a category reaches a level in a month. The scheduler remembers
// when it was created, so reminders recalculated later never show it again.

class BudgetUsage {
  const BudgetUsage({
    required this.categoryId,
    required this.name,
    required this.budgetPaise,
    required this.spentPaise,
  });

  final String categoryId;
  final String name;
  final int budgetPaise;
  final int spentPaise;
}

/// A category that has reached a threshold this month.
class BudgetAlertCandidate {
  const BudgetAlertCandidate({
    required this.key,
    required this.name,
    required this.level,
    required this.percent,
    required this.budgetPaise,
    required this.spentPaise,
  });

  /// Stable id: month|category|level.
  final String key;
  final String name;

  /// 80 (nearly used) or 100 (used up / over).
  final int level;

  /// Whole percent of the budget used.
  final int percent;
  final int budgetPaise;
  final int spentPaise;
}

/// An alert that should be shown at [when].
class BudgetAlertDue {
  const BudgetAlertDue(this.candidate, this.when);
  final BudgetAlertCandidate candidate;
  final DateTime when;
}

class BudgetAlertResult {
  const BudgetAlertResult(this.due, this.state);

  /// Alerts to schedule now.
  final List<BudgetAlertDue> due;

  /// Updated memory: alert key → ISO time it was (or will be) shown.
  final Map<String, String> state;
}

/// Which categories are at 80 percent or more of their monthly budget.
/// Only the highest level is returned per category (100 beats 80). Categories
/// with no budget (or a budget of zero) are ignored.
List<BudgetAlertCandidate> budgetAlertCandidates(List<BudgetUsage> usage, String yearMonth) {
  final out = <BudgetAlertCandidate>[];
  for (final u in usage) {
    if (u.budgetPaise <= 0 || u.spentPaise <= 0) continue;
    final int level;
    if (u.spentPaise >= u.budgetPaise) {
      level = 100;
    } else if (u.spentPaise * 5 >= u.budgetPaise * 4) {
      level = 80;
    } else {
      continue;
    }
    out.add(BudgetAlertCandidate(
      key: '$yearMonth|${u.categoryId}|$level',
      name: u.name,
      level: level,
      percent: (u.spentPaise * 100) ~/ u.budgetPaise,
      budgetPaise: u.budgetPaise,
      spentPaise: u.spentPaise,
    ));
  }
  return out;
}

/// Decides what to show now.
///
/// * A new alert is scheduled [delay] from [now] and remembered.
/// * An alert remembered with a time still in the future is scheduled again at
///   that same time (the scheduler cancels and re-creates everything).
/// * An alert whose time has passed counts as delivered and is skipped.
/// * Memory of other months is dropped so it cannot grow forever.
BudgetAlertResult resolveBudgetAlerts({
  required List<BudgetAlertCandidate> candidates,
  required Map<String, String> state,
  required DateTime now,
  required String yearMonth,
  Duration delay = const Duration(seconds: 45),
}) {
  final next = <String, String>{
    for (final e in state.entries)
      if (e.key.startsWith('$yearMonth|')) e.key: e.value,
  };
  final due = <BudgetAlertDue>[];
  for (final c in candidates) {
    final remembered = next[c.key];
    if (remembered == null) {
      final when = now.add(delay);
      next[c.key] = when.toIso8601String();
      due.add(BudgetAlertDue(c, when));
      continue;
    }
    final when = DateTime.tryParse(remembered);
    if (when != null && when.isAfter(now)) due.add(BudgetAlertDue(c, when));
  }
  return BudgetAlertResult(due, next);
}
