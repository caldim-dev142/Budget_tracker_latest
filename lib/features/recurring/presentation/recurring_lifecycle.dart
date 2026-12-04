import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../auth/providers/auth_providers.dart';
import '../../../data/local/database.dart';
import '../../reminders/reminder_scheduler.dart';
import '../../transactions/receipts/receipt_store.dart';
import '../providers/recurring_providers.dart';
import '../../household/household_role.dart';

/// Background tasks of the signed-in app shell:
/// - runs the recurring auto-add generator when the shell opens, whenever the
///   app returns to the foreground, and when the household changes;
/// - recalculates phone reminders at the same moments;
/// - opens the right screen when a reminder notification is tapped.
/// Renders [child] unchanged.
class RecurringLifecycle extends ConsumerStatefulWidget {
  const RecurringLifecycle({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RecurringLifecycle> createState() => _RecurringLifecycleState();
}

class _RecurringLifecycleState extends ConsumerState<RecurringLifecycle>
    with WidgetsBindingObserver {
  StreamSubscription<String>? _tapSub;
  static bool _receiptsCleaned = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tapSub = reminderTapRoutes.stream.listen(_openRoute);
    Future.microtask(() async {
      await _run();
      // Cold start from a tapped notification.
      final route = pendingLaunchRoute;
      pendingLaunchRoute = null;
      if (route != null) _openRoute(route);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tapSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _run();
  }

  void _openRoute(String route) {
    if (!mounted) return;
    if (route == '/dashboard' || route == '/more') {
      context.go(route);
    } else {
      context.push(route);
    }
  }

  Future<void> _run() async {
    if (!mounted) return;
    // Tier 2 #12: keep the household role current (offline keeps last known).
    unawaited(ref.read(householdRoleProvider.notifier).refresh());
    await ref.read(recurringGeneratorProvider).run();
    if (!mounted) return;
    ref.read(reminderSettingsProvider); // loads saved settings (first time)
    final scheduler = ref.read(reminderSchedulerProvider);
    await scheduler.init();
    await scheduler.reschedule();
    if (!_receiptsCleaned && mounted) {
      _receiptsCleaned = true;
      try {
        await ref.read(receiptStoreProvider).cleanOrphans(ref.read(appDatabaseProvider));
      } catch (_) {
        // Receipts are best-effort housekeeping; never block the app.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      authStateProvider.select((a) => a.valueOrNull?.householdId),
      (prev, next) {
        if (next != null && next != prev) _run();
      },
    );
    return widget.child;
  }
}
