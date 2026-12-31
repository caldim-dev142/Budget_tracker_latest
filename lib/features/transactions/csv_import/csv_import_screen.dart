import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/money.dart';
import '../../../data/local/database.dart';
import '../../../domain/entities/entry.dart';
import '../../../shared/widgets/money_text.dart';
import '../../auth/providers/auth_providers.dart';
import '../../categorize/category_rules.dart';
import '../../categorize/category_rules_screen.dart';
import '../providers/transactions_providers.dart';
import 'csv_import_parser.dart';
import 'csv_import_service.dart';
import 'statement_categorizer.dart';
import 'statement_hints.dart';
import 'statement_reader.dart';
import 'pdf_statement_parser.dart';
import 'pdf_text_extractor.dart';
import '../../household/household_role.dart';
import '../../recurring/presentation/recurring_rule_editor.dart';
import '../../../core/theme/app_reveal.dart';
import '../../../core/theme/app_theme.dart';

const _maxFileBytes = 10 * 1024 * 1024; // 10 MB

final _importAccountsProvider = StreamProvider.autoDispose<List<AccountsTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final hh = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  return db.accountDao.watchActiveAccounts(householdId: hh);
});

/// Import bank-statement CSV or Excel (.xlsx): pick → map columns → preview → import.
class CsvImportScreen extends ConsumerStatefulWidget {
  const CsvImportScreen({super.key});

  @override
  ConsumerState<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends ConsumerState<CsvImportScreen> {
  String? _fileName;
  String _fileFormat = 'csv';
  List<ParsedStatementSheet> _sheets = const [];
  int _selectedSheetIndex = 0;
  List<List<String>> _rows = const [];
  bool _busy = false;

  // Mapping
  int _headerRowIndex = 0;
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
  StatementCategorizer? _fallback;

  String get _householdId => ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';
  String get _userId => ref.read(authStateProvider).valueOrNull?.userId ?? 'local-user';

  int get _columnCount => _rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);

  List<String> get _columnLabels {
    final n = _columnCount;
    final header = (_headerRowIndex >= 0 && _headerRowIndex < _rows.length)
        ? _rows[_headerRowIndex]
        : const <String>[];
    return [
      for (var i = 0; i < n; i++)
        _hasHeader && i < header.length && header[i].trim().isNotEmpty
            ? header[i].trim()
            : 'Column ${i + 1}',
    ];
  }

  Future<void> _pickFile() async {
    FilePickerResult? result;
    try {
      // Use FileType.any so Android / Vivo / Samsung file managers never gray
      // out .csv or .xlsx files when MIME registries differ.
      result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: true,
      );
    } catch (e) {
      if (!mounted) return;
      AppFeedback.showError(context, 'Could not open file picker', error: e);
      return;
    }

    if (result == null || result.files.isEmpty || !mounted) return;
    final file = result.files.first;
    final lowerName = file.name.trim().toLowerCase();

    const allowedExts = ['.csv', '.txt', '.xlsx', '.xls', '.pdf'];
    if (lowerName.contains('.') && !allowedExts.any(lowerName.endsWith)) {
      AppFeedback.showWarning(
        context,
        'Unsupported file "${file.name}". Please choose a PDF, CSV (.csv) or Excel (.xlsx) file.',
      );
      return;
    }

    setState(() => _busy = true);
    try {
      var bytes = file.bytes;
      if ((bytes == null || bytes.isEmpty) && !kIsWeb && file.path != null && file.path!.isNotEmpty) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        setState(() => _busy = false);
        AppFeedback.showError(context, 'Could not read that file. Try saving it to Downloads first.');
        return;
      }
      if (bytes.length > _maxFileBytes) {
        setState(() => _busy = false);
        AppFeedback.showWarning(context, 'File is larger than 10 MB. Split it into smaller files.');
        return;
      }

      final isPdf = lowerName.endsWith('.pdf') ||
          (bytes.length > 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46);
      ParsedStatementFile parsed;
      if (isPdf) {
        final res = await _readPdf(bytes);
        if (!mounted) return;
        if (res == null) {
          setState(() => _busy = false);
          return;
        }
        parsed = res.file;
        final unchecked = res.totalRows - res.verifiedRows;
        AppFeedback.showWarning(
          context,
          res.usedBalance
              ? 'Read ${res.totalRows} rows from the PDF. ${res.verifiedRows} matched your running balance'
                  '${unchecked > 0 ? '; check the other $unchecked carefully' : ''}.'
              : 'Read ${res.totalRows} rows from the PDF using Dr/Cr marks. Please check amounts in the preview.',
        );
      } else {
        parsed = await compute(parseStatementBytes, (bytes, file.name));
      }
      if (!mounted) return;
      if (parsed.sheets.isEmpty || parsed.sheets.every((s) => s.rows.isEmpty)) {
        setState(() => _busy = false);
        AppFeedback.showWarning(context, 'The file has no readable rows.');
        return;
      }

      setState(() {
        _fileName = file.name;
        _fileFormat = parsed.format;
        _sheets = parsed.sheets;
        _selectedSheetIndex = 0;
        _rows = parsed.sheets.first.rows;
        _preview = null;
        _busy = false;
        _autoMap();
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.showWarning(context, e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.showError(context, 'Could not read the statement file', error: e);
    }
  }

  /// Reads a PDF statement on the phone. Asks for the password when needed.
  /// Returns null when the user cancels or the PDF cannot be used (a message
  /// has been shown).
  Future<PdfStatementResult?> _readPdf(Uint8List bytes) async {
    String? password;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final lines = await extractPdfLines(bytes, password: password);
        return parsePdfStatementLines(lines);
      } on PdfPasswordRequired {
        if (!mounted) return null;
        password = await _askPdfPassword(wrong: password != null);
        if (password == null) return null;
      } on FormatException catch (e) {
        if (mounted) AppFeedback.showWarning(context, e.message);
        return null;
      } catch (e) {
        if (mounted) {
          AppFeedback.showError(context, 'Could not read this PDF. Try the CSV or Excel version from your bank.', error: e);
        }
        return null;
      }
    }
    if (mounted) AppFeedback.showWarning(context, 'The PDF password was not accepted.');
    return null;
  }

  Future<String?> _askPdfPassword({required bool wrong}) {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('PDF is password protected'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'PDF password',
            helperText: 'Used only on this phone to open the file. It is not saved.',
            errorText: wrong ? 'That password did not work' : null,
          ),
          onSubmitted: (v) => Navigator.pop(dCtx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dCtx, ctrl.text), child: const Text('Open')),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }

  void _selectSheet(int idx) {
    if (idx < 0 || idx >= _sheets.length) return;
    setState(() {
      _selectedSheetIndex = idx;
      _rows = _sheets[idx].rows;
      _preview = null;
      _autoMap();
    });
  }

  void _autoMap() {
    if (_rows.isEmpty) return;
    _headerRowIndex = detectHeaderRowIndex(_rows);
    final header = _rows[_headerRowIndex];
    _dateCol = guessColumn(header, const ['txn date', 'transaction date', 'value date', 'date']);
    _descCol = guessColumn(
      header,
      const ['narration', 'description', 'particulars', 'details', 'remarks', 'merchant', 'note'],
      exclude: {_dateCol},
    );
    _debitCol = guessColumn(header, const ['withdrawal', 'debit', 'dr amount', 'paid out']);
    _creditCol = guessColumn(header, const ['deposit', 'credit', 'cr amount', 'paid in']);
    _amountCol = guessColumn(header, const ['amount', 'amt'], exclude: {_debitCol, _creditCol});
    _typeCol = guessColumn(header, const ['dr/cr', 'cr/dr', 'type'], exclude: {_dateCol, _descCol});
    _layout = (_debitCol >= 0 && _creditCol >= 0) ? AmountLayout.debitCredit : AmountLayout.signed;
    _hasHeader = _dateCol >= 0 || _descCol >= 0 || _debitCol >= 0 || _creditCol >= 0 || _amountCol >= 0;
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
      headerRowIndex: _headerRowIndex,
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
      final service = ref.read(csvImportServiceProvider);
      _fallback = await service.loadCategorizer(_householdId);
      final preview = await service.annotate(mapped, householdId: _householdId, matcher: matcher, fallback: _fallback, accountId: _accountId);
      _applyHintDefaults(preview);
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

  /// First active category of [kind] (Saving / Protection), or null when the
  /// user has none yet.
  String? _firstCatId(EntryKind kind) {
    final list = ref.read(activeCategoriesProvider(kind)).valueOrNull;
    return (list == null || list.isEmpty) ? null : list.first.id;
  }

  /// Pre-selects Saving / Protection for rows whose text says SIP or
  /// insurance. The user's own rules and learned merchants always win, and the
  /// choice is visible on the row (and changeable) before importing.
  void _applyHintDefaults(List<PreviewRow> preview) {
    final saving = _firstCatId(EntryKind.saving);
    final protection = _firstCatId(EntryKind.protection);
    for (final p in preview) {
      if (!p.row.isValid || p.row.kind != 'spending') continue;
      if (p.categorySource == 'rule' || p.categorySource == 'learned') continue;
      final h = p.hint?.hint;
      if (h == StatementHint.saving && saving != null) p.setType('saving');
      if (h == StatementHint.protection && protection != null) p.setType('protection');
    }
  }

  /// Bottom sheet to choose what a row is: spending / saving / protection /
  /// lent, or income / borrowed.
  Future<void> _pickType(PreviewRow p) async {
    final isDebit = p.row.kind == 'spending';
    final hasSaving = _firstCatId(EntryKind.saving) != null;
    final hasProtection = _firstCatId(EntryKind.protection) != null;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isDebit) ...[
              ListTile(
                leading: const Icon(Icons.shopping_bag_outlined),
                title: const Text('Spending'),
                onTap: () => Navigator.pop(ctx, 'spending'),
              ),
              ListTile(
                enabled: hasSaving,
                leading: const Icon(Icons.savings_outlined),
                title: const Text('Saving'),
                subtitle: hasSaving ? null : const Text('Add a Saving category first (More > Categories)'),
                onTap: hasSaving ? () => Navigator.pop(ctx, 'saving') : null,
              ),
              ListTile(
                enabled: hasProtection,
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Protection (insurance)'),
                subtitle: hasProtection ? null : const Text('Add a Protection category first (More > Categories)'),
                onTap: hasProtection ? () => Navigator.pop(ctx, 'protection') : null,
              ),
              ListTile(
                leading: const Icon(Icons.north_east_rounded),
                title: const Text('Lent to someone…'),
                subtitle: const Text('Saved in Borrow & Lending'),
                onTap: () => Navigator.pop(ctx, 'lend'),
              ),
            ] else ...[
              ListTile(
                leading: const Icon(Icons.south_west_rounded),
                title: const Text('Income'),
                onTap: () => Navigator.pop(ctx, 'income'),
              ),
              ListTile(
                leading: const Icon(Icons.handshake_outlined),
                title: const Text('Borrowed from someone…'),
                subtitle: const Text('Saved in Borrow & Lending'),
                onTap: () => Navigator.pop(ctx, 'borrow'),
              ),
            ],
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'lend' || choice == 'borrow') {
      final name = await _askPerson(isLend: choice == 'lend', initial: p.person);
      if (name == null || !mounted) return;
      setState(() => p.setPerson(name));
      return;
    }
    setState(() => p.setType(choice));
  }

  Future<String?> _askPerson({required bool isLend, String? initial}) async {
    final ctrl = TextEditingController(text: initial ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isLend ? 'Who did you lend to?' : 'Who did you borrow from?'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Person name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isEmpty) return;
              Navigator.pop(ctx, v);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
    // Not at once: the dialog is still animating out and still listens to it.
    Future<void>.delayed(const Duration(milliseconds: 500), ctrl.dispose);
    return name;
  }

  /// Opens the normal recurring-payment editor filled in from the latest
  /// occurrence of this payment in the statement.
  Future<void> _makeRecurring(PreviewRow p, Map<String, String> catNames) async {
    final r = p.repeat;
    if (r == null || !p.usesRules) return;
    final isIncome = p.row.kind == 'income';
    final catId = p.ruleCategoryId ?? (isIncome ? _incomeCat : _spendingCat);
    final desc = p.row.description.trim();
    await openRecurringRuleEditor(
      context,
      prefill: RecurringPrefill(
        kind: isIncome ? 'income' : 'spending',
        categoryId: catId,
        categoryName: catId == null ? null : catNames[catId],
        amountPaise: r.latestAmountPaise,
        note: desc.isEmpty ? null : (desc.length > 60 ? desc.substring(0, 60) : desc),
        fromEntryDate: r.latestDate,
        accountId: _accountId,
      ),
    );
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
    int sum(bool Function(PreviewRow) test) =>
        selected.where(test).fold<int>(0, (s, p) => s + p.row.amountPaise);
    final out = sum((p) => p.person == null && p.effectiveKind == 'spending');
    final inn = sum((p) => p.person == null && p.effectiveKind == 'income');
    final sav = sum((p) => p.person == null && p.effectiveKind == 'saving');
    final prot = sum((p) => p.person == null && p.effectiveKind == 'protection');
    final lent = sum((p) => p.isLend);
    final borrowed = sum((p) => p.isBorrow);
    final ok = await AppFeedback.showConfirmDialog(
      context,
      title: 'Import ${selected.length} transactions?',
      message: 'Expenses: ${MoneyFormatter.format(Money(out))}\n'
          '${sav > 0 ? 'Saving: ${MoneyFormatter.format(Money(sav))}\n' : ''}'
          '${prot > 0 ? 'Protection: ${MoneyFormatter.format(Money(prot))}\n' : ''}'
          '${lent > 0 ? 'Lent: ${MoneyFormatter.format(Money(lent))}\n' : ''}'
          'Income: ${MoneyFormatter.format(Money(inn))}\n'
          '${borrowed > 0 ? 'Borrowed: ${MoneyFormatter.format(Money(borrowed))}\n' : ''}\n'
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
            savingCategoryId: _firstCatId(EntryKind.saving),
            protectionCategoryId: _firstCatId(EntryKind.protection),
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
        title: Text(preview == null ? 'Import CSV / Excel' : 'Preview import'),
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
          key: ValueKey('$label-$value-${labels.length}-$_hasHeader-$_headerRowIndex'),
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
          label: Text(_fileName == null ? 'Choose PDF, CSV or Excel file' : 'Change file'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        if (_fileName == null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Upload your bank statement as PDF, CSV (.csv / .txt) or Excel (.xlsx). '
                  'You will match the columns and review every row before anything is saved.',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                const Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(avatar: Icon(Icons.picture_as_pdf_outlined, size: 16), label: Text('PDF')),
                    Chip(avatar: Icon(Icons.table_chart_outlined, size: 16), label: Text('Excel .xlsx')),
                    Chip(avatar: Icon(Icons.description_outlined, size: 16), label: Text('CSV .csv')),
                    Chip(avatar: Icon(Icons.text_snippet_outlined, size: 16), label: Text('Text .txt')),
                  ],
                ),
              ],
            ),
          ),
        if (_fileName != null) ...[
          const SizedBox(height: 8),
          Text(
            '$_fileName (${_fileFormat.toUpperCase()}) · ${_rows.length} rows',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          if (_sheets.length > 1) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _selectedSheetIndex,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Worksheet'),
              items: [
                for (var i = 0; i < _sheets.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text('${_sheets[i].name} (${_sheets[i].rows.length} rows)'),
                  ),
              ],
              onChanged: (v) {
                if (v != null) _selectSheet(v);
              },
            ),
          ],
          if (_rows.length > 1) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Table has a header row'),
              value: _hasHeader,
              onChanged: (v) => setState(() => _hasHeader = v),
            ),
          ],
          if (_hasHeader && _rows.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<int>(
                initialValue: _headerRowIndex.clamp(0, (_rows.length - 1).clamp(0, 24)),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Header starts on row'),
                items: [
                  for (var i = 0; i < _rows.length && i < 25; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        'Row ${i + 1}: ${_rows[i].where((c) => c.trim().isNotEmpty).take(3).join(' | ')}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _headerRowIndex = v;
                      final header = _rows[_headerRowIndex];
                      _dateCol = guessColumn(header, const ['txn date', 'transaction date', 'value date', 'date']);
                      _descCol = guessColumn(header, const ['narration', 'description', 'particulars', 'details', 'remarks', 'merchant', 'note'], exclude: {_dateCol});
                      _debitCol = guessColumn(header, const ['withdrawal', 'debit', 'dr amount', 'paid out']);
                      _creditCol = guessColumn(header, const ['deposit', 'credit', 'cr amount', 'paid in']);
                      _amountCol = guessColumn(header, const ['amount', 'amt'], exclude: {_debitCol, _creditCol});
                      _typeCol = guessColumn(header, const ['dr/cr', 'cr/dr', 'type'], exclude: {_dateCol, _descCol});
                      _layout = (_debitCol >= 0 && _creditCol >= 0) ? AmountLayout.debitCredit : AmountLayout.signed;
                      if (_dateCol < 0) _dateCol = 0;
                      if (_descCol < 0) _descCol = _columnCount > 1 ? 1 : 0;
                    });
                  }
                },
              ),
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
    final transfers = preview.where((p) => p.row.isValid && p.hint?.hint == StatementHint.transfer).length;
    final ready = preview.where((p) => p.include && p.importable).length;
    final byRule = preview.where((p) => p.importable && p.ruleCategoryId != null).length;
    final catNames = {
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.spending)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.income)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.saving)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.protection)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
    };
    final repeating = preview.where((p) => p.row.isValid && p.repeat != null).length;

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
                if (transfers > 0) Chip(label: Text('$transfers look like transfers (not ticked)')),
                if (repeating > 0) Chip(label: Text('$repeating repeat every month')),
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
          if (p.duplicate == DuplicateLevel.possible) 'Possible duplicate',
          if (p.duplicate != DuplicateLevel.none && p.duplicate != DuplicateLevel.inFile && p.matchDate != null)
            'matches your entry on ${p.matchDate!.day}/${p.matchDate!.month}${(p.matchNote ?? '').isEmpty ? '' : ': ${p.matchNote}'}',
          if (p.hint != null) p.hint!.label,
        ];
        final isIncome = r.kind == 'income';
        final dateText = r.date == null ? '—' : '${r.date!.day}/${r.date!.month}/${r.date!.year}';
        final String? catId;
        if (p.person != null) {
          catId = null;
        } else if (p.kindOverride == 'saving') {
          catId = _firstCatId(EntryKind.saving);
        } else if (p.kindOverride == 'protection') {
          catId = _firstCatId(EntryKind.protection);
        } else {
          catId = p.ruleCategoryId ?? (isIncome ? _incomeCat : _spendingCat);
        }
        final catText = catId == null ? '' : ' · ${catNames[catId] ?? 'Category'}${p.ruleCategoryId != null ? p.sourceLabel : ''}';
        final tile = GestureDetector(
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
                ? FittedAmount(
                    maxWidth: 110,
                    child: Text(
                      '${isIncome ? '+' : '−'}${MoneyFormatter.formatCompact(Money(r.amountPaise))}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: isIncome ? LayerPalette.income : cs.onSurface,
                      ),
                    ),
                  )
                : null,
          ),
        );
        if (!r.isValid || r.kind == null) return tile;
        final canRecur = p.repeat != null && p.usesRules;
        return Column(
          key: ValueKey('row-${r.line}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tile,
            Padding(
              padding: const EdgeInsets.only(left: 56, right: 12, bottom: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 0,
                children: [
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                    label: Text(p.typeLabel),
                    onPressed: p.importable ? () => _pickType(p) : null,
                  ),
                  if (p.repeat != null)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.repeat_rounded, size: 16),
                      label: Text('Repeats monthly (${p.repeat!.months} months)${canRecur ? ' · make recurring' : ''}'),
                      onPressed: canRecur && p.importable ? () => _makeRecurring(p, catNames) : null,
                    ),
                ],
              ),
            ),
          ],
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
        row.applyRules(matcher, fallback: _fallback);
      }
    });
  }
}
