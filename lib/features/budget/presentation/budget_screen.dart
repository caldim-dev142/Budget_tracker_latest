import 'package:flutter/material.dart';
import '../../../core/theme/app_reveal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/month_switcher.dart';
import '../../../shared/widgets/budget_bar.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../shared/widgets/skeleton_loader.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/utils/month.dart';
import '../../../core/utils/category_icons.dart';
import '../../../core/services/sync_service.dart';
import '../../../data/local/database.dart';
import '../../auth/providers/auth_providers.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../copy/budget_copy_screen.dart';
import '../../../core/theme/app_theme.dart';

const _uuid = Uuid();

// ─── Providers ────────────────────────────────────────────────────────────────

final _allCategoriesProvider = StreamProvider<List<CategoriesTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final authState = ref.watch(authStateProvider).valueOrNull;
  final householdId = authState?.householdId ?? 'local';
  return db.categoryDao.watchAll(householdId: householdId);
});

final _budgetsProvider = StreamProvider.family<List<BudgetsTableData>, YearMonth>(
    (ref, ym) {
  final db = ref.watch(appDatabaseProvider);
  final authState = ref.watch(authStateProvider).valueOrNull;
  final householdId = authState?.householdId ?? 'local';
  
  return (db.select(db.budgetsTable)
        ..where((b) {
          final cond = b.yearMonth.equals(ym.toString());
          if (householdId.isNotEmpty) {
            return cond & b.householdId.equals(householdId);
          }
          return cond;
        }))
      .watch();
});

final _selectedKindFilterProvider = StateProvider<String>((ref) => 'spending');

/// S7/S8 — Budget Planner + Budget vs Actual (doc 09 S7, S8) — real DB-backed.
class BudgetScreen extends ConsumerWidget {
  const BudgetScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          elevation: 0,
          scrolledUnderElevation: 1,
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          title: const MonthSwitcher(),
          actions: [
            IconButton(
              icon: const Icon(Icons.content_copy_rounded),
              tooltip: 'Copy budget from another month',
              onPressed: () => openBudgetCopy(context, ref.read(selectedMonthProvider)),
            ),
            IconButton(
              icon: const Icon(Icons.add_circle_outline_rounded),
              tooltip: 'Add Category',
              onPressed: () => _showAddCategoryDialog(context, ref),
            ),
          ],
          bottom: TabBar(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: BoxDecoration(
              color: LayerPalette.income,
              borderRadius: BorderRadius.circular(20),
            ),
            labelColor: Colors.white,
            unselectedLabelColor: Theme.of(context).colorScheme.onSurfaceVariant,
            labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            dividerColor: Colors.transparent,
            tabs: const [
              Tab(text: 'Plan Budget'),
              Tab(text: 'Budget vs Actual'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _BudgetPlannerTab(),
            _BudgetVsActualTab(),
          ],
        ),
      ),
    );
  }

  void _showAddCategoryDialog(BuildContext context, WidgetRef ref, {String? defaultGroup}) {
    final categoryCtrl = TextEditingController(text: defaultGroup ?? '');
    final subcatCtrl = TextEditingController();
    String kind = ref.read(_selectedKindFilterProvider);
    if (kind == 'all') kind = 'spending';
    String? needOrWant = 'need';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final currentCategoryText = categoryCtrl.text.trim();
            final currentSubcategory = subcatCtrl.text.trim();

            final liveIcon = categoryIcon(currentSubcategory.isNotEmpty ? currentSubcategory : currentCategoryText, kind, currentCategoryText);
            final liveColor = categoryIconColor(kind);

            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text(
                defaultGroup != null && defaultGroup.isNotEmpty
                    ? 'Add Subcategory under "$defaultGroup"'
                    : 'Add Category / Subcategory',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: liveColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: liveColor.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: liveColor.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(liveIcon, color: liveColor, size: 24),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Generated Icon',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: liveColor,
                                  ),
                                ),
                                Text(
                                  categoryCtrl.text.trim().isEmpty ? 'Type name to generate' : categoryCtrl.text.trim(),
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: kind,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category Type'),
                      items: const [
                        DropdownMenuItem(value: 'spending', child: Text('Expense (Spending)')),
                        DropdownMenuItem(value: 'income', child: Text('Income')),
                        DropdownMenuItem(value: 'protection', child: Text('Protection (Insurance/EMI)')),
                        DropdownMenuItem(value: 'saving', child: Text('Saving & Investment')),
                        DropdownMenuItem(value: 'adjustment', child: Text('Adjustment')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            kind = v;
                            subcatCtrl.clear();
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: categoryCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        hintText: 'e.g. Groceries',
                      ),
                      autofocus: defaultGroup == null,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: subcatCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Subcategory',
                        hintText: 'e.g. Food & Dining',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: needOrWant,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Classification'),
                      items: const [
                        DropdownMenuItem(value: 'need', child: Text('Need')),
                        DropdownMenuItem(value: 'want', child: Text('Want')),
                        DropdownMenuItem(value: null, child: Text('— None —')),
                      ],
                      onChanged: (v) {
                        setState(() => needOrWant = v);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final category = categoryCtrl.text.trim();
                    final subcat = subcatCtrl.text.trim();
                    if (category.isEmpty) {
                      AppFeedback.showWarning(context, 'Please enter a category name.');
                      return;
                    }

                    final finalGroup = category;
                    final finalName = subcat.isNotEmpty ? subcat : category;

                    final db = ref.read(appDatabaseProvider);
                    final auth = ref.read(authStateProvider).valueOrNull;
                    final householdId = auth?.householdId ?? 'local';

                    await db.categoryDao.upsertAll([
                      CategoriesTableCompanion.insert(
                        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
                        householdId: householdId,
                        kind: kind,
                        groupCode: Value(finalGroup),
                        name: finalName,
                        needOrWant: (needOrWant != null && needOrWant!.isNotEmpty)
                            ? Value(needOrWant!)
                            : const Value.absent(),
                        isDeduction: const Value(false),
                        isSystem: const Value(false),
                        sortOrder: const Value(100),
                      )
                    ]);

                    ref.read(syncServiceProvider).triggerSync();

                    if (context.mounted) {
                      Navigator.pop(context);
                      AppFeedback.showSuccess(context, 'Added "$finalName" under "$finalGroup"!');
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

// ─── Budget Planner Tab ───────────────────────────────────────────────────────

/// Pure helper for filtering category groups by search query (category or subcategory name).
/// Retains parent category structure when a subcategory matches.
Map<String, List<CategoriesTableData>> filterBudgetCategoryGroups({
  required Map<String, List<CategoriesTableData>> grouped,
  required String query,
}) {
  final cleanQuery = query.trim().toLowerCase();
  if (cleanQuery.isEmpty) return grouped;

  final Map<String, List<CategoriesTableData>> result = {};
  for (final entry in grouped.entries) {
    final groupNameMatches = entry.key.toLowerCase().contains(cleanQuery);
    if (groupNameMatches) {
      // Parent category matches query: keep all its subcategories
      result[entry.key] = entry.value;
    } else {
      // Check if any subcategory matches query
      final matchingSubcats = entry.value
          .where((c) => c.name.toLowerCase().contains(cleanQuery))
          .toList();
      if (matchingSubcats.isNotEmpty) {
        // Keep parent category and show only matching subcategories
        result[entry.key] = matchingSubcats;
      }
    }
  }
  return result;
}

String _kindLabel(String kind) {
  switch (kind) {
    case 'spending':
      return 'Expense';
    case 'income':
      return 'Income';
    case 'protection':
      return 'Protection';
    case 'saving':
      return 'Saving';
    case 'adjustment':
      return 'Adjustment';
    default:
      return 'All';
  }
}

class _BudgetPlannerTab extends ConsumerStatefulWidget {
  const _BudgetPlannerTab();

  @override
  ConsumerState<_BudgetPlannerTab> createState() => _BudgetPlannerTabState();
}

class _BudgetPlannerTabState extends ConsumerState<_BudgetPlannerTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ym = ref.watch(selectedMonthProvider);
    final catsAsync = ref.watch(_allCategoriesProvider);
    final budgetsAsync = ref.watch(_budgetsProvider(ym));
    final kindFilter = ref.watch(_selectedKindFilterProvider);
    final cs = Theme.of(context).colorScheme;

    return catsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: SkeletonLoader(width: double.infinity, height: 90, borderRadius: 18),
      ),
      error: (e, _) => Center(child: Text(AppFeedback.formatError(e))),
      data: (cats) => budgetsAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(16),
          child: SkeletonLoader(width: double.infinity, height: 90, borderRadius: 18),
        ),
        error: (e, _) => Center(child: Text(AppFeedback.formatError(e))),
        data: (budgets) {
          final filteredCats = kindFilter == 'all'
              ? cats
              : cats.where((c) => c.kind == kindFilter).toList();

          final budgetMap = {for (final b in budgets) b.categoryId: b.amountPaise};
          final totalPlannedBudget = filteredCats.fold<int>(
              0, (sum, cat) => sum + (budgetMap[cat.id] ?? 0));

          // Group categories by groupCode and remove duplicates
          final Map<String, List<CategoriesTableData>> grouped = {};
          for (final c in filteredCats) {
            final rawKey = (c.groupCode != null && c.groupCode!.isNotEmpty)
                ? c.groupCode!
                : 'General';
            // Normalise to Title Case for display key
            final key = _toTitleCase(rawKey);
            final list = grouped.putIfAbsent(key, () => []);
            if (!list.any((e) => e.name.toLowerCase() == c.name.toLowerCase())) {
              list.add(c);
            }
          }

          for (final key in grouped.keys) {
            grouped[key]!.sort((a, b) => b.sortOrder.compareTo(a.sortOrder));
          }

          // Apply search query filter
          final displayGrouped = filterBudgetCategoryGroups(
            grouped: grouped,
            query: _searchQuery,
          );
          final isSearching = _searchQuery.isNotEmpty;

          final monthHasBudget = budgets.any((b) => b.amountPaise > 0);

          final isShortLandscape = MediaQuery.sizeOf(context).height < 520;
          final headerControls = Padding(
            padding: EdgeInsets.fromLTRB(isShortLandscape ? 0 : 16, 8, isShortLandscape ? 0 : 16, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                    if (!monthHasBudget) ...[
                      Card(
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Icon(Icons.content_copy_rounded, color: cs.primary, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${ym.toDisplayString()} has no budget yet',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      'Copy amounts from an earlier month.',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                onPressed: () => openBudgetCopy(context, ym),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                ),
                                child: const Text('Copy', style: TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    // Summary Header Card
                    Card(
                      margin: EdgeInsets.zero,
                      color: cs.primaryContainer.withValues(alpha: 0.3),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.15),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.account_balance_wallet_rounded, color: cs.primary, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'TOTAL PLANNED BUDGET',
                                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: cs.onSurfaceVariant,
                                          letterSpacing: 0.5,
                                          fontSize: 10.5,
                                        ),
                                  ),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      MoneyFormatter.format(Money(totalPlannedBudget)),
                                      maxLines: 1,
                                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: cs.primary,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Search Bar + Integrated Filter Button
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (val) {
                              setState(() {
                                _searchQuery = val.trim().toLowerCase();
                              });
                            },
                            decoration: InputDecoration(
                              hintText: 'Search categories or subcategories...',
                              hintStyle: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                              ),
                              prefixIcon: const Icon(Icons.search_rounded, size: 20),
                              suffixIcon: _searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear_rounded, size: 18),
                                      tooltip: 'Clear search',
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() {
                                          _searchQuery = '';
                                        });
                                      },
                                    )
                                  : null,
                              filled: true,
                              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.25)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: cs.primary, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<String>(
                          tooltip: 'Filter categories',
                          initialValue: kindFilter,
                          onSelected: (val) {
                            ref.read(_selectedKindFilterProvider.notifier).state = val;
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'all', child: Text('All Types')),
                            PopupMenuItem(value: 'spending', child: Text('Expense')),
                            PopupMenuItem(value: 'income', child: Text('Income')),
                            PopupMenuItem(value: 'protection', child: Text('Protection')),
                            PopupMenuItem(value: 'saving', child: Text('Saving')),
                            PopupMenuItem(value: 'adjustment', child: Text('Adjustment')),
                          ],
                          child: Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: kindFilter != 'all'
                                  ? cs.primary.withValues(alpha: 0.15)
                                  : cs.surfaceContainerHighest.withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: kindFilter != 'all'
                                    ? cs.primary.withValues(alpha: 0.5)
                                    : cs.outlineVariant.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Icon(
                              Icons.filter_list_rounded,
                              size: 20,
                              color: kindFilter != 'all' ? cs.primary : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Filter Chips Carousel
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _filterChip('all', 'All'),
                          _filterChip('spending', 'Expense'),
                          _filterChip('income', 'Income'),
                          _filterChip('protection', 'Protection'),
                          _filterChip('saving', 'Saving'),
                          _filterChip('adjustment', 'Adjustment'),
                        ],
                      ),
                    ),
                  ],
                ),
              );

          final listChildren = AppReveal.stagger([
            if (isShortLandscape) ...[
              headerControls,
              const SizedBox(height: 6),
            ],
            if (displayGrouped.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search_off_rounded,
                          size: 56,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
                      const SizedBox(height: 16),
                      Text(
                        'No categories found',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isSearching
                            ? 'No categories match "$_searchQuery" under ${_kindLabel(kindFilter)}.'
                            : 'No categories available under ${_kindLabel(kindFilter)}.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      if (isSearching || kindFilter != 'all') ...[
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Reset Search & Filter'),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {
                              _searchQuery = '';
                            });
                            ref.read(_selectedKindFilterProvider.notifier).state = 'all';
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              ...displayGrouped.entries.map((entry) {
                return _BudgetGroupCard(
                  groupName: entry.key,
                  categories: entry.value,
                  budgetMap: budgetMap,
                  ym: ym,
                  isSearching: isSearching,
                );
              }),
          ], stepMs: 45);

          if (isShortLandscape) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
              children: listChildren,
            );
          }

          return Column(
            children: [
              // Pinned header section in portrait: Copy notice, Total Planned Budget, Search, Filter chips.
              // Capped at half the screen and scrollable, so on a small phone or
              // with big text it can never push the list off the screen.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
                child: SingleChildScrollView(child: headerControls),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
                  children: listChildren,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _filterChip(String kind, String label) {
    final current = ref.watch(_selectedKindFilterProvider);
    final selected = current == kind;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (val) {
          if (val) ref.read(_selectedKindFilterProvider.notifier).state = kind;
        },
      ),
    );
  }
}

class _BudgetGroupCard extends ConsumerWidget {
  final String groupName;
  final List<CategoriesTableData> categories;
  final Map<String, int> budgetMap;
  final YearMonth ym;
  final bool isSearching;

  const _BudgetGroupCard({
    required this.groupName,
    required this.categories,
    required this.budgetMap,
    required this.ym,
    this.isSearching = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totalBudget = categories.fold<int>(
        0, (s, c) => s + (budgetMap[c.id] ?? 0));
    final cs = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        key: isSearching
            ? ValueKey('group_${ym}_${groupName}_search')
            : PageStorageKey('group_${ym}_$groupName'),
        initiallyExpanded: isSearching,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: categoryGroupColor(groupName).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            categoryGroupIcon(groupName),
            color: categoryGroupColor(groupName),
            size: 20,
          ),
        ),
        title: Text(
          _toTitleCase(groupName),
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
        ),
        subtitle: Text(
          '${categories.length} sub-categories',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedAmount(
              maxWidth: 120,
              child: Text(
                MoneyFormatter.format(Money(totalBudget)),
                maxLines: 1,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: totalBudget > 0 ? cs.primary : cs.onSurfaceVariant,
                    ),
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              tooltip: 'Group Options',
              onSelected: (v) {
                if (v == 'add_subcat') const BudgetScreen()._showAddCategoryDialog(context, ref, defaultGroup: groupName);
                if (v == 'rename_group') _renameGroup(context, ref, groupName, categories);
                if (v == 'delete_group') _deleteGroup(context, ref, groupName, categories);
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'add_subcat',
                  child: Row(
                    children: [
                      Icon(Icons.add_circle_outline_rounded, size: 16, color: cs.primary),
                      const SizedBox(width: 8),
                      Text('Add Sub-category under "$groupName"'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'rename_group',
                  child: Row(
                    children: [
                      Icon(Icons.edit_outlined, size: 16),
                      SizedBox(width: 8),
                      Text('Rename Group'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'delete_group',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline_rounded, size: 16, color: Colors.red),
                      SizedBox(width: 8),
                      Text('Delete or Ungroup Group', style: TextStyle(color: Colors.red)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        children: [
          ...categories.map((cat) {
            final catBudget = budgetMap[cat.id] ?? 0;
            final catColor = categoryIconColor(cat.kind);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: PressableScale(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _showSetBudgetDialog(context, ref, cat, catBudget),
                child: ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      categoryIcon(cat.name, cat.kind, cat.groupCode),
                      color: catColor,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    cat.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    cat.kind.toUpperCase(),
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedAmount(
                        maxWidth: 110,
                        child: Text(
                          MoneyFormatter.formatCompact(Money(catBudget)),
                          maxLines: 1,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: catBudget > 0 ? cs.primary : cs.onSurfaceVariant,
                              ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded, size: 18),
                        onSelected: (v) async {
                          if (v == 'set_budget') _showSetBudgetDialog(context, ref, cat, catBudget);
                          if (v == 'edit_cat') _showEditCategoryDialog(context, ref, cat);
                          if (v == 'delete_cat') _deleteCategory(context, ref, cat);
                          if (v == 'mark_need' || v == 'mark_want') {
                            final db = ref.read(appDatabaseProvider);
                            await (db.update(db.categoriesTable)..where((c) => c.id.equals(cat.id)))
                                .write(CategoriesTableCompanion(needOrWant: Value(v == 'mark_need' ? 'need' : 'want')));
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'set_budget',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined, size: 16),
                                SizedBox(width: 8),
                                Text('Set Monthly Budget'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'edit_cat',
                            child: Row(
                              children: [
                                Icon(Icons.drive_file_rename_outline_rounded, size: 16),
                                SizedBox(width: 8),
                                Text('Edit Category'),
                              ],
                            ),
                          ),
                          // Need / Want label toggle
                          PopupMenuItem(
                            value: 'mark_need',
                            child: Row(
                              children: [
                                Icon(Icons.check_circle_outline_rounded, size: 16,
                                    color: cat.needOrWant == 'need' ? Color(0xFF0F766E) : null),
                                const SizedBox(width: 8),
                                Text('Mark as Need',
                                    style: TextStyle(
                                        color: cat.needOrWant == 'need' ? Color(0xFF0F766E) : null,
                                        fontWeight: cat.needOrWant == 'need' ? FontWeight.bold : null)),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'mark_want',
                            child: Row(
                              children: [
                                Icon(Icons.favorite_border_rounded, size: 16,
                                    color: cat.needOrWant == 'want' ? LayerPalette.protection : null),
                                const SizedBox(width: 8),
                                Text('Mark as Want',
                                    style: TextStyle(
                                        color: cat.needOrWant == 'want' ? LayerPalette.protection : null,
                                        fontWeight: cat.needOrWant == 'want' ? FontWeight.bold : null)),
                              ],
                            ),
                          ),
                          if (!cat.isSystem)
                            const PopupMenuItem(
                              value: 'delete_cat',
                              child: Row(
                                children: [
                                  Icon(Icons.delete_outline_rounded, size: 16, color: Colors.red),
                                  SizedBox(width: 8),
                                  Text('Delete Category', style: TextStyle(color: Colors.red)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _renameGroup(
    BuildContext context,
    WidgetRef ref,
    String oldGroupName,
    List<CategoriesTableData> categories,
  ) async {
    final controller = TextEditingController(text: oldGroupName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Rename Group "$oldGroupName"'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'New Group Name *',
            hintText: 'e.g. Food & Dining',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final val = controller.text.trim();
              if (val.isEmpty) {
                AppFeedback.showWarning(ctx, 'Please enter a group name.');
                return;
              }
              Navigator.pop(ctx, val);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != oldGroupName) {
      final db = ref.read(appDatabaseProvider);
      for (final cat in categories) {
        await (db.update(db.categoriesTable)..where((c) => c.id.equals(cat.id)))
            .write(CategoriesTableCompanion(groupCode: Value(newName)));
      }
      ref.read(syncServiceProvider).triggerSync();
      if (context.mounted) {
        AppFeedback.showSuccess(context, 'Group renamed to "$newName".');
      }
    }
  }

  Future<void> _deleteGroup(
    BuildContext context,
    WidgetRef ref,
    String groupName,
    List<CategoriesTableData> categories,
  ) async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Delete Group "$groupName"'),
        content: Text(
          'Choose how you want to delete the group "$groupName" (${categories.length} sub-categories):',
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        actions: [
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_off_outlined, size: 18),
            label: const Text('Remove Group Only (Keep Items)'),
            onPressed: () => Navigator.pop(ctx, 'ungroup'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            icon: const Icon(Icons.delete_forever_rounded, size: 18),
            label: const Text('Delete Group & All Sub-categories'),
            onPressed: () => Navigator.pop(ctx, 'delete_all'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (action == 'delete_all') {
      final db = ref.read(appDatabaseProvider);
      for (final cat in categories) {
        if (!cat.isSystem) {
          await db.categoryDao.softArchive(cat.id);
        }
      }
      ref.read(syncServiceProvider).triggerSync();
      if (context.mounted) {
        AppFeedback.showSuccess(context, 'Group "$groupName" and all sub-categories deleted.');
      }
    } else if (action == 'ungroup') {
      final db = ref.read(appDatabaseProvider);
      for (final cat in categories) {
        await (db.update(db.categoriesTable)..where((c) => c.id.equals(cat.id)))
            .write(const CategoriesTableCompanion(groupCode: Value.absent()));
      }
      ref.read(syncServiceProvider).triggerSync();
      if (context.mounted) {
        AppFeedback.showSuccess(context, 'Group "$groupName" removed. Sub-categories kept.');
      }
    }
  }

  void _showSetBudgetDialog(
    BuildContext context,
    WidgetRef ref,
    CategoriesTableData cat,
    int currentBudgetPaise,
  ) {
    final amountCtrl = TextEditingController(
        text: currentBudgetPaise > 0
            ? (currentBudgetPaise / 100).toStringAsFixed(0)
            : '');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Set Monthly Budget — ${cat.name}'),
        content: TextField(
          controller: amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [AppInputFormatters.positiveDecimal()],
          decoration: const InputDecoration(
            labelText: 'Monthly Budget (₹)',
            hintText: '0.00',
            prefixText: '₹ ',
          ),
          autofocus: true,
        ),
        actions: [
          if (currentBudgetPaise > 0)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                try {
                  final db = ref.read(appDatabaseProvider);
                  final auth = ref.read(authStateProvider).valueOrNull;
                  final householdId = auth?.householdId ?? 'local';
                  final removed = await (db.select(db.budgetsTable)
                        ..where((b) =>
                            b.categoryId.equals(cat.id) &
                            b.yearMonth.equals(ym.toString()) &
                            b.householdId.equals(householdId)))
                      .get();
                  for (final r in removed) {
                    await db.syncQueueDao.enqueueDeletion(entity: 'budget', entityId: r.id);
                  }
                  await (db.delete(db.budgetsTable)
                        ..where((b) =>
                            b.categoryId.equals(cat.id) &
                            b.yearMonth.equals(ym.toString()) &
                            b.householdId.equals(householdId)))
                      .go();
                  if (context.mounted) {
                    Navigator.pop(context);
                    AppFeedback.showSuccess(context, 'Budget for ${cat.name} cleared.');
                  }
                  Future.microtask(() => ref.read(syncServiceProvider).syncAllQueue());
                } catch (e) {
                  if (context.mounted) {
                    AppFeedback.showError(context, 'Failed to clear budget', error: e);
                  }
                }
              },
              child: const Text('Clear Budget'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final amount = double.tryParse(amountCtrl.text) ?? 0;
              if (amount <= 0) {
                AppFeedback.showWarning(context, 'Please enter a budget amount greater than zero, or tap Clear Budget.');
                return;
              }
              try {
                final amountPaise = (amount * 100).round();
                final db = ref.read(appDatabaseProvider);
                final auth = ref.read(authStateProvider).valueOrNull;
                final householdId = auth?.householdId ?? 'local';

                final existing = await (db.select(db.budgetsTable)
                      ..where((b) =>
                          b.categoryId.equals(cat.id) &
                          b.yearMonth.equals(ym.toString()) &
                          b.householdId.equals(householdId)))
                    .getSingleOrNull();

                if (existing != null) {
                  await (db.update(db.budgetsTable)
                        ..where((b) => b.id.equals(existing.id)))
                    .write(BudgetsTableCompanion(amountPaise: Value(amountPaise)));
                } else {
                  await db.into(db.budgetsTable).insert(
                    BudgetsTableCompanion.insert(
                      id: _uuid.v4(),
                      householdId: householdId,
                      categoryId: cat.id,
                      yearMonth: ym.toString(),
                      amountPaise: Value(amountPaise),
                    ),
                  );
                }

                Future.microtask(() => ref.read(syncServiceProvider).syncAllQueue());

                if (context.mounted) {
                  Navigator.pop(context);
                  AppFeedback.showSuccess(context, 'Budget for ${cat.name} updated!');
                }
              } catch (e) {
                if (context.mounted) {
                  AppFeedback.showError(context, 'Failed to save budget', error: e);
                }
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showEditCategoryDialog(BuildContext context, WidgetRef ref, CategoriesTableData cat) {
    final categoryCtrl = TextEditingController(
      text: (cat.groupCode != null && cat.groupCode!.isNotEmpty) ? cat.groupCode : cat.name,
    );
    final subcatCtrl = TextEditingController(text: cat.name);
    String kind = cat.kind;
    String? needOrWant = cat.needOrWant;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Edit Category / Subcategory'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Category Type'),
                  items: const [
                    DropdownMenuItem(value: 'spending', child: Text('Expense (Spending)')),
                    DropdownMenuItem(value: 'income', child: Text('Income')),
                    DropdownMenuItem(value: 'protection', child: Text('Protection (Insurance/EMI)')),
                    DropdownMenuItem(value: 'saving', child: Text('Saving & Investment')),
                    DropdownMenuItem(value: 'adjustment', child: Text('Adjustment')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => kind = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: categoryCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Category *',
                    hintText: 'e.g. Groceries',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: subcatCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Subcategory',
                    hintText: 'e.g. Food & Dining',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: needOrWant,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Classification'),
                  items: const [
                    DropdownMenuItem(value: 'need', child: Text('Need')),
                    DropdownMenuItem(value: 'want', child: Text('Want')),
                    DropdownMenuItem(value: null, child: Text('— None —')),
                  ],
                  onChanged: (v) {
                    setState(() => needOrWant = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final category = categoryCtrl.text.trim();
                final subcat = subcatCtrl.text.trim();
                if (category.isEmpty) {
                  AppFeedback.showWarning(context, 'Please enter a category name.');
                  return;
                }

                final finalGroup = category;
                final finalName = subcat.isNotEmpty ? subcat : category;

                final db = ref.read(appDatabaseProvider);
                await (db.update(db.categoriesTable)..where((c) => c.id.equals(cat.id)))
                    .write(CategoriesTableCompanion(
                  name: Value(finalName),
                  groupCode: Value(finalGroup),
                  kind: Value(kind),
                  needOrWant: (needOrWant != null && needOrWant!.isNotEmpty)
                      ? Value(needOrWant!)
                      : const Value.absent(),
                ));

                ref.read(syncServiceProvider).triggerSync();

                if (context.mounted) {
                  Navigator.pop(context);
                  AppFeedback.showSuccess(context, 'Category "$finalName" updated!');
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteCategory(BuildContext context, WidgetRef ref, CategoriesTableData cat) async {
    final confirm = await AppFeedback.showConfirmDialog(
      context,
      title: 'Delete Category?',
      message: 'Are you sure you want to delete category "${cat.name}"?',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (confirm == true) {
      final db = ref.read(appDatabaseProvider);
      await db.categoryDao.softArchive(cat.id);
      ref.read(syncServiceProvider).triggerSync();
      if (context.mounted) {
        AppFeedback.showSuccess(context, 'Category "${cat.name}" deleted.');
      }
    }
  }
}

// ─── Budget Vs Actual Tab ─────────────────────────────────────────────────────

class _BudgetVsActualTab extends ConsumerWidget {
  const _BudgetVsActualTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ym = ref.watch(selectedMonthProvider);
    final catsAsync = ref.watch(_allCategoriesProvider);
    final budgetsAsync = ref.watch(_budgetsProvider(ym));
    final entriesAsync = ref.watch(entriesStreamProvider((ym, null)));
    final cs = Theme.of(context).colorScheme;

    return catsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: SkeletonLoader(width: double.infinity, height: 90, borderRadius: 18),
      ),
      error: (e, _) => Center(child: Text(AppFeedback.formatError(e))),
      data: (cats) => budgetsAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(16),
          child: SkeletonLoader(width: double.infinity, height: 90, borderRadius: 18),
        ),
        error: (e, _) => Center(child: Text(AppFeedback.formatError(e))),
        data: (budgets) => entriesAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: SkeletonLoader(width: double.infinity, height: 90, borderRadius: 18),
          ),
          error: (e, _) => Center(child: Text(AppFeedback.formatError(e))),
          data: (entries) {
            final idToKey = <String, String>{};
            final groupedCats = <String, CategoriesTableData>{};
            final groupedIds = <String, Set<String>>{};
            
            for (final c in cats) {
              final key = '${c.groupCode}_${c.name.toLowerCase()}';
              idToKey[c.id] = key;
              groupedCats.putIfAbsent(key, () => c);
              groupedIds.putIfAbsent(key, () => {}).add(c.id);
            }

            final groupedBudgets = <String, int>{};
            for (final b in budgets) {
              final key = idToKey[b.categoryId];
              if (key != null) {
                groupedBudgets[key] = (groupedBudgets[key] ?? 0) + b.amountPaise;
              }
            }

            final groupedActuals = <String, int>{};
            for (final e in entries) {
              final key = idToKey[e.categoryId];
              if (key != null) {
                groupedActuals[key] = (groupedActuals[key] ?? 0) + e.amountPaise;
              }
            }

            final budgetedKeys = groupedCats.keys.where((k) => (groupedBudgets[k] ?? 0) > 0).toList();

            if (budgetedKeys.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bar_chart_rounded,
                          size: 64,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
                      const SizedBox(height: 16),
                      Text(
                        'No category budgets configured',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Set category budgets in the Plan Budget tab to track spending progress.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
              itemCount: budgetedKeys.length,
              itemBuilder: (context, idx) {
                final key = budgetedKeys[idx];
                final cat = groupedCats[key]!;
                final budget = Money(groupedBudgets[key] ?? 0);
                final actual = Money(groupedActuals[key] ?? 0);
                final catIds = groupedIds[key]!;

                final catEntries = entries.where((e) => catIds.contains(e.categoryId)).toList();

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: PressableScale(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _showCategoryDrillDownSheet(context, ref, cat, budget, actual, catEntries, ym),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: categoryIconColor(cat.kind).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    categoryIcon(cat.name, cat.kind, cat.groupCode),
                                    size: 16,
                                    color: categoryIconColor(cat.kind),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    cat.name,
                                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
                              ],
                            ),
                            const SizedBox(height: 12),
                            BudgetBar(budget: budget, actual: actual),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _showCategoryDrillDownSheet(
    BuildContext context,
    WidgetRef ref,
    CategoriesTableData cat,
    Money budget,
    Money actual,
    List<EntriesTableData> catEntries,
    YearMonth ym,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        minChildSize: 0.4,
        expand: false,
        builder: (_, scrollCtrl) => Column(
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.outlineVariant.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cat.name,
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Spent ${MoneyFormatter.formatCompact(actual)} of ${MoneyFormatter.formatCompact(budget)}',
                          style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => _showAddEntryForCategoryDialog(context, ref, cat, ym),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Entry'),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            Expanded(
              child: catEntries.isEmpty
                  ? const Center(child: Text('No expense entries recorded for this category yet.'))
                  : ListView.builder(
                      controller: scrollCtrl,
                      itemCount: catEntries.length,
                      itemBuilder: (_, i) {
                        final entry = catEntries[i];
                        return ListTile(
                          leading: const Icon(Icons.receipt_long_rounded, color: Colors.redAccent),
                          title: Text(
                            entry.note?.isNotEmpty == true ? entry.note! : cat.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${entry.entryDate.day}/${entry.entryDate.month}/${entry.entryDate.year}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  MoneyFormatter.formatCompact(Money(entry.amountPaise)),
                                  style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit entry',
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  context.push('/transactions/${entry.id}/edit');
                                },
                              ),
                              IconButton(
                                tooltip: 'Delete entry',
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.red),
                                onPressed: () async {
                                  final confirm = await AppFeedback.showConfirmDialog(
                                    ctx,
                                    title: 'Delete Expense',
                                    message: 'Are you sure you want to delete this entry?',
                                    confirmLabel: 'Delete',
                                    isDestructive: true,
                                  );
                                  if (confirm == true) {
                                    await deleteEntryWithEffects(ref, entry.id);
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (context.mounted) {
                                      AppFeedback.showSuccess(context, 'Expense entry deleted.');
                                    }
                                  }
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddEntryForCategoryDialog(
    BuildContext context,
    WidgetRef ref,
    CategoriesTableData cat,
    YearMonth ym,
  ) {
    final noteCtrl = TextEditingController();
    final amountCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Add Entry — ${cat.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [AppInputFormatters.positiveDecimal()],
              decoration: const InputDecoration(
                labelText: 'Amount (₹) *',
                hintText: '0.00',
                prefixText: '₹ ',
              ),
              autofocus: true,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Note / Description (optional)',
                hintText: 'e.g. Weekly grocery shopping',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final amount = double.tryParse(amountCtrl.text) ?? 0;
              if (amount <= 0) {
                AppFeedback.showWarning(context, 'Please enter an amount greater than zero.');
                return;
              }

              try {
                final db = ref.read(appDatabaseProvider);
                final auth = ref.read(authStateProvider).valueOrNull;
                final householdId = auth?.householdId ?? 'local';
                final userId = auth?.userId ?? 'user-local';

                final now = DateTime.now();
                final daysInMonth = DateTime(ym.year, ym.month + 1, 0).day;
                final safeDay = (ym.year == now.year && ym.month == now.month)
                    ? now.day
                    : now.day.clamp(1, daysInMonth);
                final entryDate = DateTime(ym.year, ym.month, safeDay);

                await db.into(db.entriesTable).insert(
                  EntriesTableCompanion.insert(
                    id: _uuid.v4(),
                    householdId: householdId,
                    categoryId: cat.id,
                    kind: 'spending',
                    entryDate: entryDate,
                    amountPaise: (amount * 100).round(),
                    note: Value(noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null),
                    createdBy: userId,
                    createdAt: now,
                    updatedAt: now,
                  ),
                );
                ref.read(syncServiceProvider).triggerSync();

                if (context.mounted) {
                  Navigator.pop(context);
                  AppFeedback.showSuccess(context, 'Expense entry of ₹${amount.toStringAsFixed(2)} added under ${cat.name}!');
                }
              } catch (e) {
                if (context.mounted) {
                  AppFeedback.showError(context, 'Failed to add entry', error: e);
                }
              }
            },
            child: const Text('Save Entry'),
          ),
        ],
      ),
    );
  }
}

// ─── Helpers ──────────────────────────────────────────────────────────────────

/// Converts snake_case or lowercase strings to Title Case.
/// e.g. "purchase_misc" → "Purchase Misc", "needs" → "Needs"
String _toTitleCase(String s) {
  return s
      .split(RegExp(r'[_\s]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}
