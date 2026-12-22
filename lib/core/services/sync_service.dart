import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../domain/entities/entry.dart';
import '../../features/auth/providers/auth_providers.dart';
import '../../data/local/database.dart';
import '../../data/local/daos/sync_queue_dao.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../security/secure_store.dart';
import 'app_init_service.dart';
import 'recurring_service.dart';
import '../../features/categorize/category_rules.dart';
import '../../features/debt/loans_repo.dart';
import '../../features/household/household_role.dart';

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(ref);
});
const _uuid = Uuid();

/// Storage key for the timestamp of the last fully-successful sync.
const String kLastSuccessfulSyncKey = 'last_successful_sync_at';

/// Storage key for server sync rejections so error reasons survive restarts.
const String kSyncRejectionsKey = 'sync_rejections_v1';

/// A server rejection or permanent failure recorded during sync so the user sees
/// why specific changes did not reach the database instead of a silent banner.
class SyncRejection {
  final String id;
  final String entity;
  final String reason;
  final int? statusCode;
  final DateTime recordedAt;

  const SyncRejection({
    required this.id,
    required this.entity,
    required this.reason,
    this.statusCode,
    required this.recordedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'entity': entity,
        'reason': reason,
        if (statusCode != null) 'statusCode': statusCode,
        'recordedAt': recordedAt.toIso8601String(),
      };

  factory SyncRejection.fromJson(Map<String, dynamic> json) {
    final raw = json['reason']?.toString() ?? 'Rejected by server';
    return SyncRejection(
      id: json['id']?.toString() ?? 'unknown',
      entity: json['entity']?.toString() ?? 'entry',
      reason: SyncService.humanizeRejectionReason(raw),
      statusCode: (json['statusCode'] as num?)?.toInt(),
      recordedAt:
          DateTime.tryParse(json['recordedAt']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

/// Active server rejections waiting for user review, retry, or discard.
final syncRejectionsProvider = StateProvider<List<SyncRejection>>((_) => const []);

/// Becomes true once at least one sync run has been attempted in this session.
final hasAttemptedSyncProvider = StateProvider<bool>((_) => false);

/// Timestamp of the last successful sync, or null if this device has never
/// completed one. Seeded from storage on first read and updated in-memory after
/// each successful run so the UI reacts immediately.
final lastSyncAtProvider = StateProvider<DateTime?>((_) => null);

/// Loads the persisted last-sync time and any saved rejection reasons once.
final lastSyncBootstrapProvider = FutureProvider<DateTime?>((ref) async {
  final rejectionsRaw = await SecureStore.read(kSyncRejectionsKey);
  if (rejectionsRaw != null && rejectionsRaw.isNotEmpty) {
    try {
      final decoded = jsonDecode(rejectionsRaw);
      if (decoded is List) {
        final loaded = decoded
            .whereType<Map>()
            .map((m) => SyncRejection.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        if (loaded.isNotEmpty) {
          ref.read(syncRejectionsProvider.notifier).state = loaded;
        }
      }
    } catch (_) {}
  }

  final raw = await SecureStore.read(kLastSuccessfulSyncKey);
  if (raw == null || raw.isEmpty) return null;
  final parsed = DateTime.tryParse(raw)?.toLocal();
  if (parsed != null) {
    ref.read(lastSyncAtProvider.notifier).state = parsed;
  }
  return parsed;
});

/// Live count of changes not yet accepted by the server (retryable + stuck).
final pendingSyncCountProvider = StreamProvider<int>((ref) {
  return ref.watch(appDatabaseProvider).syncQueueDao.watchPendingCount();
});

/// Live count of pending changes still eligible for automatic retry.
final retryablePendingCountProvider = StreamProvider<int>((ref) {
  return ref.watch(appDatabaseProvider).syncQueueDao.watchRetryableCount();
});

/// Live count of pending changes that exhausted retries or were rejected (4xx).
final stuckSyncCountProvider = StreamProvider<int>((ref) {
  return ref.watch(appDatabaseProvider).syncQueueDao.watchStuckCount();
});

/// How worried the user should be about their backup state.
enum SyncHealth {
  /// Nothing queued â everything the app knows about has reached the server.
  healthy,

  /// Changes are queued but the last sync was recent: normal transient state.
  pending,

  /// Nothing has synced for a long time, or this device has never synced while
  /// holding data. The user's records exist only on this phone.
  stale,
}

/// Beyond this, un-backed-up data is treated as a real problem, not a blip.
const Duration kStaleSyncThreshold = Duration(hours: 24);

/// Combines queue depth, stuck/rejected state, and last-sync age into one UI signal.
final syncHealthProvider = Provider<SyncHealth>((ref) {
  final pending = ref.watch(pendingSyncCountProvider).valueOrNull ?? 0;
  final stuck = ref.watch(stuckSyncCountProvider).valueOrNull ?? 0;
  final rejections = ref.watch(syncRejectionsProvider);
  final lastSync = ref.watch(lastSyncAtProvider);
  final bootstrap = ref.watch(lastSyncBootstrapProvider);
  final hasAttempted = ref.watch(hasAttemptedSyncProvider);

  if (stuck > 0 || rejections.isNotEmpty) return SyncHealth.stale;
  if (pending == 0) return SyncHealth.healthy;
  // During cold start or immediately after sign-up before initial sync finishes,
  // show "Backing up..." instead of flashing a false red "Not backed up" alarm.
  if (lastSync == null && (bootstrap.isLoading || !hasAttempted)) {
    return SyncHealth.pending;
  }
  // Queued work after sync attempts with no successful sync ever recorded.
  if (lastSync == null) return SyncHealth.stale;

  return DateTime.now().difference(lastSync) > kStaleSyncThreshold
      ? SyncHealth.stale
      : SyncHealth.pending;
});

/// Why a sync run ended the way it did.
///
/// CRITICAL HISTORY: syncAllQueue() used to return a bare `int`, returning 0 for
/// FOUR different situations â nothing to sync, no server URL configured, not
/// authenticated, and "the push threw and we swallowed it". Force Sync mapped 0
/// to "Already up to date. No pending changes to sync.", so a user whose sync
/// had been failing for weeks was actively reassured their data was safe. That
/// is the path that lost real user data: they believed the message, reinstalled
/// the app, and their local-only records were gone.
///
/// A caller must never be able to mistake failure for success.
enum SyncStatus {
  /// Push and pull both completed against the server.
  success,

  /// No server URL configured â nothing was attempted.
  notConfigured,

  /// Not signed in, or no household yet â nothing was attempted.
  notAuthenticated,

  /// The server was reached for, but the run threw. Data is still local-only.
  failed,

  /// The sync operation timed out. Data is still saved locally.
  timedOut,

  /// The sync operation was explicitly cancelled. Data is still saved locally.
  cancelled,

  /// Another sync operation is already in progress for this client.
  inProgress,
}

/// Result of one sync run. Deliberately not an int.
class SyncOutcome {
  final SyncStatus status;

  /// Records the server accepted during the push.
  final int pushedCount;

  /// Operations still queued AFTER the run. Non-zero after a success means some
  /// items were rejected or skipped and need attention.
  final int pendingAfter;

  /// The underlying error, when [status] is [SyncStatus.failed] or [SyncStatus.timedOut].
  final Object? error;

  /// Specific entries or payloads the server rejected with a reason.
  final List<SyncRejection> rejections;

  /// Count of queued operations that paused at [SyncQueueDao.maxAttempts].
  final int stuckCount;

  const SyncOutcome({
    required this.status,
    this.pushedCount = 0,
    this.pendingAfter = 0,
    this.error,
    this.rejections = const [],
    this.stuckCount = 0,
  });

  bool get isSuccess => status == SyncStatus.success;

  /// True when this device holds changes the server has not acknowledged.
  bool get hasUnsyncedData => pendingAfter > 0 || rejections.isNotEmpty;

  /// True when the server explicitly rejected one or more items.
  bool get hasRejections => rejections.isNotEmpty;

  /// A short, honest, user-facing description. Never claims success.
  String get message {
    if (status == SyncStatus.notConfigured) {
      return 'No server is configured, so nothing has been backed up. '
          'Your data is only on this device.';
    }
    if (status == SyncStatus.notAuthenticated) {
      return 'You are not signed in, so nothing has been backed up. '
          'Your data is only on this device.';
    }
    if (status == SyncStatus.timedOut) {
      return 'Sync timed out. Your changes are saved on this device but are '
          'NOT backed up yet.';
    }
    if (status == SyncStatus.cancelled) {
      return 'Sync was cancelled. Your changes remain saved on this device.';
    }
    if (status == SyncStatus.inProgress) {
      return 'A sync is already in progress.';
    }
    if (status == SyncStatus.failed) {
      if (rejections.isNotEmpty) {
        return 'Server rejected the sync: ${rejections.first.reason}';
      }
      final errReason = SyncService.describeSyncError(error);
      if (errReason != null) {
        return 'Sync failed: $errReason';
      }
      return 'Could not reach the server. Your changes are saved on this '
          'device but are NOT backed up yet.';
    }
    if (rejections.isNotEmpty) {
      final first = rejections.first;
      final more =
          rejections.length > 1 ? ' (+${rejections.length - 1} more)' : '';
      return 'Server rejected ${rejections.length} change(s): '
          '${first.reason}$more';
    }
    if (pendingAfter > 0) {
      final s = pushedCount == 1 ? '' : 's';
      if (stuckCount > 0) {
        return 'Synced $pushedCount change$s, but $stuckCount failed permanently '
            'and need attention in Settings > Force Sync.';
      }
      return 'Synced $pushedCount change$s, but $pendingAfter could not be '
          'saved to the server.';
    }
    if (pushedCount > 0) {
      final s = pushedCount == 1 ? '' : 's';
      return 'Synced $pushedCount change$s.';
    }
    return 'Everything is already backed up.';
  }
}

class SyncService {
  final Ref _ref;
  Dio get _dio => _ref.read(authenticatedDioProvider);
  final Connectivity _connectivity = Connectivity();
  bool _isSyncing = false;
  // Set when triggerSync() is called while a sync is already in flight, so the mutation
  // that arrived mid-sync isn't silently dropped (data-persistence audit fix, 2026-09-17):
  // a rapid second mutation (e.g. creating a card right after an account) used to hit
  // `if (_isSyncing) return;` and vanish â the item stayed correctly saved locally but never
  // got pushed until some unrelated later action happened to trigger another sync.
  bool _hasPendingSync = false;

  // Mutual exclusion lock, active cancel token, and generation counter for concurrency & cancellation protection
  bool _isSyncRunning = false;
  int _activeOperationId = 0;
  CancelToken? _activeCancelToken;

  /// Whether a sync operation is currently in flight.
  bool get isSyncRunning => _isSyncRunning;

  /// Cancels the currently active sync operation if one is in flight.
  void cancelCurrentSync([String? reason]) {
    if (_activeCancelToken != null && !_activeCancelToken!.isCancelled) {
      _activeCancelToken!.cancel(reason ?? 'Sync cancelled');
    }
  }

  SyncService(this._ref) {
    _connectivity.onConnectivityChanged.listen((List<ConnectivityResult> results) {
      if (results.contains(ConnectivityResult.mobile) ||
          results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet)) {
        triggerSync();
      }
    });
  }

  /// How long [triggerSync] waits for more edits before syncing. Each sync
  /// pushes and pulls the whole household, so a burst of edits (a CSV import,
  /// a split, several quick entries) used to cost one full round trip EACH.
  /// Waiting briefly folds the burst into one sync (performance audit
  /// 2026-12-07). Explicit "Sync now" / login / logout call [syncAllQueue]
  /// directly and are not delayed.
  static const syncDebounce = Duration(seconds: 2);
  Timer? _debounceTimer;
  Completer<void>? _debounceCompleter;

  /// Fire-and-forget background sync triggered on any data mutation.
  /// Calls within [syncDebounce] of each other share one sync.
  Future<void> triggerSync() {
    final completer = _debounceCompleter ??= Completer<void>();
    _debounceTimer?.cancel();
    _debounceTimer = Timer(syncDebounce, () {
      _debounceTimer = null;
      final c = _debounceCompleter;
      _debounceCompleter = null;
      _runTriggeredSync().whenComplete(() {
        if (c != null && !c.isCompleted) c.complete();
      });
    });
    return completer.future;
  }

  Future<void> _runTriggeredSync() async {
    if (_isSyncing) {
      _hasPendingSync = true;
      return;
    }
    _isSyncing = true;
    try {
      do {
        _hasPendingSync = false;
        await syncAllQueue();
      } while (_hasPendingSync);
    } catch (e) {
      debugPrint('Auto-sync triggered error: $e');
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> syncEntry(Entry entry) async {
    final serverUrl = _ref.read(serverUrlProvider);
    final authState = _ref.read(authStateProvider).valueOrNull;

    if (serverUrl.isEmpty || authState == null || authState.authMode != AuthMode.authenticated) {
      return;
    }

    final householdId = authState.householdId;
    if (householdId == null || householdId.isEmpty || entry.householdId != householdId) {
      return;
    }

    final token = authState.token;
    if (token == null) return;

    try {
      final payload = {
        'id': entry.id,
        'categoryId': entry.categoryId,
        'kind': entry.kind.name,
        'accountId': entry.accountId,
        'cardId': entry.cardId,
        'entryDate': entry.entryDate.toIso8601String(),
        'amountPaise': entry.amount.paise,
        'note': entry.note,
        'parentId': entry.parentId,
        'version': entry.version,
        'createdAt': entry.createdAt.toIso8601String(),
        'updatedAt': entry.updatedAt.toIso8601String(),
      };

      final res = await _dio.post(
        '$serverUrl/entries/batch',
        data: [payload],
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
          },
        ),
      );
      final parsedRejections = extractBatchEntryRejections(res.data);
      if (parsedRejections.isNotEmpty) {
        final db = _ref.read(appDatabaseProvider);
        final qId = _uuid.v4();
        await db.syncQueueDao.enqueue(
          id: qId,
          op: 'insert',
          entity: 'entry',
          entityId: entry.id,
          payload: payload,
        );
        await db.syncQueueDao.markPermanentlyFailed(qId);
        await _recordRejections(parsedRejections.values.toList());
      } else {
        await _clearRejectionsForIds([entry.id]);
      }
    } catch (e) {
      try {
        final db = _ref.read(appDatabaseProvider);
        final qId = _uuid.v4();
        await db.syncQueueDao.enqueue(
          id: qId,
          op: 'insert',
          entity: 'entry',
          entityId: entry.id,
          payload: {
            'id': entry.id,
            'householdId': entry.householdId,
            'categoryId': entry.categoryId,
            'kind': entry.kind.name,
            'accountId': entry.accountId,
            'cardId': entry.cardId,
            'entryDate': entry.entryDate.toIso8601String(),
            'amountPaise': entry.amount.paise,
            'note': entry.note,
            'parentId': entry.parentId,
            'version': entry.version,
            'createdAt': entry.createdAt.toIso8601String(),
            'updatedAt': entry.updatedAt.toIso8601String(),
          },
        );
        if (isPermanentHttpError(e)) {
          await db.syncQueueDao.markPermanentlyFailed(qId);
          final reason = describeSyncError(e) ?? 'Rejected by server';
          await _recordRejections([
            SyncRejection(
              id: entry.id,
              entity: 'entry',
              reason: reason,
              statusCode:
                  e is DioException ? e.response?.statusCode : null,
              recordedAt: DateTime.now(),
            ),
          ]);
        }
      } catch (_) {}
    }
  }

  Future<SyncOutcome> syncAllQueue({
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    // Concurrency / duplicate sync protection:
    // Prevent multiple sync operations from running concurrently.
    if (_isSyncRunning) {
      return SyncOutcome(
        status: SyncStatus.inProgress,
        pendingAfter: await _safePendingCount(),
      );
    }

    _isSyncRunning = true;
    final opId = ++_activeOperationId;

    // Link provided cancelToken or create a new one
    final effectiveCancelToken = cancelToken ?? CancelToken();
    _activeCancelToken = effectiveCancelToken;

    // Explicit timeout: aborts underlying network operations via CancelToken
    bool isTimedOut = false;
    final timer = Timer(timeout, () {
      isTimedOut = true;
      if (!effectiveCancelToken.isCancelled) {
        effectiveCancelToken.cancel('Sync operation timed out after ${timeout.inSeconds}s');
      }
    });

    final serverUrl = _ref.read(serverUrlProvider);
    final authState = _ref.read(authStateProvider).valueOrNull;

    try {
      // Each bail-out now reports WHY. These all used to return 0, which the UI
      // could not distinguish from "nothing needed syncing".
      if (serverUrl.isEmpty) {
        return SyncOutcome(
          status: SyncStatus.notConfigured,
          pendingAfter: await _safePendingCount(),
        );
      }

      if (authState == null || authState.authMode != AuthMode.authenticated) {
        return SyncOutcome(
          status: SyncStatus.notAuthenticated,
          pendingAfter: await _safePendingCount(),
        );
      }

      final householdId = authState.householdId;
      if (householdId == null || householdId.isEmpty) {
        return SyncOutcome(
          status: SyncStatus.notAuthenticated,
          pendingAfter: await _safePendingCount(),
        );
      }

      final token = authState.token;
      if (token == null) {
        return SyncOutcome(
          status: SyncStatus.notAuthenticated,
          pendingAfter: await _safePendingCount(),
        );
      }

      if (effectiveCancelToken.isCancelled || opId != _activeOperationId) {
        return SyncOutcome(
          status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
          pendingAfter: await _safePendingCount(),
        );
      }

      final db = _ref.read(appDatabaseProvider);

      // Tier 2 #12: a household viewer has read-only access — the server would
      // refuse every push, so only pull (keeps this phone in step, no errors).
      if (_ref.read(householdRoleProvider) == HouseholdRole.viewer) {
        try {
          await pullFromServer(cancelToken: effectiveCancelToken);
        } catch (pullErr) {
          return SyncOutcome(status: SyncStatus.failed, pendingAfter: await _safePendingCount(), error: pullErr);
        }
        if (opId != _activeOperationId || effectiveCancelToken.isCancelled || isTimedOut) {
          return SyncOutcome(
            status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
            pendingAfter: await _safePendingCount(),
          );
        }
        await _recordSuccessfulSync();
        return SyncOutcome(status: SyncStatus.success, pendingAfter: await _safePendingCount());
      }

      // 1. Ensure any offline/local entities are migrated to active household
      await AppInitService.migrateLocalDataToHousehold(db, householdId);

      // 2. Ensure accounts with positive balances have opening balance entries so they are never lost
      await db.accountDao.ensureOpeningBalanceEntries(householdId);

      if (effectiveCancelToken.isCancelled || opId != _activeOperationId) {
        return SyncOutcome(
          status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
          pendingAfter: await _safePendingCount(),
        );
      }

      // 3. Snapshot queued entry and deletion ops BEFORE assembling /sync/batch so
      //    every queued change is pushed with its categories, accounts, cards, and
      //    goals already present on the server, avoiding foreign-key rejections and
      //    clock-skew races on a fixed pushCutoff timestamp.
      const int successCount = 0;
      try {
        final queuedBeforePush = await db.syncQueueDao.getPending();
        final queuedEntryOpsBeforePush = <SyncQueueTableData>[];
        for (final op in queuedBeforePush) {
          if (op.entity != 'entry') continue;
          try {
            final payload = jsonDecode(op.payload);
            if (payload is Map &&
                payload.containsKey('householdId') &&
                payload['householdId'] != householdId) {
              continue;
            }
          } catch (_) {}
          queuedEntryOpsBeforePush.add(op);
        }

        // Categories
        final categories = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(householdId))).get();
        final categoriesPayload = categories.map((c) => {
          'id': c.id,
          'kind': c.kind,
          'groupCode': c.groupCode,
          'name': c.name,
          'needOrWant': c.needOrWant,
          'isDeduction': c.isDeduction,
          'isSystem': c.isSystem,
          'sortOrder': c.sortOrder,
          'archivedAt': c.archivedAt?.toIso8601String(),
        }).toList();

        // Accounts (preserve exact IDs for foreign-key consistency)
        final accounts = await (db.select(db.accountsTable)..where((a) => a.householdId.equals(householdId))).get();
        final accountsPayload = accounts.map((a) => {
          'id': a.id,
          'name': a.name,
          'type': a.type,
          'currentBalancePaise': a.currentBalancePaise,
          'isActive': a.isActive,
          'sortOrder': a.sortOrder,
        }).toList();

        // Credit Cards
        final cards = await (db.select(db.creditCardsTable)..where((c) => c.householdId.equals(householdId))).get();
        final cardsPayload = cards.map((c) => {
          'id': c.id,
          'name': c.name,
          'previousOutstandingPaise': c.previousOutstandingPaise,
          'isActive': c.isActive,
          'annualRateBps': c.annualRateBps,
          'minPaymentPaise': c.minPaymentPaise,
          if (c.dueDay != null) 'dueDay': c.dueDay,
        }).toList();

        // Card Transactions (scoped strictly to active household's cards)
        final cardIds = cards.map((c) => c.id).toSet();
        final cardTxns = cardIds.isEmpty
            ? <CardTransactionsTableData>[]
            : await (db.select(db.cardTransactionsTable)..where((t) => t.cardId.isIn(cardIds))).get();
        final cardTxnsPayload = cardTxns.map((t) => {
          'id': t.id,
          'cardId': t.cardId,
          'txnDate': t.txnDate.toIso8601String(),
          'description': t.description,
          'amountPaise': t.amountPaise,
          'sNo': t.sNo,
        }).toList();

        // Planned Bills (Payables)
        final bills = await (db.select(db.plannedBillsTable)..where((b) => b.householdId.equals(householdId))).get();
        final billsPayload = bills.map((b) => {
          'id': b.id,
          'name': b.name,
          'amountPaise': b.amountPaise,
          'dueDate': b.dueDate?.toIso8601String(),
          'isPaid': b.isPaid,
          'entryId': b.entryId,
        }).toList();

        // Receivables
        final receivables = await (db.select(db.receivablesTable)..where((r) => r.householdId.equals(householdId))).get();
        final receivablesPayload = receivables.map((r) => {
          'id': r.id,
          'personName': r.personName,
          'amountPaise': r.amountPaise,
          'status': r.status,
          'dueDate': r.dueDate?.toIso8601String(),
          'entryId': r.entryId,
        }).toList();

        // Saving Goals
        final goals = await (db.select(db.savingGoalsTable)..where((g) => g.householdId.equals(householdId))).get();
        final goalsPayload = goals.map((g) => {
          'id': g.id,
          'bucket': g.bucket,
          'name': g.name,
          'targetPaise': g.targetPaise,
          'monthlyBudgetPaise': g.monthlyBudgetPaise,
          'archivedAt': g.archivedAt?.toIso8601String(),
          'targetDate': g.targetDate?.toUtc().toIso8601String(),
        }).toList();

        // Goal Contributions (scoped strictly to active household's goals)
        final goalIds = goals.map((g) => g.id).toSet();
        final goalContribs = goalIds.isEmpty
            ? <GoalContributionsTableData>[]
            : await (db.select(db.goalContributionsTable)..where((c) => c.goalId.isIn(goalIds))).get();
        final goalContribsPayload = goalContribs.map((c) => {
          'id': c.id,
          'goalId': c.goalId,
          'amountPaise': c.amountPaise,
          'contributionDate': c.contributionDate.toIso8601String(),
          'note': c.note,
        }).toList();

        // Sinking Funds
        final funds = await (db.select(db.sinkingFundsTable)..where((f) => f.householdId.equals(householdId))).get();
        final fundsPayload = funds.map((f) => {
          'id': f.id,
          'name': f.name,
          'openingReservePaise': f.openingReservePaise,
          'archivedAt': f.archivedAt?.toIso8601String(),
        }).toList();

        // Fund Movements (scoped strictly to active household's funds)
        final fundIds = funds.map((f) => f.id).toSet();
        final fundMovements = fundIds.isEmpty
            ? <FundMovementsTableData>[]
            : await (db.select(db.fundMovementsTable)..where((m) => m.fundId.isIn(fundIds))).get();
        final fundMovementsPayload = fundMovements.map((m) => {
          'id': m.id,
          'fundId': m.fundId,
          'type': m.type,
          'amountPaise': m.amountPaise,
          'movementDate': m.movementDate.toIso8601String(),
          'note': m.note,
        }).toList();

        // Budgets
        final budgets = await (db.select(db.budgetsTable)..where((b) => b.householdId.equals(householdId))).get();
        final budgetsPayload = budgets.map((b) => {
          'id': b.id,
          'categoryId': b.categoryId,
          'yearMonth': b.yearMonth,
          'amountPaise': b.amountPaise,
        }).toList();

        // Reserve Lines
        final reserveLines = await (db.select(db.reserveLinesTable)..where((r) => r.householdId.equals(householdId))).get();
        final reserveLinesPayload = reserveLines.map((r) => {
          'id': r.id,
          'yearMonth': r.yearMonth,
          'name': r.name,
          'amountPaise': r.amountPaise,
          'source': r.source,
        }).toList();

        // Entries
        final allEntries = await (db.select(db.entriesTable)..where((e) => e.householdId.equals(householdId))).get();
        final entriesPayload = allEntries.map((e) => {
          'id': e.id,
          'categoryId': e.categoryId,
          'kind': e.kind,
          'accountId': e.accountId,
          'cardId': e.cardId,
          'entryDate': e.entryDate.toIso8601String(),
          'amountPaise': e.amountPaise,
          'note': e.note,
          'parentId': e.parentId,
          'version': e.version,
          'createdAt': e.createdAt.toIso8601String(),
          'updatedAt': e.updatedAt.toIso8601String(),
          'deletedAt': e.deletedAt?.toIso8601String(),
        }).toList();

        // Annual Targets
        final annualTargets = await (db.select(db.annualTargetsTable)..where((t) => t.householdId.equals(householdId))).get();
        final annualTargetsPayload = annualTargets.map((t) => {
          'id': t.id,
          'title': t.title,
          'targetPaise': t.targetPaise,
          'type': t.type,
        }).toList();

        // Recurring Rules — include soft-deleted so server propagates deletions
        final recurringRules =
            await db.recurringRuleDao.getAllIncludeDeleted(householdId);
        final recurringRulesPayload =
            recurringRules.map(RecurringService.toSyncPayload).toList();

        // Tier 2: category rules + loans, soft-deleted rows included so the
        // deletion reaches other phones (server applies last-write-wins).
        final categoryRules = await (db.select(db.categoryRulesTable)
              ..where((r) => r.householdId.equals(householdId)))
            .get();
        final loans = await (db.select(db.loansTable)
              ..where((l) => l.householdId.equals(householdId)))
            .get();

        // Pending hard deletions snapshotted before the push (all deletable entities, incl. annual targets)
        final deletionOps = queuedBeforePush
            .where((op) => op.op == 'delete' && SyncQueueDao.deletableEntities.contains(op.entity))
            .toList();
        final deletionsPayload = deletionOps
            .map((op) => {'entity': op.entity, 'id': op.entityId})
            .toList();

        final batchPayload = {
          'categories': categoriesPayload,
          'accounts': accountsPayload,
          'creditCards': cardsPayload,
          'cardTransactions': cardTxnsPayload,
          'plannedBills': billsPayload,
          'receivables': receivablesPayload,
          'savingGoals': goalsPayload,
          'goalContributions': goalContribsPayload,
          'sinkingFunds': fundsPayload,
          'fundMovements': fundMovementsPayload,
          'budgets': budgetsPayload,
          'reserveLines': reserveLinesPayload,
          'annualTargets': annualTargetsPayload,
          'entries': entriesPayload,
          'recurringRules': recurringRulesPayload,
          'categoryRules': categoryRules.map(categoryRuleToSyncPayload).toList(),
          'loans': loans.map(loanToSyncPayload).toList(),
          if (deletionsPayload.isNotEmpty) 'deletions': deletionsPayload,
        };

        Future<Response<dynamic>> postBatch(Map<String, dynamic> body) => _dio.post(
              '$serverUrl/sync/batch',
              data: body,
              cancelToken: effectiveCancelToken,
              options: Options(
                headers: {
                  'Authorization': 'Bearer $token',
                },
                sendTimeout: const Duration(seconds: 45),
                receiveTimeout: const Duration(seconds: 45),
              ),
            );

        Response<dynamic> res;
        try {
          res = await postBatch(batchPayload);
        } on DioException catch (e) {
          // A server that has not been updated yet does not know the card due
          // day and rejects the whole batch (HTTP 400, "dueDay should not
          // exist"). Send it again without that field so everything else still
          // syncs. The due day stays on this phone until the server is updated.
          final rejectedDueDay =
              e.response?.statusCode == 400 && '${e.response?.data}'.contains('dueDay');
          if (!rejectedDueDay) rethrow;
          res = await postBatch({
            ...batchPayload,
            'creditCards': [
              for (final card in cardsPayload) {...card}..remove('dueDay'),
            ],
          });
        }
        debugPrint('Comprehensive Batch Sync to server successful: ${res.data}');

        // Reconcile snapshotted entry ops against server response:
        // accepted ops are marked synced regardless of push latency; server-rejected
        // ops are marked permanently failed and surfaced with their exact reason.
        final batchRejections = await _reconcileEntryOpsAfterBatch(
          db,
          res.data,
          queuedEntryOpsBeforePush,
          allEntries.map((e) => e.id).toSet(),
        );

        // Mark delete ops as synced (the server applied them or they were already tombstoned)
        for (final op in deletionOps) {
          await db.syncQueueDao.markSynced(op.id);
        }

        // 4b. Replay month closes/reopens the server has not accepted yet (after the push, so a
        //     server-side close sees this device's entries).
        final monthRejections = await _replayMonthStatusOps(
          db,
          serverUrl,
          token,
          householdId,
          cancelToken: effectiveCancelToken,
        );
        final allRejections = [...batchRejections, ...monthRejections];

        if (effectiveCancelToken.isCancelled || opId != _activeOperationId) {
          return SyncOutcome(
            status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
            pushedCount: successCount + allEntries.length,
            pendingAfter: await _safePendingCount(),
          );
        }

        // 5. AFTER pushing local data, pull any latest server-side changes to merge.
        // pullFromServer throws on any failure â do NOT swallow the error here;
        // a failed pull must NOT be reported as a success to the user.
        try {
          await pullFromServer(cancelToken: effectiveCancelToken);
        } catch (pullErr) {
          debugPrint('[SyncService] Pull failed after successful push: $pullErr');
          return SyncOutcome(
            status: SyncStatus.failed,
            pushedCount: successCount + allEntries.length,
            pendingAfter: await _safePendingCount(),
            error: pullErr,
          );
        }

        // Only now may this be called a success â and verify generation counter hasn't been superseded
        if (opId != _activeOperationId || effectiveCancelToken.isCancelled || isTimedOut) {
          return SyncOutcome(
            status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
            pushedCount: successCount + allEntries.length,
            pendingAfter: await _safePendingCount(),
          );
        }

        await _recordSuccessfulSync();

        final stuckCount = await _safeStuckCount();
        final rejections = _ref.read(syncRejectionsProvider);
        return SyncOutcome(
          status: SyncStatus.success,
          pushedCount: successCount + allEntries.length,
          pendingAfter: await _safePendingCount(),
          rejections: rejections.isNotEmpty ? rejections : allRejections,
          stuckCount: stuckCount,
        );
      } catch (e) {
        debugPrint('Error during comprehensive batch sync: $e');

        // If cancelled or timed out, do NOT perform fallback pull!
        if (effectiveCancelToken.isCancelled || isTimedOut) {
          return SyncOutcome(
            status: isTimedOut ? SyncStatus.timedOut : SyncStatus.cancelled,
            pushedCount: successCount,
            pendingAfter: await _safePendingCount(),
            error: e,
          );
        }

        if (isPermanentHttpError(e)) {
          final reason = describeSyncError(e) ?? 'Rejected by server';
          final rejection = SyncRejection(
            id: 'sync_batch',
            entity: 'sync',
            reason: reason,
            statusCode: e is DioException ? e.response?.statusCode : null,
            recordedAt: DateTime.now(),
          );
          await _recordRejections([rejection]);
          try {
            final retryableOps = await db.syncQueueDao.getPending();
            for (final op in retryableOps) {
              if (op.attempts < SyncQueueDao.maxAttempts &&
                  (op.entity == 'entry' ||
                      SyncQueueDao.deletableEntities.contains(op.entity))) {
                await db.syncQueueDao.markPermanentlyFailed(op.id);
              }
            }
          } catch (_) {}
          return SyncOutcome(
            status: SyncStatus.failed,
            pushedCount: successCount,
            pendingAfter: await _safePendingCount(),
            error: e,
            rejections: [rejection],
            stuckCount: await _safeStuckCount(),
          );
        }

        // Even if the batch push failed, attempt a best-effort pull so the
        // device at least has the latest server state (push failure â  data loss).
        // pullFromServer throws on failure; swallow it here because the primary
        // error (push failure) is what we report â the pull is best-effort only.
        try {
          await pullFromServer(cancelToken: effectiveCancelToken);
        } catch (pullErr) {
          debugPrint('[SyncService] Fallback pull also failed: $pullErr');
        }
        // The failure is REPORTED, not swallowed. Returning successCount here is
        // what let a failed push masquerade as "0 changes needed syncing".
        // NOTE: the fallback pull above does NOT make this a success â the user's
        // own changes still have not reached the server.
        return SyncOutcome(
          status: SyncStatus.failed,
          pushedCount: successCount,
          pendingAfter: await _safePendingCount(),
          error: e,
          rejections: _ref.read(syncRejectionsProvider),
          stuckCount: await _safeStuckCount(),
        );
      }
    } finally {
      timer.cancel();
      if (_activeCancelToken == effectiveCancelToken) {
        _activeCancelToken = null;
      }
      _ref.read(hasAttemptedSyncProvider.notifier).state = true;
      _isSyncRunning = false;
    }
  }

  /// Extracts `{id: SyncRejection}` from `/entries/batch` or `/sync/batch` responses.
  static Map<String, SyncRejection> extractBatchEntryRejections(
      Object? responseBody) {
    final result = <String, SyncRejection>{};
    if (responseBody is Map) {
      final info = responseBody['entries'];
      if (info is Map) {
        _collectRejectionsInto(info['rejected'], result);
      }
      if (responseBody.containsKey('rejected')) {
        _collectRejectionsInto(responseBody['rejected'], result);
      }
    }
    return result;
  }

  static void _collectRejectionsInto(
      Object? rawList, Map<String, SyncRejection> out) {
    if (rawList is! List) return;
    final now = DateTime.now();
    for (final item in rawList) {
      if (item is! Map) continue;
      final id = item['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final rawReason = item['reason']?.toString().trim();
      final reason = (rawReason == null || rawReason.isEmpty)
          ? 'Rejected by server'
          : humanizeRejectionReason(rawReason);
      out[id] = SyncRejection(
        id: id,
        entity: 'entry',
        reason: reason,
        recordedAt: now,
      );
    }
  }

  /// Translates low-level server DTO/DB rejection strings into clear, actionable
  /// user-facing messages so users never see internal field names like `amountPaise`.
  static String humanizeRejectionReason(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('amountPaise must be an integer')) {
      return 'An entry amount is too large to sync — edit or delete it in Transactions';
    }
    if (trimmed.contains('Only adjustments and income deductions may be negative')) {
      return 'Amount cannot be negative for this transaction type';
    }
    final closedMatch = RegExp(r'closed month (\d{4}-\d{2})').firstMatch(trimmed);
    if (closedMatch != null) {
      return 'Month ${closedMatch.group(1)} is closed — reopen it to sync changes';
    }
    if (trimmed.contains('Referenced account') && trimmed.contains('does not exist')) {
      return 'Linked account does not exist on server — reassign or force sync';
    }
    return trimmed;
  }

  /// Returns true for permanent HTTP 4xx client/validation errors that retrying
  /// the exact same payload cannot resolve (401/403/408/429 remain retryable).
  static bool isPermanentHttpError(Object? error) {
    if (error is! DioException) return false;
    final code = error.response?.statusCode;
    if (code == null || code < 400 || code >= 500) return false;
    return code != 401 && code != 403 && code != 408 && code != 429;
  }

  /// Formats a concise server validation or HTTP error message when available.
  static String? describeSyncError(Object? error) {
    if (error is! DioException) return null;
    final status = error.response?.statusCode;
    final data = error.response?.data;
    String? detail;
    if (data is Map) {
      final msg = data['message'];
      if (msg is List && msg.isNotEmpty) {
        detail = msg.take(2).map((e) => e.toString()).join('; ');
      } else if (msg is String && msg.trim().isNotEmpty) {
        detail = msg.trim();
      } else if (data['error'] is String &&
          (data['error'] as String).trim().isNotEmpty) {
        detail = (data['error'] as String).trim();
      }
    } else if (data is String && data.trim().isNotEmpty) {
      detail = data.trim();
    }
    if (detail != null && status != null) {
      return 'HTTP $status: $detail';
    }
    if (status != null && isPermanentHttpError(error)) {
      return 'HTTP $status ${error.response?.statusMessage ?? ''}'.trim();
    }
    return detail;
  }

  Future<List<SyncRejection>> _reconcileEntryOpsAfterBatch(
    AppDatabase db,
    Object? responseBody,
    List<SyncQueueTableData> queuedEntryOpsBeforePush,
    Set<String> pushedEntryIds,
  ) async {
    try {
      int failed = 0;
      if (responseBody is Map && responseBody['entries'] is Map) {
        final info = responseBody['entries'] as Map;
        failed = (info['failed'] as num?)?.toInt() ?? 0;
      }
      final rejectedMap = extractBatchEntryRejections(responseBody);

      // Clear prior entry rejections that did not re-occur for pushed entries,
      // or that belong to entries no longer present in the database.
      final activeIds = pushedEntryIds.toSet();
      final existingRejections = _ref.read(syncRejectionsProvider);
      final staleMissingIds = existingRejections
          .where((r) => r.entity == 'entry' && !activeIds.contains(r.id))
          .map((r) => r.id);
      final clearedIds = queuedEntryOpsBeforePush
          .map((op) => op.entityId)
          .where((id) => !rejectedMap.containsKey(id))
          .toList();
      if (clearedIds.isNotEmpty || rejectedMap.isEmpty || staleMissingIds.isNotEmpty) {
        await _clearRejectionsForIds([
          ...clearedIds,
          ...staleMissingIds,
          if (failed == 0 && rejectedMap.isEmpty) ...pushedEntryIds,
          'sync_batch',
        ]);
      }

      if (failed > 0 && rejectedMap.isEmpty) {
        // Server reported failures without per-id reasons: keep queued so data is not lost.
        return const [];
      }

      for (final op in queuedEntryOpsBeforePush) {
        if (rejectedMap.containsKey(op.entityId)) {
          await db.syncQueueDao.markPermanentlyFailed(op.id);
          continue;
        }
        if (op.op == 'delete' || pushedEntryIds.contains(op.entityId)) {
          await db.syncQueueDao.markSynced(op.id);
        }
      }

      if (rejectedMap.isNotEmpty) {
        final list = rejectedMap.values.toList();
        await _recordRejections(list);
        return list;
      }
      return const [];
    } catch (e) {
      debugPrint('[SyncService] Could not reconcile sync queue: $e');
      return const [];
    }
  }

  Future<void> _recordRejections(List<SyncRejection> incoming) async {
    if (incoming.isEmpty) return;
    final current = Map<String, SyncRejection>.fromEntries(
      _ref.read(syncRejectionsProvider).map((r) => MapEntry(r.id, r)),
    );
    for (final r in incoming) {
      current[r.id] = r;
    }
    final next = current.values.toList();
    _ref.read(syncRejectionsProvider.notifier).state = next;
    try {
      await SecureStore.write(
        kSyncRejectionsKey,
        jsonEncode(next.map((r) => r.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _clearRejectionsForIds(List<String> ids) async {
    if (ids.isEmpty) return;
    final idSet = ids.toSet();
    final existing = _ref.read(syncRejectionsProvider);
    final next = existing.where((r) => !idSet.contains(r.id)).toList();
    if (next.length == existing.length) return;
    _ref.read(syncRejectionsProvider.notifier).state = next;
    try {
      if (next.isEmpty) {
        await SecureStore.delete(kSyncRejectionsKey);
      } else {
        await SecureStore.write(
          kSyncRejectionsKey,
          jsonEncode(next.map((r) => r.toJson()).toList()),
        );
      }
    } catch (_) {}
  }

  /// Resets paused/failed operations to 0 attempts and immediately runs a sync.
  Future<SyncOutcome> retryStuckOperations() async {
    final db = _ref.read(appDatabaseProvider);
    await db.syncQueueDao.retryStuckOps();
    _ref.read(syncRejectionsProvider.notifier).state = const [];
    try {
      await SecureStore.delete(kSyncRejectionsKey);
    } catch (_) {}
    return syncAllQueue();
  }

  /// Discards paused/rejected operations so the queue and banner clear cleanly.
  Future<void> discardStuckOperations() async {
    final db = _ref.read(appDatabaseProvider);
    await db.syncQueueDao.discardStuckOps();
    _ref.read(syncRejectionsProvider.notifier).state = const [];
    try {
      await SecureStore.delete(kSyncRejectionsKey);
    } catch (_) {}
  }

  Future<int> _safeStuckCount() async {
    try {
      final stuck = await _ref.read(appDatabaseProvider).syncQueueDao.getStuckOps();
      return stuck.length;
    } catch (_) {
      return 0;
    }
  }

  /// Reads queue depth without ever throwing â this runs on error paths where a
  /// second exception would mask the original failure.
  Future<int> _safePendingCount() async {
    try {
      return await _ref.read(appDatabaseProvider).syncQueueDao.pendingCount();
    } catch (_) {
      return 0;
    }
  }

  /// Persists the moment of the last fully-successful sync, so the app can tell
  /// the user how long their data has been un-backed-up.
  Future<void> _recordSuccessfulSync() async {
    final now = DateTime.now();
    // Update the in-memory state FIRST, unconditionally. The push/pull above
    // already succeeded â the secure-storage write below only persists the
    // timestamp for a fresh cold start, and it can stall (e.g. keystore
    // access hanging while the app is backgrounded). A slow or failed write
    // must never leave a genuinely successful sync looking unsynced.
    _ref.read(lastSyncAtProvider.notifier).state = now;
    try {
      await SecureStore.write(
        kLastSuccessfulSyncKey,
        now.toUtc().toIso8601String(),
      ).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Never let bookkeeping break a sync that actually worked. Only the
      // persisted timestamp is lost; this session's UI is already correct.
    }
  }

  /// Pulls all household data from backend PostgreSQL into local SQLite (GET /sync/pull).
  ///
  /// **Throws** on any network, auth, or data-parsing failure so callers cannot
  /// silently ignore a broken pull and falsely report success to the user.
  /// Returns normally (void) only when the pull fully succeeded.
  Future<void> pullFromServer({CancelToken? cancelToken}) async {
    final serverUrl = _ref.read(serverUrlProvider);
    final authState = _ref.read(authStateProvider).valueOrNull;

    if (serverUrl.isEmpty || authState == null || authState.authMode != AuthMode.authenticated) {
      // Not authenticated â not an error, just a no-op.
      return;
    }

    final token = authState.token;
    if (token == null) return;

    if (cancelToken?.isCancelled ?? false) return;

    final db = _ref.read(appDatabaseProvider);
    final householdId = authState.householdId ?? 'default';

    try {
      final res = await _dio.get(
        '$serverUrl/sync/pull',
        cancelToken: cancelToken,
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
          },
          sendTimeout: const Duration(seconds: 45),
          receiveTimeout: const Duration(seconds: 45),
        ),
      );

      final data = res.data;
      if (data == null || data is! Map) {
        throw Exception(
          'Server returned an unexpected response for /sync/pull '
          '(type: ${data?.runtimeType}, status: ${res.statusCode}).',
        );
      }
      if (cancelToken?.isCancelled ?? false) return;
      final unsentCloses = <String>[];

      await db.transaction(() async {
        if (cancelToken?.isCancelled ?? false) return;
        await db.batch((b) {
          // 1. Categories
          if (data['categories'] != null && data['categories'] is List) {
            final cats = (data['categories'] as List).map((c) => CategoriesTableCompanion.insert(
              id: c['id'] as String,
              householdId: (c['householdId'] ?? householdId) as String,
              kind: (c['kind'] ?? 'spending') as String,
              groupCode: Value(c['groupCode'] as String?),
              name: (c['name'] ?? 'Category') as String,
              needOrWant: Value(c['needOrWant'] as String?),
              isDeduction: Value((c['isDeduction'] as bool?) ?? false),
              isSystem: Value((c['isSystem'] as bool?) ?? false),
              sortOrder: Value((c['sortOrder'] as int?) ?? 0),
              archivedAt: Value(c['archivedAt'] != null ? DateTime.parse(c['archivedAt'] as String) : null),
            )).toList();
            b.insertAllOnConflictUpdate(db.categoriesTable, cats);
          }

          // 2. Accounts
          if (data['accounts'] != null && data['accounts'] is List) {
            final accounts = (data['accounts'] as List).map((a) => AccountsTableCompanion.insert(
              id: a['id'] as String,
              householdId: (a['householdId'] ?? householdId) as String,
              name: (a['name'] ?? 'Account') as String,
              type: (a['type'] ?? 'bank') as String,
              currentBalancePaise: Value((a['currentBalancePaise'] as num?)?.toInt() ?? 0),
              isActive: Value((a['isActive'] as bool?) ?? true),
              sortOrder: Value((a['sortOrder'] as int?) ?? 0),
            )).toList();
            b.insertAllOnConflictUpdate(db.accountsTable, accounts);
          }

          // 3. Credit Cards
          if (data['creditCards'] != null && data['creditCards'] is List) {
            final cards = (data['creditCards'] as List).map((c) => CreditCardsTableCompanion.insert(
              id: c['id'] as String,
              householdId: (c['householdId'] ?? householdId) as String,
              name: (c['name'] ?? 'Card') as String,
              previousOutstandingPaise: Value((c['previousOutstandingPaise'] as num?)?.toInt() ?? 0),
              isActive: Value((c['isActive'] as bool?) ?? true),
              // Only overwrite when the server sent the field (an older server
              // that doesn't know it must not wipe the local value).
              annualRateBps: (c as Map).containsKey('annualRateBps')
                  ? Value((c['annualRateBps'] as num?)?.toInt())
                  : const Value.absent(),
              minPaymentPaise: c.containsKey('minPaymentPaise')
                  ? Value((c['minPaymentPaise'] as num?)?.toInt())
                  : const Value.absent(),
              // Older server / null from server must not wipe a day set on this phone.
              dueDay: (c['dueDay'] is num) ? Value((c['dueDay'] as num).toInt()) : const Value.absent(),
            )).toList();
            b.insertAllOnConflictUpdate(db.creditCardsTable, cards);
          }

          // 4. Card Transactions
          if (data['cardTransactions'] != null && data['cardTransactions'] is List) {
            final cardTxns = (data['cardTransactions'] as List).map((t) => CardTransactionsTableCompanion.insert(
              id: t['id'] as String,
              cardId: t['cardId'] as String,
              txnDate: DateTime.parse(t['txnDate'] as String),
              description: (t['description'] ?? '') as String,
              amountPaise: (t['amountPaise'] as num?)?.toInt() ?? 0,
              sNo: Value(t['sNo'] as int?),
            )).toList();
            b.insertAllOnConflictUpdate(db.cardTransactionsTable, cardTxns);
          }

          // 5. Planned Bills
          if (data['plannedBills'] != null && data['plannedBills'] is List) {
            final bills = (data['plannedBills'] as List).map((bl) => PlannedBillsTableCompanion.insert(
              id: bl['id'] as String,
              householdId: (bl['householdId'] ?? householdId) as String,
              name: (bl['name'] ?? 'Bill') as String,
              amountPaise: (bl['amountPaise'] as num?)?.toInt() ?? 0,
              dueDate: Value(bl['dueDate'] != null ? DateTime.parse(bl['dueDate'] as String) : null),
              isPaid: Value((bl['isPaid'] as bool?) ?? false),
              entryId: Value((bl['entryId'] ?? bl['entry_id']) as String?),
            )).toList();
            b.insertAllOnConflictUpdate(db.plannedBillsTable, bills);
          }

          // 6. Receivables
          if (data['receivables'] != null && data['receivables'] is List) {
            final recs = (data['receivables'] as List).map((r) => ReceivablesTableCompanion.insert(
              id: r['id'] as String,
              householdId: (r['householdId'] ?? householdId) as String,
              personName: (r['personName'] ?? 'Person') as String,
              amountPaise: (r['amountPaise'] as num?)?.toInt() ?? 0,
              status: Value((r['status'] as String?) ?? 'open'),
              dueDate: Value(r['dueDate'] != null ? DateTime.parse(r['dueDate'] as String) : null),
              entryId: Value((r['entryId'] ?? r['entry_id']) as String?),
            )).toList();
            b.insertAllOnConflictUpdate(db.receivablesTable, recs);
          }

          // 7. Saving Goals
          if (data['savingGoals'] != null && data['savingGoals'] is List) {
            final goals = (data['savingGoals'] as List).map((g) => SavingGoalsTableCompanion.insert(
              id: g['id'] as String,
              householdId: (g['householdId'] ?? householdId) as String,
              bucket: (g['bucket'] ?? 'other_goals') as String,
              name: (g['name'] ?? 'Goal') as String,
              targetPaise: Value((g['targetPaise'] as num?)?.toInt()),
              monthlyBudgetPaise: Value((g['monthlyBudgetPaise'] as num?)?.toInt() ?? 0),
              archivedAt: Value(g['archivedAt'] != null ? DateTime.parse(g['archivedAt'] as String) : null),
              targetDate: (g as Map).containsKey('targetDate')
                  ? Value(g['targetDate'] != null ? DateTime.parse(g['targetDate'] as String).toLocal() : null)
                  : const Value.absent(),
            )).toList();
            b.insertAllOnConflictUpdate(db.savingGoalsTable, goals);
          }

          // 8. Sinking Funds
          if (data['sinkingFunds'] != null && data['sinkingFunds'] is List) {
            final funds = (data['sinkingFunds'] as List).map((f) => SinkingFundsTableCompanion.insert(
              id: f['id'] as String,
              householdId: (f['householdId'] ?? householdId) as String,
              name: (f['name'] ?? 'Fund') as String,
              openingReservePaise: Value((f['openingReservePaise'] as num?)?.toInt() ?? 0),
              archivedAt: Value(f['archivedAt'] != null ? DateTime.parse(f['archivedAt'] as String) : null),
            )).toList();
            b.insertAllOnConflictUpdate(db.sinkingFundsTable, funds);
          }

          // 9. Entries
          if (data['entries'] != null && data['entries'] is List) {
            final entries = (data['entries'] as List).map((e) => EntriesTableCompanion.insert(
              id: e['id'] as String,
              householdId: (e['householdId'] ?? householdId) as String,
              categoryId: e['categoryId'] as String,
              kind: (e['kind'] ?? 'spending') as String,
              accountId: Value(e['accountId'] as String?),
              cardId: Value(e['cardId'] as String?),
              entryDate: DateTime.parse(e['entryDate'] as String),
              amountPaise: (e['amountPaise'] as num?)?.toInt() ?? 0,
              note: Value(e['note'] as String?),
              parentId: Value(e['parentId'] as String?),
              createdBy: (e['createdBy'] ?? 'system') as String,
              version: Value((e['version'] as int?) ?? 1),
              createdAt: DateTime.parse((e['createdAt'] ?? e['entryDate']) as String),
              updatedAt: DateTime.parse((e['updatedAt'] ?? e['entryDate']) as String),
              deletedAt: Value(e['deletedAt'] != null ? DateTime.parse(e['deletedAt'] as String) : null),
            )).toList();
            b.insertAllOnConflictUpdate(db.entriesTable, entries);
          }

          // 10. Goal Contributions
          if (data['goalContributions'] != null && data['goalContributions'] is List) {
            final contribs = (data['goalContributions'] as List).map((gc) => GoalContributionsTableCompanion.insert(
              id: gc['id'] as String,
              goalId: gc['goalId'] as String,
              amountPaise: (gc['amountPaise'] as num?)?.toInt() ?? 0,
              contributionDate: DateTime.parse(gc['contributionDate'] as String),
              note: Value(gc['note'] as String?),
            )).toList();
            b.insertAllOnConflictUpdate(db.goalContributionsTable, contribs);
          }

          // 11. Fund Movements
          if (data['fundMovements'] != null && data['fundMovements'] is List) {
            final movements = (data['fundMovements'] as List).map((fm) => FundMovementsTableCompanion.insert(
              id: fm['id'] as String,
              fundId: fm['fundId'] as String,
              type: (fm['type'] ?? 'contribution') as String,
              amountPaise: (fm['amountPaise'] as num?)?.toInt() ?? 0,
              movementDate: DateTime.parse(fm['movementDate'] as String),
              note: Value(fm['note'] as String?),
            )).toList();
            b.insertAllOnConflictUpdate(db.fundMovementsTable, movements);
          }

          // 12. Budgets
          if (data['budgets'] != null && data['budgets'] is List) {
            final budgets = (data['budgets'] as List).map((bg) => BudgetsTableCompanion.insert(
              id: bg['id'] as String,
              householdId: (bg['householdId'] ?? householdId) as String,
              categoryId: bg['categoryId'] as String,
              yearMonth: bg['yearMonth'] as String,
              amountPaise: Value((bg['amountPaise'] as num?)?.toInt() ?? 0),
            )).toList();
            b.insertAllOnConflictUpdate(db.budgetsTable, budgets);
          }

          // 13. Reserve Lines
          if (data['reserveLines'] != null && data['reserveLines'] is List) {
            final lines = (data['reserveLines'] as List).map((rl) => ReserveLinesTableCompanion.insert(
              id: rl['id'] as String,
              householdId: (rl['householdId'] ?? householdId) as String,
              yearMonth: rl['yearMonth'] as String,
              name: (rl['name'] ?? 'Reserve') as String,
              amountPaise: (rl['amountPaise'] as num?)?.toInt() ?? 0,
              source: Value((rl['source'] as String?) ?? 'manual'),
            )).toList();
            b.insertAllOnConflictUpdate(db.reserveLinesTable, lines);
          }

          // 14. Annual Targets
          if (data['annualTargets'] != null && data['annualTargets'] is List) {
            final targets = (data['annualTargets'] as List).map((at) => AnnualTargetsTableCompanion.insert(
              id: at['id'] as String,
              householdId: (at['householdId'] ?? householdId) as String,
              title: (at['title'] ?? '') as String,
              targetPaise: (at['targetPaise'] as num?)?.toInt() ?? 0,
              type: Value((at['type'] as String?) ?? 'income'),
            )).toList();
            b.insertAllOnConflictUpdate(db.annualTargetsTable, targets);
          }
        });

        // 15. Recurring Rules â LWW merge (outside batch so merge can async-read existing)
        // Sticky deletedAt: upsertWithMerge never clears a deletedAt once set.
        // LWW: non-processed fields only applied if incoming.updatedAt > existing.updatedAt.
        if (data['recurringRules'] != null && data['recurringRules'] is List) {
          for (final r in data['recurringRules'] as List) {
            if (r is! Map) continue;
            try {
              final id = r['id'] as String?;
              if (id == null) continue;
              final companion = RecurringRulesTableCompanion(
                id: Value(id),
                householdId: Value((r['householdId'] ?? householdId) as String),
                kind: Value((r['kind'] ?? 'spending') as String),
                categoryId: Value(r['categoryId'] as String),
                accountId: Value(r['accountId'] as String?),
                cardId: Value(r['cardId'] as String?),
                amountPaise: Value((r['amountPaise'] as num?)?.toInt() ?? 0),
                note: Value(r['note'] as String?),
                dayOfMonth: Value((r['dayOfMonth'] as num?)?.toInt() ?? 1),
                startDate: Value(DateTime.parse(r['startDate'] as String).toLocal()),
                endDate: Value(r['endDate'] != null
                    ? DateTime.parse(r['endDate'] as String).toLocal()
                    : null),
                mode: Value((r['mode'] ?? 'remind') as String),
                isActive: Value((r['isActive'] as bool?) ?? true),
                processedThrough: Value(r['processedThrough'] != null
                    ? DateTime.parse(r['processedThrough'] as String).toLocal()
                    : null),
                processedDates: Value(r['processedDates'] != null
                    ? jsonEncode(r['processedDates'])
                    : '[]'),
                createdAt: Value(DateTime.parse(
                    (r['createdAt'] ?? r['startDate']) as String)),
                // updatedAt from server drives LWW; upsertWithMerge applies it
                updatedAt: Value(DateTime.parse(
                    (r['updatedAt'] ?? r['startDate']) as String)),
                // deletedAt: pass incoming value; upsertWithMerge applies sticky rule
                deletedAt: Value(r['deletedAt'] != null
                    ? DateTime.parse(r['deletedAt'] as String)
                    : null),
              );
              await db.recurringRuleDao.upsertWithMerge(companion);
            } catch (e) {
              debugPrint('[SyncService] Failed to upsert recurring rule: $e');
            }
          }
        }

        // 15a. Tier 2: category rules + loans (last-write-wins on updatedAt).
        try {
          if (data['categoryRules'] is List) {
            await mergePulledCategoryRules(db, householdId, data['categoryRules'] as List);
          }
          if (data['loans'] is List) {
            await mergePulledLoans(db, householdId, data['loans'] as List);
          }
        } catch (e) {
          debugPrint('[SyncService] Failed to merge category rules / loans: $e');
        }

        // 15b. Propagation of deleted entries (prevents resurrection of locally cached records)
        if (data['deletedEntryIds'] != null && data['deletedEntryIds'] is List) {
          for (final id in data['deletedEntryIds'] as List) {
            if (id is String) {
              await (db.update(db.entriesTable)..where((e) => e.id.equals(id))).write(
                EntriesTableCompanion(
                  deletedAt: Value(DateTime.now()),
                ),
              );
            }
          }
        }
        if (data['deletedEntries'] != null && data['deletedEntries'] is List) {
          for (final de in data['deletedEntries'] as List) {
            final id = de['id'] as String?;
            if (id != null) {
              final deletedAtStr = de['deletedAt'] as String?;
              final delDate = deletedAtStr != null ? DateTime.tryParse(deletedAtStr) : DateTime.now();
              await (db.update(db.entriesTable)..where((e) => e.id.equals(id))).write(
                EntriesTableCompanion(
                  deletedAt: Value(delDate),
                ),
              );
            }
          }
        }

        // 16. Propagation of deleted annual targets from server
        if (data['deletedAnnualTargetIds'] != null && data['deletedAnnualTargetIds'] is List) {
          for (final id in data['deletedAnnualTargetIds'] as List) {
            if (id is String) {
              await (db.delete(db.annualTargetsTable)..where((t) => t.id.equals(id))).go();
            }
          }
        }

        // 17. Hard deletions made on other devices (server tombstones)
        final deletedRecords = data['deletedRecords'];
        if (deletedRecords is Map) {
          List<String> idsFor(String key) => deletedRecords[key] is List
              ? (deletedRecords[key] as List).whereType<String>().toList()
              : const <String>[];
          final bills = idsFor('plannedBills');
          if (bills.isNotEmpty) await (db.delete(db.plannedBillsTable)..where((t) => t.id.isIn(bills))).go();
          final recs = idsFor('receivables');
          if (recs.isNotEmpty) await (db.delete(db.receivablesTable)..where((t) => t.id.isIn(recs))).go();
          final txns = idsFor('cardTransactions');
          if (txns.isNotEmpty) await (db.delete(db.cardTransactionsTable)..where((t) => t.id.isIn(txns))).go();
          final buds = idsFor('budgets');
          if (buds.isNotEmpty) await (db.delete(db.budgetsTable)..where((t) => t.id.isIn(buds))).go();
          final lines = idsFor('reserveLines');
          if (lines.isNotEmpty) await (db.delete(db.reserveLinesTable)..where((t) => t.id.isIn(lines))).go();
          final contribs = idsFor('goalContributions');
          if (contribs.isNotEmpty) await (db.delete(db.goalContributionsTable)..where((t) => t.id.isIn(contribs))).go();
          final moves = idsFor('fundMovements');
          if (moves.isNotEmpty) await (db.delete(db.fundMovementsTable)..where((t) => t.id.isIn(moves))).go();
          final targets = idsFor('annualTargets');
          if (targets.isNotEmpty) await (db.delete(db.annualTargetsTable)..where((t) => t.id.isIn(targets))).go();
          // Categories are archived server-side (never hard-deleted), so no tombstone-hard-delete
          // is needed here. The `categories` list above (step 1) already carries each category's
          // current archivedAt, so an archive made on another device applies via the normal
          // upsert in that step, not through deletedRecords.
        }

        // 18. Month close/reopen made on other devices (DEF-SYNC-07). Applied only to snapshots that
        //     exist locally (local closing figures are never replaced) and never over a local
        //     close/reopen that is still waiting in the sync queue.
        if (data['monthStatuses'] is List) {
          final pendingMonths = (await db.syncQueueDao.getPending())
              .where((op) => op.entity == 'month_status')
              .map((op) => op.entityId)
              .toSet();
          for (final ms in data['monthStatuses'] as List) {
            if (ms is! Map) continue;
            final ym = ms['yearMonth'];
            final status = ms['status'];
            if (ym is! String || pendingMonths.contains(ym)) continue;
            final changedAt = ms['statusChangedAt'] is String ? DateTime.tryParse(ms['statusChangedAt'] as String) : null;
            final local = await (db.select(db.monthSnapshotsTable)
                  ..where((t) => t.householdId.equals(householdId) & t.yearMonth.equals(ym)))
                .getSingleOrNull();
            if (local == null) {
              // A closed month with no local row at all (fresh install / new device / reinstall)
              // was previously skipped entirely, leaving that month editable forever on this
              // device even though it's closed everywhere else (data-persistence audit fix,
              // 2026-09-17). Insert a closed snapshot placeholder; its financial totals are
              // zeroed here deliberately â they are never read from this placeholder row (the
              // UI recomputes actuals from entries/accounts), only `status`/`closedAt` matter
              // for gating further edits to this month.
              if (status == 'closed') {
                await db.into(db.monthSnapshotsTable).insert(
                      MonthSnapshotsTableCompanion.insert(
                        id: _uuid.v4(),
                        householdId: householdId,
                        yearMonth: ym,
                        status: const Value('closed'),
                        closedAt: Value(changedAt ?? DateTime.now()),
                      ),
                    );
              }
              continue;
            }

            if (status == 'closed' && local.status != 'closed') {
              await (db.update(db.monthSnapshotsTable)..where((t) => t.id.equals(local.id))).write(
                MonthSnapshotsTableCompanion(status: const Value('closed'), closedAt: Value(changedAt ?? DateTime.now())),
              );
            } else if (status == 'open' && local.status == 'closed') {
              if (changedAt != null) {
                // Reopened on the server after this device's close was delivered.
                await (db.update(db.monthSnapshotsTable)..where((t) => t.id.equals(local.id))).write(
                  const MonthSnapshotsTableCompanion(status: Value('open'), closedAt: Value(null)),
                );
              } else {
                // The server never recorded this close (older app version or a lost notification).
                unsentCloses.add(ym);
              }
            }
          }
        }

        // NOTE: We intentionally do NOT recalculate account balances here.
        // The server's /sync/pull response already provides the authoritative
        // currentBalancePaise for each account (computed server-side from all
        // entries). Recalculating locally risks overwriting the correct server
        // balance with a wrong value when local category IDs differ from server
        // IDs (e.g. after a fresh install where seed IDs use different prefixes).
      });

      for (final ym in unsentCloses) {
        await db.syncQueueDao.enqueueMonthStatus(householdId: householdId, yearMonth: ym, closed: true);
      }
      if (unsentCloses.isNotEmpty) {
        await _replayMonthStatusOps(db, serverUrl, token, householdId);
      }

      debugPrint('Successfully pulled and synchronized all household data from server.');
    } catch (e) {
      // Log with the full error so it shows up in flutter run output and
      // logcat, then rethrow so callers can return SyncStatus.failed instead
      // of falsely reporting success.
      debugPrint('[SyncService] pullFromServer FAILED: $e');
      rethrow;
    }
  }

  /// Notify backend of month close (fire-and-forget).
  Future<void> notifyMonthClosed(
    String yearMonth, {
    required int openingBalance,
    required int lastMonthReserves,
    required int income,
    required int adjustments,
    required int spending,
    required int protection,
    required int saving,
    required int reserves,
    required int totalAvailable,
  }) async {
    final serverUrl = _ref.read(serverUrlProvider);
    final authState = _ref.read(authStateProvider).valueOrNull;
    final queueId = await _queueMonthStatus(authState?.householdId, yearMonth, closed: true);
    if (serverUrl.isEmpty || authState == null || authState.authMode != AuthMode.authenticated) return;
    final token = authState.token;
    if (token == null) return;

    try {
      await _dio.post(
        '$serverUrl/months/close?yearMonth=$yearMonth',
        data: {
          'openingBalance': openingBalance,
          'lastMonthReserves': lastMonthReserves,
          'income': income,
          'adjustments': adjustments,
          'spending': spending,
          'protection': protection,
          'saving': saving,
          'reserves': reserves,
          'totalAvailable': totalAvailable,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      if (queueId != null) await _ref.read(appDatabaseProvider).syncQueueDao.markSynced(queueId);
    } catch (e) {
      debugPrint('Failed to notify backend of month close (queued for retry): $e');
    }
  }

  /// Notify backend of month reopen (fire-and-forget).
  Future<void> notifyMonthReopened(String yearMonth) async {
    final serverUrl = _ref.read(serverUrlProvider);
    final authState = _ref.read(authStateProvider).valueOrNull;
    final queueId = await _queueMonthStatus(authState?.householdId, yearMonth, closed: false);
    if (serverUrl.isEmpty || authState == null || authState.authMode != AuthMode.authenticated) return;
    final token = authState.token;
    if (token == null) return;

    try {
      await _dio.post(
        '$serverUrl/months/reopen?yearMonth=$yearMonth',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      if (queueId != null) await _ref.read(appDatabaseProvider).syncQueueDao.markSynced(queueId);
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 404 && queueId != null) {
        // The server never had this month closed â nothing to reopen.
        await _ref.read(appDatabaseProvider).syncQueueDao.markSynced(queueId);
        return;
      }
      debugPrint('Failed to notify backend of month reopen (queued for retry): $e');
    }
  }

  /// Queues a local month close/reopen; returns the queue id, or null when there is no household yet.
  Future<String?> _queueMonthStatus(String? householdId, String yearMonth, {required bool closed}) async {
    if (householdId == null || householdId.isEmpty || householdId == 'local') return null;
    try {
      await _ref.read(appDatabaseProvider).syncQueueDao
          .enqueueMonthStatus(householdId: householdId, yearMonth: yearMonth, closed: closed);
      return 'month_status:$householdId:$yearMonth';
    } catch (e) {
      debugPrint('Failed to queue month status change: $e');
      return null;
    }
  }

  /// Sends queued month closes/reopens for this household to the server.
  Future<List<SyncRejection>> _replayMonthStatusOps(
    AppDatabase db,
    String serverUrl,
    String token,
    String householdId, {
    CancelToken? cancelToken,
  }) async {
    final ops = (await db.syncQueueDao.getPending())
        .where((op) => op.entity == 'month_status' && op.id == 'month_status:$householdId:${op.entityId}')
        .toList();
    final rejections = <SyncRejection>[];
    for (final op in ops) {
      if (cancelToken?.isCancelled ?? false) return rejections;
      if (op.attempts >= SyncQueueDao.maxAttempts) continue;
      final path = op.op == 'close' ? 'close' : 'reopen';
      try {
        await _dio.post(
          '$serverUrl/months/$path?yearMonth=${op.entityId}',
          cancelToken: cancelToken,
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        await db.syncQueueDao.markSynced(op.id);
        await _clearRejectionsForIds([op.id]);
      } catch (e) {
        if (cancelToken?.isCancelled ?? false) return rejections;
        if (e is DioException && e.response?.statusCode == 404 && op.op == 'reopen') {
          await db.syncQueueDao.markSynced(op.id);
          await _clearRejectionsForIds([op.id]);
        } else if (isPermanentHttpError(e)) {
          await db.syncQueueDao.markPermanentlyFailed(op.id);
          final reason = describeSyncError(e) ?? 'Month $path rejected by server';
          final r = SyncRejection(
            id: op.id,
            entity: 'month_status',
            reason: reason,
            statusCode: e is DioException ? e.response?.statusCode : null,
            recordedAt: DateTime.now(),
          );
          rejections.add(r);
          await _recordRejections([r]);
        } else {
          await db.syncQueueDao.incrementAttempts(op.id);
        }
      }
    }
    return rejections;
  }
}
