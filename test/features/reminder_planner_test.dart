// Local reminders planning (Tier 1 Feature 5).
// Run: flutter test test/features/reminder_planner_test.dart

import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/features/reminders/reminder_planner.dart';

void main() {
  const on = ReminderSettings(enabled: true);
  final now = DateTime(2026, 10, 10, 8, 0); // 8 AM, before the 9 AM slot

  test('master switch off → nothing scheduled', () {
    final plan = buildReminderPlan(
      settings: const ReminderSettings(enabled: false),
      now: now,
      bills: [DatedReminderInput(id: 'b', title: 'Rent', amountPaise: 1500000, dueDate: DateTime(2026, 10, 12))],
    );
    expect(plan, isEmpty);
  });

  test('bills are reminded at 9 AM local on the due date', () {
    final plan = buildReminderPlan(
      settings: on,
      now: now,
      bills: [DatedReminderInput(id: 'b', title: 'Rent', amountPaise: 1500000, dueDate: DateTime(2026, 10, 12))],
      currentMonthClosed: true,
    );
    expect(plan.single.when, DateTime(2026, 10, 12, 9, 0));
    expect(plan.single.title, 'Rent is due today');
    expect(plan.single.body, '₹15,000 bill');
    expect(plan.single.route, '/more/planning');
  });

  test('past due times are not scheduled; today 9 AM is when still ahead', () {
    final plan = buildReminderPlan(
      settings: on,
      now: now,
      bills: [
        DatedReminderInput(id: 'old', title: 'Old', amountPaise: 100, dueDate: DateTime(2026, 10, 9)),
        DatedReminderInput(id: 'today', title: 'Today', amountPaise: 100, dueDate: DateTime(2026, 10, 10)),
      ],
      currentMonthClosed: true,
    );
    expect(plan.map((p) => p.title), ['Today is due today']);
  });

  test('per-type switches and custom time', () {
    final s = on.copyWith(bills: false, hour: 18, minute: 30);
    final plan = buildReminderPlan(
      settings: s,
      now: now,
      bills: [DatedReminderInput(id: 'b', title: 'Rent', amountPaise: 1, dueDate: DateTime(2026, 10, 12))],
      receivables: [DatedReminderInput(id: 'r', title: 'Ravi', amountPaise: 50000, dueDate: DateTime(2026, 10, 15))],
      currentMonthClosed: true,
    );
    expect(plan.single.type, ReminderType.receivable);
    expect(plan.single.when, DateTime(2026, 10, 15, 18, 30));
  });

  test('recurring: upcoming dates plus one summary for waiting items', () {
    final plan = buildReminderPlan(
      settings: on,
      now: now,
      recurring: [
        RecurringReminderInput(
          ruleId: 'r1',
          title: 'SIP',
          amountPaise: 500000,
          upcomingDates: [DateTime(2026, 10, 20, 12), DateTime(2026, 11, 10, 12)],
          pendingCount: 2,
        ),
      ],
      currentMonthClosed: true,
    );
    expect(plan.length, 3);
    expect(plan.first.title, '2 recurring payments are waiting');
    expect(plan.first.when, DateTime(2026, 10, 10, 9));
    expect(plan[1].when, DateTime(2026, 10, 20, 9));
    expect(plan[2].when, DateTime(2026, 11, 10, 9));
  });

  test('cards use the due day set on this phone, clamped to month end', () {
    final s = on.copyWith(cardDueDays: {'c1': 31});
    final plan = buildReminderPlan(
      settings: s,
      now: DateTime(2026, 11, 1, 8),
      cards: const [CardReminderInput(id: 'c1', name: 'HDFC'), CardReminderInput(id: 'c2', name: 'No day')],
      currentMonthClosed: true,
    );
    // Dec 31 is beyond the 35-day window, so only Nov 30 (31 clamped) is planned now.
    expect(plan.map((p) => p.when), [DateTime(2026, 11, 30, 9)]);
    expect(plan.every((p) => p.title.startsWith('HDFC')), isTrue);
  });

  test('month close reminder only when the month is open', () {
    final open = buildReminderPlan(settings: on, now: now, currentMonthClosed: false);
    expect(open.single.type, ReminderType.monthClose);
    expect(open.single.when, DateTime(2026, 10, 31, 9));
    final closed = buildReminderPlan(settings: on, now: now, currentMonthClosed: true);
    expect(closed, isEmpty);
  });

  test('ids are stable and unique per item and date (no duplicates)', () {
    List<PlannedReminder> build() => buildReminderPlan(
          settings: on,
          now: now,
          bills: [
            DatedReminderInput(id: 'b1', title: 'A', amountPaise: 1, dueDate: DateTime(2026, 10, 12)),
            DatedReminderInput(id: 'b2', title: 'B', amountPaise: 1, dueDate: DateTime(2026, 10, 12)),
          ],
          currentMonthClosed: true,
        );
    final a = build();
    final b = build();
    expect(a.map((p) => p.id), b.map((p) => p.id));
    expect(a.map((p) => p.id).toSet().length, 2);
    expect(stableNotificationId('x'), stableNotificationId('x'));
    expect(stableNotificationId('x'), greaterThanOrEqualTo(0));
  });

  test('cap keeps the earliest reminders', () {
    final plan = buildReminderPlan(
      settings: on,
      now: now,
      bills: [
        for (var d = 11; d <= 30; d++)
          DatedReminderInput(id: 'b$d', title: 'B$d', amountPaise: 1, dueDate: DateTime(2026, 10, d)),
      ],
      currentMonthClosed: true,
      maxReminders: 5,
    );
    expect(plan.length, 5);
    expect(plan.first.when, DateTime(2026, 10, 11, 9));
  });

  test('settings survive encode/decode and reject bad values', () {
    final s = on.copyWith(hour: 7, minute: 15, cardDueDays: {'c': 5}, receivables: false);
    final back = ReminderSettings.decode(s.encode());
    expect(back.enabled, isTrue);
    expect(back.hour, 7);
    expect(back.minute, 15);
    expect(back.cardDueDays, {'c': 5});
    expect(back.receivables, isFalse);
    expect(ReminderSettings.decode('not json').enabled, isFalse);
    expect(ReminderSettings.decode('{"hour":99,"cardDueDays":{"c":40}}').hour, 9);
  });
}
