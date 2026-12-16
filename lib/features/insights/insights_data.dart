// Phase 1 of AI insights: reads the figures the insights engine needs from the
// same numbers the dashboard already shows. Read-only: nothing here writes to
// the database or changes any balance.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/month.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../cashflow/cash_flow_data.dart';
import '../dashboard/providers/dashboard_providers.dart';
import '../debt/debt_inputs.dart';
import 'insights_cross_engine.dart';
import 'insights_models.dart';

class InsightsInputs {
  const InsightsInputs({
    required this.current,
    required this.previous,
    required this.history,
    required this.entries,
  });

  final MonthFigures current;

  /// The month before [current], or null if it has no entries.
  final MonthFigures? previous;

  /// Up to three months before [current], newest first.
  final List<MonthFigures> history;

  /// Spending entries of [current] (no notes or receipts).
  final List<EntryLite> entries;
}

final insightsInputsProvider = FutureProvider.autoDispose
    .family<InsightsInputs, YearMonth>((ref, ym) async {
  final auth = ref.watch(authStateProvider).valueOrNull;
  final hh = auth?.householdId ?? 'local';
  final db = ref.watch(appDatabaseProvider);

  Future<MonthFigures> figures(YearMonth m) async {
    final vm = await ref.read(dashboardProvider((m, hh)).future);
    return _figuresFor(db, vm, m, hh);
  }

  final current = await figures(ym);

  final past = <MonthFigures>[];
  for (var i = 1; i <= 3; i++) {
    past.add(await figures(ym.addMonths(-i)));
  }
  final history = past.where((f) => f.hasActivity).toList();
  final previous = past.first.hasActivity ? past.first : null;

  final entries = await _spendingEntries(db, ym, hh);

  return InsightsInputs(
    current: current,
    previous: previous,
    history: history,
    entries: entries,
  );
});

Future<MonthFigures> _figuresFor(
  AppDatabase db,
  DashboardVM vm,
  YearMonth m,
  String hh,
) async {
  final w = vm.waterfall;

  final entries = await db.entryDao.getMonth(m.toString(), householdId: hh);
  final cats = await (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(hh)))
      .get();
  final names = {for (final c in cats) c.id: c.name};

  final byCategory = <String, int>{};
  for (final e in entries) {
    if (e.kind != 'spending') continue;
    final name = names[e.categoryId] ?? 'Other';
    byCategory[name] = (byCategory[name] ?? 0) + e.amountPaise;
  }

  final now = YearMonth.now();
  final closed = vm.snapshot?.isClosed == true;
  final partial = !closed && !m.isBefore(now);

  return MonthFigures(
    label: m.toDisplayString(),
    openingPaise: w.opening.paise,
    incomePaise: w.income.paise,
    adjustmentsPaise: w.adjustments.paise,
    spendingPaise: w.spending.paise,
    protectionPaise: w.protection.paise,
    savingPaise: w.saving.paise,
    reservesPaise: w.reserves.paise,
    remainingPaise: w.remaining.paise,
    spendByCategory: byCategory,
    isPartial: partial,
  );
}

Future<List<EntryLite>> _spendingEntries(
  AppDatabase db,
  YearMonth ym,
  String hh,
) async {
  final entries = await db.entryDao.getMonth(ym.toString(), householdId: hh);
  final cats = await (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(hh)))
      .get();
  final names = {for (final c in cats) c.id: c.name};
  return [
    for (final e in entries)
      if (e.kind == 'spending' && e.parentId == null)
        EntryLite(
          categoryName: names[e.categoryId] ?? 'Other',
          amountPaise: e.amountPaise,
          date: e.entryDate,
        ),
  ];
}

// ---------------------------------------------------------------------------
// Insights that use the rest of the app. Each one is its own provider so that
// if one part cannot load, the others still show.
// ---------------------------------------------------------------------------

/// Cash-flow outlook, from the same inputs the forecast screen uses.
final cashFlowInsightProvider =
    FutureProvider.autoDispose<InsightReport>((ref) async {
  final d = await ref.watch(cashFlowInputsProvider.future);
  return CrossInsights.cashFlow(forecastFiguresFrom(
    startBalancePaise: d.startBalancePaise,
    today: d.today,
    events: d.events,
    avgDailySpendPaise: d.avgDailySpendPaise,
    loanEmiAssumed: d.loanEmiAssumed,
    cardsWithoutDueDay: d.cardsWithoutDueDay,
  ));
});

/// Debts, from the same inputs the Debt Payoff Planner uses.
final debtInsightProvider =
    FutureProvider.autoDispose<InsightReport>((ref) async {
  final inputs = await ref.watch(debtInputsProvider.future);

  final figures = <DebtFigure>[];
  final missing = <String>[];
  for (final c in inputs.cards) {
    if (c.outstandingPaise <= 0) continue;
    if (c.hasPlannerFields) {
      figures.add(DebtFigure(
        name: c.card.name,
        balancePaise: c.outstandingPaise,
        annualRateBps: c.card.annualRateBps!,
        minPaymentPaise: c.card.minPaymentPaise!,
      ));
    } else {
      missing.add(c.card.name);
    }
  }
  for (final l in inputs.loans) {
    if (l.outstandingPaise <= 0) continue;
    figures.add(DebtFigure(
      name: l.name,
      balancePaise: l.outstandingPaise,
      annualRateBps: l.annualRateBps,
      minPaymentPaise: l.emiPaise,
    ));
  }
  return CrossInsights.debts(figures, cardsMissingDetails: missing);
});

/// Saving goals, with the amount saved so far (all contributions).
final goalInsightProvider =
    FutureProvider.autoDispose<InsightReport>((ref) async {
  final auth = ref.watch(authStateProvider).valueOrNull;
  final hh = auth?.householdId ?? 'local';
  final db = ref.watch(appDatabaseProvider);

  final goals = await db.goalDao.getAllActive(householdId: hh);
  final figures = <GoalFigure>[];
  for (final g in goals) {
    final contributions = await (db.select(db.goalContributionsTable)
          ..where((c) => c.goalId.equals(g.id)))
        .get();
    final saved = contributions.fold<int>(0, (s, c) => s + c.amountPaise);
    figures.add(GoalFigure(
      name: g.name,
      targetPaise: g.targetPaise,
      savedPaise: saved,
      monthlyBudgetPaise: g.monthlyBudgetPaise,
      targetDate: g.targetDate?.toLocal(),
    ));
  }
  return CrossInsights.goals(figures, now: DateTime.now());
});
