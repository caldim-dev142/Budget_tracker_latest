import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_feedback.dart';
import '../../../shared/widgets/money_text.dart';
import '../../core/utils/money.dart';
import 'balance_sheet.dart';
import '../../core/theme/app_reveal.dart';
import '../../shared/widgets/app_states.dart';
import '../../core/theme/app_theme.dart';

/// Read-only Net Worth: Assets (accounts + money to receive) minus
/// Liabilities (credit-card outstanding + bills to pay).
class NetWorthScreen extends ConsumerWidget {
  const NetWorthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final async = ref.watch(balanceSheetProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Net Worth')),
      body: async.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(AppFeedback.formatError(e), style: TextStyle(color: cs.error), textAlign: TextAlign.center),
          ),
        ),
        data: (sheet) {
          final net = sheet.netWorthPaise;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: AppReveal.stagger([
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NET WORTH',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cs.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          MoneyFormatter.format(Money(net)),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            color: net < 0 ? cs.error : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: _Metric('Assets', sheet.assetsPaise, LayerPalette.income)),
                        Expanded(child: _Metric('Liabilities', sheet.liabilitiesPaise, cs.error)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              _Section(title: 'Accounts', totalPaise: sheet.accountsPaise, items: sheet.accounts, empty: 'No active accounts'),
              _Section(title: 'Money to receive', totalPaise: sheet.receivablesPaise, items: sheet.receivables, empty: 'Nothing pending'),
              _Section(
                title: 'Credit card outstanding',
                totalPaise: sheet.cardsPaise,
                items: sheet.cards,
                empty: 'No active cards',
                liability: true,
              ),
              _Section(
                title: 'Bills to pay',
                totalPaise: sheet.payablesPaise,
                items: sheet.payables,
                empty: 'No unpaid bills',
                liability: true,
              ),
              _Section(
                title: 'Loans',
                totalPaise: sheet.loansPaise,
                items: sheet.loans,
                empty: 'No active loans',
                liability: true,
              ),
              const SizedBox(height: 12),
              Text(
                'Uses the same figures as the Dashboard, plus the principal still owed on your active loans. '
                'Inactive accounts and cards, returned money and paid bills are not included. Saving goals and investments are not counted here.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.paise, this.color);
  final String label;
  final int paise;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        SizedBox(
          width: double.infinity,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(MoneyFormatter.formatCompact(Money(paise)),
                maxLines: 1,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color)),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.totalPaise,
    required this.items,
    required this.empty,
    this.liability = false,
  });

  final String title;
  final int totalPaise;
  final List<BalanceSheetItem> items;
  final String empty;
  final bool liability;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title.toUpperCase(),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cs.onSurfaceVariant)),
                ),
                const SizedBox(width: 8),
                FittedAmount(
                  maxWidth: 140,
                  child: Text(
                    '${liability ? '−' : ''}${MoneyFormatter.formatCompact(Money(totalPaise))}',
                    maxLines: 1,
                    style: TextStyle(fontWeight: FontWeight.w800, color: liability ? cs.error : LayerPalette.income),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(empty, style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          if (i.detail != null)
                            Text(i.detail!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FittedAmount(
                      maxWidth: 130,
                      child: Text(MoneyFormatter.formatCompact(Money(i.amountPaise)),
                          maxLines: 1,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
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
