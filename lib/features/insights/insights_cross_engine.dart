// Phase 1 of AI insights: insights that use the rest of the app, not only the
// monthly waterfall: the cash-flow forecast, debts (cards and loans) and saving
// goals.
//
// Same rules as the monthly engine: read-only and pure, fixed sentences, no AI
// model, and every number written is recorded so the number check can verify
// it. Nothing here changes any data or any balance.

import '../cashflow/cash_flow_engine.dart';
import '../debt/debt_planner.dart' show monthlyInterestPaise;
import '../saving/goal_plan.dart';
import 'insights_models.dart';
import 'line_builder.dart';

// ---------------------------------------------------------------------------
// Inputs
// ---------------------------------------------------------------------------

/// A card or loan that has a balance and an interest rate.
class DebtFigure {
  const DebtFigure({
    required this.name,
    required this.balancePaise,
    required this.annualRateBps,
    required this.minPaymentPaise,
  });

  final String name;
  final int balancePaise;

  /// Yearly interest in basis points (4200 = 42%).
  final int annualRateBps;
  final int minPaymentPaise;
}

/// A saving goal and how much has been saved so far.
class GoalFigure {
  const GoalFigure({
    required this.name,
    required this.targetPaise,
    required this.savedPaise,
    required this.monthlyBudgetPaise,
    required this.targetDate,
  });

  final String name;
  final int? targetPaise;
  final int savedPaise;
  final int monthlyBudgetPaise;
  final DateTime? targetDate;
}

/// The parts of the cash-flow forecast the insights talk about.
class ForecastFigures {
  const ForecastFigures({
    required this.horizonDays,
    required this.startPaise,
    required this.lowestPaise,
    required this.lowestDate,
    required this.firstLowDate,
    required this.nextWeekOutPaise,
    required this.nextWeekInPaise,
    required this.nextWeekOutCount,
    required this.avgDailySpendPaise,
    required this.loanEmiAssumed,
    required this.cardsWithoutDueDay,
  });

  final int horizonDays;
  final int startPaise;
  final int lowestPaise;
  final DateTime lowestDate;

  /// First day the projected balance is below zero, or null.
  final DateTime? firstLowDate;

  /// Money going out in the next 7 days from bills, card dues, EMIs and
  /// repeating payments (not the everyday-spending estimate).
  final int nextWeekOutPaise;
  final int nextWeekInPaise;
  final int nextWeekOutCount;

  /// The everyday-spending estimate used in the projection.
  final int avgDailySpendPaise;
  final bool loanEmiAssumed;
  final List<String> cardsWithoutDueDay;
}

/// Builds [ForecastFigures] with the same forecast engine the forecast screen
/// uses (with the everyday-spending estimate switched on, like its default).
ForecastFigures forecastFiguresFrom({
  required int startBalancePaise,
  required DateTime today,
  required List<CashEvent> events,
  required int avgDailySpendPaise,
  required bool loanEmiAssumed,
  required List<String> cardsWithoutDueDay,
  int horizonDays = 30,
}) {
  final f = buildForecast(
    startBalancePaise: startBalancePaise,
    today: today,
    horizonDays: horizonDays,
    events: events,
    dailySpendPaise: avgDailySpendPaise,
  );

  final start = dateOnly(today);
  final weekEnd = addDays(start, 7);
  var out = 0;
  var inflow = 0;
  var outCount = 0;
  for (final e in events) {
    final d = dateOnly(e.date);
    if (d.isBefore(start) || d.isAfter(weekEnd)) continue;
    if (e.amountPaise < 0) {
      out += -e.amountPaise;
      outCount++;
    } else {
      inflow += e.amountPaise;
    }
  }

  return ForecastFigures(
    horizonDays: horizonDays,
    startPaise: f.startPaise,
    lowestPaise: f.lowestPaise,
    lowestDate: f.lowestDate,
    firstLowDate: f.firstLowDate,
    nextWeekOutPaise: out,
    nextWeekInPaise: inflow,
    nextWeekOutCount: outCount,
    avgDailySpendPaise: avgDailySpendPaise,
    loanEmiAssumed: loanEmiAssumed,
    cardsWithoutDueDay: cardsWithoutDueDay,
  );
}

// ---------------------------------------------------------------------------
// Engine
// ---------------------------------------------------------------------------

class CrossInsights {
  CrossInsights._();

  // ----- Cash-flow outlook -------------------------------------------------

  static InsightReport cashFlow(ForecastFigures f) {
    const title = 'Cash-flow outlook';
    final lines = <InsightLine>[];

    if (f.firstLowDate != null && f.lowestPaise < 0) {
      final l = LineBuilder();
      lines.add(l.build(
        'Your balance is projected to go below zero on '
        '${dayMonth(f.firstLowDate!)}, and to reach ${l.m(f.lowestPaise)} '
        'below zero on ${dayMonth(f.lowestDate)}.',
        InsightTone.watch,
      ));
    } else {
      final l = LineBuilder();
      lines.add(l.build(
        'No low-balance day is projected in the next ${f.horizonDays} days. '
        'The lowest projected balance is ${l.m(f.lowestPaise)} on '
        '${dayMonth(f.lowestDate)}.',
        InsightTone.good,
      ));
    }

    if (f.nextWeekOutCount > 0 || f.nextWeekInPaise > 0) {
      final l = LineBuilder();
      final parts = <String>[];
      if (f.nextWeekOutCount > 0) {
        parts.add('${l.m(f.nextWeekOutPaise)} going out across '
            '${f.nextWeekOutCount} '
            '${f.nextWeekOutCount == 1 ? 'payment' : 'payments'}');
      }
      if (f.nextWeekInPaise > 0) {
        parts.add('${l.m(f.nextWeekInPaise)} coming in');
      }
      lines.add(l.build(
        'In the next 7 days: ${parts.join(' and ')}.',
        InsightTone.info,
      ));
    }

    final notes = <String>[];
    final a = LineBuilder();
    if (f.avgDailySpendPaise > 0) {
      notes.add('about ${a.m(f.avgDailySpendPaise)} a day of everyday spending');
    }
    if (f.loanEmiAssumed) {
      notes.add('loan EMIs falling on the 5th of each month');
    }
    if (notes.isNotEmpty) {
      lines.add(a.build(
        'This is an estimate. It assumes ${notes.join(' and ')}.',
        InsightTone.info,
      ));
    }

    if (f.cardsWithoutDueDay.isNotEmpty) {
      final n = f.cardsWithoutDueDay.length;
      lines.add(InsightLine(
        text: '$n ${n == 1 ? 'card owes' : 'cards owe'} money but '
            '${n == 1 ? 'has' : 'have'} no due day set, so '
            '${n == 1 ? 'its bill is' : 'their bills are'} missing from the '
            'forecast: ${f.cardsWithoutDueDay.join(', ')}.',
        tone: InsightTone.watch,
      ));
    }

    return InsightReport(title: title, lines: lines);
  }

  // ----- Debts -------------------------------------------------------------

  static InsightReport debts(
    List<DebtFigure> debts, {
    List<String> cardsMissingDetails = const [],
  }) {
    const title = 'Debts';
    final active = debts.where((d) => d.balancePaise > 0).toList();
    final lines = <InsightLine>[];

    if (active.isEmpty && cardsMissingDetails.isEmpty) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'No card or loan balances are being tracked.',
          tone: InsightTone.info,
        ),
      ]);
    }

    if (active.isNotEmpty) {
      final total = active.fold<int>(0, (s, d) => s + d.balancePaise);
      final n = active.length;
      final t = LineBuilder();
      lines.add(t.build(
        'You owe ${t.m(total)} across $n ${n == 1 ? 'card or loan' : 'cards and loans'}.',
        InsightTone.watch,
      ));

      final interest = active.fold<int>(
          0, (s, d) => s + monthlyInterestPaise(d.balancePaise, d.annualRateBps));
      if (interest > 0) {
        final i = LineBuilder();
        lines.add(i.build(
          'That costs about ${i.m(interest)} a month in interest.',
          InsightTone.watch,
        ));
      }

      final byRate = active.where((d) => d.annualRateBps > 0).toList()
        ..sort((a, b) {
          final r = b.annualRateBps.compareTo(a.annualRateBps);
          if (r != 0) return r;
          final bal = b.balancePaise.compareTo(a.balancePaise);
          return bal != 0 ? bal : a.name.compareTo(b.name);
        });
      if (byRate.isNotEmpty) {
        final top = byRate.first;
        final h = LineBuilder();
        lines.add(h.build(
          'The highest rate is ${top.name}: ${h.rate(top.annualRateBps)} a '
          'year on ${h.m(top.balancePaise)}.',
          InsightTone.info,
        ));
      }

      final mins = active.fold<int>(0, (s, d) => s + d.minPaymentPaise);
      if (mins > 0) {
        final m = LineBuilder();
        lines.add(m.build(
          'Minimum payments add up to ${m.m(mins)} a month.',
          InsightTone.info,
        ));
      }
    }

    if (cardsMissingDetails.isNotEmpty) {
      final n = cardsMissingDetails.length;
      lines.add(InsightLine(
        text: '$n ${n == 1 ? 'card owes' : 'cards owe'} money but '
            '${n == 1 ? 'has' : 'have'} no interest rate or minimum payment, '
            'so ${n == 1 ? 'it is' : 'they are'} left out of the debt plan: '
            '${cardsMissingDetails.join(', ')}.',
        tone: InsightTone.watch,
      ));
    }

    return InsightReport(title: title, lines: lines);
  }

  // ----- Saving goals ------------------------------------------------------

  static InsightReport goals(List<GoalFigure> goals, {required DateTime now}) {
    const title = 'Saving goals';
    final withTarget =
        goals.where((g) => (g.targetPaise ?? 0) > 0).toList();
    if (withTarget.isEmpty) {
      return const InsightReport(title: title, lines: [
        InsightLine(
          text: 'No saving goal has a target amount yet.',
          tone: InsightTone.info,
        ),
      ]);
    }

    // Goals that need attention first, finished goals last.
    int rank(GoalPlanStatus s) => switch (s) {
          GoalPlanStatus.behind => 0,
          GoalPlanStatus.overdue => 1,
          GoalPlanStatus.noDate => 2,
          GoalPlanStatus.onTrack => 3,
          GoalPlanStatus.reached => 4,
          GoalPlanStatus.noTarget => 5,
        };

    final planned = <(GoalFigure, GoalPlan)>[
      for (final g in withTarget)
        (
          g,
          planGoal(
            targetPaise: g.targetPaise,
            savedPaise: g.savedPaise,
            monthlyBudgetPaise: g.monthlyBudgetPaise,
            targetDate: g.targetDate,
            now: now,
          ),
        ),
    ]..sort((a, b) {
        final r = rank(a.$2.status).compareTo(rank(b.$2.status));
        return r != 0 ? r : a.$1.name.compareTo(b.$1.name);
      });

    final lines = <InsightLine>[];
    for (final (g, plan) in planned.take(6)) {
      final l = LineBuilder();
      switch (plan.status) {
        case GoalPlanStatus.behind:
          lines.add(l.build(
            '${g.name} needs ${l.m(plan.neededPerMonthPaise!)} a month to save '
            'the remaining ${l.m(plan.remainingPaise)} by '
            '${monthYear(g.targetDate!)}, but the monthly budget is '
            '${l.m(g.monthlyBudgetPaise)}.',
            InsightTone.watch,
          ));
        case GoalPlanStatus.overdue:
          lines.add(l.build(
            '${g.name}: the target date (${monthYear(g.targetDate!)}) has '
            'passed with ${l.m(plan.remainingPaise)} still to save.',
            InsightTone.watch,
          ));
        case GoalPlanStatus.noDate:
          final finish = plan.projectedFinish;
          if (finish != null) {
            lines.add(l.build(
              '${g.name}: ${l.m(plan.remainingPaise)} to go. At '
              '${l.m(g.monthlyBudgetPaise)} a month it finishes in '
              '${monthYear(finish)}.',
              InsightTone.info,
            ));
          } else {
            lines.add(l.build(
              '${g.name}: ${l.m(plan.remainingPaise)} to go, and no monthly '
              'budget is set.',
              InsightTone.info,
            ));
          }
        case GoalPlanStatus.onTrack:
          lines.add(l.build(
            '${g.name} is on track: ${l.m(plan.remainingPaise)} to go by '
            '${monthYear(g.targetDate!)}, which needs '
            '${l.m(plan.neededPerMonthPaise!)} a month.',
            InsightTone.good,
          ));
        case GoalPlanStatus.reached:
          lines.add(l.build(
            '${g.name}: target reached, ${l.m(g.targetPaise!)} saved.',
            InsightTone.good,
          ));
        case GoalPlanStatus.noTarget:
          break;
      }
    }
    return InsightReport(title: title, lines: lines);
  }
}
