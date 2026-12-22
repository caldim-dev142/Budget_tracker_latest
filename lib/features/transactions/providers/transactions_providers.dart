import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart';
import '../../../data/local/database.dart';
import '../../../data/repositories/entry_repository_impl.dart';
import '../../../domain/usecases/add_entry.dart';
import '../../../domain/entities/entry.dart';
import '../../../core/utils/month.dart';
import '../../../core/utils/result.dart';
import '../../../core/services/sync_service.dart';
import '../../auth/providers/auth_providers.dart';

final entryRepositoryProvider = Provider<EntryRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return EntryRepositoryImpl(db);
});

/// Deletes an entry and everything that depends on it: split parts, the
/// sync queue record, borrow/lend mirrors, and the account balances.
/// Every delete button in the app goes through here so none of them can leave
/// a balance showing money that is no longer there.
Future<void> deleteEntryWithEffects(WidgetRef ref, String entryId, {bool sync = true}) async {
  final db = ref.read(appDatabaseProvider);
  // Soft-deletes the entry and its split parts.
  await db.entryDao.softDelete(entryId);
  // Queues the delete for sync, cleans loan mirrors, recalculates balances.
  await ref.read(entryRepositoryProvider).softDeleteLocal(entryId);
  if (sync) ref.read(syncServiceProvider).triggerSync();
}

/// How many entries a bulk delete removed, and how many it could not.
class BulkDeleteResult {
  const BulkDeleteResult(this.deleted, this.failed);
  final int deleted;
  final int failed;
}

/// Deletes several entries, one at a time, through the same path as a single
/// delete (so balances, split parts and sync stay correct). One entry failing
/// does not stop the others. Sync runs once at the end.
Future<BulkDeleteResult> deleteEntriesWithEffects(WidgetRef ref, Iterable<String> ids) async {
  var deleted = 0;
  var failed = 0;
  for (final id in ids.toSet()) {
    try {
      await deleteEntryWithEffects(ref, id, sync: false);
      deleted++;
    } catch (_) {
      failed++;
    }
  }
  if (deleted > 0) ref.read(syncServiceProvider).triggerSync();
  return BulkDeleteResult(deleted, failed);
}

/// Entries ticked on the Transactions screen for a bulk delete.
final selectedEntryIdsProvider = StateProvider.autoDispose<Set<String>>((_) => <String>{});

final monthStatusRepositoryProvider = Provider<MonthStatusRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return MonthStatusRepositoryImpl(db);
});

final addEntryUseCaseProvider = Provider<AddEntryUseCase>((ref) {
  final repo = ref.watch(entryRepositoryProvider);
  final monthRepo = ref.watch(monthStatusRepositoryProvider);
  final auth = ref.watch(authStateProvider).valueOrNull;

  final householdId = auth?.householdId ?? 'local';
  final userId = auth?.userId ?? 'local-user';

  return AddEntryUseCase(
    repo: repo,
    monthRepo: monthRepo,
    householdId: householdId,
    userId: userId,
  );
});

final addEntryControllerProvider = StateNotifierProvider<AddEntryController, AsyncValue<void>>((ref) {
  final useCase = ref.watch(addEntryUseCaseProvider);
  return AddEntryController(useCase, ref);
});

class AddEntryController extends StateNotifier<AsyncValue<void>> {
  final AddEntryUseCase _useCase;
  final Ref _ref;

  AddEntryController(this._useCase, this._ref) : super(const AsyncValue.data(null));

  Future<bool> addEntry(EntryDraft draft) async {
    state = const AsyncValue.loading();
    final res = await _useCase.execute(draft);
    if (res.isSuccess) {
      state = const AsyncValue.data(null);
      // Trigger full sync upload to backend PostgreSQL
      _ref.read(syncServiceProvider).triggerSync();
      return true;
    } else {
      final fail = res.failure;
      state = AsyncValue.error(fail.message, StackTrace.current);
      return false;
    }
  }

  Future<bool> updateEntry(String entryId, EntryDraft draft) async {
    state = const AsyncValue.loading();
    try {
      final db = _ref.read(appDatabaseProvider);
      await db.entryDao.updateEntry(
        EntriesTableCompanion(
          id: Value(entryId),
          categoryId: Value(draft.categoryId),
          kind: Value(draft.kind.name),
          entryDate: Value(draft.entryDate),
          amountPaise: Value(draft.amount.paise),
          note: Value(draft.note),
          accountId: Value(draft.accountId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      // Amount or account may have changed: refresh account balances.
      await db.accountDao.recalculateAllAccountBalances();
      state = const AsyncValue.data(null);
      _ref.read(syncServiceProvider).triggerSync();
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

final showSearchProvider = StateProvider<bool>((_) => false);
final searchQueryProvider = StateProvider<String>((_) => '');

final entriesStreamProvider = StreamProvider.family<List<EntriesTableData>, (YearMonth, EntryKind?)>((ref, arg) {
  final db = ref.watch(appDatabaseProvider);
  final auth = ref.watch(authStateProvider).valueOrNull;
  final householdId = auth?.householdId ?? 'local';
  final (ym, kind) = arg;
  if (kind == null) {
    return db.entryDao.watchMonth(ym.toString(), householdId: householdId);
  } else {
    // Map from EntryKind enum to database string representation
    final kindStr = kind.name;
    return db.entryDao.watchByKind(ym.toString(), kindStr, householdId: householdId);
  }
});

final activeCategoriesProvider = StreamProvider.family<List<CategoriesTableData>, EntryKind>((ref, kind) {
  final db = ref.watch(appDatabaseProvider);
  final authState = ref.watch(authStateProvider).valueOrNull;
  final householdId = authState?.householdId ?? 'local';

  return db.categoryDao.watchAll(householdId: householdId).map((all) {
    return all.where((c) {
      final dbKind = c.kind.toLowerCase();
      if (kind == EntryKind.spending && dbKind == 'spending') return true;
      if ((kind == EntryKind.income || kind == EntryKind.incomeDeduction) &&
          (dbKind == 'income' || dbKind == 'incomededuction')) {
        return true;
      }
      if (kind == EntryKind.adjustment && dbKind == 'adjustment') return true;
      if (kind == EntryKind.protection && dbKind == 'protection') return true;
      if (kind == EntryKind.saving && dbKind == 'saving') return true;
      return false;
    }).toList();
  });
});

/// Active bank / cash accounts of the current household (for account pickers).
final activeAccountsProvider = StreamProvider<List<AccountsTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.accountDao.watchActiveAccounts(householdId: householdId);
});

/// Entry kinds that move money in or out of a bank / cash account.
const accountMovingKinds = {'income', 'incomeDeduction', 'spending', 'protection', 'saving'};

/// Links entries that have NO account and NO card to [accountId] (bulk fix for
/// transactions recorded before the Account field existed). Entries that
/// already have an account or card, or are deleted, are left untouched.
/// Balances are then recalculated with the existing balance rules.
/// Returns how many entries were updated.
Future<int> assignAccountToEntries(AppDatabase db, List<String> entryIds, String accountId) async {
  final now = DateTime.now();
  var updated = 0;
  await db.transaction(() async {
    for (final id in entryIds) {
      final e = await db.entryDao.getById(id);
      if (e == null || e.deletedAt != null || e.accountId != null || e.cardId != null) continue;
      if (!accountMovingKinds.contains(e.kind)) continue;
      await (db.update(db.entriesTable)..where((x) => x.id.equals(id))).write(
        EntriesTableCompanion(
          accountId: Value(accountId),
          version: Value(e.version + 1),
          updatedAt: Value(now),
        ),
      );
      updated++;
    }
  });
  if (updated > 0) await db.accountDao.recalculateAccountBalance(accountId);
  return updated;
}
