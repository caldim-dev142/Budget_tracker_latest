import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/services/sync_service.dart';
import '../../core/utils/app_feedback.dart';
import '../../core/utils/money.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../transactions/csv_import/csv_import_parser.dart' show parseAmountPaise;
import 'debt_inputs.dart';
import 'debt_planner.dart';
import 'loans_repo.dart';
import '../household/household_role.dart';
import '../../core/theme/app_reveal.dart';
import '../../shared/widgets/app_states.dart';

final _monthYear = DateFormat('MMM yyyy');
String _rs(int paise) => MoneyFormatter.formatCompact(Money(paise));
String _rupeesField(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);

/// More → Debt Payoff Planner (Tier 2 #9). Projection only.
class DebtPlannerScreen extends ConsumerStatefulWidget {
  const DebtPlannerScreen({super.key});

  @override
  ConsumerState<DebtPlannerScreen> createState() => _DebtPlannerScreenState();
}

class _DebtPlannerScreenState extends ConsumerState<DebtPlannerScreen> {
  final _budgetCtrl = TextEditingController();
  PayoffStrategy _strategy = PayoffStrategy.avalanche;
  // Until the user types an amount, follow the minimum total as debts change.
  bool _budgetTouched = false;

  @override
  void dispose() {
    _budgetCtrl.dispose();
    super.dispose();
  }

  /// The amount used for the plan: what the user typed, or the minimum total
  /// while the field is untouched/empty (so it follows debts as they change).
  int? _budgetFor(int minimums) {
    if (!_budgetTouched || _budgetCtrl.text.trim().isEmpty) return minimums;
    return parseAmountPaise(_budgetCtrl.text);
  }

  void _setBudget(int paise) {
    _budgetCtrl.text = _rupeesField(paise);
    _budgetTouched = true;
  }

  void _useMinimums() {
    _budgetCtrl.clear();
    _budgetTouched = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final async = ref.watch(debtInputsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Debt Payoff Planner')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editLoan(context, null),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add loan'),
      ),
      body: async.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Could not load your debts: ${AppFeedback.formatError(e)}',
                style: TextStyle(color: cs.error), textAlign: TextAlign.center),
          ),
        ),
        data: (inputs) {
          final debts = inputs.debts;
          final minimums = sumMinimums(debts);
          final owingCards = inputs.cards.where((c) => c.outstandingPaise > 0).toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
            children: AppReveal.stagger([
              Text(
                'See when you can be debt-free and how much interest you will pay. '
                'This is a plan only — it does not add transactions or change any balance.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              const _SectionTitle('Credit cards'),
              if (owingCards.isEmpty)
                const _Hint('No card balances to pay off.')
              else
                for (final c in owingCards)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.credit_card_rounded),
                      title: Text(c.card.name),
                      subtitle: Text(
                        c.hasPlannerFields
                            ? '${formatBps(c.card.annualRateBps!)}% a year · minimum due ${_rs(c.card.minPaymentPaise!)}/month'
                            : 'Add interest rate and minimum due to include this card',
                        style: c.hasPlannerFields ? null : TextStyle(color: Colors.orange.shade800),
                      ),
                      trailing: Text(_rs(c.outstandingPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                      onTap: () => _editCard(context, c),
                    ),
                  ),
              const SizedBox(height: 12),
              const _SectionTitle('Loans'),
              if (inputs.loans.isEmpty)
                const _Hint('Add home, vehicle, personal or other loans with the button below.')
              else
                for (final l in inputs.loans)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.account_balance_rounded),
                      title: Text(l.name),
                      subtitle: Text(
                        '${loanTypes[l.loanType] ?? 'Loan'} · ${formatBps(l.annualRateBps)}% a year · EMI ${_rs(l.emiPaise)}\n'
                        'Updated ${DateFormat('d MMM yyyy').format(l.updatedAt.toLocal())}',
                      ),
                      isThreeLine: true,
                      trailing: Text(_rs(l.outstandingPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                      onTap: () => _editLoan(context, l),
                    ),
                  ),
              const SizedBox(height: 16),
              if (debts.isEmpty)
                const _Hint('Add a loan, or the interest rate and minimum due of a card, to see a payoff plan.')
              else
                _planCard(context, debts, minimums),
            ]),
          );
        },
      ),
    );
  }

  Widget _planCard(BuildContext context, List<Debt> debts, int minimums) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final budget = _budgetFor(minimums);
    final now = DateTime.now();
    DateTime finish(int months) => DateTime(now.year, now.month + months - 1, 1);

    Widget body;
    if (budget == null) {
      body = Text('Enter the amount you can pay each month.', style: TextStyle(color: cs.error));
    } else {
      final plan = simulatePayoff(debts, budget, _strategy);
      final other = simulatePayoff(
        debts,
        budget,
        _strategy == PayoffStrategy.avalanche ? PayoffStrategy.snowball : PayoffStrategy.avalanche,
      );
      final minOnly = simulatePayoff(debts, minimums, _strategy);
      final stuck = debtsNotShrinking(debts);

      if (plan.problem == PlanProblem.budgetBelowMinimums) {
        body = Text(
          'Your minimum dues add up to ${_rs(plan.minimumsPaise)} a month. Enter at least that amount.',
          style: TextStyle(color: cs.error),
        );
      } else if (plan.problem == PlanProblem.neverPaysOff) {
        body = Text(
          'At ${_rs(budget)} a month these debts are not paid off within 50 years — the payments barely cover the interest. '
          'Try a higher amount.',
          style: TextStyle(color: cs.error),
        );
      } else if (!plan.ok) {
        body = const SizedBox.shrink();
      } else {
        final otherName = _strategy == PayoffStrategy.avalanche ? 'Smallest balance first' : 'Highest interest first';
        String? comparison;
        if (other.ok) {
          final diff = other.totalInterestPaise - plan.totalInterestPaise;
          final monthsDiff = other.months - plan.months;
          if (diff > 0) {
            comparison = '$otherName would cost ${_rs(diff)} more interest.';
          } else if (diff < 0) {
            comparison = '$otherName would save ${_rs(-diff)} interest'
                '${monthsDiff < 0 ? ' and finish ${-monthsDiff} month${monthsDiff == -1 ? '' : 's'} sooner' : ''}.';
          } else {
            comparison = '$otherName gives the same result for these debts.';
          }
        }
        String? vsMinimums;
        if (budget > minimums && minOnly.ok) {
          final m = minOnly.months - plan.months;
          final i = minOnly.totalInterestPaise - plan.totalInterestPaise;
          vsMinimums = 'Compared with paying only the minimum due: $m month${m == 1 ? '' : 's'} sooner and ${_rs(i)} less interest.';
        } else if (budget > minimums && minOnly.problem == PlanProblem.neverPaysOff) {
          vsMinimums = 'Paying only the minimum due would never clear these debts.';
        }

        body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Debt-free by ${_monthYear.format(finish(plan.months))}',
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.primary)),
            Text('${plan.months} month${plan.months == 1 ? '' : 's'} · total interest payable ${_rs(plan.totalInterestPaise)}',
                style: text.bodyMedium),
            if (comparison != null) ...[const SizedBox(height: 6), Text(comparison, style: text.bodySmall)],
            if (vsMinimums != null) ...[const SizedBox(height: 4), Text(vsMinimums, style: text.bodySmall)],
            const SizedBox(height: 12),
            Text('Order of payoff', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            for (var i = 0; i < plan.payoffs.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                title: Text(plan.payoffs[i].debt.name),
                subtitle: Text('Interest ${_rs(plan.payoffs[i].interestPaise)}'),
                trailing: Text(_monthYear.format(finish(plan.payoffs[i].months))),
              ),
            if (stuck.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'On its minimum alone, ${stuck.map((d) => d.name).join(', ')} '
                '${stuck.length == 1 ? 'does' : 'do'} not shrink: the minimum due is not more than one month\'s interest.',
                style: text.bodySmall?.copyWith(color: Colors.orange.shade800),
              ),
            ],
          ],
        );
      }
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your plan', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            TextField(
              controller: _budgetCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: InputDecoration(
                labelText: 'I can pay each month',
                prefixText: '₹ ',
                hintText: _rupeesField(minimums),
                helperText: 'Minimum dues total ${_rs(minimums)}',
              ),
              onChanged: (_) => setState(() => _budgetTouched = true),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(label: const Text('Minimum due only'), onPressed: () => setState(_useMinimums)),
                ActionChip(
                  label: const Text('+ ₹1,000'),
                  onPressed: () => setState(() => _setBudget((_budgetFor(minimums) ?? minimums) + 100000)),
                ),
                ActionChip(
                  label: const Text('+ ₹5,000'),
                  onPressed: () => setState(() => _setBudget((_budgetFor(minimums) ?? minimums) + 500000)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<PayoffStrategy>(
              segments: const [
                ButtonSegment(value: PayoffStrategy.avalanche, label: Text('Highest interest'), icon: Icon(Icons.percent_rounded)),
                ButtonSegment(value: PayoffStrategy.snowball, label: Text('Smallest balance'), icon: Icon(Icons.ac_unit_rounded)),
              ],
              selected: {_strategy},
              onSelectionChanged: (s) => setState(() => _strategy = s.first),
            ),
            const SizedBox(height: 4),
            Text(
              _strategy == PayoffStrategy.avalanche
                  ? 'Highest interest first (Avalanche): extra money goes to the debt with the highest interest rate — least interest overall.'
                  : 'Smallest balance first (Snowball): extra money goes to the smallest debt — debts are cleared sooner, one by one.',
              style: text.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const Divider(height: 24),
            body,
            const SizedBox(height: 12),
            Text(
              'Estimate only: assumes today\'s rates stay the same, interest is added monthly, and no new borrowing '
              'or card spending. Banks calculate card interest daily, so real figures can differ. Not financial advice.',
              style: text.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editCard(BuildContext context, CardDebtInput c) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _CardPlannerDialog(input: c));
    if (saved == true) ref.read(syncServiceProvider).triggerSync();
  }

  Future<void> _editLoan(BuildContext context, LoansTableData? loan) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _LoanSheet(loan: loan),
    );
    if (result == null || !mounted) return;
    ref.read(syncServiceProvider).triggerSync();
    if (result == 'deleted' && loan != null && context.mounted) {
      final db = ref.read(appDatabaseProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('"${loan.name}" removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await restoreLoan(db, loan.id);
              ref.read(syncServiceProvider).triggerSync();
            },
          ),
        ));
    }
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text(text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700,
                )),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

// ─── Card interest / minimum dialog ──────────────────────────────────────────

class _CardPlannerDialog extends ConsumerStatefulWidget {
  const _CardPlannerDialog({required this.input});
  final CardDebtInput input;
  @override
  ConsumerState<_CardPlannerDialog> createState() => _CardPlannerDialogState();
}

class _CardPlannerDialogState extends ConsumerState<_CardPlannerDialog> {
  late final TextEditingController _rate;
  late final TextEditingController _min;
  bool _perMonth = true; // Indian card statements quote a monthly rate (e.g. 3.5%)
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final bps = widget.input.card.annualRateBps;
    // Show the stored annual rate as monthly when it divides evenly.
    if (bps != null && bps % 12 == 0) {
      _rate = TextEditingController(text: formatBps(bps ~/ 12));
    } else {
      _perMonth = bps == null;
      _rate = TextEditingController(text: bps == null ? '' : formatBps(bps));
    }
    final m = widget.input.card.minPaymentPaise;
    _min = TextEditingController(text: m == null ? '' : _rupeesField(m));
  }

  @override
  void dispose() {
    _rate.dispose();
    _min.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    if (_saving) return;
    int? bps;
    int? minPaise;
    if (!clear) {
      final entered = parsePercentToBps(_rate.text);
      if (entered == null) {
        setState(() => _error = 'Enter the interest rate, e.g. 3.5');
        return;
      }
      bps = _perMonth ? entered * 12 : entered;
      minPaise = parseAmountPaise(_min.text);
      if (minPaise == null || minPaise <= 0) {
        setState(() => _error = 'Enter the minimum due each month.');
        return;
      }
    }
    setState(() => _saving = true);
    try {
      await saveCardPlannerFields(
        ref.read(appDatabaseProvider),
        cardId: widget.input.card.id,
        annualRateBps: bps,
        minPaymentPaise: minPaise,
      );
      if (mounted) Navigator.pop(context, true);
    } on LoanValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _saving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppFeedback.formatError(e);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.input.card.name),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Outstanding balance ${_rs(widget.input.outstandingPaise)}', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Interest rate', suffixText: '%'),
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('per month')),
                ButtonSegment(value: false, label: Text('per year')),
              ],
              selected: {_perMonth},
              onSelectionChanged: (s) => setState(() => _perMonth = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _min,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Minimum due each month',
                prefixText: '₹ ',
                helperText: 'Shown as "Minimum amount due" on your statement',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: cs.error)),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.input.hasPlannerFields)
          TextButton(onPressed: _saving ? null : () => _save(clear: true), child: const Text('Remove')),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}

// ─── Loan add / edit sheet ───────────────────────────────────────────────────

class _LoanSheet extends ConsumerStatefulWidget {
  const _LoanSheet({this.loan});
  final LoansTableData? loan;
  @override
  ConsumerState<_LoanSheet> createState() => _LoanSheetState();
}

class _LoanSheetState extends ConsumerState<_LoanSheet> {
  late final TextEditingController _name;
  late final TextEditingController _outstanding;
  late final TextEditingController _rate;
  late final TextEditingController _emi;
  late String _type;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final l = widget.loan;
    _name = TextEditingController(text: l?.name ?? '');
    _outstanding = TextEditingController(text: l == null ? '' : _rupeesField(l.outstandingPaise));
    _rate = TextEditingController(text: l == null ? '' : formatBps(l.annualRateBps));
    _emi = TextEditingController(text: l == null ? '' : _rupeesField(l.emiPaise));
    _type = l?.loanType ?? 'personal';
  }

  @override
  void dispose() {
    _name.dispose();
    _outstanding.dispose();
    _rate.dispose();
    _emi.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    if (_saving) return;
    final outstanding = parseAmountPaise(_outstanding.text);
    final rate = parsePercentToBps(_rate.text);
    final emi = parseAmountPaise(_emi.text);
    if (outstanding == null || rate == null || emi == null) {
      setState(() => _error = 'Fill in the outstanding amount, interest rate and EMI.');
      return;
    }
    final problem = validateLoan(name: _name.text, outstandingPaise: outstanding, annualRateBps: rate, emiPaise: emi);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await saveLoan(
        ref.read(appDatabaseProvider),
        householdId: ref.read(authStateProvider).valueOrNull?.householdId ?? 'local',
        id: widget.loan?.id,
        name: _name.text,
        loanType: _type,
        outstandingPaise: outstanding,
        annualRateBps: rate,
        emiPaise: emi,
      );
      if (mounted) Navigator.pop(context, 'saved');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is LoanValidationException ? e.message : AppFeedback.formatError(e);
        _saving = false;
      });
    }
  }

  Future<void> _delete() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final loan = widget.loan;
    if (loan == null || _saving) return;
    setState(() => _saving = true);
    await deleteLoan(ref.read(appDatabaseProvider), loan.id);
    if (mounted) Navigator.pop(context, 'deleted');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.loan == null ? 'Add loan' : 'Edit loan',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. SBI Home Loan'),
            ),
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [for (final e in loanTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _type = v ?? 'other'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _outstanding,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Outstanding balance',
                prefixText: '₹ ',
                helperText: 'From your latest loan statement',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Interest rate per year', suffixText: '%'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emi,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'EMI per month', prefixText: '₹ '),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: cs.error)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save'),
            ),
            if (widget.loan != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _saving ? null : _delete,
                icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                label: Text('Remove loan', style: TextStyle(color: cs.error)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
