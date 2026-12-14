import 'package:budget_tracker/features/cashflow/cash_flow_engine.dart';
import 'package:flutter_test/flutter_test.dart';

CashEvent ev(DateTime d, int paise, [CashEventKind k = CashEventKind.bill]) =>
    CashEvent(date: d, title: 'x', amountPaise: paise, kind: k);

void main() {
  group('monthlyOccurrences', () {
    test('returns the day in each month inside the range', () {
      final r = monthlyOccurrences(5, DateTime(2026, 12, 1), DateTime(2027, 2, 28));
      expect(r, [DateTime(2026, 12, 5), DateTime(2027, 1, 5), DateTime(2027, 2, 5)]);
    });

    test('skips a date before the start', () {
      final r = monthlyOccurrences(5, DateTime(2026, 12, 10), DateTime(2027, 1, 31));
      expect(r, [DateTime(2027, 1, 5)]);
    });

    test('day 31 lands on the last day of shorter months', () {
      final r = monthlyOccurrences(31, DateTime(2027, 2, 1), DateTime(2027, 4, 30));
      expect(r, [DateTime(2027, 2, 28), DateTime(2027, 3, 31), DateTime(2027, 4, 30)]);
    });

    test('includes the start and end dates', () {
      final r = monthlyOccurrences(10, DateTime(2026, 12, 10), DateTime(2027, 1, 10));
      expect(r, [DateTime(2026, 12, 10), DateTime(2027, 1, 10)]);
    });
  });

  group('buildForecast', () {
    final today = DateTime(2026, 12, 29);

    test('with no events the balance stays flat', () {
      final f = buildForecast(
        startBalancePaise: 100000,
        today: today,
        horizonDays: 30,
        events: const [],
      );
      expect(f.days.length, 31);
      expect(f.endPaise, 100000);
      expect(f.lowestPaise, 100000);
      expect(f.firstLowDate, isNull);
    });

    test('applies income and bills on their days', () {
      final f = buildForecast(
        startBalancePaise: 50000,
        today: today,
        horizonDays: 10,
        events: [
          ev(DateTime(2026, 12, 31), 200000, CashEventKind.income),
          ev(DateTime(2027, 1, 2), -120000),
        ],
      );
      expect(f.endPaise, 50000 + 200000 - 120000);
      expect(f.totalInPaise, 200000);
      expect(f.totalOutPaise, 120000);
      expect(f.days.firstWhere((d) => d.date == DateTime(2026, 12, 31)).closingPaise, 250000);
    });

    test('flags the first day the balance goes below zero', () {
      final f = buildForecast(
        startBalancePaise: 100000,
        today: today,
        horizonDays: 10,
        events: [ev(DateTime(2027, 1, 3), -150000)],
      );
      expect(f.firstLowDate, DateTime(2027, 1, 3));
      expect(f.lowestPaise, -50000);
      expect(f.lowestDate, DateTime(2027, 1, 3));
    });

    test('ignores events outside the window', () {
      final f = buildForecast(
        startBalancePaise: 10000,
        today: today,
        horizonDays: 5,
        events: [
          ev(DateTime(2026, 12, 20), -5000),
          ev(DateTime(2027, 2, 1), -5000),
        ],
      );
      expect(f.endPaise, 10000);
    });

    test('daily spending starts tomorrow', () {
      final f = buildForecast(
        startBalancePaise: 100000,
        today: today,
        horizonDays: 3,
        events: const [],
        dailySpendPaise: 10000,
      );
      expect(f.days.first.closingPaise, 100000);
      expect(f.endPaise, 100000 - 3 * 10000);
    });

    test('threshold is respected', () {
      final f = buildForecast(
        startBalancePaise: 100000,
        today: today,
        horizonDays: 5,
        events: [ev(DateTime(2026, 12, 31), -60000)],
        thresholdPaise: 50000,
      );
      expect(f.firstLowDate, DateTime(2026, 12, 31));
    });
  });

  test('groupEventsByDay groups by calendar date', () {
    final g = groupEventsByDay([
      ev(DateTime(2026, 12, 29, 9), -1),
      ev(DateTime(2026, 12, 29, 18), -2),
      ev(DateTime(2026, 12, 30), -3),
    ]);
    expect(g[DateTime(2026, 12, 29)]!.length, 2);
    expect(g.length, 2);
  });
}
