import 'package:flutter/material.dart';
import '../../../core/theme/app_reveal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/month_switcher.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../shared/widgets/skeleton_loader.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../domain/entities/entry.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/timezone_utils.dart';
import '../../../data/local/database.dart';
import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/category_icons.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../settings/providers/settings_providers.dart';
import '../providers/transactions_providers.dart';
import '../../household/household_role.dart';
import '../../auth/providers/auth_providers.dart';
import '../../../core/theme/app_theme.dart';

/// S4 — Transactions list (doc 09 S4).
/// MonthSwitcher + segmented filter + grouped-by-day list + search + delete.
class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _clearSelection() => ref.read(selectedEntryIdsProvider.notifier).state = <String>{};

  /// Ticks every entry of the open tab for this month. Not while searching, so
  /// entries that are hidden by the search can never be picked by accident.
  void _selectAll(int tab) {
    if (ref.read(searchQueryProvider).isNotEmpty) {
      AppFeedback.showWarning(context, 'Clear the search first to select all.');
      return;
    }
    const kinds = <EntryKind?>[
      null, EntryKind.income, EntryKind.saving, EntryKind.protection,
      EntryKind.spending, EntryKind.adjustment,
    ];
    final ym = ref.read(selectedMonthProvider);
    final list = ref.read(entriesStreamProvider((ym, kinds[tab]))).valueOrNull ?? const <EntriesTableData>[];
    ref.read(selectedEntryIdsProvider.notifier).state = {for (final e in list) e.id};
  }

  Future<void> _deleteSelected() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final ids = ref.read(selectedEntryIdsProvider);
    if (ids.isEmpty) return;
    final ym = ref.read(selectedMonthProvider);
    final hh = ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';
    final open = await ref.read(appDatabaseProvider).snapshotDao.isMonthOpen(ym.toString(), householdId: hh);
    if (!mounted) return;
    if (!open) {
      AppFeedback.showWarning(context, 'This month is closed. Re-open it from More before deleting entries.');
      return;
    }
    final n = ids.length;
    final ok = await AppFeedback.showConfirmDialog(
      context,
      title: n == 1 ? 'Delete entry' : 'Delete $n entries',
      message: n == 1
          ? 'Delete this entry? This cannot be undone.'
          : 'Delete these $n entries? This cannot be undone.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (ok != true || !mounted) return;
    final r = await deleteEntriesWithEffects(ref, ids);
    if (!mounted) return;
    _clearSelection();
    if (r.failed == 0) {
      AppFeedback.showSuccess(context, r.deleted == 1 ? 'Entry deleted.' : '${r.deleted} entries deleted.');
    } else {
      AppFeedback.showWarning(context, '${r.deleted} deleted, ${r.failed} could not be deleted.');
    }
  }

  List<Widget> _selectionActions() => [
        Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.select_all_rounded),
            tooltip: 'Select all',
            onPressed: () => _selectAll(DefaultTabController.of(ctx).index),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded),
          tooltip: 'Delete selected',
          onPressed: _deleteSelected,
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final showSearch = ref.watch(showSearchProvider);
    final selected = ref.watch(selectedEntryIdsProvider);
    final selecting = selected.isNotEmpty;
    // A different month shows different entries: drop the ticks.
    ref.listen(selectedMonthProvider, (_, __) => _clearSelection());
    final cs = Theme.of(context).colorScheme;

    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          elevation: 0,
          scrolledUnderElevation: 1,
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          leading: selecting
              ? IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Cancel selection',
                  onPressed: _clearSelection,
                )
              : null,
          title: selecting
              ? Text('${selected.length} selected')
              : showSearch
              ? TextField(
                  controller: _searchCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Search notes or categories...',
                    border: InputBorder.none,
                  ),
                  onChanged: (val) {
                    ref.read(searchQueryProvider.notifier).state = val;
                  },
                )
              : const MonthSwitcher(),
          actions: selecting
              ? _selectionActions()
              : [
            IconButton(
              icon: Icon(showSearch ? Icons.close_rounded : Icons.search_rounded),
              onPressed: () {
                ref.read(showSearchProvider.notifier).state = !showSearch;
                if (showSearch) {
                  ref.read(searchQueryProvider.notifier).state = '';
                  _searchCtrl.clear();
                }
              },
              tooltip: 'Search',
            ),
            IconButton(
              icon: const Icon(Icons.manage_search_rounded),
              onPressed: () => context.push('/transactions/search'),
              tooltip: 'Search all transactions with filters',
            ),
            Builder(
              builder: (ctx) => IconButton(
                icon: const Icon(Icons.add_rounded),
                tooltip: 'Add Entry for Section',
                onPressed: () {
                  final tabIndex = DefaultTabController.of(ctx).index;
                  final kindParam = switch (tabIndex) {
                    1 => 'income',
                    2 => 'saving',
                    3 => 'protection',
                    4 => 'spending',
                    5 => 'adjustment',
                    _ => 'spending',
                  };
                  context.push('/transactions/add?kind=$kindParam');
                },
              ),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: BoxDecoration(
              color: LayerPalette.income,
              borderRadius: BorderRadius.circular(20),
            ),
            labelColor: Colors.white,
            unselectedLabelColor: cs.onSurfaceVariant,
            labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            dividerColor: Colors.transparent,
            tabs: const [
              Tab(text: '  All  '),
              Tab(text: '  Income  '),
              Tab(text: '  Savings  '),
              Tab(text: '  Protection  '),
              Tab(text: '  Expenses  '),
              Tab(text: '  Adjust  '),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _EntriesList(filter: null),
            _EntriesList(filter: EntryKind.income),
            _EntriesList(filter: EntryKind.saving),
            _EntriesList(filter: EntryKind.protection),
            _EntriesList(filter: EntryKind.spending),
            _EntriesList(filter: EntryKind.adjustment),
          ],
        ),
      ),
    );
  }
}

// ─── Entries List ─────────────────────────────────────────────────────────────

class _EntriesList extends ConsumerWidget {
  final EntryKind? filter;
  const _EntriesList({this.filter});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ym = ref.watch(selectedMonthProvider);
    final search = ref.watch(searchQueryProvider).toLowerCase();
    final tzOffset = ref.watch(timezoneOffsetProvider);
    final entriesAsync = ref.watch(entriesStreamProvider((ym, filter)));
    final catsAsync = ref.watch(_categoriesMapProvider);
    final cs = Theme.of(context).colorScheme;

    return entriesAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          children: [
            SkeletonLoader(width: double.infinity, height: 72, borderRadius: 16),
            SizedBox(height: 10),
            SkeletonLoader(width: double.infinity, height: 72, borderRadius: 16),
            SizedBox(height: 10),
            SkeletonLoader(width: double.infinity, height: 72, borderRadius: 16),
          ],
        ),
      ),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            AppFeedback.formatError(err),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.error),
          ),
        ),
      ),
      data: (list) {
        final catMap = catsAsync.valueOrNull ?? {};
        // Anchors of split transactions (entries that have split parts).
        final splitAnchors = {
          for (final e in list)
            if (e.parentId != null) e.parentId!,
        };

        final filteredList = list.where((entry) {
          var rawCat = catMap[entry.categoryId] ?? '';
          if (rawCat.isEmpty && (entry.categoryId.contains('-cat-') || entry.categoryId.contains('-custom-'))) {
            final catIdx = entry.categoryId.indexOf('-cat-');
            final customIdx = entry.categoryId.indexOf('-custom-');
            final cleanId = catIdx != -1
                ? entry.categoryId.substring(catIdx + 1)
                : entry.categoryId.substring(customIdx + 1);
            rawCat = catMap[cleanId] ?? '';
          }
          // Never search by raw ID — use 'uncategorized' so orphan entries are findable
          final catName = (rawCat.isNotEmpty ? rawCat : 'uncategorized').toLowerCase();
          final noteMatch = entry.note?.toLowerCase().contains(search) ?? false;
          return search.isEmpty || noteMatch || catName.contains(search);
        }).toList()
          ..sort((a, b) {
            final cmp = b.entryDate.compareTo(a.entryDate);
            if (cmp != 0) return cmp;
            return b.createdAt.compareTo(a.createdAt);
          });

        if (filteredList.isEmpty) {
          return Center(
            child: SingleChildScrollView(child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh.withValues(alpha: 0.6),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.receipt_long_outlined,
                      size: 48,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    search.isEmpty
                        ? 'No transactions this month'
                        : 'No matching transactions found',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                  if (search.isEmpty) ...[
                    const SizedBox(height: 16),
                    PressableScale(
                      onTap: () => context.push('/transactions/add'),
                      child: FilledButton.icon(
                        onPressed: () => context.push('/transactions/add'),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add Transaction'),
                      ),
                    ),
                  ],
                ],
              ),
            )),
          );
        }

        // ── Build day-grouped list items ─────────────────────────────────────
        // Each item is either a String (date header) or an EntriesTableData (entry row).
        final nowUtc = DateTime.now().toUtc();
        final nowLocal = toTimezone(nowUtc, tzOffset);
        final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
        final yesterday = today.subtract(const Duration(days: 1));

        final List<dynamic> items = [];
        String? lastDateKey;

        for (final entry in filteredList) {
          final d = toTimezone(entry.entryDate.toUtc(), tzOffset);
          final dateKey = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          if (dateKey != lastDateKey) {
            lastDateKey = dateKey;
            final entryDay = DateTime(d.year, d.month, d.day);
            String label;
            if (entryDay == today) {
              label = 'TODAY — ${_fmtDay(d)}';
            } else if (entryDay == yesterday) {
              label = 'YESTERDAY — ${_fmtDay(d)}';
            } else {
              label = _fmtDay(d);
            }
            items.add(label);
          }
          items.add(entry);
        }

        // Transactions recorded without an account don't change any account
        // balance, which makes month-close reconciliation fail. Offer a fix.
        final noAccount = filter == null
            ? list
                .where((e) =>
                    e.accountId == null &&
                    e.cardId == null &&
                    accountMovingKinds.contains(e.kind))
                .toList()
            : const <EntriesTableData>[];

        final listView = ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
          itemCount: items.length,
          itemBuilder: (context, idx) {
            final item = items[idx];
            if (item is String) {
              return Padding(
                padding: EdgeInsets.fromLTRB(4, idx == 0 ? 4 : 20, 4, 10),
                child: Text(
                  item,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: LayerPalette.reserves,
                    letterSpacing: 0.8,
                  ),
                ),
              );
            }
            final entry = item as EntriesTableData;
            return AppReveal(
              delay: Duration(milliseconds: idx < 8 ? idx * 40 : 0),
              dy: 10,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _EntryTile(
                  entry: entry,
                  catMap: catMap,
                  isSplit: entry.parentId != null || splitAnchors.contains(entry.id),
                ),
              ),
            );
          },
        );
        if (noAccount.isEmpty) return listView;
        return Column(
          children: [
            _NoAccountBanner(entries: noAccount),
            Expanded(child: listView),
          ],
        );
      },
    );
  }
}

// ─── Entry Tile ─────────────────────────────────────────────────────────────

class _EntryTile extends ConsumerWidget {
  final EntriesTableData entry;
  final Map<String, String> catMap;
  final bool isSplit;

  const _EntryTile({required this.entry, required this.catMap, this.isSplit = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final tzOffset = ref.watch(timezoneOffsetProvider);
    final amount = Money(entry.amountPaise);

    var rawCatName = catMap[entry.categoryId] ?? '';
    if (rawCatName.isEmpty && (entry.categoryId.contains('-cat-') || entry.categoryId.contains('-custom-'))) {
      final catIdx = entry.categoryId.indexOf('-cat-');
      final customIdx = entry.categoryId.indexOf('-custom-');
      final cleanId = catIdx != -1
          ? entry.categoryId.substring(catIdx + 1)
          : entry.categoryId.substring(customIdx + 1);
      rawCatName = catMap[cleanId] ?? '';
    }

    // When category is not found in local DB (e.g. interrupted sync), show a clear
    // placeholder instead of leaking the raw database ID to the user.
    final categoryMissing = rawCatName.isEmpty;
    final catName = (entry.note != null && entry.note!.isNotEmpty)
        ? entry.note!
        : (rawCatName.isNotEmpty ? rawCatName : 'Uncategorized');

    final iconColor = categoryIconColor(entry.kind);
    final selecting = ref.watch(selectedEntryIdsProvider.select((s) => s.isNotEmpty));
    final isSel = ref.watch(selectedEntryIdsProvider.select((s) => s.contains(entry.id)));
    final badgeBg = iconColor.withValues(alpha: isSel ? 0.32 : 0.14);

    void toggle() {
      if (!ref.read(householdRoleProvider).canEdit) return;
      final n = ref.read(selectedEntryIdsProvider.notifier);
      final next = {...n.state};
      if (!next.add(entry.id)) next.remove(entry.id);
      n.state = next;
    }
    // Use a neutral help-outline icon for orphaned/missing categories
    final iconData = categoryMissing && (entry.note == null || entry.note!.isEmpty)
        ? Icons.help_outline_rounded
        : categoryIcon(rawCatName.isNotEmpty ? rawCatName : catName, entry.kind);

    final Color amountColor = switch (entry.kind) {
      'income' => LayerPalette.income,
      'adjustment' => LayerPalette.adjustments,
      'saving' => LayerPalette.saving,
      'protection' => LayerPalette.protection,
      _ => LayerPalette.spending,
    };

    final formattedDate = formatDateShort(entry.entryDate.toUtc(), tzOffset);
    final formattedTime = formatTime(entry.entryDate.toUtc(), tzOffset);

    return Dismissible(
      key: Key(entry.id),
      direction: selecting ? DismissDirection.none : DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: cs.errorContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Icon(Icons.delete_outline_rounded, color: cs.onErrorContainer, size: 24),
      ),
      confirmDismiss: (_) async {
        if (!ref.read(householdRoleProvider).canEdit) {
          AppFeedback.showWarning(context, 'You have view-only access to this household.');
          return false;
        }
        return AppFeedback.showConfirmDialog(
          context,
          title: 'Delete Entry',
          message: 'Delete this entry? This cannot be undone.',
          confirmLabel: 'Delete',
          isDestructive: true,
        );
      },
      onDismissed: (_) async {
        try {
          await deleteEntryWithEffects(ref, entry.id);
          if (context.mounted) {
            AppFeedback.showSuccess(context, 'Entry deleted.');
          }
        } catch (e) {
          if (context.mounted) {
            AppFeedback.showError(context, 'Failed to delete entry', error: e);
          }
        }
      },
      child: PressableScale(
        borderRadius: BorderRadius.circular(22),
        onTap: () => selecting ? toggle() : context.push('/transactions/${entry.id}/edit'),
        onLongPress: toggle,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: isSel ? cs.primary : cs.outlineVariant.withValues(alpha: 0.3),
              width: isSel ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(isSel ? Icons.check_rounded : iconData, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isSplit && rawCatName.isNotEmpty && catName != rawCatName
                          ? '$formattedDate · Split: $rawCatName'
                          : (isSplit ? '$formattedDate · Split part' : formattedDate),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                            fontSize: 12,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FittedAmount(
                    maxWidth: 145,
                    child: MoneyText(
                      amount,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: amountColor,
                            fontSize: 16,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formattedTime,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Day-group date formatter ─────────────────────────────────────────────────

const _monthShort = [
  '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _fmtDay(DateTime d) =>
    '${d.day} ${_monthShort[d.month]} ${d.year}';

// ─── Category Map Provider ────────────────────────────────────────────────────

final _categoriesMapProvider = StreamProvider<Map<String, String>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.categoryDao.watchAll().map((cats) {
    final map = <String, String>{};
    for (final c in cats) {
      map[c.id] = c.name;
      final catIdx = c.id.indexOf('-cat-');
      final customIdx = c.id.indexOf('-custom-');
      if (catIdx != -1) {
        map[c.id.substring(catIdx + 1)] = c.name;
      } else if (customIdx != -1) {
        map[c.id.substring(customIdx + 1)] = c.name;
      }
    }
    return map;
  });
});

// ─── "No account" fix banner ──────────────────────────────────────────────────

class _NoAccountBanner extends ConsumerStatefulWidget {
  const _NoAccountBanner({required this.entries});
  final List<EntriesTableData> entries;

  @override
  ConsumerState<_NoAccountBanner> createState() => _NoAccountBannerState();
}

class _NoAccountBannerState extends ConsumerState<_NoAccountBanner> {
  bool _busy = false;

  Future<void> _assign() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final closed = ref.read(isCurrentMonthClosedProvider).valueOrNull ?? false;
    if (closed) {
      AppFeedback.showWarning(context, 'This month is closed. Reopen it from More, then assign accounts.');
      return;
    }
    final accounts = await ref.read(activeAccountsProvider.future);
    if (!mounted) return;
    if (accounts.isEmpty) {
      // A new user has no account to pick yet. A short-lived message gave them
      // nothing to tap, so offer the next step directly.
      final goAdd = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Add a bank or cash account first'),
          content: const Text(
            'Transactions can only be linked to an account that exists. '
            'Add your bank or cash account, then come back and tap Assign.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('Add account')),
          ],
        ),
      );
      if (goAdd == true && mounted) context.push('/more/accounts');
      return;
    }
    final n = widget.entries.length;
    final cs = Theme.of(context).colorScheme;
    final chosen = await showDialog<AccountsTableData>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Assign $n transaction${n == 1 ? '' : 's'} to'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Tap an account below to link ${n == 1 ? 'this transaction' : 'these transactions'}:',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              for (final a in accounts) ...[
                Material(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => Navigator.pop(dCtx, a),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: cs.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              a.type == 'cash'
                                  ? Icons.payments_rounded
                                  : Icons.account_balance_rounded,
                              size: 20,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  a.name,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${a.type.toUpperCase()} · ${MoneyFormatter.formatCompact(Money(a.currentBalancePaise))}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: cs.primary),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 4),
              Text(
                'Income will be added to this account and spending, protection and saving taken from it. '
                'You can still change any single transaction later.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final count = await assignAccountToEntries(db, [for (final e in widget.entries) e.id], chosen.id);
      ref.read(syncServiceProvider).triggerSync();
      if (mounted) AppFeedback.showSuccess(context, '$count transaction${count == 1 ? '' : 's'} linked to ${chosen.name}');
    } catch (e) {
      if (mounted) AppFeedback.showError(context, 'Could not assign the account', error: e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = widget.entries.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            const Icon(Icons.account_balance_wallet_outlined, color: Colors.amber),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$n transaction${n == 1 ? '' : 's'} this month ${n == 1 ? 'has' : 'have'} no account, '
                'so account balances don\'t match your plan.',
                style: TextStyle(fontSize: 12.5, color: cs.onSurface),
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              TextButton(onPressed: _assign, child: const Text('Assign')),
          ],
        ),
      ),
    );
  }
}
