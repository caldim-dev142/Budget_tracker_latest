import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../shared/widgets/month_switcher.dart';
import '../../../shared/widgets/skeleton_loader.dart';

import '../../../shared/widgets/money_text.dart';
import '../../auth/providers/auth_providers.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../../core/theme/app_reveal.dart';

/// S14 — Reports & Charts (doc 09 S14, doc 13).
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ym = ref.watch(selectedMonthProvider);
    final authState = ref.watch(authStateProvider).valueOrNull;
    final householdId = authState?.householdId ?? 'local';
    final vmAsync = ref.watch(dashboardProvider((ym, householdId)));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reports & Analytics'),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 12),
            child: MonthSwitcher(),
          ),
        ],
      ),
      body: Builder(
        builder: (context) {
          final isShortLandscape = MediaQuery.sizeOf(context).height < 520;
          final summaryBanner = vmAsync.when(
            loading: () => const SkeletonLoader(
              width: double.infinity,
              height: 108,
              borderRadius: 24,
            ),
            error: (_, __) => const SizedBox.shrink(),
            data: (vm) => Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F766E), Color(0xFF14B8A6)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0F766E).withValues(alpha: 0.25),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MONTHLY SUMMARY OVERVIEW',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Total Inflow',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: MoneyText(
                                  vm.waterfall.income,
                                  style: const TextStyle(color: Color(0xFF00E676), fontWeight: FontWeight.w800, fontSize: 18),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Total Spending',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: MoneyText(
                                  vm.waterfall.spending,
                                  style: const TextStyle(color: Color(0xFFFF8A80), fontWeight: FontWeight.w800, fontSize: 18),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Net Remaining',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: MoneyText(
                                  vm.waterfall.remaining,
                                  style: TextStyle(
                                    color: vm.waterfall.remaining.isNegative ? const Color(0xFFFF8A80) : Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 18,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );

          const cards = [
            _ReportCard(
              title: 'Custom Date Range',
              subtitle: 'Totals and categories for any period you choose',
              icon: Icons.date_range_rounded,
              reportId: 'range',
            ),
            _ReportCard(
              title: 'Monthly Trends',
              subtitle: 'Income & spending trends over time',
              icon: Icons.show_chart_rounded,
              reportId: 'trends',
            ),
            _ReportCard(
              title: 'Category Breakdown',
              subtitle: 'Where the money goes by category',
              icon: Icons.donut_large_rounded,
              reportId: 'breakdown',
            ),
            _ReportCard(
              title: 'Cashflow Distribution',
              subtitle: 'Plan vs Actual allocation layer analysis',
              icon: Icons.balance_rounded,
              reportId: 'needs_wants',
            ),
            _ReportCard(
              title: 'Cash Flow',
              subtitle: 'Total inward vs outward cash flow',
              icon: Icons.swap_vert_rounded,
              reportId: 'cash_flow',
            ),
            _ReportCard(
              title: 'Goal Progress',
              subtitle: 'Sinking funds & saving goals trajectory',
              icon: Icons.flag_rounded,
              reportId: 'goal_progress',
            ),
            _ReportCard(
              title: 'Yearly Summary',
              subtitle: 'Annual roll-up of all financial months',
              icon: Icons.calendar_month_rounded,
              reportId: 'yearly',
            ),
          ];

          return Column(
            children: [
              // Pinned Month Summary Overview Banner in portrait; scrolls cleanly in compact landscape.
              if (!isShortLandscape)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: summaryBanner,
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
                  children: AppReveal.stagger([
                    if (isShortLandscape) ...[
                      const SizedBox(height: 8),
                      summaryBanner,
                      const SizedBox(height: 12),
                    ],
                    ...cards,
                  ]),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final String reportId;
  const _ReportCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.reportId,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PressableScale(
        borderRadius: BorderRadius.circular(22),
        onTap: () => context.push('/reports/$reportId'),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: Color(0xFFDDF3F0),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: const Color(0xFF0F766E), size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
            ],
          ),
        ),
      ),
    );
  }
}
