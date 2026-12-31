// Pure reminder planning: given the user's data and settings, decide exactly
// which phone notifications should exist. No plugin / DB access here, so it is
// fully unit-tested. The scheduler cancels everything it owns and re-creates
// this plan, which makes duplicates impossible.

import 'dart:convert';

import 'budget_alerts.dart';

/// Notification channels / switches.
enum ReminderType { recurring, bill, card, receivable, monthClose, budget, weekly }

class ReminderSettings {
  const ReminderSettings({
    this.enabled = false,
    this.recurring = true,
    this.bills = true,
    this.cards = true,
    this.receivables = true,
    this.monthClose = true,
    this.budgetAlerts = true,
    this.weeklySummary = false,
    this.hour = 9,
    this.minute = 0,
    this.cardDueDays = const {},
  });

  /// Master switch. Off until the user turns reminders on (and grants permission).
  final bool enabled;
  final bool recurring;
  final bool bills;
  final bool cards;
  final bool receivables;
  final bool monthClose;

  /// "Budget is 80% / 100% used" alerts. On by default.
  final bool budgetAlerts;

  /// A nudge every Sunday to look at the week. Off by default.
  final bool weeklySummary;
  final int hour;
  final int minute;

  /// Card id → payment due day of month (1–31). Stored on this device only.
  final Map<String, int> cardDueDays;

  bool isOn(ReminderType t) =>
      enabled &&
      switch (t) {
        ReminderType.recurring => recurring,
        ReminderType.bill => bills,
        ReminderType.card => cards,
        ReminderType.receivable => receivables,
        ReminderType.monthClose => monthClose,
        ReminderType.budget => budgetAlerts,
        ReminderType.weekly => weeklySummary,
      };

  ReminderSettings copyWith({
    bool? enabled,
    bool? recurring,
    bool? bills,
    bool? cards,
    bool? receivables,
    bool? monthClose,
    bool? budgetAlerts,
    bool? weeklySummary,
    int? hour,
    int? minute,
    Map<String, int>? cardDueDays,
  }) =>
      ReminderSettings(
        enabled: enabled ?? this.enabled,
        recurring: recurring ?? this.recurring,
        bills: bills ?? this.bills,
        cards: cards ?? this.cards,
        receivables: receivables ?? this.receivables,
        monthClose: monthClose ?? this.monthClose,
        budgetAlerts: budgetAlerts ?? this.budgetAlerts,
        weeklySummary: weeklySummary ?? this.weeklySummary,
        hour: hour ?? this.hour,
        minute: minute ?? this.minute,
        cardDueDays: cardDueDays ?? this.cardDueDays,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'recurring': recurring,
        'bills': bills,
        'cards': cards,
        'receivables': receivables,
        'monthClose': monthClose,
        'budgetAlerts': budgetAlerts,
        'weeklySummary': weeklySummary,
        'hour': hour,
        'minute': minute,
        'cardDueDays': cardDueDays,
      };

  factory ReminderSettings.fromJson(Map<String, dynamic> j) => ReminderSettings(
        enabled: j['enabled'] == true,
        recurring: j['recurring'] != false,
        bills: j['bills'] != false,
        cards: j['cards'] != false,
        receivables: j['receivables'] != false,
        monthClose: j['monthClose'] != false,
        budgetAlerts: j['budgetAlerts'] != false,
        weeklySummary: j['weeklySummary'] == true,
        hour: (j['hour'] is int && j['hour'] >= 0 && j['hour'] < 24) ? j['hour'] as int : 9,
        minute: (j['minute'] is int && j['minute'] >= 0 && j['minute'] < 60) ? j['minute'] as int : 0,
        cardDueDays: {
          if (j['cardDueDays'] is Map)
            for (final e in (j['cardDueDays'] as Map).entries)
              if (e.value is int && (e.value as int) >= 1 && (e.value as int) <= 31)
                e.key.toString(): e.value as int,
        },
      );

  String encode() => jsonEncode(toJson());
  static ReminderSettings decode(String s) {
    try {
      return ReminderSettings.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return const ReminderSettings();
    }
  }
}

// ── Input snapshots (plain data, filled from the DB by the scheduler) ──────

class RecurringReminderInput {
  const RecurringReminderInput({
    required this.ruleId,
    required this.title,
    required this.amountPaise,
    required this.upcomingDates,
    required this.pendingCount,
  });
  final String ruleId;
  final String title;
  final int amountPaise;

  /// Future (not yet processed) occurrence dates of a Remind rule.
  final List<DateTime> upcomingDates;

  /// Occurrences already due and still waiting for Confirm / Skip.
  final int pendingCount;
}

class DatedReminderInput {
  const DatedReminderInput({
    required this.id,
    required this.title,
    required this.amountPaise,
    required this.dueDate,
  });
  final String id;
  final String title;
  final int amountPaise;
  final DateTime dueDate;
}

class CardReminderInput {
  const CardReminderInput({required this.id, required this.name, this.dueDay});
  final String id;
  final String name;

  /// The day saved on the card itself (it syncs). Reminder settings are the fallback.
  final int? dueDay;
}

/// One phone notification to schedule.
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.when,
    required this.route,
  });

  /// Stable notification id (same item + date → same id).
  final int id;
  final ReminderType type;
  final String title;
  final String body;

  /// Local wall-clock time to show it.
  final DateTime when;

  /// App route opened on tap.
  final String route;

  @override
  String toString() => 'PlannedReminder($type $when $title)';
}

/// Stable 31-bit id (FNV-1a), independent of Dart's String.hashCode.
int stableNotificationId(String key) {
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(key)) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash & 0x7FFFFFFF;
}

String _rupees(int paise) {
  final r = paise ~/ 100;
  final s = r.toString();
  // Indian grouping: 1,23,456
  if (s.length <= 3) return '₹$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final groups = <String>[];
  while (rest.length > 2) {
    groups.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) groups.insert(0, rest);
  return '₹${groups.join(',')},$last3';
}

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Builds the full reminder plan for the window [now, now + horizon].
/// At most [maxReminders] are returned (earliest first) to stay well under
/// Android's per-app alarm limit.
List<PlannedReminder> buildReminderPlan({
  required ReminderSettings settings,
  required DateTime now,
  List<RecurringReminderInput> recurring = const [],
  List<DatedReminderInput> bills = const [],
  List<DatedReminderInput> receivables = const [],
  List<CardReminderInput> cards = const [],
  List<BudgetAlertDue> budgetAlertsDue = const [],
  bool currentMonthClosed = false,
  Duration horizon = const Duration(days: 35),
  int maxReminders = 60,
}) {
  if (!settings.enabled) return const [];
  final end = now.add(horizon);
  final plan = <PlannedReminder>[];

  DateTime at(DateTime day) => DateTime(day.year, day.month, day.day, settings.hour, settings.minute);

  /// Next reminder time: [day] at the reminder time, or — if that has passed
  /// but the day is today — null (already past; nothing to schedule).
  DateTime? slot(DateTime day) {
    final t = at(day);
    if (!t.isAfter(now) || t.isAfter(end)) return null;
    return t;
  }

  /// Next reminder slot from now (today's time if still ahead, else tomorrow).
  DateTime nextSlot() {
    final today = at(now);
    return today.isAfter(now) ? today : at(DateTime(now.year, now.month, now.day + 1));
  }

  String key(ReminderType t, String id, DateTime d) => '${t.name}|$id|${d.year}-${d.month}-${d.day}';

  if (settings.isOn(ReminderType.recurring)) {
    var pendingTotal = 0;
    for (final r in recurring) {
      pendingTotal += r.pendingCount;
      for (final d in r.upcomingDates) {
        final t = slot(d);
        if (t == null) continue;
        plan.add(PlannedReminder(
          id: stableNotificationId(key(ReminderType.recurring, r.ruleId, d)),
          type: ReminderType.recurring,
          title: '${r.title} is due today',
          body: '${_rupees(r.amountPaise)} · Tap to confirm or skip',
          when: t,
          route: '/more/recurring',
        ));
      }
    }
    if (pendingTotal > 0) {
      final t = nextSlot();
      plan.add(PlannedReminder(
        id: stableNotificationId('recurring-pending'),
        type: ReminderType.recurring,
        title: pendingTotal == 1 ? '1 recurring payment is waiting' : '$pendingTotal recurring payments are waiting',
        body: 'Confirm or skip them on the Dashboard',
        when: t,
        route: '/dashboard',
      ));
    }
  }

  if (settings.isOn(ReminderType.bill)) {
    for (final b in bills) {
      final t = slot(b.dueDate);
      if (t == null) continue;
      plan.add(PlannedReminder(
        id: stableNotificationId(key(ReminderType.bill, b.id, b.dueDate)),
        type: ReminderType.bill,
        title: '${b.title} is due today',
        body: '${_rupees(b.amountPaise)} bill',
        when: t,
        route: '/more/planning',
      ));
    }
  }

  if (settings.isOn(ReminderType.receivable)) {
    for (final r in receivables) {
      final t = slot(r.dueDate);
      if (t == null) continue;
      plan.add(PlannedReminder(
        id: stableNotificationId(key(ReminderType.receivable, r.id, r.dueDate)),
        type: ReminderType.receivable,
        title: '${r.title} should pay you back today',
        body: '${_rupees(r.amountPaise)} to receive',
        when: t,
        route: '/more/planning',
      ));
    }
  }

  if (settings.isOn(ReminderType.card)) {
    for (final c in cards) {
      final own = c.dueDay ?? 0;
      final day = own > 0 ? own : settings.cardDueDays[c.id];
      if (day == null || day <= 0) continue;
      for (var m = 0; m < 2; m++) {
        final y = now.year;
        final mo = now.month + m;
        final last = DateTime(y, mo + 1, 0).day;
        final d = DateTime(y, mo, day.clamp(1, last));
        final t = slot(d);
        if (t == null) continue;
        plan.add(PlannedReminder(
          id: stableNotificationId(key(ReminderType.card, c.id, d)),
          type: ReminderType.card,
          title: '${c.name} payment is due today',
          body: 'Pay your credit card bill to avoid interest',
          when: t,
          route: '/more/cards',
        ));
      }
    }
  }

  if (settings.isOn(ReminderType.monthClose) && !currentMonthClosed) {
    final lastDay = DateTime(now.year, now.month + 1, 0);
    final t = slot(lastDay);
    if (t != null) {
      plan.add(PlannedReminder(
        id: stableNotificationId(key(ReminderType.monthClose, 'month', lastDay)),
        type: ReminderType.monthClose,
        title: 'Close ${_monthNames[lastDay.month - 1]} ${lastDay.year} today',
        body: 'Review and close the month to carry your balance forward',
        when: t,
        route: '/more',
      ));
    }
  }

  if (settings.isOn(ReminderType.budget)) {
    for (final a in budgetAlertsDue) {
      final cand = a.candidate;
      final used = cand.level >= 100;
      plan.add(PlannedReminder(
        id: stableNotificationId('budget|${cand.key}'),
        type: ReminderType.budget,
        title: used ? '${cand.name} budget is used up' : '${cand.name} budget is ${cand.percent}% used',
        body: '${_rupees(cand.spentPaise)} of ${_rupees(cand.budgetPaise)} spent this month',
        when: a.when,
        route: '/budget',
      ));
    }
  }

  // Every Sunday, a short nudge with no amounts (the next four Sundays).
  if (settings.isOn(ReminderType.weekly)) {
    final daysToSunday = (DateTime.sunday - now.weekday) % 7;
    var added = 0;
    for (var w = 0; w < 6 && added < 4; w++) {
      final d = DateTime(now.year, now.month, now.day + daysToSunday + 7 * w);
      final t = slot(d);
      if (t == null) continue;
      added++;
      plan.add(PlannedReminder(
        id: stableNotificationId(key(ReminderType.weekly, 'week', d)),
        type: ReminderType.weekly,
        title: 'Your weekly money check',
        body: 'Take a minute to look at your week in CalBudget',
        when: t,
        route: '/dashboard',
      ));
    }
  }

  // De-duplicate by id (defensive) and cap.
  final byId = <int, PlannedReminder>{for (final p in plan) p.id: p};
  final list = byId.values.toList()..sort((a, b) => a.when.compareTo(b.when));
  return list.length > maxReminders ? list.sublist(0, maxReminders) : list;
}
