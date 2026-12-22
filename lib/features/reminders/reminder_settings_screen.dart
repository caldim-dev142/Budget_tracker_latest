import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_feedback.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import 'reminder_planner.dart';
import 'reminder_scheduler.dart';
import '../../core/theme/app_reveal.dart';

final _reminderCardsProvider = StreamProvider.autoDispose<List<CreditCardsTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final hh = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.cardDao.watchActiveCards(householdId: hh);
});

/// Phone reminder settings: master switch, one switch per type, time of day,
/// and each credit card's payment due day.
class ReminderSettingsScreen extends ConsumerStatefulWidget {
  const ReminderSettingsScreen({super.key});

  @override
  ConsumerState<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends ConsumerState<ReminderSettingsScreen>
    with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have changed the permission in system settings.
    if (state == AppLifecycleState.resumed) _checkPermission();
  }

  Future<void> _checkPermission() async {
    final ok = await ref.read(reminderSchedulerProvider).notificationsAllowed();
    if (mounted) setState(() => _allowed = ok);
  }

  Future<void> _save(ReminderSettings next) =>
      ref.read(reminderSettingsProvider.notifier).update(next);

  Future<void> _toggleMaster(bool on) async {
    final s = ref.read(reminderSettingsProvider);
    if (on) {
      final granted = await ref.read(reminderSchedulerProvider).requestPermission();
      if (!mounted) return;
      setState(() => _allowed = granted);
      if (!granted) {
        AppFeedback.showWarning(
          context,
          'Notifications are blocked. Allow them for CalBudget in your phone settings.',
        );
        return;
      }
    }
    await _save(s.copyWith(enabled: on));
    if (mounted && on) AppFeedback.showSuccess(context, 'Reminders are on');
  }

  Future<void> _pickTime() async {
    final s = ref.read(reminderSettingsProvider);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: s.hour, minute: s.minute));
    if (t != null) await _save(s.copyWith(hour: t.hour, minute: t.minute));
  }

  /// The card's own saved day when it has one (0 or empty means none), else the
  /// day stored in reminder settings (this is what a backup restore brings back).
  int _effectiveDay(CreditCardsTableData card, ReminderSettings s) {
    final own = card.dueDay ?? 0;
    return own > 0 ? own : (s.cardDueDays[card.id] ?? 0);
  }

  Future<void> _pickCardDay(CreditCardsTableData card) async {
    final s = ref.read(reminderSettingsProvider);
    final rawDay = _effectiveDay(card, s);
    final current = rawDay > 0 ? rawDay : null;
    final picked = await showDialog<int>(
      context: context,
      builder: (dCtx) => SimpleDialog(
        title: Text('${card.name} payment due day'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(dCtx, 0), child: const Text('No reminder')),
          SizedBox(
            width: 300,
            height: 320,
            child: GridView.count(
              crossAxisCount: 7,
              padding: const EdgeInsets.all(12),
              children: [
                for (var d = 1; d <= 31; d++)
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => Navigator.pop(dCtx, d),
                    child: Center(
                      child: Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: d == current ? Theme.of(dCtx).colorScheme.primary : null,
                        ),
                        child: Text(
                          '$d',
                          style: TextStyle(
                            color: d == current ? Theme.of(dCtx).colorScheme.onPrimary : null,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    final days = Map<String, int>.from(s.cardDueDays);
    if (picked == 0) {
      days.remove(card.id);
    } else {
      days[card.id] = picked;
    }
    // The card row is the source of truth (it syncs to the server); 0 = no reminder.
    final db = ref.read(appDatabaseProvider);
    await (db.update(db.creditCardsTable)..where((t) => t.id.equals(card.id)))
        .write(CreditCardsTableCompanion(dueDay: Value(picked)));
    await _save(s.copyWith(cardDueDays: days));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = ref.watch(reminderSettingsProvider);
    final cards = ref.watch(_reminderCardsProvider).valueOrNull ?? const <CreditCardsTableData>[];
    final time = TimeOfDay(hour: s.hour, minute: s.minute).format(context);
    final on = s.enabled;

    Widget typeSwitch(String title, String subtitle, bool value, ReminderSettings Function(bool) apply) {
      return SwitchListTile(
        title: Text(title),
        subtitle: Text(subtitle),
        value: value,
        onChanged: on ? (v) => _save(apply(v)) : null,
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Reminders')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: AppReveal.stagger([
          SwitchListTile(
            secondary: Icon(Icons.notifications_active_rounded, color: cs.primary),
            title: const Text('Phone reminders', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Notifications on this phone, even when the app is closed'),
            value: on,
            onChanged: _toggleMaster,
          ),
          if (on && _allowed == false)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                'Notifications are blocked for CalBudget in your phone settings, so no reminders will appear.',
                style: TextStyle(color: cs.error),
              ),
            ),
          ListTile(
            enabled: on,
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Reminder time'),
            subtitle: Text(time),
            onTap: on ? _pickTime : null,
          ),
          const Divider(),
          typeSwitch('Recurring payments', 'Remind-mode recurring items on their due day',
              s.recurring, (v) => s.copyWith(recurring: v)),
          typeSwitch('Planned bills', 'Unpaid bills on their due date', s.bills, (v) => s.copyWith(bills: v)),
          typeSwitch('Money to receive', 'When someone is due to pay you back',
              s.receivables, (v) => s.copyWith(receivables: v)),
          typeSwitch('Month close', 'Last day of the month, if the month is still open',
              s.monthClose, (v) => s.copyWith(monthClose: v)),
          typeSwitch('Budget alerts', 'When a category reaches 80% and 100% of its monthly budget',
              s.budgetAlerts, (v) => s.copyWith(budgetAlerts: v)),
          typeSwitch('Weekly reminder', 'Every Sunday: a nudge to look at your week',
              s.weeklySummary, (v) => s.copyWith(weeklySummary: v)),
          typeSwitch('Credit card payments', 'On each card\'s due day (set below)', s.cards, (v) => s.copyWith(cards: v)),
          if (cards.isNotEmpty)
            for (final c in cards)
              ListTile(
                enabled: on && s.cards,
                contentPadding: const EdgeInsets.only(left: 72, right: 16),
                title: Text(c.name),
                trailing: Text(
                  _effectiveDay(c, s) <= 0 ? 'Set day' : 'Day ${_effectiveDay(c, s)}',
                  style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600),
                ),
                onTap: on && s.cards ? () => _pickCardDay(c) : null,
              ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Reminders are recalculated when you open the app and whenever bills, recurring items, '
              'cards or months change. Paid, confirmed, skipped or deleted items stop reminding. '
              'Card due days are saved on this phone only.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
        ]),
      ),
    );
  }
}
