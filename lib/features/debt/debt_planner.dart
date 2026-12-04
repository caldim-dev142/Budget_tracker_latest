/// Tier 2 #9 - Debt payoff planner (snowball vs avalanche).
///
/// Pure projection in integer paise. It never writes anything and is not part
/// of the waterfall: it only answers "if I put ₹X a month towards my debts,
/// when am I debt-free and how much interest do I pay?".
///
/// Model (stated on screen as assumptions):
/// * interest is added once a month: balance × annual rate ÷ 12, rounded to the
///   nearest paisa;
/// * every debt gets its minimum payment (card minimum / loan EMI) first;
/// * the rest of the monthly amount goes to one target debt chosen by the
///   strategy; when a debt is cleared its payment rolls on to the next;
/// * no new borrowing or card spending.
library;

enum DebtKind { card, loan }

enum PayoffStrategy {
  /// Highest interest rate first - least interest overall.
  avalanche,

  /// Smallest balance first - quickest individual wins.
  snowball,
}

class Debt {
  const Debt({
    required this.id,
    required this.name,
    required this.kind,
    required this.balancePaise,
    required this.annualRateBps,
    required this.minPaymentPaise,
  });

  final String id;
  final String name;
  final DebtKind kind;
  final int balancePaise;
  final int annualRateBps;
  final int minPaymentPaise;
}

enum PlanProblem {
  /// Nothing to plan (no debt with a balance).
  noDebts,

  /// Monthly amount is less than the sum of minimum payments.
  budgetBelowMinimums,

  /// The plan does not finish within [maxMonths] (payments too small for the interest).
  neverPaysOff,
}

class DebtPayoff {
  const DebtPayoff({required this.debt, required this.months, required this.interestPaise});
  final Debt debt;

  /// Month number (1 = this month) in which the debt reaches zero.
  final int months;
  final int interestPaise;
}

class PayoffPlan {
  const PayoffPlan({
    this.problem,
    this.months = 0,
    this.totalInterestPaise = 0,
    this.totalPaidPaise = 0,
    this.payoffs = const [],
    this.minimumsPaise = 0,
  });

  final PlanProblem? problem;
  final int months;
  final int totalInterestPaise;
  final int totalPaidPaise;

  /// In the order the debts are cleared.
  final List<DebtPayoff> payoffs;

  /// Sum of minimum payments of the debts in the plan.
  final int minimumsPaise;

  bool get ok => problem == null;
}

/// 50 years: anything longer is reported as [PlanProblem.neverPaysOff].
const maxMonths = 600;

int monthlyInterestPaise(int balancePaise, int annualRateBps) {
  if (balancePaise <= 0 || annualRateBps <= 0) return 0;
  // balance × bps / (12 × 10000), rounded half up, all integer.
  const denom = 120000;
  return (balancePaise * annualRateBps + denom ~/ 2) ~/ denom;
}

int sumMinimums(Iterable<Debt> debts) =>
    debts.where((d) => d.balancePaise > 0).fold<int>(0, (s, d) => s + d.minPaymentPaise);

List<Debt> _order(List<Debt> debts, PayoffStrategy strategy, Map<String, int> balances) {
  final list = [...debts];
  list.sort((a, b) {
    final c = strategy == PayoffStrategy.avalanche
        ? b.annualRateBps.compareTo(a.annualRateBps)
        : balances[a.id]!.compareTo(balances[b.id]!);
    if (c != 0) return c;
    // Tie-breaks keep the order stable and predictable.
    final c2 = strategy == PayoffStrategy.avalanche
        ? balances[a.id]!.compareTo(balances[b.id]!)
        : b.annualRateBps.compareTo(a.annualRateBps);
    return c2 != 0 ? c2 : a.name.compareTo(b.name);
  });
  return list;
}

/// Simulates paying [monthlyBudgetPaise] a month. Pass the minimum total as the
/// budget to see the "minimums only" plan.
PayoffPlan simulatePayoff(
  List<Debt> allDebts,
  int monthlyBudgetPaise,
  PayoffStrategy strategy,
) {
  final debts = allDebts.where((d) => d.balancePaise > 0).toList();
  if (debts.isEmpty) return const PayoffPlan(problem: PlanProblem.noDebts);
  final minimums = sumMinimums(debts);
  if (monthlyBudgetPaise < minimums) {
    return PayoffPlan(problem: PlanProblem.budgetBelowMinimums, minimumsPaise: minimums);
  }

  final balance = {for (final d in debts) d.id: d.balancePaise};
  final interest = {for (final d in debts) d.id: 0};
  final payoffs = <DebtPayoff>[];
  var totalPaid = 0;
  var month = 0;

  while (balance.values.any((b) => b > 0)) {
    month++;
    if (month > maxMonths) {
      return PayoffPlan(problem: PlanProblem.neverPaysOff, minimumsPaise: minimums);
    }
    // 1. Interest.
    for (final d in debts) {
      final b = balance[d.id]!;
      if (b <= 0) continue;
      final i = monthlyInterestPaise(b, d.annualRateBps);
      balance[d.id] = b + i;
      interest[d.id] = interest[d.id]! + i;
    }
    // 2. Minimums.
    var available = monthlyBudgetPaise;
    for (final d in debts) {
      final b = balance[d.id]!;
      if (b <= 0) continue;
      final pay = d.minPaymentPaise < b ? d.minPaymentPaise : b;
      balance[d.id] = b - pay;
      available -= pay;
      totalPaid += pay;
    }
    // 3. Extra goes to the strategy's target, rolling on as debts clear.
    for (final d in _order(debts, strategy, balance)) {
      if (available <= 0) break;
      final b = balance[d.id]!;
      if (b <= 0) continue;
      final pay = available < b ? available : b;
      balance[d.id] = b - pay;
      available -= pay;
      totalPaid += pay;
    }
    // 4. Record debts cleared this month.
    for (final d in debts) {
      if (balance[d.id]! <= 0 && !payoffs.any((p) => p.debt.id == d.id)) {
        payoffs.add(DebtPayoff(debt: d, months: month, interestPaise: interest[d.id]!));
      }
    }
  }

  return PayoffPlan(
    months: month,
    totalInterestPaise: interest.values.fold(0, (s, i) => s + i),
    totalPaidPaise: totalPaid,
    payoffs: payoffs,
    minimumsPaise: minimums,
  );
}

/// Debts whose minimum payment does not even cover one month's interest -
/// on minimums alone they never shrink.
List<Debt> debtsNotShrinking(Iterable<Debt> debts) => debts
    .where((d) => d.balancePaise > 0 && d.minPaymentPaise <= monthlyInterestPaise(d.balancePaise, d.annualRateBps))
    .toList();
