import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/month.dart';
import '../../auth/providers/auth_providers.dart';
import 'budget_copy_service.dart';
import '../../household/household_role.dart';
import '../../../core/theme/app_reveal.dart';

/// Opens "Copy budget" for [target]. Returns true when budgets were written.
Future<bool> openBudgetCopy(BuildContext context, YearMonth target) async {
  final done = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => BudgetCopyScreen(target: target)),
  );
  return done ?? false;
}

class _Line {
  _Line(this.candidate)
      : include = !candidate.targetHasBudget,
        ctrl = TextEditingController(text: _rupees(candidate.sourcePaise));

  final BudgetCopyCandidate candidate;
  bool include;
  final TextEditingController ctrl;

  int get paise {
    final v = double.tryParse(ctrl.text.trim());
    return v == null ? 0 : Money.fromRupees(v).paise;
  }

  static String _rupees(int p) => p % 100 == 0 ? (p ~/ 100).toString() : (p / 100).toStringAsFixed(2);
}

class BudgetCopyScreen extends ConsumerStatefulWidget {
  const BudgetCopyScreen({super.key, required this.target});

  final YearMonth target;

  @override
  ConsumerState<BudgetCopyScreen> createState() => _BudgetCopyScreenState();
}

class _BudgetCopyScreenState extends ConsumerState<BudgetCopyScreen> {
  List<YearMonth> _sources = const [];
  YearMonth? _source;
  List<_Line> _lines = [];
  bool _loading = true;
  bool _saving = false;
  bool _replaceExisting = false;

  String get _householdId => ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _init() async {
    final service = ref.read(budgetCopyServiceProvider);
    final sources = await service.sourceMonths(_householdId, widget.target);
    final latest = await service.latestSourceMonth(_householdId, widget.target);
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _source = latest ?? (sources.isNotEmpty ? sources.first : null);
    });
    await _loadLines();
  }

  Future<void> _loadLines() async {
    final source = _source;
    if (source == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final candidates = await ref.read(budgetCopyServiceProvider).candidates(
          householdId: _householdId,
          source: source,
          target: widget.target,
        );
    if (!mounted) return;
    final old = _lines;
    setState(() {
      _lines = candidates.map(_Line.new).toList();
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final l in old) {
        l.ctrl.dispose();
      }
    });
  }

  int get _selectedTotal =>
      _lines.where((l) => _isApplied(l)).fold<int>(0, (s, l) => s + l.paise);

  bool _isApplied(_Line l) => l.include && (!l.candidate.targetHasBudget || _replaceExisting);

  Future<void> _apply() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final amounts = <String, int>{};
    for (final l in _lines) {
      if (!_isApplied(l)) continue;
      if (l.paise <= 0) {
        AppFeedback.showWarning(context, 'Enter an amount for ${l.candidate.categoryName} or untick it.');
        return;
      }
      amounts[l.candidate.categoryId] = l.paise;
    }
    if (amounts.isEmpty) {
      AppFeedback.showWarning(context, 'Nothing selected to copy.');
      return;
    }
    if (_replaceExisting && _lines.any((l) => l.include && l.candidate.targetHasBudget)) {
      final ok = await AppFeedback.showConfirmDialog(
        context,
        title: 'Replace existing budgets?',
        message: 'Categories that already have a budget in ${widget.target.toDisplayString()} will be overwritten.',
        confirmLabel: 'Replace',
        isDestructive: true,
      );
      if (!ok || !mounted) return;
    }

    setState(() => _saving = true);
    try {
      final result = await ref.read(budgetCopyServiceProvider).apply(
            householdId: _householdId,
            target: widget.target,
            amounts: amounts,
            replaceExisting: _replaceExisting,
          );
      ref.read(syncServiceProvider).triggerSync();
      if (!mounted) return;
      final parts = [
        if (result.inserted > 0) '${result.inserted} added',
        if (result.updated > 0) '${result.updated} replaced',
        if (result.skipped > 0) '${result.skipped} skipped',
      ];
      AppFeedback.showSuccess(context, 'Budget copied: ${parts.join(', ')}');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppFeedback.showError(
        context,
        e is BudgetCopyException ? e.message : 'Could not copy the budget',
        error: e,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasExisting = _lines.any((l) => l.candidate.targetHasBudget);

    return Scaffold(
      appBar: AppBar(title: Text('Copy budget → ${widget.target.toDisplayString()}')),
      bottomNavigationBar: _lines.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('TOTAL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
                          Text(MoneyFormatter.formatCompact(Money(_selectedTotal)),
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _saving ? null : _apply,
                      icon: _saving
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.check_rounded),
                      label: const Text('Apply'),
                    ),
                  ],
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _source == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'No earlier month has a budget to copy yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: AppReveal.stagger([
                    DropdownButtonFormField<YearMonth>(
                      initialValue: _source,
                      decoration: const InputDecoration(labelText: 'Copy from'),
                      items: [
                        for (final m in _sources)
                          DropdownMenuItem(value: m, child: Text(m.toDisplayString())),
                      ],
                      onChanged: (m) {
                        if (m == null || m == _source) return;
                        setState(() => _source = m);
                        _loadLines();
                      },
                    ),
                    if (hasExisting)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Replace budgets already set'),
                        subtitle: Text(
                          'Off: categories already budgeted in ${widget.target.toDisplayString()} are kept as they are.',
                          style: const TextStyle(fontSize: 12),
                        ),
                        value: _replaceExisting,
                        onChanged: (v) => setState(() => _replaceExisting = v),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'Only budget amounts are copied. No transactions are created.',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    if (_lines.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text('That month has no budgets on active categories.',
                            style: TextStyle(color: cs.onSurfaceVariant)),
                      ),
                    for (final l in _lines) _lineTile(context, l),
                  ]),
                ),
    );
  }

  Widget _lineTile(BuildContext context, _Line l) {
    final cs = Theme.of(context).colorScheme;
    final existing = l.candidate.targetExistingPaise;
    final blocked = existing != null && !_replaceExisting;
    return Padding(
      key: ObjectKey(l),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Checkbox(
            value: blocked ? false : l.include,
            onChanged: blocked ? null : (v) => setState(() => l.include = v ?? false),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.candidate.categoryName,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                if (existing != null)
                  Text(
                    'Already ${MoneyFormatter.formatCompact(Money(existing))}',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 120,
            child: TextField(
              controller: l.ctrl,
              enabled: !blocked && l.include,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [AppInputFormatters.positiveDecimal()],
              textAlign: TextAlign.right,
              decoration: const InputDecoration(prefixText: '₹ ', isDense: true),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }
}
