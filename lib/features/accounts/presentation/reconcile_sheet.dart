import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/money.dart';
import 'reconcile.dart';
import '../../../core/theme/app_theme.dart';

/// Opens the "Check against bank" sheet for one account. It only compares two
/// numbers on screen. It never saves anything; if the balances differ, the
/// button hands over to the existing Edit Balance dialog (owner only).
Future<void> showReconcileSheet(
  BuildContext context, {
  required String accountName,
  required int appBalancePaise,
  required VoidCallback onEditBalance,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ReconcileBody(
      accountName: accountName,
      appBalancePaise: appBalancePaise,
      onEditBalance: () {
        Navigator.pop(ctx);
        onEditBalance();
      },
    ),
  );
}

class _ReconcileBody extends StatefulWidget {
  const _ReconcileBody({
    required this.accountName,
    required this.appBalancePaise,
    required this.onEditBalance,
  });

  final String accountName;
  final int appBalancePaise;
  final VoidCallback onEditBalance;

  @override
  State<_ReconcileBody> createState() => _ReconcileBodyState();
}

class _ReconcileBodyState extends State<_ReconcileBody> {
  final _ctrl = TextEditingController();
  int? _bank;
  bool _typed = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _m(int paise) => MoneyFormatter.formatCompact(Money(paise));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final result = _bank == null
        ? null
        : reconcile(appPaise: widget.appBalancePaise, bankPaise: _bank!);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Check against bank', style: text.titleLarge),
            const SizedBox(height: 4),
            Text(
              widget.accountName,
              style: text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('CalBudget shows', style: text.bodyMedium),
                Text(_m(widget.appBalancePaise),
                    style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true, signed: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-₹ ]')),
              ],
              decoration: InputDecoration(
                labelText: 'Balance in your bank or wallet (₹)',
                hintText: 'Copy it from your bank app or statement',
                errorText: _typed && _bank == null
                    ? 'Enter an amount like 12500 or 12,500.50'
                    : null,
              ),
              onChanged: (v) => setState(() {
                _typed = v.trim().isNotEmpty;
                _bank = parseRupeesToPaise(v);
              }),
            ),
            const SizedBox(height: 16),
            if (result != null) _ResultCard(result: result, fmt: _m),
            if (result != null && !result.matches) ...[
              const SizedBox(height: 12),
              Text(
                'Entries you made today may not show in the bank yet. This '
                'check does not change anything.',
                style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: widget.onEditBalance,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Open Edit Balance'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result, required this.fmt});

  final ReconcileResult result;
  final String Function(int) fmt;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ok = result.matches;
    final color = ok ? LayerPalette.income : cs.error;
    final String title;
    final String hint;
    switch (result.status) {
      case ReconcileStatus.matched:
        title = 'Matches';
        hint = 'CalBudget and your bank show the same balance.';
      case ReconcileStatus.bankHigher:
        title = 'Bank is ${fmt(result.differencePaise)} higher';
        hint = 'Look for income or a refund you have not entered, or an '
            'expense entered with too large an amount.';
      case ReconcileStatus.bankLower:
        title = 'Bank is ${fmt(result.differencePaise)} lower';
        hint = 'Look for an expense you have not entered, income entered '
            'twice, or an amount entered too small.';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(hint, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
