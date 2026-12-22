import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/category_icons.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/month.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../data/local/database.dart';
import '../../../domain/entities/entry.dart';
import '../../../domain/usecases/add_entry.dart';
import '../../../shared/widgets/pressable_scale.dart';
import '../../../core/services/recurring_service.dart';
import '../../recurring/presentation/recurring_rule_editor.dart';
import '../../recurring/providers/recurring_providers.dart';
import '../split/split_editor_screen.dart';
import '../receipts/receipt_section.dart';
import '../receipts/receipt_store.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../categorize/category_rules.dart';
import '../../categorize/category_rules_screen.dart';
import '../../household/household_role.dart';
import '../providers/transactions_providers.dart';
import '../duplicate_check.dart';

/// S5/S6 — Add / Edit Expense, Income, Adjustment (doc 09 S5, S6).
/// Hot path: Amount keypad hero → CategoryPicker → DatePicker → Note → Save.
/// Optimistic insert → queued sync. Target: <5 seconds total flow (doc 02 WF-1).
/// Values to pre-fill a NEW entry with (e.g. from a pasted bank SMS). The user
/// still reviews and saves; nothing is written until they tap Save.
class EntryPrefill {
  const EntryPrefill({this.amountPaise, this.note, this.date, this.categoryId, this.noDefaultCategory = false});

  /// When true and no category is given, leave the category empty so the user
  /// picks it, instead of silently using the first one in the list.
  final bool noDefaultCategory;
  final int? amountPaise;
  final String? note;
  final DateTime? date;
  final String? categoryId;
}

/// Exact rupee text for an amount in paise (no rounding): 45050 -> "450.50".
String rupeesText(int paise) {
  final sign = paise < 0 ? '-' : '';
  final abs = paise.abs();
  final r = abs ~/ 100;
  final p = abs % 100;
  return p == 0 ? '$sign$r' : '$sign$r.${p.toString().padLeft(2, '0')}';
}

class AddEntryScreen extends ConsumerStatefulWidget {
  final String? entryId; // null = new entry
  final String? initialKind;
  final EntryPrefill? prefill;

  const AddEntryScreen({super.key, this.entryId, this.initialKind, this.prefill});

  @override
  ConsumerState<AddEntryScreen> createState() => _AddEntryScreenState();
}

class _AddEntryScreenState extends ConsumerState<AddEntryScreen> {
  String _amountStr = '';
  String? _selectedCategoryId;
  String? _selectedCategoryName;
  // Default to current local date+time; time is preserved/editable
  DateTime _entryDate = DateTime.now();
  final _noteCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _amountFocusNode = FocusNode();
  EntryKind _kind = EntryKind.spending;
  bool _saving = false;
  // Recurring (new Expense / Income entries only)
  bool _repeatMonthly = false;
  // Account the money moves in/out of (null = no account).
  String? _accountId;
  // Receipt: id used for a NEW entry so its photo can be stored with it.
  final String _newEntryId = const Uuid().v4();
  Uint8List? _pendingReceipt;
  String _repeatMode = 'auto'; // 'auto' | 'remind'
  // Auto-categorisation (Tier 2 #11): a rule may pick the category from the
  // note, but never after the user chose one themselves or when editing.
  bool _categoryManual = false;
  String? _autoRulePattern;

  bool get _canRepeat =>
      _kind == EntryKind.spending || _kind == EntryKind.income;

  @override
  void initState() {
    super.initState();
    if (widget.initialKind != null) {
      _kind = _kindFromString(widget.initialKind!);
    }
    final prefill = widget.prefill;
    if (widget.entryId == null && prefill != null) {
      if (prefill.amountPaise != null && prefill.amountPaise! > 0) {
        _amountStr = rupeesText(prefill.amountPaise!);
        _amountCtrl.text = _amountStr;
      }
      if (prefill.note != null) _noteCtrl.text = prefill.note!;
      if (prefill.date != null) _entryDate = prefill.date!;
      if (prefill.categoryId != null) {
        _selectedCategoryId = prefill.categoryId;
        Future.microtask(_loadPrefillCategoryName);
      }
    }
    if (widget.entryId != null) {
      Future.microtask(() => _loadExistingEntry());
    } else {
      Future.microtask(() => _autoPreselectCategory());
      Future.microtask(() => _preselectAccount());
      // Auto-open keyboard on new entry so user can type immediately
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) _amountFocusNode.requestFocus();
      });
    }
    _noteCtrl.addListener(_applyRuleFromNote);
    // Keep _amountStr and _amountCtrl in sync when keyboard is dismissed
    _amountFocusNode.addListener(() {
      if (!_amountFocusNode.hasFocus) {
        final text = _amountCtrl.text.replaceAll(RegExp(r'[^0-9.]'), '');
        if (text != _amountStr) {
          setState(() => _amountStr = text);
        }
      }
    });
  }

  Future<void> _loadPrefillCategoryName() async {
    final id = widget.prefill?.categoryId;
    if (id == null) return;
    final db = ref.read(appDatabaseProvider);
    final cat = await (db.select(db.categoriesTable)..where((c) => c.id.equals(id))).getSingleOrNull();
    if (!mounted) return;
    setState(() {
      if (cat == null || cat.archivedAt != null) {
        // Category gone: fall back to the normal default.
        _selectedCategoryId = null;
        _selectedCategoryName = null;
        _autoPreselectCategory();
      } else {
        _selectedCategoryName = cat.name;
      }
    });
  }

  Future<void> _autoPreselectCategory() async {
    try {
      final categories = await ref.read(activeCategoriesProvider(_kind).future);
      final keepBlank = widget.entryId == null && (widget.prefill?.noDefaultCategory ?? false);
      if (categories.isNotEmpty && mounted && _selectedCategoryId == null && !keepBlank) {
        setState(() {
          _selectedCategoryId = categories.first.id;
          _selectedCategoryName = categories.first.name;
        });
      }
    } catch (_) {}
    _applyRuleFromNote();
  }

  /// Picks the category from a matching auto-categorisation rule while the
  /// user types a note (new Expense / Income only, never overrides a manual pick).
  void _applyRuleFromNote() {
    if (!mounted || widget.entryId != null || _categoryManual) return;
    if (_kind != EntryKind.spending && _kind != EntryKind.income) return;
    final matcher = ref.read(categoryMatcherProvider).valueOrNull;
    if (matcher == null || matcher.isEmpty) return;
    final rule = matcher.match(_noteCtrl.text, _kind.name);
    if (rule == null) {
      if (_autoRulePattern != null) setState(() => _autoRulePattern = null);
      return;
    }
    if (rule.categoryId == _selectedCategoryId && rule.pattern == _autoRulePattern) return;
    final cats = ref.read(activeCategoriesProvider(_kind)).valueOrNull ?? const <CategoriesTableData>[];
    final cat = cats.where((c) => c.id == rule.categoryId).firstOrNull;
    if (cat == null) return; // category archived / not loaded: leave as is
    setState(() {
      _selectedCategoryId = cat.id;
      _selectedCategoryName = cat.name;
      _autoRulePattern = rule.pattern;
    });
  }

  Future<void> _makeRuleFromEntry() async {
    final saved = await showCategoryRuleEditor(
      context,
      initialPattern: _noteCtrl.text,
      initialKind: _kind.name,
      initialCategoryId: _selectedCategoryId,
    );
    if (saved && mounted) {
      AppFeedback.showSuccess(context, 'Rule saved. Matching notes will pick this category.');
    }
  }

  /// New entries default to the first active account so the money is
  /// reflected in an account balance (keeps month-close reconciliation right).
  Future<void> _preselectAccount() async {
    try {
      final accounts = await ref.read(activeAccountsProvider.future);
      if (accounts.isNotEmpty && mounted && _accountId == null) {
        setState(() => _accountId = accounts.first.id);
      }
    } catch (_) {}
  }

  Future<void> _loadExistingEntry() async {
    final db = ref.read(appDatabaseProvider);
    final entry = await db.entryDao.getById(widget.entryId!);
    if (entry != null && mounted) {
      final category = await (db.select(db.categoriesTable)..where((c) => c.id.equals(entry.categoryId))).getSingleOrNull();
      // Exact amount: rounding to whole rupees here would silently change the
      // saved amount when the user edits only the note or category.
      final amountStr = rupeesText(entry.amountPaise);
      setState(() {
        _amountStr = amountStr;
        _amountCtrl.text = amountStr;
        _selectedCategoryId = entry.categoryId;
        _selectedCategoryName = category?.name ?? entry.categoryId;
        _entryDate = entry.entryDate.toLocal();
        _noteCtrl.text = entry.note ?? '';
        _accountId = entry.accountId;
        _kind = _kindFromString(entry.kind);
        _categoryManual = true;
      });
    }
  }

  EntryKind _kindFromString(String s) {
    return switch (s) {
      'income' => EntryKind.income,
      'incomeDeduction' => EntryKind.incomeDeduction,
      'adjustment' => EntryKind.adjustment,
      'protection' => EntryKind.protection,
      'saving' => EntryKind.saving,
      _ => EntryKind.spending,
    };
  }

  String get _kindLabel => switch (_kind) {
        EntryKind.income || EntryKind.incomeDeduction => 'Income',
        EntryKind.spending => 'Expense',
        EntryKind.adjustment => 'Adjustment',
        EntryKind.protection => 'Protection',
        EntryKind.saving => 'Saving',
      };
  
  static const double _maxAmountRupees = 99999999999.99;

  bool get _isAmountTooLarge {
    if (_amountStr.isEmpty) return false;
    final val = double.tryParse(_amountStr);
    return val == null || !val.isFinite || val > _maxAmountRupees;
  }

  Money? get _parsedAmount {
    if (_amountStr.isEmpty) return null;
    try {
      final val = double.parse(_amountStr);
      if (!val.isFinite || val > _maxAmountRupees) return null;
      return Money.fromRupees(val);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    if (_isAmountTooLarge) {
      AppFeedback.showWarning(
        context,
        'Maximum allowed amount is ₹99,99,99,99,999.99.',
      );
      return;
    }
    if (_parsedAmount == null || _parsedAmount!.isZero) {
      AppFeedback.showWarning(context, 'Please enter an amount greater than zero.');
      return;
    }

    if (_selectedCategoryId == null) {
      AppFeedback.showWarning(context, 'Please select a category.');
      return;
    }

    // A new entry that looks like one already entered today: ask first. The
    // user can still add it (two coffees of the same price are real).
    if (widget.entryId == null) {
      if (_saving) return;
      setState(() => _saving = true); // blocks a second tap while we ask
      final dup = await _findDuplicate();
      if (!mounted) return;
      if (dup != null) {
        final addAnyway = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Possible duplicate'),
            content: Text(
              'You already added ${MoneyFormatter.formatCompact(Money(dup.amountPaise))} '
              'in this category on ${dup.date.day}/${dup.date.month}/${dup.date.year}. '
              'Add this one as well?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Add anyway'),
              ),
            ],
          ),
        );
        if (addAnyway != true || !mounted) {
          if (mounted) setState(() => _saving = false);
          return;
        }
      }
    }

    setState(() => _saving = true);

    final draft = EntryDraft(
      id: widget.entryId == null ? _newEntryId : null,
      categoryId: _selectedCategoryId!,
      kind: _kind,
      entryDate: _entryDate,
      amount: _parsedAmount!,
      note: _noteCtrl.text.isEmpty ? null : _noteCtrl.text,
      accountId: _accountId,
    );

    final bool success;
    if (widget.entryId != null) {
      success = await ref
          .read(addEntryControllerProvider.notifier)
          .updateEntry(widget.entryId!, draft);
    } else {
      success = await ref
          .read(addEntryControllerProvider.notifier)
          .addEntry(draft);
    }

    if (mounted) {
      setState(() => _saving = false);
      if (success) {
        var message = '$_kindLabel saved successfully!';
        final pendingReceipt = _pendingReceipt;
        if (widget.entryId == null && pendingReceipt != null) {
          try {
            await ref.read(receiptStoreProvider).save(_newEntryId, pendingReceipt);
          } catch (_) {
            // The transaction is saved; only the photo failed.
            if (mounted) AppFeedback.showWarning(context, 'Saved, but the receipt photo could not be stored.');
          }
          if (!mounted) return;
        }
        if (widget.entryId == null && _repeatMonthly && _canRepeat) {
          final repeated = await _createRepeatRule(draft);
          if (!mounted) return;
          message = repeated
              ? '$_kindLabel saved · repeats monthly on day ${_entryDate.day}'
              : '$_kindLabel saved, but the monthly repeat could not be set up';
        }
        ref.read(selectedMonthProvider.notifier).select(YearMonth.fromDate(_entryDate));
        AppFeedback.showSuccess(context, message);
        context.pop(true);
      } else {
        final err = ref.read(addEntryControllerProvider).error;
        AppFeedback.showError(context, 'Failed to save entry', error: err);
      }
    }
  }

  /// An entry already saved on the same day with the same category and amount,
  /// or null. Any problem reading the database means "no warning".
  Future<ExistingEntry?> _findDuplicate() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final rows = await db.entryDao.getMonth(
        YearMonth.fromDate(_entryDate).toString(),
        householdId: ref.read(recurringHouseholdIdProvider),
      );
      return findLikelyDuplicate(
        categoryId: _selectedCategoryId!,
        amountPaise: _parsedAmount!.paise,
        date: _entryDate,
        existing: [
          for (final r in rows)
            ExistingEntry(
              id: r.id,
              categoryId: r.categoryId,
              amountPaise: r.amountPaise,
              date: r.entryDate,
              parentId: r.parentId,
            ),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// Creates the monthly rule for a just-saved entry. The entry's own month
  /// counts as done, so the first generated occurrence is next month.
  Future<bool> _createRepeatRule(EntryDraft draft) async {
    try {
      await ref.read(recurringServiceProvider).createRule(
            householdId: ref.read(recurringHouseholdIdProvider),
            kind: _kind == EntryKind.income ? 'income' : 'spending',
            categoryId: draft.categoryId,
            amountPaise: draft.amount.paise,
            note: draft.note,
            dayOfMonth: _entryDate.day,
            startDate: DateTime(_entryDate.year, _entryDate.month, _entryDate.day),
            accountId: _accountId,
            mode: _repeatMode,
            fromEntryDate: _entryDate,
          );
      return true;
    } catch (e) {
      debugPrint('[AddEntry] Failed to create recurring rule: $e');
      return false;
    }
  }

  Future<void> _openSplit() async {
    final changed = await openSplitEditor(context, widget.entryId!);
    // The split editor changed this entry's amount/category; close the stale editor.
    if (changed && mounted) context.pop();
  }

  Future<void> _makeRecurring() async {
    final names = ref.read(recurringCategoryNamesProvider).valueOrNull ?? const {};
    await openRecurringRuleEditor(
      context,
      prefill: RecurringPrefill(
        kind: _kind == EntryKind.income ? 'income' : 'spending',
        categoryId: _selectedCategoryId,
        categoryName: _selectedCategoryName ?? names[_selectedCategoryId],
        amountPaise: _parsedAmount?.paise,
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
        fromEntryDate: _entryDate,
        accountId: _accountId,
      ),
    );
  }

  @override
  void dispose() {
    _noteCtrl.removeListener(_applyRuleFromNote);
    _noteCtrl.dispose();
    _amountCtrl.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Keep the rule matcher loaded; if it finishes loading after the user has
    // already typed a note, apply it then.
    ref.listen(categoryMatcherProvider, (_, __) => _applyRuleFromNote());
    final canEdit = ref.watch(householdRoleProvider).canEdit;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entryId != null ? 'Edit $_kindLabel' : 'Add $_kindLabel'),
        actions: [
          if (widget.entryId != null && _canRepeat && canEdit)
            IconButton(
              tooltip: 'Split',
              icon: const Icon(Icons.call_split_rounded),
              onPressed: _saving ? null : _openSplit,
            ),
          if (widget.entryId != null && _canRepeat && canEdit)
            IconButton(
              tooltip: 'Make recurring',
              icon: const Icon(Icons.event_repeat_rounded),
              onPressed: _saving ? null : _makeRecurring,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _saving || !canEdit ? null : _save,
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
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!canEdit)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'You have view-only access to this household, so this cannot be saved.',
                  style: TextStyle(color: cs.onSecondaryContainer),
                ),
              ),
            // ─── Kind switcher / Context Banner ─────────────────────────────
            if (widget.initialKind != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_rounded, size: 18, color: cs.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Category Context: $_kindLabel',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: cs.primary,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (_selectedCategoryName != null)
                      Chip(
                        label: Text(
                          _selectedCategoryName!,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<EntryKind>(
                    style: ButtonStyle(
                      shape: WidgetStateProperty.all(
                        RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(value: EntryKind.spending, label: Text('Expense')),
                      ButtonSegment(value: EntryKind.income, label: Text('Income')),
                      ButtonSegment(value: EntryKind.protection, label: Text('Protection')),
                      ButtonSegment(value: EntryKind.saving, label: Text('Saving')),
                      ButtonSegment(value: EntryKind.adjustment, label: Text('Adjust')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => setState(() {
                      _kind = s.first;
                      _selectedCategoryId = null;
                      _selectedCategoryName = null;
                      _categoryManual = false;
                      _autoRulePattern = null;
                      _autoPreselectCategory();
                    }),
                  ),
                ),
              ),

            // ─── Amount field (phone keyboard) ───────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '₹',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _amountCtrl,
                      focusNode: _amountFocusNode,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [AppInputFormatters.positiveDecimal()],
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.displayLarge?.copyWith(
                        color: _amountStr.isEmpty
                            ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                            : cs.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: 38,
                      ),
                      decoration: InputDecoration(
                        hintText: '0.00',
                        hintStyle: Theme.of(context).textTheme.displayLarge?.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                          fontWeight: FontWeight.w800,
                          fontSize: 38,
                        ),
                        errorText: _isAmountTooLarge
                            ? 'Maximum amount is ₹99,99,99,99,999.99'
                            : null,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: cs.primary, width: 2),
                        ),
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (v) {
                        final filtered = v.replaceAll(RegExp(r'[^0-9.]'), '');
                        if (filtered != v) {
                          _amountCtrl.text = filtered;
                          _amountCtrl.selection = TextSelection.collapsed(
                            offset: filtered.length,
                          );
                        }
                        setState(() => _amountStr = filtered);
                      },
                      onTap: () {
                        _amountCtrl.selection = TextSelection(
                          baseOffset: 0,
                          extentOffset: _amountCtrl.text.length,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),

            // ─── Category picker ─────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: PressableScale(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _showCategoryPicker(context),
                child: OutlinedButton.icon(
                  onPressed: () => _showCategoryPicker(context),
                  icon: Icon(Icons.category_outlined, color: cs.primary),
                  label: Text(
                    _selectedCategoryName ?? 'Select Category *',
                    style: TextStyle(
                      color: _selectedCategoryName != null ? cs.onSurface : cs.onSurfaceVariant,
                      fontWeight: _selectedCategoryName != null ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    alignment: Alignment.centerLeft,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ),
            if (_autoRulePattern != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 14, color: cs.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Picked by your rule "$_autoRulePattern". Tap the category to change it.',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),

            // ─── Account ─────────────────────────────────────────────────────
            _AccountSelector(
              value: _accountId,
              onChanged: (v) => setState(() => _accountId = v),
            ),
            const SizedBox(height: 8),

            // ─── Date & Time picker ──────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Text(
                widget.entryId != null ? 'Recorded Date & Time' : 'Transaction Date & Time',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: PressableScale(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _pickDate(context),
                      child: OutlinedButton.icon(
                        onPressed: () => _pickDate(context),
                        icon: Icon(Icons.calendar_today_outlined, size: 18, color: cs.primary),
                        label: Text(
                          _formatDateOnly(_entryDate),
                          style: const TextStyle(fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: PressableScale(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _pickTime(context),
                      child: OutlinedButton.icon(
                        onPressed: () => _pickTime(context),
                        icon: Icon(Icons.access_time_rounded, size: 18, color: cs.primary),
                        label: Text(
                          _formatTimeOnly(_entryDate),
                          style: const TextStyle(fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // ─── Note ────────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: TextField(
                controller: _noteCtrl,
                decoration: InputDecoration(
                  hintText: 'Add Note (optional)',
                  prefixIcon: Icon(Icons.notes_outlined, color: cs.onSurfaceVariant),
                  suffixIcon: _canRepeat
                      ? ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _noteCtrl,
                          builder: (_, v, __) => v.text.trim().length < minPatternLength || _selectedCategoryId == null
                              ? const SizedBox.shrink()
                              : IconButton(
                                  tooltip: 'Always use this category for this note',
                                  icon: Icon(Icons.auto_awesome_outlined, color: cs.primary),
                                  onPressed: _makeRuleFromEntry,
                                ),
                        )
                      : null,
                ),
                minLines: 1,
                maxLines: 3,
                maxLength: 200,
                textCapitalization: TextCapitalization.sentences,
              ),
            ),

            // ─── Receipt photo ───────────────────────────────────────────────
            ReceiptSection(
              entryId: widget.entryId ?? _newEntryId,
              isSaved: widget.entryId != null,
              pendingBytes: _pendingReceipt,
              onPendingChanged: (b) => setState(() => _pendingReceipt = b),
            ),

            // ─── Repeat monthly (new Expense / Income only) ──────────────────
            if (widget.entryId == null && _canRepeat) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
                  ),
                  child: Column(
                    children: [
                      SwitchListTile(
                        secondary: Icon(Icons.event_repeat_rounded, color: cs.primary),
                        title: const Text('Repeat monthly',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          _repeatMonthly
                              ? 'Every month on day ${_entryDate.day}'
                              : 'Rent, salary, SIP, EMI, subscriptions',
                        ),
                        value: _repeatMonthly,
                        onChanged: (v) => setState(() => _repeatMonthly = v),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      if (_repeatMonthly)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(
                                  value: 'auto',
                                  icon: Icon(Icons.bolt_rounded),
                                  label: Text('Auto-add'),
                                ),
                                ButtonSegment(
                                  value: 'remind',
                                  icon: Icon(Icons.notifications_active_outlined),
                                  label: Text('Remind me'),
                                ),
                              ],
                              selected: {_repeatMode},
                              onSelectionChanged: (s) => setState(() => _repeatMode = s.first),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatDateOnly(DateTime d) {
    final today = DateTime.now();
    if (d.year == today.year && d.month == today.month && d.day == today.day) {
      return 'Today';
    }
    final yesterday = today.subtract(const Duration(days: 1));
    if (d.year == yesterday.year && d.month == yesterday.month && d.day == yesterday.day) {
      return 'Yesterday';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  String _formatTimeOnly(DateTime d) {
    final hour = d.hour;
    final minute = d.minute;
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
    final minuteStr = minute.toString().padLeft(2, '0');
    return '$displayHour:$minuteStr $period';
  }

  Future<void> _pickDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _entryDate.isAfter(DateTime(now.year + 5))
          ? DateTime(now.year + 5)
          : (_entryDate.isBefore(DateTime(2020)) ? DateTime(2020) : _entryDate),
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5, 12, 31),
    );
    if (picked != null) {
      setState(() {
        // Preserve the current time when only changing the date
        _entryDate = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _entryDate.hour,
          _entryDate.minute,
          _entryDate.second,
        );
      });
    }
  }

  Future<void> _pickTime(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _entryDate.hour, minute: _entryDate.minute),
    );
    if (picked != null) {
      setState(() {
        _entryDate = DateTime(
          _entryDate.year,
          _entryDate.month,
          _entryDate.day,
          picked.hour,
          picked.minute,
        );
      });
    }
  }

  void _showCategoryPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        minChildSize: 0.4,
        expand: false,
        builder: (_, scrollCtrl) => _CategoryPickerSheet(
          kind: _kind,
          onSelected: (id, name, catKind) {
            final parsedKind = EntryKind.values.firstWhere(
              (k) => k.name == catKind,
              orElse: () => _kind,
            );
            setState(() {
              _selectedCategoryId = id;
              _selectedCategoryName = name;
              _kind = parsedKind;
              _categoryManual = true;
              _autoRulePattern = null;
            });
            Navigator.pop(context);
          },
          scrollController: scrollCtrl,
        ),
      ),
    );
  }
}

// ─── Category Picker Sheet ────────────────────────────────────────────────────

class _CategoryPickerSheet extends ConsumerStatefulWidget {
  final EntryKind kind;
  final void Function(String id, String name, String kind) onSelected;
  final ScrollController scrollController;

  const _CategoryPickerSheet({
    required this.kind,
    required this.onSelected,
    required this.scrollController,
  });

  @override
  ConsumerState<_CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends ConsumerState<_CategoryPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(activeCategoriesProvider(widget.kind));
    final cs = Theme.of(context).colorScheme;

    return categoriesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, stack) => Center(child: Text('Error loading categories: $err')),
      data: (categories) {
        // Detect duplicates by groupCode+name for debug visibility.
        // We do NOT silently drop them — instead we track which names collide
        // and show a distinguishing detail (last 8 chars of ID) on duplicates.
        final seenKeys = <String>{};
        final duplicateKeys = <String>{};
        for (final c in categories) {
          final key = '${c.groupCode}_${c.name.toLowerCase()}';
          if (!seenKeys.add(key)) {
            duplicateKeys.add(key);
            assert(() {
              // ignore: avoid_print
              debugPrint(
                '[CategoryPicker] ⚠️ Duplicate detected: name="${c.name}" '
                'groupCode="${c.groupCode}" ids overlap — '
                'showing both with ID suffix to distinguish.',
              );
              return true;
            }());
          }
        }

        final filtered = categories.where((c) {
          if (_query.isEmpty) return true;
          return c.name.toLowerCase().contains(_query.toLowerCase()) ||
              (c.groupCode?.toLowerCase().contains(_query.toLowerCase()) ?? false);
        }).toList();

        return Column(
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search categories...',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                controller: widget.scrollController,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final cat = filtered[i];
                  final catKey = '${cat.groupCode}_${cat.name.toLowerCase()}';
                  final isDuplicate = duplicateKeys.contains(catKey);
                  // For duplicates: show last 6 chars of ID as a subtle disambiguator
                  final idSuffix = isDuplicate
                      ? ' · ${cat.id.length > 6 ? cat.id.substring(cat.id.length - 6) : cat.id}'
                      : '';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: PressableScale(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => widget.onSelected(cat.id, cat.name, cat.kind),
                      child: ListTile(
                        title: Text(
                          cat.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: cat.groupCode != null || isDuplicate
                            ? Text(
                                '${cat.groupCode ?? ''}$idSuffix',
                                style: TextStyle(
                                  color: isDuplicate
                                      ? cs.error.withValues(alpha: 0.7)
                                      : cs.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              )
                            : null,
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: categoryIconColor(cat.kind).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            categoryIcon(cat.name, cat.kind, cat.groupCode),
                            color: categoryIconColor(cat.kind),
                            size: 20,
                          ),
                        ),
                        onTap: () => widget.onSelected(cat.id, cat.name, cat.kind),
                      ),
                    ),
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

// ─── Account selector ─────────────────────────────────────────────────────────

/// Picks the bank / cash account this transaction belongs to. Income adds to
/// that account's balance and expenses reduce it (existing balance rules).
class _AccountSelector extends ConsumerWidget {
  const _AccountSelector({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final accounts = ref.watch(activeAccountsProvider).valueOrNull ?? const <AccountsTableData>[];
    // Keep a value that is no longer active selectable, so editing an old
    // entry never silently changes its account.
    final known = value == null || accounts.any((a) => a.id == value);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: DropdownButtonFormField<String?>(
        key: ValueKey('acct-$value-${accounts.length}'),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: 'Account',
          prefixIcon: Icon(Icons.account_balance_wallet_outlined, color: cs.primary),
          helperText: accounts.isEmpty ? 'Add a bank or cash account in More → Accounts' : null,
        ),
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('No account')),
          for (final a in accounts)
            DropdownMenuItem<String?>(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
          if (!known)
            DropdownMenuItem<String?>(value: value, child: const Text('Inactive account')),
        ],
        onChanged: onChanged,
      ),
    );
  }
}
