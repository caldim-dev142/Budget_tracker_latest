import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/recurring_service.dart';
import '../../../data/local/database.dart';
import '../../auth/providers/auth_providers.dart';

/// Household the recurring UI works on (same fallback the rest of the app uses).
final recurringHouseholdIdProvider = Provider<String>((ref) {
  final auth = ref.watch(authStateProvider).valueOrNull;
  return auth?.householdId ?? 'local';
});

/// User id stamped on entries created from recurring rules.
final recurringUserIdProvider = Provider<String>((ref) {
  final auth = ref.watch(authStateProvider).valueOrNull;
  return auth?.userId ?? 'local-user';
});

/// Live list of all non-deleted recurring rules (active + paused).
final recurringRulesProvider =
    StreamProvider<List<RecurringRulesTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(recurringHouseholdIdProvider);
  return db.recurringRuleDao.watchAll(householdId);
});

/// id → name for every category of the household, archived ones included,
/// so a rule whose category was later archived still shows its name.
final recurringCategoryNamesProvider =
    StreamProvider<Map<String, String>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(recurringHouseholdIdProvider);
  return (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(householdId)))
      .watch()
      .map((rows) => {for (final c in rows) c.id: c.name});
});

/// One pending remind-mode occurrence waiting for Confirm / Skip.
class DueReminder {
  const DueReminder({required this.rule, required this.date});

  final RecurringRulesTableData rule;

  /// Scheduled occurrence date (local noon).
  final DateTime date;
}

/// All remind-mode occurrences that are due (date <= today) and not yet
/// confirmed or skipped, oldest first. Re-computes whenever a rule row changes
/// (confirm / skip / pause / sync pull all update the rule row).
final dueRemindersProvider = Provider<AsyncValue<List<DueReminder>>>((ref) {
  final rulesAsync = ref.watch(recurringRulesProvider);
  final service = ref.watch(recurringServiceProvider);
  return rulesAsync.whenData((rules) {
    final now = DateTime.now();
    final result = <DueReminder>[];
    for (final rule in rules) {
      if (!rule.isActive || rule.mode != 'remind') continue;
      for (final d in service.dueOccurrences(rule, upTo: now)) {
        result.add(DueReminder(rule: rule, date: d));
      }
    }
    result.sort((a, b) => a.date.compareTo(b.date));
    return result;
  });
});

/// Runs the auto-add generator for the current household.
///
/// Safe to call repeatedly (deterministic entry IDs + insertOrIgnore), but
/// concurrent runs are collapsed into one.
final recurringGeneratorProvider = Provider<RecurringGenerator>(
  (ref) => RecurringGenerator(ref),
);

class RecurringGenerator {
  RecurringGenerator(this._ref);

  final Ref _ref;
  Future<int>? _running;

  Future<int> run() {
    final existing = _running;
    if (existing != null) return existing;
    final future = _runOnce().whenComplete(() => _running = null);
    _running = future;
    return future;
  }

  Future<int> _runOnce() async {
    final auth = _ref.read(authStateProvider).valueOrNull;
    if (auth == null || !auth.isAuthenticated) return 0;
    try {
      return await _ref.read(recurringServiceProvider).generateDueEntries(
            householdId: auth.householdId ?? 'local',
            createdBy: auth.userId ?? 'local-user',
          );
    } catch (e, st) {
      debugPrint('[RecurringGenerator] generation failed: $e\n$st');
      return 0;
    }
  }
}
