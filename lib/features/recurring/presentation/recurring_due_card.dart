import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/services/recurring_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/utils/money.dart';
import '../providers/recurring_providers.dart';

/// "Due" card: remind-mode occurrences waiting for Confirm / Skip.
/// Renders nothing when there is nothing due. Used on the Dashboard and the
/// Recurring screen.
class RecurringDueCard extends ConsumerWidget {
  const RecurringDueCard({super.key, this.showManageLink = false, this.maxItems = 5});

  /// Shows a "Manage" link to the Recurring screen (Dashboard use).
  final bool showManageLink;
  final int maxItems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = ref.watch(dueRemindersProvider).valueOrNull ?? const <DueReminder>[];
    if (due.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final names = ref.watch(recurringCategoryNamesProvider).valueOrNull ?? const {};
    final shown = due.take(maxItems).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.orange.withValues(alpha: 0.45)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.event_repeat_rounded, color: Colors.orange, size: 16),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'RECURRING DUE · ${due.length}',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                if (showManageLink)
                  TextButton(
                    onPressed: () => context.push('/more/recurring'),
                    child: const Text('Manage'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            for (final d in shown)
              _DueRow(
                reminder: d,
                title: (d.rule.note != null && d.rule.note!.trim().isNotEmpty)
                    ? d.rule.note!.trim()
                    : (names[d.rule.categoryId] ?? 'Recurring'),
              ),
            if (due.length > shown.length)
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 4, bottom: 4),
                child: Text(
                  '+${due.length - shown.length} more',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DueRow extends ConsumerStatefulWidget {
  const _DueRow({required this.reminder, required this.title});

  final DueReminder reminder;
  final String title;

  @override
  ConsumerState<_DueRow> createState() => _DueRowState();
}

class _DueRowState extends ConsumerState<_DueRow> {
  bool _busy = false;

  static String _fmt(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}';
  }

  Future<void> _confirm() async {
    final r = widget.reminder;
    final amount = await _askAmount(r.rule.amountPaise);
    if (amount == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await ref.read(recurringServiceProvider).confirm(
          r.rule.id,
          r.date,
          overrideAmountPaise: amount,
          createdBy: ref.read(recurringUserIdProvider),
        );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      AppFeedback.showSuccess(context, '${widget.title} recorded');
    } else {
      AppFeedback.showWarning(
        context,
        'That month is closed. Reopen it to record this, or tap Skip.',
      );
    }
  }

  Future<void> _skip() async {
    setState(() => _busy = true);
    await ref.read(recurringServiceProvider).skip(widget.reminder.rule.id, widget.reminder.date);
    if (!mounted) return;
    setState(() => _busy = false);
    AppFeedback.showInfo(context, 'Skipped ${_fmt(widget.reminder.date)}');
  }

  /// Lets the user confirm the usual amount or change it (e.g. a variable bill).
  /// Returns paise, or null when cancelled.
  Future<int?> _askAmount(int defaultPaise) {
    return showDialog<int>(
      context: context,
      builder: (_) => _AmountDialog(
        title: 'Confirm ${widget.title}',
        label: 'Amount for ${_fmt(widget.reminder.date)}',
        defaultPaise: defaultPaise,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = widget.reminder;
    final isIncome = r.rule.kind == 'income';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(
                  '${_fmt(r.date)} · ${isIncome ? '+' : ''}${MoneyFormatter.formatCompact(Money(r.rule.amountPaise))}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else ...[
            TextButton(onPressed: _skip, child: const Text('Skip')),
            FilledButton.tonal(onPressed: _confirm, child: const Text('Confirm')),
          ],
        ],
      ),
    );
  }
}

/// Owns its controller so it is disposed with the dialog, after the close animation.
class _AmountDialog extends StatefulWidget {
  const _AmountDialog({required this.title, required this.label, required this.defaultPaise});

  final String title;
  final String label;
  final int defaultPaise;

  @override
  State<_AmountDialog> createState() => _AmountDialogState();
}

class _AmountDialogState extends State<_AmountDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.defaultPaise % 100 == 0
        ? (widget.defaultPaise ~/ 100).toString()
        : (widget.defaultPaise / 100).toStringAsFixed(2),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = double.tryParse(_ctrl.text.trim());
    if (v == null || v <= 0) return;
    Navigator.pop(context, Money.fromRupees(v).paise);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [AppInputFormatters.positiveDecimal()],
        decoration: InputDecoration(labelText: widget.label, prefixText: '₹ '),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Confirm')),
      ],
    );
  }
}
