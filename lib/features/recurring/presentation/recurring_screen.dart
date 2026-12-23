import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/recurring_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/money.dart';
import '../../../data/local/database.dart';
import '../providers/recurring_providers.dart';
import 'recurring_due_card.dart';
import 'recurring_rule_editor.dart';
import '../../../core/theme/app_reveal.dart';
import '../../../shared/widgets/app_states.dart';
import '../../../core/theme/app_theme.dart';

/// Recurring transactions: list, pause / resume, edit, delete, and the
/// pending reminders that need Confirm / Skip.
class RecurringScreen extends ConsumerStatefulWidget {
  const RecurringScreen({super.key});

  @override
  ConsumerState<RecurringScreen> createState() => _RecurringScreenState();
}

class _RecurringScreenState extends ConsumerState<RecurringScreen> {
  @override
  void initState() {
    super.initState();
    // Catch up auto rules whenever the screen opens.
    Future.microtask(() => ref.read(recurringGeneratorProvider).run());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rulesAsync = ref.watch(recurringRulesProvider);
    final names = ref.watch(recurringCategoryNamesProvider).valueOrNull ?? const {};

    return Scaffold(
      appBar: AppBar(title: const Text('Recurring')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openRecurringRuleEditor(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New'),
      ),
      body: rulesAsync.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => Center(
          child: Text('Could not load recurring rules: $e', style: TextStyle(color: cs.error)),
        ),
        data: (rules) {
          if (rules.isEmpty) return const _EmptyState();
          final active = rules.where((r) => r.isActive).toList();
          final paused = rules.where((r) => !r.isActive).toList();
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: AppReveal.stagger([
              const RecurringDueCard(),
              if (active.isNotEmpty) ...[
                const _Header('Active'),
                for (final r in active) _RuleTile(rule: r, categoryName: names[r.categoryId]),
              ],
              if (paused.isNotEmpty) ...[
                const _Header('Paused'),
                for (final r in paused) _RuleTile(rule: r, categoryName: names[r.categoryId]),
              ],
            ]),
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_repeat_rounded, size: 56, color: cs.primary.withValues(alpha: 0.6)),
            const SizedBox(height: 16),
            Text('No recurring transactions yet',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'Add rent, salary, SIPs, EMIs or subscriptions once and they repeat every month.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      )),
    );
  }
}

class _RuleTile extends ConsumerWidget {
  const _RuleTile({required this.rule, required this.categoryName});

  final RecurringRulesTableData rule;
  final String? categoryName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final isIncome = rule.kind == 'income';
    final amountColor = isIncome ? LayerPalette.income : cs.onSurface;
    final title = (rule.note != null && rule.note!.trim().isNotEmpty)
        ? rule.note!.trim()
        : (categoryName ?? 'Recurring');
    final ends = rule.endDate?.toLocal();
    final subtitleParts = <String>[
      if (categoryName != null && title != categoryName) categoryName!,
      'Day ${rule.dayOfMonth} monthly',
      rule.mode == 'auto' ? 'Auto-add' : 'Remind',
      if (ends != null) 'until ${ends.day}/${ends.month}/${ends.year}',
    ];

    return Opacity(
      opacity: rule.isActive ? 1 : 0.6,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        leading: CircleAvatar(
          backgroundColor: (isIncome ? LayerPalette.income : cs.primary).withValues(alpha: 0.12),
          child: Icon(
            rule.isActive ? Icons.event_repeat_rounded : Icons.pause_rounded,
            color: isIncome ? LayerPalette.income : cs.primary,
            size: 20,
          ),
        ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitleParts.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${isIncome ? '+' : ''}${MoneyFormatter.formatCompact(Money(rule.amountPaise))}',
              style: TextStyle(fontWeight: FontWeight.w700, color: amountColor),
            ),
            PopupMenuButton<String>(
              tooltip: 'Options',
              onSelected: (v) => _onAction(context, ref, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(
                  value: rule.isActive ? 'pause' : 'resume',
                  child: Text(rule.isActive ? 'Pause' : 'Resume'),
                ),
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
        onTap: () => openRecurringRuleEditor(context, rule: rule),
      ),
    );
  }

  Future<void> _onAction(BuildContext context, WidgetRef ref, String action) async {
    final service = ref.read(recurringServiceProvider);
    switch (action) {
      case 'edit':
        await openRecurringRuleEditor(context, rule: rule);
      case 'pause':
        await service.pauseRule(rule.id);
        if (context.mounted) {
          AppFeedback.showInfo(context, 'Paused. Nothing will be added until you resume it.');
        }
      case 'resume':
        await service.resumeRule(rule.id);
        await ref.read(recurringGeneratorProvider).run();
        if (context.mounted) {
          AppFeedback.showSuccess(context, 'Resumed. Months while paused were skipped.');
        }
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: const Text('Delete recurring rule?'),
            content: const Text(
              'Future occurrences stop. Transactions already recorded are kept.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('Delete')),
            ],
          ),
        );
        if (ok == true) {
          await service.deleteRule(rule.id);
          if (context.mounted) AppFeedback.showSuccess(context, 'Recurring rule deleted');
        }
    }
  }
}
