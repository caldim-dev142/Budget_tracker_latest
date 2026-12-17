import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/core/services/sync_service.dart';
import 'package:budget_tracker/core/widgets/offline_banner.dart';
import 'package:budget_tracker/data/local/daos/sync_queue_dao.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/auth/providers/auth_providers.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAuthStateNotifier extends StateNotifier<AsyncValue<AuthState>>
    implements AuthStateNotifier {
  final Dio mockDioInstance;
  _TestAuthStateNotifier(AuthState initialState, this.mockDioInstance)
      : super(AsyncValue.data(initialState));

  @override
  Dio get dio => mockDioInstance;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late Dio mockDio;

  const testHouseholdId = 'hh-sync-test';
  const testUserId = 'user-sync-test';
  const testToken = 'mock-jwt-token';
  const testServerUrl = 'https://api.budgetiq.test';

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    mockDio = Dio(BaseOptions(baseUrl: testServerUrl));

    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        authenticatedDioProvider.overrideWithValue(mockDio),
        serverUrlProvider.overrideWith((ref) => testServerUrl),
        lastSyncBootstrapProvider.overrideWith((ref) async => null),
        isOnlineProvider.overrideWith((ref) => Stream.value(true)),
        authStateNotifierProvider.overrideWith((ref) => _TestAuthStateNotifier(
              const AuthState(
                authMode: AuthMode.authenticated,
                token: testToken,
                userId: testUserId,
                householdId: testHouseholdId,
              ),
              mockDio,
            )),
      ],
    );

    await AppInitService.ensureUserHouseholdSeed(db, testHouseholdId);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> insertLocalEntry({
    required String id,
    required String categoryId,
    String kind = 'spending',
    int amountPaise = 5000,
    String? accountId,
    String? note,
  }) async {
    final now = DateTime.now();
    await db.into(db.entriesTable).insert(
          EntriesTableCompanion.insert(
            id: id,
            householdId: testHouseholdId,
            categoryId: categoryId,
            kind: kind,
            entryDate: now,
            amountPaise: amountPaise,
            accountId: drift.Value(accountId),
            note: drift.Value(note),
            createdBy: testUserId,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  group('Sync corruption, queue clearing, health banner, and 4xx rejections', () {
    test('(a) restores Returned by: entries mangled to cat-<household>', () async {
      await db.into(db.categoriesTable).insert(
            CategoriesTableCompanion.insert(
              id: 'cat-$testHouseholdId',
              householdId: testHouseholdId,
              kind: 'adjustment',
              name: 'Mangled Legacy Category',
            ),
          );
      final now = DateTime.now();
      await db.into(db.entriesTable).insert(
            EntriesTableCompanion.insert(
              id: 'ret-mangled',
              householdId: testHouseholdId,
              categoryId: 'cat-$testHouseholdId',
              kind: 'adjustment',
              entryDate: now,
              amountPaise: 25000,
              note: const drift.Value('Returned by: Priya'),
              createdBy: testUserId,
              createdAt: now,
              updatedAt: now,
            ),
          );

      await AppInitService.ensureUserHouseholdSeed(db, testHouseholdId);
      final restored = await db.entryDao.getById('ret-mangled');
      expect(restored?.categoryId, 'return-received-system-cat-$testHouseholdId');
    });

    test('(b) immediate queued entry op before /sync/batch clears cleanly and /entries/batch does not pre-reject', () async {
      final calledPaths = <String>[];

      await db.into(db.accountsTable).insert(
            AccountsTableCompanion.insert(
              id: 'acc-brand-new',
              householdId: testHouseholdId,
              name: 'HDFC Savings',
              type: 'bank',
            ),
          );
      await insertLocalEntry(
        id: 'entry-fresh-1',
        categoryId: '$testHouseholdId-spd-f01',
        amountPaise: 12000,
        accountId: 'acc-brand-new',
      );
      await db.syncQueueDao.enqueue(
        id: 'op-fresh-1',
        op: 'insert',
        entity: 'entry',
        entityId: 'entry-fresh-1',
        payload: {'id': 'entry-fresh-1', 'householdId': testHouseholdId},
      );

      mockDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          calledPaths.add(options.path);
          if (options.path.contains('/sync/batch')) {
            return handler.resolve(Response(
              requestOptions: options,
              statusCode: 201,
              data: {
                'entries': {'synced': 1, 'failed': 0, 'rejected': []},
              },
            ));
          }
          if (options.path.contains('/sync/pull')) {
            return handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'categories': [],
                'accounts': [],
                'creditCards': [],
                'entries': [],
              },
            ));
          }
          return handler.resolve(Response(requestOptions: options, statusCode: 200, data: {}));
        },
      ));

      final outcome = await container.read(syncServiceProvider).syncAllQueue();

      expect(outcome.status, SyncStatus.success);
      expect(calledPaths.any((p) => p.contains('/entries/batch')), isFalse);
      expect(await db.syncQueueDao.pendingCount(), 0);
      expect(container.read(syncHealthProvider), SyncHealth.healthy);
    });

    test('(c) syncHealthProvider waits on initial sync before showing Not backed up', () async {
      await insertLocalEntry(
        id: 'entry-startup-1',
        categoryId: '$testHouseholdId-spd-f01',
      );
      await db.syncQueueDao.enqueue(
        id: 'op-startup-1',
        op: 'insert',
        entity: 'entry',
        entityId: 'entry-startup-1',
        payload: {'id': 'entry-startup-1', 'householdId': testHouseholdId},
      );

      // Wait for bootstrap future to settle & stream provider to emit pending = 1.
      await container.read(lastSyncBootstrapProvider.future);
      container.listen(pendingSyncCountProvider, (_, __) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(container.read(hasAttemptedSyncProvider), isFalse);
      expect(container.read(lastSyncAtProvider), isNull);
      expect(container.read(syncHealthProvider), SyncHealth.pending);

      container.read(hasAttemptedSyncProvider.notifier).state = true;
      expect(container.read(syncHealthProvider), SyncHealth.stale);
    });

    test('(e)/(f) partial entry rejection marks op stuck, surfaces reason, and retry/discard clear it', () async {
      await insertLocalEntry(
        id: 'entry-closed-1',
        categoryId: '$testHouseholdId-spd-f01',
      );
      await db.syncQueueDao.enqueue(
        id: 'op-closed-1',
        op: 'insert',
        entity: 'entry',
        entityId: 'entry-closed-1',
        payload: {'id': 'entry-closed-1', 'householdId': testHouseholdId},
      );

      bool rejectNext = true;
      mockDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/sync/batch')) {
            if (rejectNext) {
              return handler.resolve(Response(
                requestOptions: options,
                statusCode: 201,
                data: {
                  'entries': {
                    'synced': 0,
                    'failed': 1,
                    'rejected': [
                      {
                        'id': 'entry-closed-1',
                        'reason': 'Cannot modify entries in closed month 2026-10.',
                      },
                    ],
                  },
                },
              ));
            }
            return handler.resolve(Response(
              requestOptions: options,
              statusCode: 201,
              data: {
                'entries': {'synced': 1, 'failed': 0, 'rejected': []},
              },
            ));
          }
          if (options.path.contains('/sync/pull')) {
            return handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {'categories': [], 'accounts': [], 'creditCards': [], 'entries': []},
            ));
          }
          return handler.resolve(Response(requestOptions: options, statusCode: 200, data: {}));
        },
      ));

      final syncService = container.read(syncServiceProvider);
      final outcome1 = await syncService.syncAllQueue();

      expect(outcome1.hasRejections, isTrue);
      expect(outcome1.message, contains('Month 2026-10 is closed'));
      expect(outcome1.stuckCount, 1);

      final stuckOps = await db.syncQueueDao.getStuckOps();
      expect(stuckOps, hasLength(1));
      expect(stuckOps.first.attempts, SyncQueueDao.maxAttempts);

      // Reopen on server -> retryStuckOperations clears rejection & stuck queue
      rejectNext = false;
      final outcome2 = await syncService.retryStuckOperations();
      expect(outcome2.isSuccess, isTrue);
      expect(outcome2.hasRejections, isFalse);
      expect(await db.syncQueueDao.pendingCount(), 0);
      expect(container.read(syncRejectionsProvider), isEmpty);
    });

    test('(f) permanent HTTP 400 on /sync/batch pauses retries and displays reason in OfflineBanner', () async {
      await insertLocalEntry(
        id: 'entry-bad-dto',
        categoryId: '$testHouseholdId-spd-f01',
      );
      await db.syncQueueDao.enqueue(
        id: 'op-bad-dto',
        op: 'insert',
        entity: 'entry',
        entityId: 'entry-bad-dto',
        payload: {'id': 'entry-bad-dto', 'householdId': testHouseholdId},
      );

      mockDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.contains('/sync/batch')) {
            return handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 400,
                  data: {
                    'statusCode': 400,
                    'message': ['property foo should not exist'],
                  },
                ),
              ),
            );
          }
          return handler.resolve(Response(requestOptions: options, statusCode: 200, data: {}));
        },
      ));

      final syncService = container.read(syncServiceProvider);
      final outcome = await syncService.syncAllQueue();

      expect(outcome.status, SyncStatus.failed);
      expect(outcome.hasRejections, isTrue);
      expect(outcome.message, contains('HTTP 400: property foo should not exist'));
      expect((await db.syncQueueDao.getStuckOps()), hasLength(1));

      await syncService.discardStuckOperations();
      expect(await db.syncQueueDao.pendingCount(), 0);
      expect(container.read(syncRejectionsProvider), isEmpty);
    });
  });

  testWidgets('OfflineBanner renders surfaced rejection reason when stale', (tester) async {
    container.read(hasAttemptedSyncProvider.notifier).state = true;
    await db.syncQueueDao.enqueue(
      id: 'op-banner-1',
      op: 'insert',
      entity: 'entry',
      entityId: 'entry-banner-1',
      payload: {'id': 'entry-banner-1', 'householdId': testHouseholdId},
    );
    await db.syncQueueDao.markPermanentlyFailed('op-banner-1');
    container.read(syncRejectionsProvider.notifier).state = [
      SyncRejection(
        id: 'entry-banner-1',
        entity: 'entry',
        reason: 'Month 2026-10 is closed',
        recordedAt: DateTime.now(),
      ),
    ];

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: OfflineBanner(child: SizedBox()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Not backed up • Month 2026-10 is closed'), findsOneWidget);
    expect(find.text('Fix'), findsOneWidget);
  });

  test('humanizeRejectionReason translates amountPaise technical error to friendly message', () {
    final msg = SyncService.humanizeRejectionReason(
      'amountPaise must be an integer number of paise.',
    );
    expect(msg, isNot(contains('amountPaise')));
    expect(msg, contains('too large'));
  });
}
