// Tier 3: reads the data the Financial Calendar and Cash-flow Forecast need
// and turns it into dated [CashEvent]s. Read-only: nothing here writes to the
// database or changes any balance.

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/recurring_service.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../reminders/reminder_scheduler.dart';
import 'cash_flow_engine.dart';

/// Loan EMIs have no due day stored yet, so the forecast assumes this day.
const int kAssumedEmiDay = 5;

/// How many days ahead the calendar and forecast can look.
const int kCashFlowHorizonDays = 95;

class CashFlowInputs {
  const CashFlowInputs({
    required this.today,
    required this.startBalancePaise,
    required this.events,
    required this.avgDailySpendPaise,
    required this.cardsWithoutDueDay,
    required this.loanEmiAssumed,
  });

  final DateTime today;

  /// Money in all active bank and cash accounts right now.
  final int startBalancePaise;
  final List<CashEvent> events;

  /// Average daily spending over the last 60 days (an estimate).
  final int avgDailySpendPaise;

  /// Cards that owe money but have no payment due day set (so they are missing).
  final List<String> cardsWithoutDueDay;

  /// True when at least one loan EMI is included using [kAssumedEmiDay].
  final bool loanEmiAssumed;
}

final cashFlowInputsProvider =
    FutureProvider.autoDispose<CashFlowInputs>((ref) async {
  final auth = ref.watch(authStateProvider).valueOrNull;
  final hh = auth?.householdId ?? 'local';
  final db = ref.watch(appDatabaseProvider);
  final settings = ref.watch(reminderSettingsProvider);
  return loadCashFlowInputs(
    db: db,
    householdId: hh,
    cardDueDays: settings.cardDueDays,
    now: DateTime.now(),
  );
});

Future<CashFlowInputs> loadCashFlowInputs({
  required AppDatabase db,
  required String householdId,
  required Map<String, int> cardDueDays,
  required DateTime now,
  int horizonDays = kCashFlowHorizonDays,
}) async {
  final today = dateOnly(now);
  final end = addDays(today, horizonDays);
  final events = <CashEvent>[];

  // Money available now.
  final accounts =
      await db.accountDao.watchActiveAccounts(householdId: householdId).first;
  var start = 0;
  for (final a in accounts) {
    start += a.currentBalancePaise;
  }

  // Credit card bills: the amount owed now, on the card's payment due day.
  final cards =
      await db.cardDao.watchActiveCards(householdId: householdId).first;
  final missingDay = <String>[];
  for (final c in cards) {
    final txns = await (db.select(db.cardTransactionsTable)
          ..where((t) => t.cardId.equals(c.id)))
        .get();
    var owed = c.previousOutstandingPaise;
    for (final t in txns) {
      owed += t.amountPaise;
    }
    if (owed <= 0) continue;
    final day = cardDueDays[c.id];
    if (day == null) {
      missingDay.add(c.name);
      continue;
    }
    final dates = monthlyOccurrences(day, today, end);
    if (dates.isEmpty) continue;
    events.add(CashEvent(
      date: dates.first,
      title: '${c.name} card bill',
      amountPaise: -owed,
      kind: CashEventKind.cardDue,
    ));
  }

  // Planned bills not yet paid. Overdue bills count as due today.
  final bills = await (db.select(db.plannedBillsTable)
        ..where((b) =>
            b.householdId.equals(householdId) &
            b.isPaid.equals(false) &
            b.dueDate.isNotNull()))
      .get();
  for (final b in bills) {
    var d = dateOnly(b.dueDate!.toLocal());
    if (d.isBefore(today)) d = today;
    if (d.isAfter(end)) continue;
    events.add(CashEvent(
      date: d,
      title: b.name,
      amountPaise: -b.amountPaise,
      kind: CashEventKind.bill,
    ));
  }

  // Money other people owe you, when it is due (overdue ones are not counted).
  final receivables = await (db.select(db.receivablesTable)
        ..where((r) =>
            r.householdId.equals(householdId) &
            r.status.equals('open') &
            r.dueDate.isNotNull()))
      .get();
  for (final r in receivables) {
    final d = dateOnly(r.dueDate!.toLocal());
    if (d.isBefore(today) || d.isAfter(end)) continue;
    events.add(CashEvent(
      date: d,
      title: 'From ${r.personName}',
      amountPaise: r.amountPaise,
      kind: CashEventKind.receivable,
    ));
  }

  // Recurring rules (salary, rent, subscriptions) that have not happened yet.
  final cats = await (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(householdId)))
      .get();
  final catNames = {for (final c in cats) c.id: c.name};
  final rules = await db.recurringRuleDao.getAll(householdId);
  for (final r in rules) {
    if (!r.isActive || r.deletedAt != null) continue;
    final dates = RecurringService.scheduledOccurrences(r, from: today, to: end)
        .where((d) => !db.recurringRuleDao.isOccurrenceProcessed(r, d));
    final title = (r.note != null && r.note!.trim().isNotEmpty)
        ? r.note!.trim()
        : (catNames[r.categoryId] ?? 'Recurring');
    final isIncome = r.kind == 'income';
    for (final d in dates) {
      events.add(CashEvent(
        date: dateOnly(d),
        title: title,
        amountPaise: isIncome ? r.amountPaise : -r.amountPaise,
        kind: isIncome ? CashEventKind.recurringIn : CashEventKind.recurringOut,
      ));
    }
  }

  // Loan EMIs (assumed day each month, see kAssumedEmiDay).
  final loans = await (db.select(db.loansTable)
        ..where((l) =>
            l.householdId.equals(householdId) &
            l.isActive.equals(true) &
            l.deletedAt.isNull()))
      .get();
  var emiAssumed = false;
  for (final l in loans) {
    if (l.outstandingPaise <= 0 || l.emiPaise <= 0) continue;
    emiAssumed = true;
    for (final d in monthlyOccurrences(kAssumedEmiDay, today, end)) {
      events.add(CashEvent(
        date: d,
        title: '${l.name} EMI',
        amountPaise: -l.emiPaise,
        kind: CashEventKind.emi,
      ));
    }
  }

  // Usual everyday spending: average of the last 60 days.
  final since = addDays(today, -60);
  final spent = await (db.select(db.entriesTable)
        ..where((e) =>
            e.householdId.equals(householdId) &
            e.kind.equals('spending') &
            e.deletedAt.isNull() &
            e.entryDate.isBiggerOrEqualValue(since)))
      .get();
  var spentTotal = 0;
  for (final e in spent) {
    spentTotal += e.amountPaise;
  }
  final avgDaily = spentTotal > 0 ? spentTotal ~/ 60 : 0;

  events.sort((a, b) => a.date.compareTo(b.date));
  return CashFlowInputs(
    today: today,
    startBalancePaise: start,
    events: events,
    avgDailySpendPaise: avgDaily,
    cardsWithoutDueDay: missingDay,
    loanEmiAssumed: emiAssumed,
  );
}
