import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators, ComparableExpr, OrderingTerm, Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_reveal.dart';
import '../../core/utils/app_feedback.dart';
import '../../core/utils/money.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../reminders/reminder_planner.dart';
import '../reminders/reminder_scheduler.dart';
import '../transactions/receipts/receipt_store.dart';
import 'backup_codec.dart';
import 'transaction_export.dart';

enum _Range { thisMonth, lastMonth, thisYear, all, custom }

// Top-level so they can run in a background isolate (key derivation is slow).
Future<Uint8List> _encryptJob((Uint8List, String) a) => encryptBackup(a.$1, a.$2);
Future<Uint8List> _decryptJob((Uint8List, String) a) => decryptBackup(a.$1, a.$2);

/// Export transactions (Excel, PDF, CSV) for a date range, and make or restore
/// a password-protected backup file. Nothing here changes a transaction.
class ExportBackupScreen extends ConsumerStatefulWidget {
  const ExportBackupScreen({super.key});

  @override
  ConsumerState<ExportBackupScreen> createState() => _ExportBackupScreenState();
}

class _ExportBackupScreenState extends ConsumerState<ExportBackupScreen> {
  _Range _range = _Range.thisMonth;
  DateTime? _customFrom;
  DateTime? _customTo;
  bool _busy = false;

  String get _householdId => ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';

  /// Start and end day (both included); null means no limit on that side.
  (DateTime?, DateTime?) _bounds() {
    final now = DateTime.now();
    switch (_range) {
      case _Range.thisMonth:
        return (DateTime(now.year, now.month, 1), DateTime(now.year, now.month + 1, 0));
      case _Range.lastMonth:
        return (DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0));
      case _Range.thisYear:
        return (DateTime(now.year, 1, 1), DateTime(now.year, 12, 31));
      case _Range.all:
        return (null, null);
      case _Range.custom:
        return (_customFrom, _customTo);
    }
  }

  String _rangeLabel() {
    final f = DateFormat('d MMM yyyy');
    final (from, to) = _bounds();
    if (from == null && to == null) return 'All transactions';
    if (from != null && to != null) return '${f.format(from)} to ${f.format(to)}';
    if (from != null) return 'From ${f.format(from)}';
    return 'Up to ${f.format(to!)}';
  }

  Future<List<ExportRow>> _loadRows({bool allTime = false}) async {
    final db = ref.read(appDatabaseProvider);
    final hh = _householdId;
    final (from, to) = allTime ? (null, null) : _bounds();
    final entries = await (db.select(db.entriesTable)
          ..where((e) {
            var c = e.householdId.equals(hh) & e.deletedAt.isNull() & e.parentId.isNull();
            if (from != null) c = c & e.entryDate.isBiggerOrEqualValue(DateTime(from.year, from.month, from.day));
            if (to != null) c = c & e.entryDate.isSmallerThanValue(DateTime(to.year, to.month, to.day + 1));
            return c;
          })
          ..orderBy([(e) => OrderingTerm.asc(e.entryDate)]))
        .get();
    final cats = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(hh))).get();
    final accs = await (db.select(db.accountsTable)..where((a) => a.householdId.equals(hh))).get();
    return buildExportRows(
      [
        for (final e in entries)
          (
            date: e.entryDate.toLocal(),
            kind: e.kind,
            categoryId: e.categoryId,
            accountId: e.accountId,
            note: e.note,
            amountPaise: e.amountPaise,
          ),
      ],
      categoryNames: {for (final c in cats) c.id: c.name},
      accountNames: {for (final a in accs) a.id: a.name},
    );
  }

  Future<void> _share(List<int> bytes, String name, String mime, String subject) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: mime, name: name)], subject: subject, text: subject),
    );
  }

  String get _stamp => DateFormat('yyyy-MM-dd').format(DateTime.now());

  Future<void> _run(Future<void> Function() job, String failMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } on BackupError catch (e) {
      if (mounted) AppFeedback.showWarning(context, e.message);
    } catch (e) {
      if (mounted) AppFeedback.showError(context, failMessage, error: e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<ExportRow>?> _rowsOrWarn() async {
    final (from, to) = _bounds();
    if (_range == _Range.custom && (from == null || to == null)) {
      AppFeedback.showWarning(context, 'Choose both dates first.');
      return null;
    }
    final rows = await _loadRows();
    if (rows.isEmpty && mounted) {
      AppFeedback.showInfo(context, 'There are no transactions in this period.');
      return null;
    }
    return rows;
  }

  Future<void> _excel() => _run(() async {
        final rows = await _rowsOrWarn();
        if (rows == null) return;
        await _share(
          buildTransactionsXlsx(rows),
          'CalBudget_transactions_$_stamp.xlsx',
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          'CalBudget transactions',
        );
      }, 'Could not create the Excel file');

  Future<void> _csv() => _run(() async {
        final rows = await _rowsOrWarn();
        if (rows == null) return;
        await _share(
          utf8.encode('\uFEFF${buildTransactionsCsv(rows)}'),
          'CalBudget_transactions_$_stamp.csv',
          'text/csv',
          'CalBudget transactions',
        );
      }, 'Could not create the CSV file');

  Future<void> _pdf() => _run(() async {
        final rows = await _rowsOrWarn();
        if (rows == null) return;
        final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/PlusJakartaSans-Regular.ttf'));
        final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/PlusJakartaSans-Bold.ttf'));
        final bytes = await buildTransactionsPdf(
          rows,
          title: 'CalBudget transactions',
          rangeLabel: _rangeLabel(),
          generatedOn: DateFormat('d MMM yyyy, h:mm a').format(DateTime.now()),
          format: (p) => MoneyFormatter.format(Money(p)),
          regular: regular,
          bold: bold,
        );
        await _share(bytes, 'CalBudget_transactions_$_stamp.pdf', 'application/pdf', 'CalBudget transactions');
      }, 'Could not create the PDF');

  Future<void> _pickDate({required bool isFrom}) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: (isFrom ? _customFrom : _customTo) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 2),
    );
    if (d == null || !mounted) return;
    setState(() {
      _range = _Range.custom;
      if (isFrom) {
        _customFrom = d;
      } else {
        _customTo = d;
      }
    });
  }

  // ── Backup ────────────────────────────────────────────────────────────────

  Future<String?> _askPassphrase({required bool confirm}) async {
    final a = TextEditingController();
    final b = TextEditingController();
    final pass = await showDialog<String>(
      context: context,
      builder: (ctx) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(confirm ? 'Protect the backup' : 'Backup passphrase'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (confirm)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Choose a passphrase of at least 8 characters. We cannot recover it: without it the backup cannot be opened.',
                    ),
                  ),
                TextField(
                  controller: a,
                  obscureText: true,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Passphrase'),
                ),
                if (confirm)
                  TextField(
                    controller: b,
                    obscureText: true,
                    decoration: InputDecoration(labelText: 'Type it again', errorText: error),
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  if (a.text.length < 8) {
                    setLocal(() => error = 'At least 8 characters.');
                    return;
                  }
                  if (confirm && a.text != b.text) {
                    setLocal(() => error = 'The two do not match.');
                    return;
                  }
                  Navigator.pop(ctx, a.text);
                },
                child: const Text('OK'),
              ),
            ],
          ),
        );
      },
    );
    // Not at once: the dialog is still animating out and still listens to them.
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      a.dispose();
      b.dispose();
    });
    return pass;
  }

  Future<void> _createBackup() async {
    final pass = await _askPassphrase(confirm: true);
    if (pass == null || !mounted) return;
    await _run(() async {
      final rows = await _loadRows(allTime: true);
      final store = ref.read(receiptStoreProvider);
      final receipts = await store.allFiles();
      final files = <String, List<int>>{
        'transactions.csv': utf8.encode('\uFEFF${buildTransactionsCsv(rows)}'),
        'reminder_settings.json': utf8.encode(ref.read(reminderSettingsProvider).encode()),
      };
      for (final f in receipts) {
        files['receipts/${f.uri.pathSegments.last}'] = await f.readAsBytes();
      }
      files['manifest.json'] = utf8.encode(jsonEncode({
        'app': 'CalBudget',
        'format': 1,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'transactions': rows.length,
        'receipts': receipts.length,
      }));
      final zip = packBackup(files);
      final enc = await compute(_encryptJob, (zip, pass));
      await _share(enc, 'CalBudget_backup_$_stamp.calbak', 'application/octet-stream', 'CalBudget backup');
      if (mounted) AppFeedback.showSuccess(context, 'Backup file ready. Keep it and the passphrase safe.');
    }, 'Could not create the backup');
  }

  Future<void> _restoreBackup() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final bytes = picked?.files.single.bytes;
    if (picked == null || !mounted) return;
    if (bytes == null || bytes.isEmpty) {
      AppFeedback.showWarning(context, 'Could not read that file.');
      return;
    }
    final pass = await _askPassphrase(confirm: false);
    if (pass == null || !mounted) return;
    await _run(() async {
      final zip = await compute(_decryptJob, (bytes, pass));
      final files = unpackBackup(zip);
      final manifestRaw = files['manifest.json'];
      if (manifestRaw == null) throw const BackupError('This is not a CalBudget backup.');
      final receiptNames = [
        for (final n in files.keys)
          if (n.startsWith('receipts/') && n.endsWith('.jpg') && !n.substring(9).contains('/')) n,
      ];

      // Card due days to bring back (only for cards that exist here and have no day yet).
      final settingsNotifier = ref.read(reminderSettingsProvider.notifier);
      final current = ref.read(reminderSettingsProvider);
      final backedUp = files['reminder_settings.json'] == null
          ? current
          : ReminderSettings.decode(utf8.decode(files['reminder_settings.json']!));
      final db = ref.read(appDatabaseProvider);
      final cards = await db.cardDao.watchActiveCards(householdId: _householdId).first;
      final cardById = {for (final c in cards) c.id: c};
      final merged = Map<String, int>.from(current.cardDueDays);
      final dayForCardRow = <String, int>{};
      var addedDays = 0;
      backedUp.cardDueDays.forEach((id, day) {
        final card = cardById[id];
        if (card == null || day <= 0) return;
        // Skip a card that already has its own day or a day in settings.
        if ((card.dueDay ?? 0) > 0 || (merged[id] ?? 0) > 0) return;
        merged[id] = day;
        dayForCardRow[id] = day;
        addedDays++;
      });

      if (!mounted) return;
      final ok = await AppFeedback.showConfirmDialog(
        context,
        title: 'Restore from this backup?',
        message: '${receiptNames.length} receipt photo(s) and $addedDays card due day(s) will be added. '
            'Nothing on this phone is overwritten, and your transactions are not changed '
            '(they come back when you sign in and sync).',
        confirmLabel: 'Restore',
        isDestructive: false,
        icon: Icons.restore_rounded,
      );
      if (!ok) return;

      final store = ref.read(receiptStoreProvider);
      var restored = 0;
      for (final n in receiptNames) {
        final id = n.substring(9, n.length - 4);
        if (await store.find(id) != null) continue;
        final data = files[n]!;
        if (data.isEmpty) continue;
        await store.save(id, data);
        restored++;
      }
      if (addedDays > 0) {
        // The card row is what the Reminders screen and sync read, so write it too.
        for (final e in dayForCardRow.entries) {
          await (db.update(db.creditCardsTable)..where((t) => t.id.equals(e.key)))
              .write(CreditCardsTableCompanion(dueDay: Value(e.value)));
        }
        await settingsNotifier.update(current.copyWith(cardDueDays: merged));
      }
      if (mounted) {
        AppFeedback.showSuccess(context, 'Restored $restored receipt photo(s) and $addedDays card due day(s).');
      }
    }, 'Could not restore the backup');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = DateFormat('d MMM yyyy');

    Widget chip(String label, _Range r) => ChoiceChip(
          label: Text(label),
          selected: _range == r,
          onSelected: _busy ? null : (_) => setState(() => _range = r),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Export & backup')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: AppReveal.stagger([
          Text('Export transactions', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Make a file of your transactions to keep, print or open in Excel. This only reads your data.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              chip('This month', _Range.thisMonth),
              chip('Last month', _Range.lastMonth),
              chip('This year', _Range.thisYear),
              chip('All time', _Range.all),
              ActionChip(
                avatar: const Icon(Icons.event_rounded, size: 16),
                label: Text(_customFrom == null ? 'From date' : 'From ${f.format(_customFrom!)}'),
                onPressed: _busy ? null : () => _pickDate(isFrom: true),
              ),
              ActionChip(
                avatar: const Icon(Icons.event_rounded, size: 16),
                label: Text(_customTo == null ? 'To date' : 'To ${f.format(_customTo!)}'),
                onPressed: _busy ? null : () => _pickDate(isFrom: false),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(_rangeLabel(), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _excel,
            icon: const Icon(Icons.grid_on_rounded),
            label: const Text('Share as Excel (.xlsx)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pdf,
            icon: const Icon(Icons.picture_as_pdf_rounded),
            label: const Text('Share as PDF'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _csv,
            icon: const Icon(Icons.table_chart_outlined),
            label: const Text('Share as CSV'),
          ),
          const Divider(height: 40),
          Text('Backup file', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'A password-protected file with a readable copy of all your transactions, your receipt photos '
            'and your reminder settings (including card due days). Keep it somewhere safe, like your email or Drive.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Text(
            'Your transactions, accounts and budgets also live on your CalBudget account, so they come back when '
            'you sign in on a new phone. This file brings back what the account does not keep: receipt photos '
            'and reminder settings.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _createBackup,
            icon: const Icon(Icons.lock_outline_rounded),
            label: const Text('Create backup file'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _restoreBackup,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Restore from a backup file'),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 20),
              child: Center(child: CircularProgressIndicator()),
            ),
        ]),
      ),
    );
  }
}
