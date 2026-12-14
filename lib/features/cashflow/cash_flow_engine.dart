// Tier 3: pure cash-flow maths for the Financial Calendar and the Cash-flow
// Forecast. Everything is integer paise and local calendar dates. No database,
// no Flutter: it is fully unit-tested and never touches the waterfall engine,
// balances or month close.

/// What kind of money movement an event is.
enum CashEventKind {
  income,
  receivable,
  recurringIn,
  recurringOut,
  bill,
  cardDue,
  emi,
}

/// One dated money movement. [amountPaise] is signed: positive = money in,
/// negative = money out.
class CashEvent {
  const CashEvent({
    required this.date,
    required this.title,
    required this.amountPaise,
    required this.kind,
  });

  final DateTime date;
  final String title;
  final int amountPaise;
  final CashEventKind kind;

  bool get isInflow => amountPaise > 0;
}

/// Strips the time of day (local calendar date).
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Adds whole calendar days without being affected by daylight saving.
DateTime addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// Every date in [from]..[to] (inclusive) that falls on [day] of a month. A day
/// beyond the month's length (31 in a 30-day month) lands on the last day.
List<DateTime> monthlyOccurrences(int day, DateTime from, DateTime to) {
  final f = dateOnly(from);
  final t = dateOnly(to);
  final out = <DateTime>[];
  var y = f.year;
  var m = f.month;
  while (true) {
    final last = DateTime(y, m + 1, 0).day;
    final d = DateTime(y, m, day.clamp(1, last));
    if (d.isAfter(t)) break;
    if (!d.isBefore(f)) out.add(d);
    m++;
    if (m > 12) {
      m = 1;
      y++;
    }
  }
  return out;
}

/// Groups events by calendar day (date-only keys).
Map<DateTime, List<CashEvent>> groupEventsByDay(Iterable<CashEvent> events) {
  final map = <DateTime, List<CashEvent>>{};
  for (final e in events) {
    map.putIfAbsent(dateOnly(e.date), () => []).add(e);
  }
  return map;
}

/// One day of the forecast.
class ForecastDay {
  const ForecastDay({
    required this.date,
    required this.openingPaise,
    required this.closingPaise,
    required this.events,
    required this.dailySpendPaise,
  });

  final DateTime date;
  final int openingPaise;
  final int closingPaise;
  final List<CashEvent> events;

  /// Estimated everyday spending applied on this day (0 when switched off).
  final int dailySpendPaise;
}

class ForecastResult {
  const ForecastResult({
    required this.startPaise,
    required this.days,
    required this.lowestPaise,
    required this.lowestDate,
    required this.firstLowDate,
    required this.endPaise,
    required this.totalInPaise,
    required this.totalOutPaise,
  });

  final int startPaise;
  final List<ForecastDay> days;
  final int lowestPaise;
  final DateTime lowestDate;

  /// First day the balance ends below the threshold, or null if it never does.
  final DateTime? firstLowDate;
  final int endPaise;
  final int totalInPaise;
  final int totalOutPaise;
}

/// Projects the balance day by day for [horizonDays] days starting [today].
///
/// * Events dated before [today] or after the horizon are ignored.
/// * [dailySpendPaise] is an optional estimate of everyday spending, applied
///   from tomorrow onward (today's spending is already in the balance).
/// * [thresholdPaise] is the "low balance" line (default 0).
ForecastResult buildForecast({
  required int startBalancePaise,
  required DateTime today,
  required int horizonDays,
  required List<CashEvent> events,
  int dailySpendPaise = 0,
  int thresholdPaise = 0,
}) {
  final start = dateOnly(today);
  final end = addDays(start, horizonDays);
  final byDay = groupEventsByDay(
    events.where((e) {
      final d = dateOnly(e.date);
      return !d.isBefore(start) && !d.isAfter(end);
    }),
  );

  final days = <ForecastDay>[];
  var balance = startBalancePaise;
  var lowest = startBalancePaise;
  var lowestDate = start;
  DateTime? firstLow;
  var totalIn = 0;
  var totalOut = 0;

  for (var i = 0; i <= horizonDays; i++) {
    final date = addDays(start, i);
    final dayEvents = byDay[date] ?? const <CashEvent>[];
    final opening = balance;
    var delta = 0;
    for (final e in dayEvents) {
      delta += e.amountPaise;
      if (e.amountPaise >= 0) {
        totalIn += e.amountPaise;
      } else {
        totalOut += -e.amountPaise;
      }
    }
    final spend = i == 0 ? 0 : dailySpendPaise;
    totalOut += spend;
    balance = opening + delta - spend;

    if (balance < lowest) {
      lowest = balance;
      lowestDate = date;
    }
    if (firstLow == null && balance < thresholdPaise) firstLow = date;

    days.add(ForecastDay(
      date: date,
      openingPaise: opening,
      closingPaise: balance,
      events: dayEvents,
      dailySpendPaise: spend,
    ));
  }

  return ForecastResult(
    startPaise: startBalancePaise,
    days: days,
    lowestPaise: lowest,
    lowestDate: lowestDate,
    firstLowDate: firstLow,
    endPaise: balance,
    totalInPaise: totalIn,
    totalOutPaise: totalOut,
  );
}
