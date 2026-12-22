import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../../../data/local/database.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../domain/engine/budget.dart';
import '../../../domain/engine/waterfall.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/month_switcher.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../shared/widgets/skeleton_loader.dart';
import '../../auth/providers/auth_providers.dart';
import '../providers/dashboard_providers.dart';
import '../../recurring/presentation/recurring_due_card.dart';
import '../../../core/theme/app_reveal.dart';
import '../../../core/utils/month.dart';
import '../../insights/insights_data.dart';
import '../../insights/insights_engine.dart';
import '../../insights/insights_models.dart';
import '../../insights/number_guard.dart';

/// Annual Targets overview — displayed on dashboard as a quick summary.
final _dashAnnualTargetsProvider = StreamProvider.autoDispose
    .family<List<AnnualTargetsTableData>, String>((ref, householdId) {
  final db = ref.watch(appDatabaseProvider);
  return (db.select(db.annualTargetsTable)
        ..where((t) => t.householdId.equals(householdId)))
      .watch();
});

/// S3 — Dashboard (doc 09 S3).
/// The money's monthly journey at a glance:
/// Remaining hero → Waterfall strip → Accounts panel → Layer budgets snapshot.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ym = ref.watch(selectedMonthProvider);
    final authState = ref.watch(authStateProvider).valueOrNull;
    final householdId = authState?.householdId ?? 'local';
    final dashAsync = ref.watch(dashboardProvider((ym, householdId)));
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: const MonthSwitcher(),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            onPressed: () => context.push('/notifications'),
            tooltip: 'Notifications',
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
            tooltip: 'Settings',
          ),
        ],
      ),
      body: dashAsync.when(
        loading: () => const SingleChildScrollView(child: _DashboardSkeleton()),
        error: (e, _) => Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
              const SizedBox(height: 16),
              Text('Failed to load dashboard', style: TextStyle(color: cs.error)),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => ref.invalidate(dashboardProvider((ym, householdId))),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
        data: (vm) {
          final isShortLandscape = MediaQuery.sizeOf(context).height < 520;
          final scrollItems = AppReveal.stagger([
            if (isShortLandscape) ...[
              _HeroRemaining(waterfall: vm.waterfall),
              const SizedBox(height: 10),
            ],
            if (vm.snapshot?.isClosed == true &&
                vm.snapshot!.reconciliationDifference.paise != 0) ...[
              _ReconciliationInsightBanner(
                difference: vm.snapshot!.reconciliationDifference,
              ),
              const SizedBox(height: 12),
            ],
            _InsightsPreviewCard(waterfall: vm.waterfall, ym: ym),
            const SizedBox(height: 12),
            const RecurringDueCard(showManageLink: true),
            const SizedBox(height: 16),
            _WaterfallCard(result: vm.waterfall),
            const SizedBox(height: 16),
            _AccountsPanel(
              totalAvailable: vm.totalAvailable,
              ccOutstanding: vm.ccOutstanding,
              returnAwaited: vm.returnAwaited,
              toBePaid: vm.toBePaid,
            ),
            const SizedBox(height: 16),
            _AnnualTargetsCard(householdId: householdId),
            const SizedBox(height: 16),
            if (vm.layerBudgets.isNotEmpty)
              _LayerBudgetsSection(budgets: vm.layerBudgets),
            const SizedBox(height: 84), // FAB clearance
          ]);

          return Column(
            children: [
              // Pinned hero balance card in portrait — stays fixed while cards below scroll.
              // On compact landscape phones (<520dp tall), let it scroll so the list retains space.
              if (!isShortLandscape) ...[
                _HeroRemaining(waterfall: vm.waterfall),
                const SizedBox(height: 10),
              ],
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(dashboardProvider((ym, householdId)));
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: scrollItems,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ─── Hero: Remaining balance ──────────────────────────────────────────────────

class _HeroRemaining extends StatelessWidget {
  final WaterfallResult waterfall;
  const _HeroRemaining({required this.waterfall});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: PressableScale(
        borderRadius: BorderRadius.circular(24),
        child: Container(
          // Glass hero: a teal-to-indigo backdrop with a frosted panel on top.
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0F766E), Color(0xFF0B3B4A), Color(0xFF4F46E5)],
              stops: [0.0, 0.55, 1.0],
            ),
            borderRadius: BorderRadius.circular(28),
          ),
          padding: const EdgeInsets.all(12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
          decoration: BoxDecoration(
            color: const Color(0x570A1432),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x59FFFFFF)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(
                          color: Color(0x33FFFFFF),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_outlined,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'REMAINING BUDGET',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: Colors.white70,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: MoneyText(
                    waterfall.remaining,
                    countUp: true,
                    style: TextStyle(
                      color: waterfall.remaining.isNegative ? const Color(0xFFFFC9C0) : Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 32,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(height: 1, color: Colors.white.withValues(alpha: 0.15)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _HeroSubMetric(
                      label: 'Income',
                      amount: waterfall.income,
                      color: const Color(0xFFA8F5CB),
                    ),
                  ),
                  Container(height: 28, width: 1, color: Colors.white.withValues(alpha: 0.2)),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: _HeroSubMetric(
                        label: 'Spending',
                        amount: waterfall.spending,
                        color: const Color(0xFFFFC9C0),
                      ),
                    ),
                  ),
                  Container(height: 28, width: 1, color: Colors.white.withValues(alpha: 0.2)),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _HeroSubMetric(
                        label: 'Saved',
                        amount: waterfall.saving,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroSubMetric extends StatelessWidget {
  final String label;
  final Money amount;
  final Color color;

  const _HeroSubMetric({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          width: double.infinity,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: MoneyText(
              amount,
              countUp: true,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Waterfall Strip ──────────────────────────────────────────────────────────

class _WaterfallCard extends StatelessWidget {
  final WaterfallResult result;
  const _WaterfallCard({required this.result});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cs.outlineVariant),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDDF3F0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.show_chart_rounded,
                    size: 20,
                    color: Color(0xFF0F766E),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Money Flow Waterfall',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                ),
                const Spacer(),
                // Global info button for the waterfall
                Tooltip(
                  message: 'How is this calculated?',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _showWaterfallOverviewInfo(context, result),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Waterfall steps
            ...result.steps.asMap().entries.map(
              (entry) {
                final index = entry.key;
                final step = entry.value;
                final isLast = index == result.steps.length - 1;

                return TweenAnimationBuilder<double>(
                  duration: Duration(milliseconds: 180 + (index * 35)),
                  curve: Curves.easeOutCubic,
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  builder: (context, value, child) {
                    return Transform.translate(
                      offset: Offset(0, 8 * (1 - value)),
                      child: Opacity(opacity: value, child: child),
                    );
                  },
                  child: Column(
                    children: [
                      _WaterfallRow(step: step, result: result),
                      if (!isLast)
                        Divider(
                          height: 12,
                          thickness: 0.6,
                          color: cs.outlineVariant.withValues(alpha: 0.2),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static void _showWaterfallOverviewInfo(BuildContext context, WaterfallResult r) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.55,
        maxChildSize: 0.9,
        minChildSize: 0.35,
        expand: false,
        builder: (_, ctrl) => _WaterfallInfoSheet(result: r, scrollController: ctrl),
      ),
    );
  }
}

class _WaterfallRow extends ConsumerWidget {
  final WaterfallStep step;
  final WaterfallResult result;
  const _WaterfallRow({required this.step, required this.result});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;

    final Color badgeBg;
    final Color iconColor;
    final IconData iconData;
    final Color textColor;

    if (step.isFinal) {
      badgeBg = const Color(0xFFE0F2F1);
      iconColor = const Color(0xFF00897B);
      iconData = Icons.add_rounded;
      textColor = const Color(0xFF00796B);
    } else if (step.isAddition) {
      badgeBg = const Color(0xFFE0F2F1);
      iconColor = const Color(0xFF00897B);
      iconData = Icons.add_rounded;
      textColor = const Color(0xFF00796B);
    } else {
      badgeBg = const Color(0xFFECEFF1);
      iconColor = const Color(0xFF78909C);
      iconData = Icons.remove_rounded;
      textColor = cs.onSurface;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: badgeBg,
                shape: BoxShape.circle,
              ),
              child: Icon(
                iconData,
                size: 16,
                color: iconColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      step.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: step.isFinal ? FontWeight.w700 : FontWeight.w500,
                            fontSize: 15,
                          ),
                    ),
                  ),
                  // ⓘ Info button for each step
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _showStepInfo(context, step, result),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                  if (step.label == 'Opening')
                    IconButton(
                      icon: Icon(Icons.edit_outlined, size: 16, color: cs.primary),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: 'Edit Opening Balance',
                      onPressed: () {
                        _showEditOpeningBalance(context, ref, step.amount);
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.48),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: MoneyText(
                  step.amount,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: textColor,
                        fontWeight: step.isFinal ? FontWeight.w800 : FontWeight.w600,
                        fontSize: 15,
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showStepInfo(BuildContext context, WaterfallStep step, WaterfallResult r) {
    final info = _waterfallStepInfo(step.label, r);
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: info['color'] as Color,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(info['icon'] as IconData, size: 22, color: Colors.white),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(step.label,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      Text(info['subtitle'] as String,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: MoneyText(step.amount,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 18)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Formula',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  Text(info['formula'] as String,
                      style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(info['description'] as String,
                style: TextStyle(
                    fontSize: 14,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85))),
          ],
        ),
      ),
    );
  }
}

/// Returns display metadata for each waterfall step.
Map<String, dynamic> _waterfallStepInfo(String label, WaterfallResult r) {
  switch (label) {
    case 'Opening':
      return {
        'subtitle': 'Starting balance this month',
        'formula': 'Opening Balance + Last Month Reserves',
        'description':
            'This is the cumulative starting point: your account opening balance for the month, plus any reserves carried forward from last month.',
        'icon': Icons.account_balance_wallet_outlined,
        'color': const Color(0xFF5C6BC0),
      };
    case 'Income':
      return {
        'subtitle': 'Net earnings this month',
        'formula': 'Gross Income − Income Deductions',
        'description':
            'All income entries (salary, freelance, dividends, etc.) minus any income deductions (TDS, PF, insurance premiums deducted at source). Only "income" and "incomeDeduction" kind entries count here.',
        'icon': Icons.trending_up_rounded,
        'color': const Color(0xFF00897B),
      };
    case 'Adjustments':
      return {
        'subtitle': 'Signed corrections & one-offs',
        'formula': 'Σ Adjustment entries (signed)',
        'description':
            'One-time corrections that don\'t fit standard buckets — refunds, cash-backs, corrections, or manual overrides. Positive adjustments add to your budget, negative ones reduce it.',
        'icon': Icons.tune_rounded,
        'color': const Color(0xFFF59E0B),
      };
    case 'Spending':
      return {
        'subtitle': 'Day-to-day expenses',
        'formula': 'Σ all "spending" entries',
        'description':
            'All regular expenditure: groceries, utilities, transport, dining, entertainment, etc. These reduce your available balance dollar-for-dollar.',
        'icon': Icons.shopping_cart_outlined,
        'color': const Color(0xFFEF4444),
      };
    case 'Protection':
      return {
        'subtitle': 'Insurance & buffers',
        'formula': 'Σ all "protection" entries',
        'description':
            'Premiums, emergency fund contributions, and financial safety net payments. These are intentional outflows that protect your future financial stability.',
        'icon': Icons.shield_outlined,
        'color': const Color(0xFF3B82F6),
      };
    case 'Saving':
      return {
        'subtitle': 'Goals & investments',
        'formula': 'Σ all "saving" entries',
        'description':
            'Contributions to savings goals, mutual funds, SIPs, or long-term wealth accumulation. This money is set aside — not spent but not freely available either.',
        'icon': Icons.savings_outlined,
        'color': const Color(0xFF8B5CF6),
      };
    case 'Reserves':
      return {
        'subtitle': 'Sinking funds, manual reserves & CC buffer',
        'formula': 'Sinking Funds + Manual Reserves + CC Outstanding − Return Awaited',
        'description':
            'Reserves set aside in Sinking Funds and Planning → Reserves plus credit card outstanding balance, minus money others owe you. This protects you from future cash-flow gaps.',
        'icon': Icons.account_balance_outlined,
        'color': const Color(0xFF78909C),
      };
    case 'Remaining':
      return {
        'subtitle': 'What\'s left after all allocations',
        'formula': 'Opening + Income + Adj − Spending − Protection − Saving − Reserves',
        'description':
            'Your final discretionary budget remaining for the month. A positive number means you\'re on track. A negative number means you\'ve over-allocated — review your spending or adjust reserves.',
        'icon': Icons.check_circle_outline_rounded,
        'color': const Color(0xFF00897B),
      };
    default:
      return {
        'subtitle': '',
        'formula': label,
        'description': 'This step represents the $label allocation in your budget waterfall.',
        'icon': Icons.info_outline_rounded,
        'color': const Color(0xFF78909C),
      };
  }
}

/// Full waterfall overview info sheet.
class _WaterfallInfoSheet extends StatelessWidget {
  final WaterfallResult result;
  final ScrollController scrollController;
  const _WaterfallInfoSheet({required this.result, required this.scrollController});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      children: [
        Center(
          child: Container(
            width: 44,
            height: 5,
            decoration: BoxDecoration(
              color: cs.outlineVariant.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('How the Waterfall Works',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(
          'Your money flows through 7 sequential steps each month.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
        ),
        const SizedBox(height: 20),
        ...result.steps.map((step) {
          final info = _waterfallStepInfo(step.label, result);
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: (info['color'] as Color).withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: (info['color'] as Color).withValues(alpha: 0.2)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: info['color'] as Color,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(info['icon'] as IconData,
                      size: 18, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(step.label,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 14)),
                          MoneyText(step.amount,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: info['color'] as Color)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(info['description'] as String,
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.7),
                              height: 1.4)),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}


// ─── Accounts Panel ───────────────────────────────────────────────────────────

class _AccountsPanel extends StatelessWidget {
  final Money totalAvailable;
  final Money ccOutstanding;
  final Money returnAwaited;
  final Money toBePaid;

  const _AccountsPanel({
    required this.totalAvailable,
    required this.ccOutstanding,
    required this.returnAwaited,
    required this.toBePaid,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDDF3F0),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.account_balance_outlined,
                        size: 20,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Accounts & Balances',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                          ),
                    ),
                  ],
                ),
                PressableScale(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => context.push('/more/accounts'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      'View All',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: const Color(0xFF0F766E),
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _AccountRow('Total Available', totalAvailable, icon: Icons.account_balance_rounded),
            Divider(height: 12, thickness: 0.6, color: cs.outlineVariant.withValues(alpha: 0.2)),
            _AccountRow('CC Outstanding', ccOutstanding, icon: Icons.credit_card_rounded, isLiability: true),
            Divider(height: 12, thickness: 0.6, color: cs.outlineVariant.withValues(alpha: 0.2)),
            _AccountRow('Return Awaited', returnAwaited, icon: Icons.access_time_rounded),
            Divider(height: 12, thickness: 0.6, color: cs.outlineVariant.withValues(alpha: 0.2)),
            _AccountRow('To Be Paid', toBePaid, icon: Icons.alarm_rounded, isLiability: true),
          ],
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  final String label;
  final Money amount;
  final IconData icon;
  final bool isLiability;

  const _AccountRow(this.label, this.amount,
      {required this.icon, this.isLiability = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final amountColor = isLiability ? const Color(0xFFFF6B6B) : cs.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon,
              size: 20,
              color: isLiability ? const Color(0xFFFF6B6B) : const Color(0xFF546E7A)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    fontSize: 15,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          FittedAmount(
            maxWidth: 160,
            child: MoneyText(
              amount,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: amountColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Layer Budgets ────────────────────────────────────────────────────────────

class _LayerBudgetsSection extends StatelessWidget {
  final List<LayerBudget> budgets;
  const _LayerBudgetsSection({required this.budgets});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // All three layers always show. A layer without a budget shows what has
    // been spent so far and says that no budget is set, instead of vanishing.
    final anyBudget = budgets.any((b) => b.budget.paise > 0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.pie_chart_outline_rounded, size: 18, color: cs.secondary),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Budget Snapshot',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final layer in budgets) _LayerBudgetRow(layer: layer),
              if (!anyBudget)
                Text(
                  'Set budgets in the Budget tab to track each layer here.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LayerBudgetRow extends StatelessWidget {
  final LayerBudget layer;
  const _LayerBudgetRow({required this.layer});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (layer.budget.paise <= 0) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(layer.name,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  Text('No budget set',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            Text(MoneyFormatter.formatCompact(layer.actual),
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }
    final over = layer.isOverBudget;
    final color = over ? cs.error : cs.primary;
    final pct = layer.pctUsed;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(layer.name,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ),
              Text('${(pct * 100).round()}%',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w700,
                      )),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct.clamp(0.0, 1.0),
              minHeight: 8,
              color: color,
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            over
                ? '${MoneyFormatter.formatCompact(layer.actual)} spent, '
                    '${MoneyFormatter.formatCompact(layer.difference)} over '
                    '${MoneyFormatter.formatCompact(layer.budget)} budget'
                : '${MoneyFormatter.formatCompact(layer.actual)} of '
                    '${MoneyFormatter.formatCompact(layer.budget)}',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ─── Loading skeleton ─────────────────────────────────────────────────────────

class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Column(
        children: [
          SkeletonLoader(height: 100, width: double.infinity, borderRadius: 20),
          SizedBox(height: 16),
          SkeletonLoader(height: 220, width: double.infinity, borderRadius: 20),
          SizedBox(height: 16),
          SkeletonLoader(height: 180, width: double.infinity, borderRadius: 20),
        ],
      ),
    );
  }
}

Future<void> _showEditOpeningBalance(BuildContext context, WidgetRef ref, Money currentBalance) async {
  final ym = ref.read(selectedMonthProvider);
  final ctrl = TextEditingController(
    text: currentBalance.paise != 0 ? (currentBalance.paise / 100).toStringAsFixed(2) : '',
  );

  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Edit Opening Balance ($ym)'),
      content: TextField(
        controller: ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [AppInputFormatters.positiveDecimal()],
        decoration: const InputDecoration(
          labelText: 'Amount (₹)',
          hintText: '0.00',
          prefixText: '₹ ',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            final text = ctrl.text.trim();
            final val = double.tryParse(text) ?? 0;
            if (text.isNotEmpty && val < 0) {
              AppFeedback.showWarning(ctx, 'Please enter a valid amount.');
              return;
            }
            final paise = (val * 100).round();
            
            final db = ref.read(appDatabaseProvider);
            final auth = ref.read(authStateProvider).valueOrNull;
            final householdId = auth?.householdId ?? 'local';
            final existing = await db.snapshotDao.getForMonth(ym.toString(), householdId: householdId);
            
            if (existing != null) {
              await db.snapshotDao.upsertSnapshot(
                MonthSnapshotsTableCompanion(
                  id: drift.Value(existing.id),
                  householdId: drift.Value(householdId),
                  yearMonth: drift.Value(existing.yearMonth),
                  status: drift.Value(existing.status),
                  openingBalancePaise: drift.Value(paise),
                  lastMonthReservesPaise: drift.Value(existing.lastMonthReservesPaise),
                  closingBalancePaise: drift.Value(existing.closingBalancePaise),
                  reservesPaise: drift.Value(existing.reservesPaise),
                ),
              );
            } else {
              await db.snapshotDao.upsertSnapshot(
                MonthSnapshotsTableCompanion.insert(
                  id: const Uuid().v4(),
                  householdId: householdId,
                  yearMonth: ym.toString(),
                  status: const drift.Value('open'),
                  openingBalancePaise: drift.Value(paise),
                  lastMonthReservesPaise: const drift.Value(0),
                ),
              );
            }

            // Sync account balance for this household
            final accounts = await db.accountDao.watchActiveAccounts(householdId: householdId).first;
            if (accounts.isNotEmpty) {
              final mainAccount = accounts.first;
              await db.accountDao.upsertAccount(
                AccountsTableCompanion(
                  id: drift.Value(mainAccount.id),
                  householdId: drift.Value(householdId),
                  name: drift.Value(mainAccount.name),
                  type: drift.Value(mainAccount.type),
                  currentBalancePaise: drift.Value(paise),
                ),
              );
            }
            
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              AppFeedback.showSuccess(context, 'Opening balance updated.');
            }
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
// ─── Reconciliation Banner ──────────────────────────────────────────────────────

class _ReconciliationInsightBanner extends StatelessWidget {
  final Money difference;
  const _ReconciliationInsightBanner({required this.difference});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.errorContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.error.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: cs.error, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reconciliation Difference',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: cs.onErrorContainer,
                        ),
                  ),
                  Text(
                    'Plan vs. actual balance: ${MoneyFormatter.formatSigned(difference)} difference — check for missing entries.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Annual Targets Dashboard Card ───────────────────────────────────────────

class _AnnualTargetsCard extends ConsumerWidget {
  final String householdId;
  const _AnnualTargetsCard({required this.householdId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targetsAsync = ref.watch(_dashAnnualTargetsProvider(householdId));
    final cs = Theme.of(context).colorScheme;

    return targetsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (targets) {
        if (targets.isEmpty) return const SizedBox.shrink();

        final incomeTargets = targets.where((t) => t.type == 'income').toList();
        final expenseTargets = targets.where((t) => t.type == 'expense').toList();
        final totalIncomePaise = incomeTargets.fold<int>(0, (s, t) => s + t.targetPaise);
        final totalExpensePaise = expenseTargets.fold<int>(0, (s, t) => s + t.targetPaise);
        final netSavingsPaise = totalIncomePaise - totalExpensePaise;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: PressableScale(
            borderRadius: BorderRadius.circular(20),
            onTap: () => context.push('/more/planning'),
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.flag_rounded, color: Color(0xFF8B5CF6), size: 16),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ANNUAL TARGETS',
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                              ),
                            ),
                            Text(
                              '${targets.length} target${targets.length == 1 ? '' : 's'} set',
                              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, size: 20),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _AnnualTargetStat(
                        label: 'Income Target',
                        amount: Money(totalIncomePaise),
                        color: const Color(0xFF00A887),
                      ),
                      const SizedBox(width: 8),
                      _AnnualTargetStat(
                        label: 'Expense Budget',
                        amount: Money(totalExpensePaise),
                        color: cs.error,
                      ),
                      const SizedBox(width: 8),
                      _AnnualTargetStat(
                        label: 'Net Savings',
                        amount: Money(netSavingsPaise),
                        color: netSavingsPaise >= 0 ? const Color(0xFF8B5CF6) : cs.error,
                      ),
                    ],
                  ),
                  if (targets.length <= 4) ...[ 
                    const SizedBox(height: 12),
                    ...targets.map((t) {
                      final isIncome = t.type == 'income';
                      final targetColor = isIncome ? const Color(0xFF00A887) : const Color(0xFFEF4444);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.title,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FittedAmount(
                              maxWidth: 140,
                              child: MoneyText(
                                Money(t.targetPaise),
                                style: TextStyle(
                                  color: targetColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AnnualTargetStat extends StatelessWidget {
  final String label;
  final Money amount;
  final Color color;

  const _AnnualTargetStat({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: MoneyText(
                  amount,
                  style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- Smart insights preview on Home ------------------------------------------

/// A short preview of the plain-words insights, right under the Remaining
/// card. It only reads figures already on this screen (and the cash-flow
/// outlook, if it has loaded) and opens the full insights screen when tapped.
class _InsightsPreviewCard extends ConsumerWidget {
  const _InsightsPreviewCard({required this.waterfall, required this.ym});

  final WaterfallResult waterfall;
  final YearMonth ym;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final w = waterfall;
    final figures = MonthFigures(
      label: ym.toDisplayString(),
      openingPaise: w.opening.paise,
      incomePaise: w.income.paise,
      adjustmentsPaise: w.adjustments.paise,
      spendingPaise: w.spending.paise,
      protectionPaise: w.protection.paise,
      savingPaise: w.saving.paise,
      reservesPaise: w.reserves.paise,
      remainingPaise: w.remaining.paise,
    );

    bool verified(InsightLine l) => NumberGuard.isSafe(
          l.text,
          allowedPaise: l.paise.toSet(),
          allowedPercents: l.percents.toSet(),
          allowedRatesBps: l.ratesBps.toSet(),
        );

    final lines = <InsightLine>[];
    final headline = InsightsEngine.explainRemaining(figures).lines;
    if (headline.isNotEmpty && verified(headline.first)) {
      lines.add(headline.first);
    }
    final cash = ref.watch(cashFlowInsightProvider).valueOrNull;
    if (cash != null &&
        cash.lines.isNotEmpty &&
        cash.lines.first.tone == InsightTone.watch &&
        verified(cash.lines.first)) {
      lines.add(cash.lines.first);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/more/explain-month'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 17, color: cs.primary),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Smart insights',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      'See why',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.primary),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: cs.primary),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (lines.isNotEmpty) ...[
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(
                                lines.first.tone == InsightTone.watch
                                    ? Icons.error_outline_rounded
                                    : lines.first.tone == InsightTone.good
                                        ? Icons.check_circle_outline_rounded
                                        : Icons.info_outline_rounded,
                                size: 14,
                                color: lines.first.tone == InsightTone.watch
                                    ? const Color(0xFFF2A93B)
                                    : lines.first.tone == InsightTone.good
                                        ? const Color(0xFF1E8E5A)
                                        : cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                lines.first.text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, height: 1.25),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    OutlinedButton.icon(
                      onPressed: () => context.push('/more/ask'),
                      icon: const Icon(Icons.chat_bubble_outline_rounded, size: 14),
                      label: const Text(
                        'Ask CalBudget',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
