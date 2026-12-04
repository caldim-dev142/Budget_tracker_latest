import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/recurring_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/category_icons.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/utils/money.dart';
import '../../../data/local/database.dart';
import '../../../domain/entities/entry.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../providers/recurring_providers.dart';
import '../../household/household_role.dart';

/// Values used to pre-fill the editor (e.g. "Make recurring" from an entry).
class RecurringPrefill {
  const RecurringPrefill({
    required this.kind,
    this.categoryId,
    this.categoryName,
    this.amountPaise,
    this.note,
    this.fromEntryDate,
    this.accountId,
  });

  /// 'spending' | 'income'
  final String kind;
  final String? categoryId;
  final String? categoryName;
  final int? amountPaise;
  final String? note;

  /// When set, the rule is created from an existing entry on this date: the
  /// rule starts on that date and that month counts as already done.
  final DateTime? fromEntryDate;

  /// Bank / cash account of the source entry.
  final String? accountId;
}

/// Opens the editor. Pass [rule] to edit, [prefill] to create from an entry,
/// or neither to create a blank rule. Returns true when something was saved.
Future<bool> openRecurringRuleEditor(
  BuildContext context, {
  RecurringRulesTableData? rule,
  RecurringPrefill? prefill,
}) async {
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => RecurringRuleEditorScreen(rule: rule, prefill: prefill),
    ),
  );
  return saved ?? false;
}

class RecurringRuleEditorScreen extends ConsumerStatefulWidget {
  const RecurringRuleEditorScreen({super.key, this.rule, this.prefill});

  final RecurringRulesTableData? rule;
  final RecurringPrefill? prefill;

  @override
  ConsumerState<RecurringRuleEditorScreen> createState() =>
      _RecurringRuleEditorScreenState();
}

class _RecurringRuleEditorScreenState
    extends ConsumerState<RecurringRuleEditorScreen> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  late String _kind; // 'spending' | 'income'
  String? _categoryId;
  String? _categoryName;
  late int _dayOfMonth;
  late DateTime _startDate; // date only (local midnight)
  DateTime? _endDate; // date only
  String _mode = 'auto';
  String? _accountId;
  bool _saving = false;
  String _initialSig = '';

  bool get _isEdit => widget.rule != null;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final prefill = widget.prefill;
    final today = DateTime.now();

    if (rule != null) {
      _kind = rule.kind;
      _categoryId = rule.categoryId;
      _amountCtrl.text = _rupeesText(rule.amountPaise);
      _noteCtrl.text = rule.note ?? '';
      _dayOfMonth = rule.dayOfMonth;
      final s = rule.startDate.toLocal();
      _startDate = DateTime(s.year, s.month, s.day);
      final e = rule.endDate?.toLocal();
      _endDate = e == null ? null : DateTime(e.year, e.month, e.day);
      _mode = rule.mode;
      _accountId = rule.accountId;
    } else {
      _kind = prefill?.kind == 'income' ? 'income' : 'spending';
      _categoryId = prefill?.categoryId;
      _categoryName = prefill?.categoryName;
      if (prefill?.amountPaise != null) {
        _amountCtrl.text = _rupeesText(prefill!.amountPaise!);
      }
      _noteCtrl.text = prefill?.note ?? '';
      final base = prefill?.fromEntryDate?.toLocal() ?? today;
      _startDate = DateTime(base.year, base.month, base.day);
      _dayOfMonth = base.day;
      _accountId = prefill?.accountId;
      if (_accountId == null) {
        // Default to the first active account, like Add Entry.
        Future.microtask(() async {
          try {
            final accounts = await ref.read(activeAccountsProvider.future);
            if (mounted && _accountId == null && accounts.isNotEmpty) {
              setState(() => _accountId = accounts.first.id);
              _initialSig = _signature(); // a default is not an edit
            }
          } catch (_) {}
        });
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialSig.isEmpty) _initialSig = _signature();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  static String _rupeesText(int paise) {
    if (paise % 100 == 0) return (paise ~/ 100).toString();
    return (paise / 100).toStringAsFixed(2);
  }

  EntryKind get _entryKind =>
      _kind == 'income' ? EntryKind.income : EntryKind.spending;

  int? get _amountPaise {
    final t = _amountCtrl.text.trim();
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    if (v == null) return null;
    return Money.fromRupees(v).paise;
  }

  /// First scheduled date on or after the start date (month-end clamped).
  DateTime get _firstOccurrence {
    DateTime occIn(int y, int m) {
      final last = DateTime(y, m + 1, 0).day;
      return DateTime(y, m, _dayOfMonth.clamp(1, last));
    }

    final same = occIn(_startDate.year, _startDate.month);
    if (!same.isBefore(_startDate)) return same;
    return occIn(_startDate.year, _startDate.month + 1);
  }

  Future<void> _save() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final amount = _amountPaise;
    if (amount == null || amount <= 0) {
      AppFeedback.showWarning(context, 'Please enter an amount greater than zero.');
      return;
    }
    if (_categoryId == null) {
      AppFeedback.showWarning(context, 'Please select a category.');
      return;
    }
    if (_endDate != null && _endDate!.isBefore(_startDate)) {
      AppFeedback.showWarning(context, 'End date must be on or after the start date.');
      return;
    }

    setState(() => _saving = true);
    final service = ref.read(recurringServiceProvider);
    final note = _noteCtrl.text.trim();
    // End date is inclusive: store the END of that day.
    final endInclusive = _endDate == null
        ? null
        : DateTime(_endDate!.year, _endDate!.month, _endDate!.day, 23, 59, 59);

    try {
      if (_isEdit) {
        await service.editRule(
          id: widget.rule!.id,
          kind: _kind,
          categoryId: _categoryId,
          amountPaise: amount,
          note: note.isEmpty ? null : note,
          clearNote: note.isEmpty,
          dayOfMonth: _dayOfMonth,
          endDate: endInclusive,
          clearEndDate: endInclusive == null,
          mode: _mode,
          accountId: _accountId,
          clearAccount: _accountId == null,
        );
      } else {
        await service.createRule(
          householdId: ref.read(recurringHouseholdIdProvider),
          kind: _kind,
          categoryId: _categoryId!,
          amountPaise: amount,
          note: note.isEmpty ? null : note,
          dayOfMonth: _dayOfMonth,
          startDate: _startDate,
          endDate: endInclusive,
          mode: _mode,
          accountId: _accountId,
          fromEntryDate: widget.prefill?.fromEntryDate,
        );
      }
      // Create any auto entries that are already due.
      await ref.read(recurringGeneratorProvider).run();
      if (!mounted) return;
      AppFeedback.showSuccess(
        context,
        _isEdit ? 'Recurring rule updated' : 'Recurring rule created',
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppFeedback.showError(context, 'Could not save the recurring rule', error: e);
    }
  }

  String _signature() =>
      '$_kind|$_categoryId|${_amountCtrl.text}|${_noteCtrl.text}|$_dayOfMonth|$_startDate|$_endDate|$_mode|$_accountId';

  /// Android back / app-bar back: ask before throwing away unsaved edits.
  Widget _guard(Widget child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || _saving) return;
          if (_signature() == _initialSig) {
            Navigator.of(context).pop();
            return;
          }
          final discard = await AppFeedback.showConfirmDialog(
            context,
            title: 'Discard changes?',
            message: 'Your changes to this recurring item will be lost.',
            confirmLabel: 'Discard',
            isDestructive: true,
          );
          if (discard && mounted) Navigator.of(context).pop();
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final names = ref.watch(recurringCategoryNamesProvider).valueOrNull ?? const {};
    final categoryLabel =
        _categoryName ?? (_categoryId != null ? names[_categoryId] : null);

    return _guard(Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Recurring' : 'New Recurring'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      'Save',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: cs.primary,
                      ),
                    ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'spending', label: Text('Expense')),
              ButtonSegment(value: 'income', label: Text('Income')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() {
              if (s.first != _kind) {
                _kind = s.first;
                _categoryId = null;
                _categoryName = null;
              }
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [AppInputFormatters.positiveDecimal()],
            decoration: const InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pickCategory,
            icon: Icon(Icons.category_outlined, color: cs.primary),
            label: Text(
              categoryLabel ?? 'Select Category *',
              style: TextStyle(
                color: categoryLabel != null ? cs.onSurface : cs.onSurfaceVariant,
                fontWeight: categoryLabel != null ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              alignment: Alignment.centerLeft,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          const SizedBox(height: 12),
          Builder(builder: (context) {
            final accounts = ref.watch(activeAccountsProvider).valueOrNull ?? const <AccountsTableData>[];
            final known = _accountId == null || accounts.any((a) => a.id == _accountId);
            return DropdownButtonFormField<String?>(
              key: ValueKey('acct-$_accountId-${accounts.length}'),
              initialValue: _accountId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Account',
                prefixIcon: Icon(Icons.account_balance_wallet_outlined),
              ),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('No account')),
                for (final a in accounts)
                  DropdownMenuItem<String?>(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                if (!known)
                  DropdownMenuItem<String?>(value: _accountId, child: const Text('Inactive account')),
              ],
              onChanged: (v) => setState(() => _accountId = v),
            );
          }),
          const SizedBox(height: 20),
          const _SectionLabel('Repeats every month on'),
          DropdownButtonFormField<int>(
            initialValue: _dayOfMonth,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.event_repeat_rounded)),
            items: [
              for (var d = 1; d <= 31; d++)
                DropdownMenuItem(value: d, child: Text('Day $d')),
            ],
            onChanged: (v) => setState(() => _dayOfMonth = v ?? _dayOfMonth),
          ),
          if (_dayOfMonth > 28)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                'In shorter months the last day of the month is used.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _DateField(
                  label: 'Starts',
                  value: _startDate,
                  enabled: !_isEdit && widget.prefill?.fromEntryDate == null,
                  onPick: (d) => setState(() => _startDate = d),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _DateField(
                  label: 'Ends (optional)',
                  value: _endDate,
                  enabled: true,
                  firstDate: _startDate,
                  onPick: (d) => setState(() => _endDate = d),
                  onClear: _endDate == null ? null : () => setState(() => _endDate = null),
                ),
              ),
            ],
          ),
          if (!_isEdit)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 4),
              child: Text(
                widget.prefill?.fromEntryDate != null
                    ? 'This month is already recorded. Next: ${_fmt(_nextAfterEntry())}'
                    : 'First occurrence: ${_fmt(_firstOccurrence)}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 20),
          const _SectionLabel('When it is due'),
          _ModeTile(
            selected: _mode == 'auto',
            icon: Icons.bolt_rounded,
            title: 'Add automatically',
            subtitle: 'The transaction is recorded on the due date.',
            onTap: () => setState(() => _mode = 'auto'),
          ),
          const SizedBox(height: 8),
          _ModeTile(
            selected: _mode == 'remind',
            icon: Icons.notifications_active_outlined,
            title: 'Remind me to confirm',
            subtitle: 'Shows on the Dashboard until you Confirm or Skip it.',
            onTap: () => setState(() => _mode = 'remind'),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _noteCtrl,
            decoration: InputDecoration(
              hintText: 'Note (optional)',
              prefixIcon: Icon(Icons.notes_outlined, color: cs.onSurfaceVariant),
            ),
          ),
          if (_isEdit)
            Padding(
              padding: const EdgeInsets.only(top: 12, left: 4),
              child: Text(
                'Changes apply to future occurrences only. Transactions already recorded are not changed.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    ));
  }

  DateTime _nextAfterEntry() {
    final f = _firstOccurrence;
    final last = DateTime(f.year, f.month + 2, 0).day;
    return DateTime(f.year, f.month + 1, _dayOfMonth.clamp(1, last));
  }

  static String _fmt(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  void _pickCategory() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        minChildSize: 0.4,
        expand: false,
        builder: (_, scrollCtrl) => _RecurringCategorySheet(
          kind: _entryKind,
          scrollController: scrollCtrl,
          onSelected: (id, name) {
            setState(() {
              _categoryId = id;
              _categoryName = name;
            });
            Navigator.of(sheetCtx).pop();
          },
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onPick,
    this.onClear,
    this.firstDate,
  });

  final String label;
  final DateTime? value;
  final bool enabled;
  final ValueChanged<DateTime> onPick;
  final VoidCallback? onClear;
  final DateTime? firstDate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = value == null
        ? 'None'
        : '${value!.day}/${value!.month}/${value!.year}';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: !enabled
          ? null
          : () async {
              final now = DateTime.now();
              final first = firstDate ?? DateTime(2020);
              final initial = value ?? (now.isBefore(first) ? first : now);
              final picked = await showDatePicker(
                context: context,
                initialDate: initial.isBefore(first) ? first : initial,
                firstDate: first,
                lastDate: DateTime(now.year + 10, 12, 31),
              );
              if (picked != null) {
                onPick(DateTime(picked.year, picked.month, picked.day));
              }
            },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          enabled: enabled,
          suffixIcon: onClear != null
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'Clear',
                  onPressed: onClear,
                )
              : null,
        ),
        child: Text(
          text,
          style: TextStyle(color: enabled ? cs.onSurface : cs.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected ? cs.primaryContainer.withValues(alpha: 0.35) : null,
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant.withValues(alpha: 0.5),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? cs.primary : cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? cs.primary : cs.outline,
            ),
          ],
        ),
      ),
    );
  }
}

class _RecurringCategorySheet extends ConsumerStatefulWidget {
  const _RecurringCategorySheet({
    required this.kind,
    required this.scrollController,
    required this.onSelected,
  });

  final EntryKind kind;
  final ScrollController scrollController;
  final void Function(String id, String name) onSelected;

  @override
  ConsumerState<_RecurringCategorySheet> createState() => _RecurringCategorySheetState();
}

class _RecurringCategorySheetState extends ConsumerState<_RecurringCategorySheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final async = ref.watch(activeCategoriesProvider(widget.kind));
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error loading categories: $e')),
      data: (all) {
        // Recurring rules support Expense / Income only; keep exact kinds.
        final wanted = widget.kind == EntryKind.income ? 'income' : 'spending';
        final categories = all.where((c) => c.kind.toLowerCase() == wanted).toList();
        final q = _query.toLowerCase();
        final filtered = q.isEmpty
            ? categories
            : categories
                .where((c) =>
                    c.name.toLowerCase().contains(q) ||
                    (c.groupCode?.toLowerCase().contains(q) ?? false))
                .toList();
        return Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 44,
              height: 5,
              decoration: BoxDecoration(
                color: cs.outlineVariant.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search categories...',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text('No categories found',
                          style: TextStyle(color: cs.onSurfaceVariant)),
                    )
                  : ListView.builder(
                      controller: widget.scrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final c = filtered[i];
                        return ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: categoryIconColor(c.kind).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              categoryIcon(c.name, c.kind, c.groupCode),
                              color: categoryIconColor(c.kind),
                              size: 20,
                            ),
                          ),
                          title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: c.groupCode != null ? Text(c.groupCode!) : null,
                          onTap: () => widget.onSelected(c.id, c.name),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
