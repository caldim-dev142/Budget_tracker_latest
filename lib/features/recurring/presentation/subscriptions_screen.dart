import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_reveal.dart';
import '../../../core/utils/money.dart';
import '../../../shared/widgets/app_states.dart';
import '../providers/recurring_providers.dart';
import 'recurring_inputs.dart';
import 'subscription_summary.dart';

/// Subscriptions and recurring costs: what repeats every month, what it costs
/// over a year, and what renews soon. Read-only: it only reads the recurring
/// rules; add, pause or edit them on the Recurring screen.
class SubscriptionsScreen extends ConsumerStatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  ConsumerState<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  bool _likelyOnly = false;

  String _m(int paise) => MoneyFormatter.formatCompact(Money(paise));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rulesAsync = ref.watch(recurringRulesProvider);
    final names = ref.watch(recurringCategoryNamesProvider).valueOrNull ?? const <String, String>{};
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(title: const Text('Subscriptions')),
      body: rulesAsync.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => const AppErrorState(message: 'Could not load your recurring items.'),
        data: (rules) {
          final all = subInputsFromRules(rules, names, now);

          if (all.isEmpty) {
            return AppEmptyState(
              icon: Icons.subscriptions_outlined,
              title: 'No recurring costs yet',
              message: 'Add a subscription, rent or EMI as a recurring item and it '
                  'will show here with what it costs each month and each year.',
              actionLabel: 'Open Recurring',
              onAction: () => context.push('/more/recurring'),
            );
          }

          final shown = _likelyOnly
              ? all.where((i) => looksLikeSubscription(i.title, i.category)).toList()
              : all;
          final totals = summarise(shown, now);

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: AppReveal.stagger([
              _SummaryCard(totals: totals, fmt: _m),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('All recurring costs'),
                    selected: !_likelyOnly,
                    onSelected: (_) => setState(() => _likelyOnly = false),
                  ),
                  ChoiceChip(
                    label: const Text('Likely subscriptions'),
                    selected: _likelyOnly,
                    onSelected: (_) => setState(() => _likelyOnly = true),
                  ),
                ],
              ),
              if (_likelyOnly)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'This is a guess from names such as Netflix or Spotify. '
                    'Switch to "All recurring costs" to see everything.',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 8),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('Nothing here matches yet.')),
                )
              else
                for (final i in shown) _SubTile(item: i, today: now, fmt: _m),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => context.push('/more/recurring'),
                icon: const Icon(Icons.event_repeat_rounded),
                label: const Text('Add or change in Recurring'),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.totals, required this.fmt});

  final SubTotals totals;
  final String Function(int) fmt;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Card(
      elevation: 0,
      color: cs.primaryContainer.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Every month', style: text.labelLarge),
            const SizedBox(height: 2),
            Text(fmt(totals.monthlyPaise),
                style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text(
              'About ${fmt(totals.yearlyPaise)} over the next 12 months '
              'across ${totals.count} ${totals.count == 1 ? 'item' : 'items'}.',
              style: text.bodyMedium,
            ),
            if (totals.dueSoon > 0) ...[
              const SizedBox(height: 6),
              Text(
                '${totals.dueSoon} ${totals.dueSoon == 1 ? 'charge' : 'charges'} '
                'in the next 7 days.',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SubTile extends StatelessWidget {
  const _SubTile({required this.item, required this.today, required this.fmt});

  final SubInput item;
  final DateTime today;
  final String Function(int) fmt;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final next = item.next;
    final days = next == null ? null : daysUntil(next, today);
    final soon = days != null && days <= 7;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          next == null
              ? '${item.category} · no more charges scheduled'
              : '${item.category} · renews ${renewsIn(days!)}',
          style: TextStyle(color: soon ? cs.primary : null),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(fmt(item.amountPaise),
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('per month', style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}
