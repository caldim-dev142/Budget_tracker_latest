import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../core/services/recurring_service.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import 'budget_alerts.dart';
import 'reminder_planner.dart';

/// Routes from tapped notifications, consumed by the app shell.
final reminderTapRoutes = StreamController<String>.broadcast();

/// Route of the notification that cold-started the app (consumed once).
String? pendingLaunchRoute;

final reminderSettingsProvider =
    StateNotifierProvider<ReminderSettingsNotifier, ReminderSettings>(
  (ref) => ReminderSettingsNotifier(ref),
);

class ReminderSettingsNotifier extends StateNotifier<ReminderSettings> {
  ReminderSettingsNotifier(this._ref) : super(const ReminderSettings()) {
    _load();
  }

  final Ref _ref;
  bool _loaded = false;

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/reminder_settings.json');
  }

  Future<void> _load() async {
    try {
      final f = await _file();
      if (await f.exists()) state = ReminderSettings.decode(await f.readAsString());
    } catch (e) {
      debugPrint('[Reminders] could not read settings: $e');
    }
    _loaded = true;
    unawaitedFuture(_ref.read(reminderSchedulerProvider).reschedule());
  }

  bool get loaded => _loaded;

  Future<void> update(ReminderSettings next) async {
    state = next;
    try {
      final f = await _file();
      await f.writeAsString(next.encode(), flush: true);
    } catch (e) {
      debugPrint('[Reminders] could not save settings: $e');
    }
    await _ref.read(reminderSchedulerProvider).reschedule();
  }
}

void unawaitedFuture(Future<void> f) => f.ignore();

final reminderSchedulerProvider = Provider<ReminderScheduler>((ref) {
  final s = ReminderScheduler(ref);
  ref.onDispose(s.dispose);
  return s;
});

/// Owns ALL scheduled phone notifications of the app. Every reschedule cancels
/// them and re-creates the plan from current data, so there are never
/// duplicates and paid / confirmed / skipped / deleted items disappear.
class ReminderScheduler {
  ReminderScheduler(this._ref);

  final Ref _ref;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  Future<void>? _initFuture;
  StreamSubscription<dynamic>? _dbSub;
  Timer? _debounce;
  Future<void>? _running;
  bool _again = false;

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'calbudget_reminders',
      'Reminders',
      channelDescription: 'Bills, recurring payments, card dues, money to receive, month close, budget alerts and the weekly reminder',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      // Privacy (audit 2026-12-07): reminders contain amounts and names.
      // On a locked phone show only "CalBudget · Reminder", not the details.
      visibility: NotificationVisibility.private,
    ),
  );

  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    if (!_supported) return;
    try {
      tzdata.initializeTimeZones();
      try {
        final name = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(name));
      } catch (_) {
        tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      }
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (r) {
          final route = r.payload;
          if (route != null && route.startsWith('/')) reminderTapRoutes.add(route);
        },
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final route = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && route != null && route.startsWith('/')) {
        pendingLaunchRoute = route;
      }
      _initialized = true;

      // Recalculate whenever the underlying data changes (edits, confirm/skip,
      // paid, deleted, sync pulls). Debounced so bulk sync writes reschedule once.
      final db = _ref.read(appDatabaseProvider);
      _dbSub = db
          .tableUpdates(TableUpdateQuery.onAllTables([
            db.recurringRulesTable,
            db.plannedBillsTable,
            db.receivablesTable,
            db.creditCardsTable,
            db.monthSnapshotsTable,
            db.entriesTable,
            db.budgetsTable,
          ]))
          .listen((_) => scheduleSoon());
    } catch (e, st) {
      debugPrint('[Reminders] init failed: $e\n$st');
    }
  }

  void scheduleSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () => unawaitedFuture(reschedule()));
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Asks for the Android 13+ notification permission. Returns true if granted.
  Future<bool> requestPermission() async {
    if (!_supported) return false;
    await init();
    try {
      final granted = await _android?.requestNotificationsPermission();
      return granted ?? (await _android?.areNotificationsEnabled() ?? false);
    } catch (e) {
      debugPrint('[Reminders] permission request failed: $e');
      return false;
    }
  }

  Future<bool> notificationsAllowed() async {
    if (!_supported) return false;
    await init();
    try {
      return await _android?.areNotificationsEnabled() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Cancels and re-creates every reminder. Concurrent calls are collapsed.
  Future<void> reschedule() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final f = _rescheduleLoop().whenComplete(() => _running = null);
    _running = f;
    return f;
  }

  Future<void> _rescheduleLoop() async {
    do {
      _again = false;
      await _rescheduleOnce();
    } while (_again);
  }

  Future<void> _rescheduleOnce() async {
    if (!_supported) return;
    await init();
    if (!_initialized) return;
    final settingsNotifier = _ref.read(reminderSettingsProvider.notifier);
    if (!settingsNotifier.loaded) return; // _load() reschedules when done
    final settings = _ref.read(reminderSettingsProvider);
    try {
      await _plugin.cancelAll();
      if (!settings.enabled) return;
      if (!await notificationsAllowed()) return;

      final plan = await _buildPlan(settings, commit: true);
      for (final p in plan) {
        await _plugin.zonedSchedule(
          p.id,
          p.title,
          p.body,
          tz.TZDateTime.from(p.when, tz.local),
          _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: p.route,
        );
      }
      debugPrint('[Reminders] scheduled ${plan.length} reminders');
    } catch (e, st) {
      debugPrint('[Reminders] reschedule failed: $e\n$st');
    }
  }

  static Future<File> _alertStateFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/budget_alert_state.json');
  }

  Future<Map<String, String>> _loadAlertState() async {
    try {
      final f = await _alertStateFile();
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is Map) return {for (final e in raw.entries) e.key.toString(): e.value.toString()};
      }
    } catch (_) {}
    return {};
  }

  Future<void> _saveAlertState(Map<String, String> state) async {
    try {
      final f = await _alertStateFile();
      await f.writeAsString(jsonEncode(state), flush: true);
    } catch (e) {
      debugPrint('[Reminders] could not save budget alert state: $e');
    }
  }

  /// Budget alerts due now (80 and 100 percent of a category budget this month).
  /// When [commit] is true the "already alerted" memory is saved; the debug
  /// helper passes false so it never swallows an alert.
  Future<List<BudgetAlertDue>> _budgetAlerts(AppDatabase db, String hh, DateTime now, {required bool commit}) async {
    final ym = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final cats = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(hh))).get();
    final budgets = await (db.select(db.budgetsTable)
          ..where((b) => b.yearMonth.equals(ym) & b.householdId.equals(hh)))
        .get();
    if (budgets.isEmpty) return const [];
    final entries = await db.entryDao.getMonth(ym, householdId: hh);
    final usage = <BudgetUsage>[];
    for (final cat in cats) {
      final b = budgets.where((x) => x.categoryId == cat.id);
      if (b.isEmpty) continue;
      final spent = entries
          .where((e) => e.categoryId == cat.id && e.kind == 'spending')
          .fold<int>(0, (sum, e) => sum + e.amountPaise);
      usage.add(BudgetUsage(categoryId: cat.id, name: cat.name, budgetPaise: b.first.amountPaise, spentPaise: spent));
    }
    final result = resolveBudgetAlerts(
      candidates: budgetAlertCandidates(usage, ym),
      state: await _loadAlertState(),
      now: now,
      yearMonth: ym,
    );
    if (commit) await _saveAlertState(result.state);
    return result.due;
  }

  Future<List<PlannedReminder>> _buildPlan(ReminderSettings settings, {bool commit = false}) async {
    final auth = _ref.read(authStateProvider).valueOrNull;
    if (auth == null || !auth.isAuthenticated) return const [];
    final hh = auth.householdId ?? 'local';
    final db = _ref.read(appDatabaseProvider);
    final now = DateTime.now();
    final horizonEnd = now.add(const Duration(days: 35));

    // Recurring (Remind mode only — Auto-add rules record themselves).
    final service = _ref.read(recurringServiceProvider);
    final cats = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(hh))).get();
    final catNames = {for (final c in cats) c.id: c.name};
    final rules = await db.recurringRuleDao.getAll(hh);
    final recurring = <RecurringReminderInput>[];
    for (final r in rules) {
      if (!r.isActive || r.mode != 'remind') continue;
      final upcoming = RecurringService.scheduledOccurrences(r, from: now, to: horizonEnd)
          .where((d) => !db.recurringRuleDao.isOccurrenceProcessed(r, d))
          .toList();
      final pending = service.dueOccurrences(r, upTo: now).length;
      final title = (r.note != null && r.note!.trim().isNotEmpty) ? r.note!.trim() : (catNames[r.categoryId] ?? 'Recurring payment');
      recurring.add(RecurringReminderInput(
        ruleId: r.id,
        title: title,
        amountPaise: r.amountPaise,
        upcomingDates: upcoming,
        pendingCount: pending,
      ));
    }

    final bills = await (db.select(db.plannedBillsTable)
          ..where((b) => b.householdId.equals(hh) & b.isPaid.equals(false) & b.dueDate.isNotNull()))
        .get();
    final receivables = await (db.select(db.receivablesTable)
          ..where((r) => r.householdId.equals(hh) & r.status.equals('open') & r.dueDate.isNotNull()))
        .get();
    final cards = await db.cardDao.watchActiveCards(householdId: hh).first;
    final ym = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final monthOpen = await db.snapshotDao.isMonthOpen(ym, householdId: hh);
    final budgetDue = settings.isOn(ReminderType.budget) ? await _budgetAlerts(db, hh, now, commit: commit) : const <BudgetAlertDue>[];

    return buildReminderPlan(
      settings: settings,
      now: now,
      recurring: recurring,
      bills: [
        for (final b in bills)
          DatedReminderInput(id: b.id, title: b.name, amountPaise: b.amountPaise, dueDate: b.dueDate!.toLocal()),
      ],
      receivables: [
        for (final r in receivables)
          DatedReminderInput(id: r.id, title: r.personName, amountPaise: r.amountPaise, dueDate: r.dueDate!.toLocal()),
      ],
      cards: [for (final c in cards) CardReminderInput(id: c.id, name: c.name, dueDay: c.dueDay)],
      currentMonthClosed: !monthOpen,
      budgetAlertsDue: budgetDue,
    );
  }

  /// Debug helper for the settings screen: what is planned right now.
  Future<String> describePlan() async {
    final plan = await _buildPlan(_ref.read(reminderSettingsProvider));
    return jsonEncode([for (final p in plan) '${p.when.toIso8601String()} ${p.title}']);
  }

  void dispose() {
    _debounce?.cancel();
    _dbSub?.cancel();
  }
}
