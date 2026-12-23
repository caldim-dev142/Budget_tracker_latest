import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import '../../../features/dashboard/providers/dashboard_providers.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../data/local/database.dart';
import '../../../domain/engine/waterfall.dart';
import '../../../domain/entities/month_snapshot.dart';
import '../../../core/utils/money.dart';
import '../../auth/providers/auth_providers.dart';
import '../../household/household_role.dart';
import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/theme/app_reveal.dart';
import '../../../core/i18n/app_strings.dart';
import '../../../core/theme/app_theme.dart';


class MoreScreen extends ConsumerStatefulWidget {
  const MoreScreen({super.key});

  @override
  ConsumerState<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends ConsumerState<MoreScreen> {
  bool _isClosing = false;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static const _groupOrder = ['Money', 'Plan', 'Add & import', 'Reports & tools', 'App'];

  /// Which section each feature sits in. A feature that is missing here still
  /// shows up, under "App", so nothing can disappear from the page.
  static const Map<String, String> _groupOf = {
    'Accounts': 'Money',
    'Credit Cards': 'Money',
    'Borrow & Lending': 'Money',
    'Net Worth': 'Money',
    'Recurring': 'Money',
    'Subscriptions': 'Money',
    'Protection': 'Plan',
    'Saving Goals': 'Plan',
    'Planning': 'Plan',
    'Debt Payoff Planner': 'Plan',
    'Cash-flow forecast': 'Plan',
    'Financial calendar': 'Plan',
    'Import CSV / Excel': 'Add & import',
    'Bank alerts (auto)': 'Add & import',
    'Auto-categorise': 'Add & import',
    'Monthly PDF report': 'Reports & tools',
    'Export & backup': 'Reports & tools',
    'Explain this month': 'Reports & tools',
    'Ask CalBudget': 'Reports & tools',
  };

  List<_MoreItem> _itemsIn(String group, List<_MoreItem> all) =>
      all.where((i) => (_groupOf[i.title] ?? 'App') == group).toList();

  static const _groupIcon = <String, IconData>{
    'Money': Icons.account_balance_wallet_rounded,
    'Plan': Icons.flag_rounded,
    'Add & import': Icons.add_circle_rounded,
    'Reports & tools': Icons.insights_rounded,
    'App': Icons.tune_rounded,
  };
  static const _groupColor = <String, Color>{
    'Money': Color(0xFF0F766E),
    'Plan': Color(0xFF4338CA),
    'Add & import': Color(0xFFE17055),
    'Reports & tools': Color(0xFF0B3B4A),
    'App': Color(0xFF636E72),
  };

  /// One folder tile per section. Tapping a folder opens its features.
  Widget _folders(List<_MoreItem> all, AppLanguage lang, ColorScheme cs) {
    final groups = [
      for (final g in _groupOrder)
        if (_itemsIn(g, all).isNotEmpty) g,
    ];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: math.max(
          164.0,
          112.0 + 56.0 * MediaQuery.textScalerOf(context).scale(1.0),
        ),
      ),
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final g = groups[i];
        final items = _itemsIn(g, all);
        final color = _groupColor[g] ?? cs.primary;
        return Semantics(
          button: true,
          label: '${tr(lang, g)}, ${items.length}',
          excludeSemantics: true,
          child: PressableScale(
            borderRadius: BorderRadius.circular(22),
            onTap: () => _openFolder(g, items, lang, cs),
            child: Container(
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: color.withValues(alpha: 0.28)),
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Icon(_groupIcon[g] ?? Icons.folder_rounded, color: Colors.white, size: 24),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: Theme.of(context).cardColor,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text('${items.length}',
                            style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    tr(lang, g),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    items.take(3).map((i) => tr(lang, i.title)).join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: 11.5,
                          height: 1.25,
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// A short row of the features people open most, so they are one tap away
  /// without opening a folder. A name that is not in the list is skipped.
  Widget _quick(List<_MoreItem> all, AppLanguage lang, ColorScheme cs) {
    const wanted = [
      'Accounts',
      'Bank alerts (auto)',
      'Ask CalBudget',
      'Import CSV / Excel',
      'Monthly PDF report',
    ];
    final items = [
      for (final t in wanted)
        for (final i in all)
          if (i.title == t) i,
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final router = GoRouter.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text('Quick access',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  )),
        ),
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final item = items[i];
              return ActionChip(
                avatar: Icon(item.icon, size: 18, color: item.color),
                label: Text(tr(lang, item.title)),
                onPressed: () => router.push(item.path),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _openFolder(String group, List<_MoreItem> items, AppLanguage lang, ColorScheme cs) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.8),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    tr(lang, group),
                    style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                _grid(items, lang, cs, beforeOpen: () => Navigator.of(sheetCtx).pop()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _searchResults(List<_MoreItem> all, AppLanguage lang, ColorScheme cs) {
    final hits = all.where((i) {
      final text = '${i.title} ${i.subtitle} ${tr(lang, i.title)} ${tr(lang, i.subtitle)}'.toLowerCase();
      return _query.split(' ').where((w) => w.isNotEmpty).every(text.contains);
    }).toList();
    if (hits.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(tr(lang, 'No feature found'), textAlign: TextAlign.center),
        ),
      ];
    }
    return [_grid(hits, lang, cs)];
  }

  Widget _grid(List<_MoreItem> items, AppLanguage lang, ColorScheme cs, {VoidCallback? beforeOpen}) {
    final router = GoRouter.of(context);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      // Compact 3-column tiles (icon + short title) so the page needs far less
      // scrolling. Tile height follows the text size, so big fonts / small phones
      // never overflow. The subtitle is still used by search and screen readers.
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        mainAxisExtent: math.max(
          100.0,
          68.0 + 34.0 * MediaQuery.textScalerOf(context).scale(1.0),
        ),
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return Semantics(
          button: true,
          label: '${tr(lang, item.title)}. ${tr(lang, item.subtitle)}',
          excludeSemantics: true,
          child: PressableScale(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              beforeOpen?.call();
              router.push(item.path);
            },
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(item.icon, color: item.color, size: 20),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(lang, item.title),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          height: 1.15,
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isClosed = ref.watch(isCurrentMonthClosedProvider).valueOrNull ?? false;
    final lang = ref.watch(languageProvider);

    final sections = [
      _MoreItem(
        title: 'Protection',
        subtitle: 'Sinking funds & buffers',
        icon: Icons.shield_outlined,
        color: Colors.indigo.shade500,
        path: '/more/protection',
      ),
      _MoreItem(
        title: 'Saving Goals',
        subtitle: 'Retirement & education',
        icon: Icons.flag_outlined,
        color: Colors.amber.shade800,
        path: '/more/saving',
      ),
      _MoreItem(
        title: 'Credit Cards',
        subtitle: 'Ledgers & deltas',
        icon: Icons.credit_card_outlined,
        color: Colors.blueGrey.shade600,
        path: '/more/cards',
      ),
      _MoreItem(
        title: 'Net Worth',
        subtitle: 'Assets minus liabilities',
        icon: Icons.account_balance_wallet_outlined,
        color: LayerPalette.income,
        path: '/more/net-worth',
      ),
      _MoreItem(
        title: 'Accounts',
        subtitle: 'Cash & bank tracking',
        icon: Icons.account_balance_outlined,
        color: Colors.teal.shade600,
        path: '/more/accounts',
      ),
      _MoreItem(
        title: 'Recurring',
        subtitle: 'Rent, salary, SIPs & bills',
        icon: Icons.event_repeat_rounded,
        color: Colors.orange.shade700,
        path: '/more/recurring',
      ),
      _MoreItem(
        title: 'Subscriptions',
        subtitle: 'What repeats each month and renews soon',
        icon: Icons.subscriptions_outlined,
        color: Colors.deepPurple.shade400,
        path: '/more/subscriptions',
      ),
      _MoreItem(
        title: 'Import CSV / Excel',
        subtitle: 'Bank statement (.csv or .xlsx) to transactions',
        icon: Icons.upload_file_rounded,
        color: const Color(0xFF0F766E),
        path: '/more/import-csv',
      ),
      _MoreItem(
        title: 'Export & backup',
        subtitle: 'Excel, PDF or CSV of your transactions, and a protected backup file',
        icon: Icons.ios_share_rounded,
        color: Colors.indigo.shade400,
        path: '/more/export-backup',
      ),
      _MoreItem(
        title: 'Bank alerts (auto)',
        subtitle: 'Money alerts from your phone, ready to review',
        icon: Icons.notifications_active_outlined,
        color: Colors.teal.shade600,
        path: '/more/bank-alerts',
      ),
      _MoreItem(
        title: 'Auto-categorise',
        subtitle: 'Rules like "swiggy" → Food',
        icon: Icons.auto_awesome_outlined,
        color: Colors.amber.shade800,
        path: '/more/category-rules',
      ),
      _MoreItem(
        title: 'Debt Payoff Planner',
        subtitle: 'Cards & loans: when you\'ll be debt-free',
        icon: Icons.trending_down_rounded,
        color: Colors.red.shade400,
        path: '/more/debt-planner',
      ),
      _MoreItem(
        title: 'Financial calendar',
        subtitle: 'Card bills, bills and EMIs on a calendar',
        icon: Icons.calendar_month_rounded,
        color: Colors.indigo.shade400,
        path: '/more/financial-calendar',
      ),
      _MoreItem(
        title: 'Cash-flow forecast',
        subtitle: 'See low-balance days before they happen',
        icon: Icons.show_chart_rounded,
        color: Colors.teal.shade600,
        path: '/more/cash-flow-forecast',
      ),
      _MoreItem(
        title: 'App guide',
        subtitle: 'A one-minute tour of how CalBudget works',
        icon: Icons.menu_book_rounded,
        color: Colors.teal.shade500,
        path: '/guide',
      ),
      _MoreItem(
        title: 'Ask CalBudget',
        subtitle: 'Ask questions about your own numbers',
        icon: Icons.auto_awesome_rounded,
        color: Colors.indigo.shade400,
        path: '/more/ask',
      ),
      _MoreItem(
        title: 'Explain this month',
        subtitle: 'Plain-words insights from your own numbers',
        icon: Icons.insights_rounded,
        color: const Color(0xFF0F766E),
        path: '/more/explain-month',
      ),
      _MoreItem(
        title: 'Monthly PDF report',
        subtitle: 'Create and share a report for any month',
        icon: Icons.picture_as_pdf_rounded,
        color: Colors.red.shade400,
        path: '/more/pdf-report',
      ),
      _MoreItem(
        title: 'Borrow & Lending',
        subtitle: 'Loans, receivables & money owed',
        icon: Icons.handshake_outlined,
        color: Colors.deepOrange.shade400,
        path: '/more/borrow-lending',
      ),
      _MoreItem(
        title: 'Planning',
        subtitle: 'Reserves & annual plan',
        icon: Icons.assignment_outlined,
        color: Colors.deepPurple.shade500,
        path: '/more/planning',
      ),
      _MoreItem(
        title: 'Reminders',
        subtitle: 'Phone alerts for bills & dues',
        icon: Icons.alarm_rounded,
        color: Colors.pink.shade400,
        path: '/more/reminders',
      ),
      _MoreItem(
        title: 'Notifications',
        subtitle: 'Alerts & overspends',
        icon: Icons.notifications_none_outlined,
        color: Colors.redAccent.shade400,
        path: '/notifications',
      ),
      _MoreItem(
        title: 'Settings',
        subtitle: 'Profile, theme, backup',
        icon: Icons.settings_outlined,
        color: cs.primary,
        path: '/settings',
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(tr(lang, 'More Hub'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: AppReveal.stagger([
          // Month Close Rollover Section
          PressableScale(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _showMonthCloseDialog(isClosed),
            child: Card(
              color: isClosed
                  ? cs.surfaceContainerLowest
                  : cs.primaryContainer.withValues(alpha: 0.25),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: isClosed ? cs.outlineVariant : cs.primary,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        isClosed ? Icons.lock_outline_rounded : Icons.lock_open_rounded,
                        color: cs.onPrimary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr(lang, isClosed ? 'Month is Closed' : 'Close Active Month'),
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: isClosed ? null : cs.primary,
                                ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            tr(
                                lang,
                                isClosed
                                    ? 'This month is locked and read-only.'
                                    : 'Perform rollover & calculate opening balance.'),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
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
          const SizedBox(height: 16),

          // Search box: filters every feature by name or description.
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: tr(lang, 'Search features'),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                    ),
              filled: true,
              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (_query.isNotEmpty)
            ..._searchResults(sections, lang, cs)
          else ...[
            _quick(sections, lang, cs),
            const SizedBox(height: 16),
            _folders(sections, lang, cs),
          ],
          const SizedBox(height: 80),
        ], stepMs: 45),
      ),
    );
  }

  Future<void> _showMonthCloseDialog(bool isClosed) async {
    // Tier 2 #12: only the household owner closes / reopens months.
    final role = ref.read(householdRoleProvider);
    if (!role.isOwner) {
      await showDialog<void>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text(isClosed ? 'Re-open month' : 'Close month'),
          content: Text(
            'Only the household owner can ${isClosed ? 're-open' : 'close'} a month. '
            'You are a ${role.label.toLowerCase()} of this household.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('OK'))],
        ),
      );
      return;
    }
    if (isClosed) {
      final confirm = await AppFeedback.showConfirmDialog(
        context,
        title: 'Re-open Month?',
        message: 'This month has already been finalized and rolled over. Re-opening will allow adjusting entries and recalculating balances.',
        confirmLabel: 'Re-open Month',
        isDestructive: false,
      );
      if (confirm == true && mounted) {
        await _reopenMonth();
        if (mounted) {
          AppFeedback.showSuccess(context, 'Month re-opened for edits.');
        }
      }
    } else {
      final confirm = await AppFeedback.showConfirmDialog(
        context,
        title: 'Close Month & Rollover?',
        message: 'Closing this month will freeze all actual entries. The remaining balance will roll over as next month\'s opening balance.',
        confirmLabel: 'Confirm & Rollover',
        isDestructive: false,
      );
      if (confirm == true && mounted) {
        final ok = await _closeMonth();
        if (mounted && ok) {
          AppFeedback.showSuccess(context, 'Month closed & rolled over successfully!');
          ref.invalidate(isCurrentMonthClosedProvider);
        }
      }
    }
  }

  /// Compute waterfall from DB entries and write a closed MonthSnapshot.
  /// Also seeds the next month's opening snapshot via RolloverEngine.
  Future<bool> _closeMonth() async {
    if (_isClosing) return false;
    setState(() => _isClosing = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final ym = ref.read(selectedMonthProvider);
      final ymStr = ym.toString();
      final authState = ref.read(authStateProvider).valueOrNull;
      final householdId = authState?.householdId ?? 'local';
      const uuid = Uuid();

      // ── 1. Fetch entries for the month ──────────────────────────────────
      final entries = await db.entryDao.getMonth(ymStr, householdId: householdId);

      int grossIncomePaise = 0;
      int incomeDeductionPaise = 0;
      int adjustmentsPaise = 0;
      int spendingPaise = 0;
      int protectionPaise = 0;
      int savingPaise = 0;

      final categories = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(householdId))).get();
      final categoryMap = {for (var c in categories) c.id: c};

      for (final e in entries) {
        final cat = categoryMap[e.categoryId];
        final isDeduction = cat?.isDeduction ?? false;

        switch (e.kind) {
          case 'income':            grossIncomePaise    += e.amountPaise; break;
          case 'incomeDeduction':   incomeDeductionPaise += e.amountPaise; break;
          case 'adjustment':
            if (isDeduction) {
              adjustmentsPaise -= e.amountPaise;
            } else {
              adjustmentsPaise += e.amountPaise;
            }
            break;
          case 'spending':          spendingPaise       += e.amountPaise; break;
          case 'protection':        protectionPaise     += e.amountPaise; break;
          case 'saving':            savingPaise         += e.amountPaise; break;
        }
      }

      final netIncomePaise = grossIncomePaise - incomeDeductionPaise;

      // ── 2. Fetch existing snapshot & prior snapshot for opening balance ──────
      final existingSnap = await db.snapshotDao.getForMonth(ymStr, householdId: householdId);
      final prevSnap = await db.snapshotDao.getForMonth(ym.addMonths(-1).toString(), householdId: householdId);

      final currentOpeningPaise = (existingSnap != null && existingSnap.openingBalancePaise != 0)
          ? existingSnap.openingBalancePaise
          : (prevSnap?.closingBalancePaise ?? 0);

      final currentLastReservesPaise = (existingSnap != null && existingSnap.lastMonthReservesPaise != 0)
          ? existingSnap.lastMonthReservesPaise
          : (prevSnap?.reservesPaise ?? 0);

      // ── 3. Fetch accounts balance (total available) ──────────────────────
      final accounts = await db.accountDao.watchActiveAccounts(householdId: householdId).first;
      int totalAvailablePaise = 0;
      for (final acc in accounts) {
        totalAvailablePaise += acc.currentBalancePaise;
      }

      // ── 4. Reserve composition from Excel Annexure!E18 ─────────────────
      final cards = await db.cardDao.watchActiveCards(householdId: householdId).first;
      int ccOutstandingPaise = 0;
      for (final card in cards) {
        final txns = await (db.select(db.cardTransactionsTable)..where((t) => t.cardId.equals(card.id))).get();
        final delta = txns.fold<int>(0, (s, t) => s + t.amountPaise);
        ccOutstandingPaise += card.previousOutstandingPaise + delta;
      }

      final receivables = await (db.select(db.receivablesTable)..where((r) => r.householdId.equals(householdId))).get();
      int returnAwaitedPaise = 0;
      for (final rec in receivables) {
        if (rec.status == 'open') {
          returnAwaitedPaise += rec.amountPaise;
        }
      }

      final plannedBills = await (db.select(db.plannedBillsTable)..where((b) => b.householdId.equals(householdId))).get();
      int toBePaidPaise = 0;
      for (final bill in plannedBills) {
        if (!bill.isPaid) {
          toBePaidPaise += bill.amountPaise;
        }
      }

      final activeFunds = await db.fundDao.getAllActive(householdId: householdId);
      int activeFundsTotalPaise = 0;
      for (final f in activeFunds) {
        activeFundsTotalPaise += f.openingReservePaise;
      }

      final reserveLines = await (db.select(db.reserveLinesTable)
            ..where((r) =>
                r.householdId.equals(householdId) &
                r.yearMonth.equals(ymStr)))
          .get();
      final int manualReservesPaise =
          reserveLines.fold<int>(0, (s, r) => s + r.amountPaise);

      final int reservesSetAsidePaise = activeFundsTotalPaise +
          manualReservesPaise +
          ccOutstandingPaise -
          returnAwaitedPaise;

      // ── 5. Compute waterfall & closing balance ───────────────────────────
      final actuals = MonthActuals(
        yearMonth: ym,
        openingBalance: Money(currentOpeningPaise),
        lastMonthReserves: Money(currentLastReservesPaise),
        income: Money(netIncomePaise),
        adjustments: Money(adjustmentsPaise),
        spending: Money(spendingPaise),
        protection: Money(protectionPaise),
        saving: Money(savingPaise),
        reservesSetAside: Money(reservesSetAsidePaise),
        totalAvailable: Money(totalAvailablePaise),
        ccOutstanding: Money(ccOutstandingPaise),
        returnAwaited: Money(returnAwaitedPaise),
        toBePaid: Money(toBePaidPaise),
      );

      final waterfall = WaterfallEngine.compute(actuals);
      final closingBalance = Money(totalAvailablePaise - reservesSetAsidePaise);

      // ── 6. Write closed MonthSnapshot ───────────────────────────────────
      final snapshotId = existingSnap?.id ?? uuid.v4();
      final now = DateTime.now();

      await db.snapshotDao.upsertSnapshot(
        MonthSnapshotsTableCompanion(
          id: Value(snapshotId),
          householdId: Value(householdId),
          yearMonth: Value(ymStr),
          openingBalancePaise: Value(currentOpeningPaise),
          lastMonthReservesPaise: Value(currentLastReservesPaise),
          incomePaise: Value(netIncomePaise),
          adjustmentsPaise: Value(adjustmentsPaise),
          spendingPaise: Value(spendingPaise),
          protectionPaise: Value(protectionPaise),
          savingPaise: Value(savingPaise),
          reservesPaise: Value(reservesSetAsidePaise),
          closingBalancePaise: Value(closingBalance.paise),
          remainingPaise: Value(waterfall.remaining.paise),
          status: const Value('closed'),
          closedAt: Value(now),
        ),
      );

      // ── 7. Seed/Update next month's opening snapshot ─────────────────────
      final nextYm = ym.next;
      final nextYmStr = nextYm.toString();
      final existingNext = await db.snapshotDao.getForMonth(nextYmStr, householdId: householdId);
      final int nextOpeningBalance = closingBalance.paise;
      final int nextLastMonthReserves = reservesSetAsidePaise;

      if (existingNext != null && existingNext.status == 'closed') {
        // DEF-FIN-05: a closed next month is a frozen statement — re-closing this month must not
        // rewrite its opening balance / last-month reserves.
      } else if (existingNext != null) {
        await db.snapshotDao.upsertSnapshot(
          MonthSnapshotsTableCompanion(
            id: Value(existingNext.id),
            householdId: Value(householdId),
            yearMonth: Value(nextYmStr),
            openingBalancePaise: Value(nextOpeningBalance),
            lastMonthReservesPaise: Value(nextLastMonthReserves),
            incomePaise: Value(existingNext.incomePaise),
            adjustmentsPaise: Value(existingNext.adjustmentsPaise),
            spendingPaise: Value(existingNext.spendingPaise),
            protectionPaise: Value(existingNext.protectionPaise),
            savingPaise: Value(existingNext.savingPaise),
            reservesPaise: Value(existingNext.reservesPaise),
            closingBalancePaise: Value(existingNext.closingBalancePaise),
            remainingPaise: Value(existingNext.remainingPaise),
            status: Value(existingNext.status),
          ),
        );
      } else {
        await db.snapshotDao.upsertSnapshot(
          MonthSnapshotsTableCompanion(
            id: Value(uuid.v4()),
            householdId: Value(householdId),
            yearMonth: Value(nextYmStr),
            openingBalancePaise: Value(nextOpeningBalance),
            lastMonthReservesPaise: Value(nextLastMonthReserves),
            incomePaise: const Value(0),
            adjustmentsPaise: const Value(0),
            spendingPaise: const Value(0),
            protectionPaise: const Value(0),
            savingPaise: const Value(0),
            reservesPaise: const Value(0),
            closingBalancePaise: Value(nextOpeningBalance),
            remainingPaise: Value(nextOpeningBalance),
            status: const Value('open'),
          ),
        );
      }

      ref.invalidate(isCurrentMonthClosedProvider);
      ref.invalidate(dashboardProvider((ym, householdId)));
      ref.invalidate(dashboardProvider((nextYm, householdId)));

      // Notify backend asynchronously (fire-and-forget)
      ref.read(syncServiceProvider).notifyMonthClosed(
        ymStr,
        openingBalance: currentOpeningPaise,
        lastMonthReserves: currentLastReservesPaise,
        income: netIncomePaise,
        adjustments: adjustmentsPaise,
        spending: spendingPaise,
        protection: protectionPaise,
        saving: savingPaise,
        reserves: reservesSetAsidePaise,
        totalAvailable: totalAvailablePaise,
      );

      return true;
    } catch (e) {
      if (mounted) {
        AppFeedback.showError(context, 'Failed to close month', error: e);
      }
      return false;
    } finally {
      if (mounted) setState(() => _isClosing = false);
    }
  }

  /// Re-open a closed month snapshot.
  Future<void> _reopenMonth() async {
    final db = ref.read(appDatabaseProvider);
    final ym = ref.read(selectedMonthProvider);
    final auth = ref.read(authStateProvider).valueOrNull;
    final householdId = auth?.householdId ?? 'local';
    final snap = await db.snapshotDao.getForMonth(ym.toString(), householdId: householdId);
    if (snap == null) return;
    await db.snapshotDao.upsertSnapshot(
      MonthSnapshotsTableCompanion(
        id: Value(snap.id),
        householdId: Value(snap.householdId),
        yearMonth: Value(snap.yearMonth),
        openingBalancePaise: Value(snap.openingBalancePaise),
        lastMonthReservesPaise: Value(snap.lastMonthReservesPaise),
        incomePaise: Value(snap.incomePaise),
        adjustmentsPaise: Value(snap.adjustmentsPaise),
        spendingPaise: Value(snap.spendingPaise),
        protectionPaise: Value(snap.protectionPaise),
        savingPaise: Value(snap.savingPaise),
        reservesPaise: Value(snap.reservesPaise),
        closingBalancePaise: Value(snap.closingBalancePaise),
        remainingPaise: Value(snap.remainingPaise),
        status: const Value('open'),
        closedAt: const Value(null),
      ),
    );
    ref.invalidate(isCurrentMonthClosedProvider);
    ref.invalidate(dashboardProvider((ym, householdId)));
    ref.invalidate(dashboardProvider((ym.next, householdId)));

    // Notify backend asynchronously (fire-and-forget)
    ref.read(syncServiceProvider).notifyMonthReopened(ym.toString());
  }
}

class _MoreItem {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String path;

  const _MoreItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.path,
  });
}
