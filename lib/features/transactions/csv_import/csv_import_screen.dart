import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/money.dart';
import '../../../data/local/database.dart';
import '../../../domain/entities/entry.dart';
import '../../auth/providers/auth_providers.dart';
import '../../categorize/category_rules.dart';
import '../../categorize/category_rules_screen.dart';
import '../providers/transactions_providers.dart';
import 'csv_import_parser.dart';
import 'csv_import_service.dart';
import '../../household/household_role.dart';
import '../../../core/theme/app_reveal.dart';

const _maxFileBytes = 10 * 1024 * 1024; // 10 MB

final _importAccountsProvider = StreamProvider.autoDispose<List<AccountsTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final hh = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.accountDao.watchActiveAccounts(householdId: hh);
});

/// Import bank-statement CSV: pick → map columns → preview → import.
class CsvImportScreen extends ConsumerStatefulWidget {
  const CsvImportScreen({super.key});

  @override
  ConsumerState<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends ConsumerState<CsvImportScreen> {
  String? _fileName;
  List<List<String>> _rows = const [];
  bool _busy = false;

  // Mapping
  bool _hasHeader = true;
  int _dateCol = -1;
  int _descCol = -1;
  AmountLayout _layout = AmountLayout.signed;
  int _amountCol = -1;
  int _debitCol = -1;
  int _creditCol = -1;
  int _typeCol = -1;
  bool _positiveIsExpense = false;
  CsvDateFormat _dateFormat = CsvDateFormat.dmy;
  String? _spendingCat;
  String? _incomeCat;
  String? _accountId;

  // Preview
  List<PreviewRow>? _preview;

  String get _householdId => ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';
  String get _userId => ref.read(authStateProvider).valueOrNull?.userId ?? 'local-user';

  int get _columnCount => _rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);

  List<String> get _columnLabels {
    final n = _columnCount;
    final header = _rows.isNotEmpty ? _rows.first : const <String>[];
    return [
      for (var i = 0; i < n; i++)
        _hasHeader && i < header.length && header[i].trim().isNotEmpty
            ? header[i].trim()
            : 'Column ${i + 1}',
    ];
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'txt'],
      withData: true,
    );
    final file = result?.files.single;
    if (file == null || !mounted) return;
    final bytes = file.bytes;
    if (bytes == null) {
      AppFeedback.showError(context, 'Could not read that file.');
      return;
    }
    if (bytes.length > _maxFileBytes) {
      AppFeedback.showWarning(context, 'File is larger than 10 MB. Split it into smaller files.');
      return;
    }
    setState(() => _busy = true);
    try {
      final text = utf8.decode(bytes, allowMalformed: true);
      final rows = await compute(parseCsv, text);
      if (!mounted) return;
      if (rows.isEmpty) {
        setState(() => _busy = false);
        AppFeedback.showWarning(context, 'The file has no rows.');
        return;
      }
      setState(() {
        _fileName = file.name;
        _rows = rows;
        _preview = null;
        _busy = false;
        _autoMap();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.showError(context, 'Could not read the CSV file', error: e);
    }
  }

  void _autoMap() {
    final header = _rows.first;
    _dateCol = guessColumn(header, const ['txn date', 'transaction date', 'value date', 'date']);
    _descCol = guessColumn(header, const ['narration', 'description', 'particulars', 'details', 'remarks', 'merchant'],
        exclude: {_dateCol});
    _debitCol = guessColumn(header, const ['withdrawal', 'debit', 'dr amount']);
    _creditCol = guessColumn(header, const ['deposit', 'credit', 'cr amount']);
    _amountCol = guessColumn(header, const ['amount', 'amt'], exclude: {_debitCol, _creditCol});
    _typeCol = guessColumn(header, const ['dr/cr', 'cr/dr', 'type'], exclude: {_dateCol, _descCol});
    _layout = (_debitCol >= 0 && _creditCol >= 0) ? AmountLayout.debitCredit : AmountLayout.signed;
    _hasHeader = _dateCol >= 0 || _descCol >= 0;
    if (_dateCol < 0) _dateCol = 0;
    if (_descCol < 0) _descCol = _columnCount > 1 ? 1 : 0;
  }

  String? _mappingError() {
    if (_layout == AmountLayout.signed && _amountCol < 0) return 'Choose the Amount column.';
    if (_layout == AmountLayout.debitCredit && (_debitCol < 0 || _creditCol < 0)) {
      return 'Choose both the Debit and the Credit columns.';
    }
    if (_spendingCat == null || _incomeCat == null) {
      return 'Choose a category for expenses and one for income.';
    }
    return null;
  }

  Future<void> _buildPreview() async {
    final err = _mappingError();
    if (err != null) {
      AppFeedback.showWarning(context, err);
      return;
    }
    setState(() => _busy = true);
    final mapping = CsvMapping(
      hasHeader: _hasHeader,
      dateCol: _dateCol,
      descriptionCol: _descCol,
      dateFormat: _dateFormat,
      layout: _layout,
      amountCol: _amountCol < 0 ? null : _amountCol,
      debitCol: _debitCol < 0 ? null : _debitCol,
      creditCol: _creditCol < 0 ? null : _creditCol,
      typeCol: _typeCol < 0 ? null : _typeCol,
      positiveIsExpense: _positiveIsExpense,
    );
    try {
      final mapped = await compute(mapRowsInIsolate, (_rows, mapping));
      CategoryMatcher? matcher;
      try {
        matcher = await loadCategoryMatcher(ref.read(appDatabaseProvider), _householdId);
      } catch (_) {
        matcher = null; // rules are optional; import still works with defaults
      }
      final preview = await ref
          .read(csvImportServiceProvider)
          .annotate(mapped, householdId: _householdId, matcher: matcher);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.showError(context, 'Could not read the rows', error: e);
    }
  }

  Future<void> _import() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final preview = _preview;
    if (preview == null) return;
    final selected = preview.where((p) => p.include && p.importable).toList();
    if (selected.isEmpty) {
      AppFeedback.showWarning(context, 'No rows selected.');
      return;
    }
    final out = selected.where((p) => p.row.kind == 'spending').fold<int>(0, (s, p) => s + p.row.amountPaise);
    final inn = selected.where((p) => p.row.kind == 'income').fold<int>(0, (s, p) => s + p.row.amountPaise);
    final ok = await AppFeedback.showConfirmDialog(
      context,
      title: 'Import ${selected.length} transactions?',
      message: 'Expenses: ${MoneyFormatter.format(Money(out))}\n'
          'Income: ${MoneyFormatter.format(Money(inn))}\n\n'
          'Check these totals against your statement before importing.',
      confirmLabel: 'Import',
      isDestructive: false,
      icon: Icons.file_download_outlined,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final summary = await ref.read(csvImportServiceProvider).import(
            rows: preview,
            householdId: _householdId,
            userId: _userId,
            spendingCategoryId: _spendingCat!,
            incomeCategoryId: _incomeCat!,
            accountId: _accountId,
          );
      ref.read(syncServiceProvider).triggerSync();
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Import finished'),
          content: Text(
            'Imported: ${summary.imported}\n'
            'Skipped: ${summary.skipped}\n'
            'Failed: ${summary.failed}',
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Done'))],
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.showError(context, 'Import failed. Nothing after the error was saved.', error: e);
    }
  }

  /// Android back: from the preview go back to the column mapping instead of
  /// leaving the import; never leave while an import is being written.
  Widget _guard(Widget child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || _busy) return;
          if (_preview != null) {
            setState(() => _preview = null);
          } else {
            Navigator.of(context).pop();
          }
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return _guard(Scaffold(
      appBar: AppBar(
        title: Text(preview == null ? 'Import CSV' : 'Preview import'),
        leading: preview == null
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to mapping',
                onPressed: _busy ? null : () => setState(() => _preview = null),
              ),
      ),
      bottomNavigationBar: preview == null ? null : _previewBar(preview),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : (preview == null ? _mappingView(context) : _previewView(context, preview)),
    ));
  }

  // ── Mapping ───────────────────────────────────────────────────────────────

  Widget _mappingView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labels = _columnLabels;
    final spendCats = ref.watch(activeCategoriesProvider(EntryKind.spending)).valueOrNull ?? const [];
    final incomeCats = ref.watch(activeCategoriesProvider(EntryKind.income)).valueOrNull ?? const [];
    final accounts = ref.watch(_importAccountsProvider).valueOrNull ?? const [];

    final spendOnly = spendCats.where((c) => c.kind.toLowerCase() == 'spending').toList();
    final incomeOnly = incomeCats.where((c) => c.kind.toLowerCase() == 'income').toList();
    if (_spendingCat != null && !spendOnly.any((c) => c.id == _spendingCat)) _spendingCat = null;
    if (_incomeCat != null && !incomeOnly.any((c) => c.id == _incomeCat)) _incomeCat = null;

    Widget colDropdown(String label, int value, ValueChanged<int> onChanged, {bool optional = false}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<int>(
          key: ValueKey('$label-$value-${labels.length}-$_hasHeader'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            if (optional) const DropdownMenuItem(value: -1, child: Text('— None —')),
            if (!optional && value < 0) const DropdownMenuItem(value: -1, child: Text('Choose…')),
            for (var i = 0; i < labels.length; i++)
              DropdownMenuItem(value: i, child: Text(labels[i], overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => onChanged(v ?? -1)),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: AppReveal.stagger([
        OutlinedButton.icon(
          onPressed: _pickFile,
          icon: const Icon(Icons.upload_file_rounded),
          label: Text(_fileName == null ? 'Choose CSV file' : 'Change file'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        if (_fileName == null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'Export your bank statement as CSV, then choose it here. You will match the columns '
              'and check every row before anything is saved.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        if (_fileName != null) ...[
          const SizedBox(height: 8),
          Text('$_fileName · ${_rows.length} lines', style: TextStyle(color: cs.onSurfaceVariant)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('First line is a header'),
            value: _hasHeader,
            onChanged: (v) => setState(() => _hasHeader = v),
          ),
          const SizedBox(height: 4),
          colDropdown('Date column', _dateCol, (v) => _dateCol = v),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<CsvDateFormat>(
              initialValue: _dateFormat,
              decoration: const InputDecoration(labelText: 'Date order'),
              items: const [
                DropdownMenuItem(value: CsvDateFormat.dmy, child: Text('Day / Month / Year (31/10/2026)')),
                DropdownMenuItem(value: CsvDateFormat.mdy, child: Text('Month / Day / Year (10/31/2026)')),
                DropdownMenuItem(value: CsvDateFormat.ymd, child: Text('Year-Month-Day (2026-10-31)')),
              ],
              onChanged: (v) => setState(() => _dateFormat = v ?? _dateFormat),
            ),
          ),
          colDropdown('Description column', _descCol, (v) => _descCol = v),
          SegmentedButton<AmountLayout>(
            segments: const [
              ButtonSegment(value: AmountLayout.signed, label: Text('One amount column')),
              ButtonSegment(value: AmountLayout.debitCredit, label: Text('Debit + Credit')),
            ],
            selected: {_layout},
            onSelectionChanged: (s) => setState(() => _layout = s.first),
          ),
          const SizedBox(height: 12),
          if (_layout == AmountLayout.signed) ...[
            colDropdown('Amount column', _amountCol, (v) => _amountCol = v),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Positive amounts are expenses'),
              subtitle: const Text('Off: negative = expense, positive = income. Dr/Cr markers always win.'),
              value: _positiveIsExpense,
              onChanged: (v) => setState(() => _positiveIsExpense = v),
            ),
          ] else ...[
            colDropdown('Debit (money out) column', _debitCol, (v) => _debitCol = v),
            colDropdown('Credit (money in) column', _creditCol, (v) => _creditCol = v),
          ],
          colDropdown('Type column (Dr/Cr)', _typeCol, (v) => _typeCol = v, optional: true),
          const Divider(height: 24),
          DropdownButtonFormField<String>(
            initialValue: _spendingCat,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Category for expenses',
              helperText: 'Used when none of your auto-categorise rules match',
            ),
            items: [for (final c in spendOnly) DropdownMenuItem(value: c.id, child: Text(c.name))],
            onChanged: (v) => setState(() => _spendingCat = v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _incomeCat,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Category for income',
              helperText: 'Used when none of your auto-categorise rules match',
            ),
            items: [for (final c in incomeOnly) DropdownMenuItem(value: c.id, child: Text(c.name))],
            onChanged: (v) => setState(() => _incomeCat = v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _accountId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Account (optional)'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('No account')),
              for (final a in accounts) DropdownMenuItem<String?>(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) => setState(() => _accountId = v),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              'Choosing an account changes its balance by the imported amounts.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _buildPreview,
            icon: const Icon(Icons.preview_rounded),
            label: const Text('Preview'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          ),
        ],
      ]),
    );
  }

  // ── Preview ───────────────────────────────────────────────────────────────

  Widget _previewBar(List<PreviewRow> preview) {
    final n = preview.where((p) => p.include && p.importable).length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton.icon(
          onPressed: _busy || n == 0 ? null : _import,
          icon: const Icon(Icons.file_download_done_rounded),
          label: Text('Import $n'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
      ),
    );
  }

  Widget _previewView(BuildContext context, List<PreviewRow> preview) {
    final cs = Theme.of(context).colorScheme;
    final invalid = preview.where((p) => !p.row.isValid).length;
    final dups = preview.where((p) => p.row.isValid && p.duplicate != DuplicateLevel.none).length;
    final closed = preview.where((p) => p.row.isValid && p.monthClosed).length;
    final ready = preview.where((p) => p.include && p.importable).length;
    final byRule = preview.where((p) => p.importable && p.ruleCategoryId != null).length;
    final catNames = {
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.spending)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.income)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
    };

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: preview.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text('$ready selected')),
                if (dups > 0) Chip(label: Text('$dups possible duplicates')),
                if (invalid > 0) Chip(label: Text('$invalid invalid')),
                if (closed > 0) Chip(label: Text('$closed in closed months')),
                if (byRule > 0) Chip(avatar: const Icon(Icons.auto_awesome_rounded, size: 16), label: Text('$byRule categorised by rules')),
                Text(
                  'Long-press a row to make a rule from its description.',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          );
        }
        final p = preview[i - 1];
        final r = p.row;
        final warnings = <String>[
          ...r.errors,
          if (p.monthClosed) 'Month is closed',
          if (p.duplicate == DuplicateLevel.exact) 'Already recorded',
          if (p.duplicate == DuplicateLevel.inFile) 'Repeated in this file',
          if (p.duplicate == DuplicateLevel.possible) 'Possible duplicate (same day & amount)',
        ];
        final isIncome = r.kind == 'income';
        final dateText = r.date == null ? '—' : '${r.date!.day}/${r.date!.month}/${r.date!.year}';
        final catId = p.ruleCategoryId ?? (isIncome ? _incomeCat : _spendingCat);
        final catText = catId == null ? '' : ' · ${catNames[catId] ?? 'Category'}${p.ruleCategoryId != null ? ' (rule)' : ''}';
        return GestureDetector(
          onLongPress: r.isValid && r.kind != null ? () => _ruleFromRow(p) : null,
          child: CheckboxListTile(
          key: ValueKey(r.line),
          value: p.importable && p.include,
          onChanged: p.importable ? (v) => setState(() => p.include = v ?? false) : null,
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
          title: Text(
            r.description.isEmpty ? '(no description)' : r.description,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            warnings.isEmpty
                ? 'Line ${r.line} · $dateText$catText'
                : 'Line ${r.line} · $dateText$catText · ${warnings.join(' · ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: warnings.isEmpty ? null : (r.isValid ? Colors.orange.shade800 : cs.error)),
          ),
          secondary: r.isValid
              ? Text(
                  '${isIncome ? '+' : '−'}${MoneyFormatter.formatCompact(Money(r.amountPaise))}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isIncome ? Colors.green.shade700 : cs.onSurface,
                  ),
                )
              : null,
          ),
        );
      },
    );
  }

  /// Long-press on a preview row: create a rule from its description, then
  /// re-categorise every row with the updated rules.
  Future<void> _ruleFromRow(PreviewRow p) async {
    final saved = await showCategoryRuleEditor(
      context,
      initialPattern: p.row.description,
      initialKind: p.row.kind,
      initialCategoryId: p.ruleCategoryId ?? (p.row.kind == 'income' ? _incomeCat : _spendingCat),
    );
    if (!saved || !mounted) return;
    CategoryMatcher? matcher;
    try {
      matcher = await loadCategoryMatcher(ref.read(appDatabaseProvider), _householdId);
    } catch (_) {
      matcher = null;
    }
    if (!mounted) return;
    final preview = _preview;
    if (preview == null) return;
    setState(() {
      for (final row in preview) {
        row.applyRules(matcher);
      }
    });
  }
}
