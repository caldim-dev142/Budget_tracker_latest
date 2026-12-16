// Tier 3: screen to pick a month and create the PDF report. It reads the same
// dashboard numbers the app already shows (read-only) and shares the file.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../core/utils/app_feedback.dart';
import '../../core/utils/money.dart';
import '../../core/utils/month.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../dashboard/providers/dashboard_providers.dart';
import 'monthly_pdf_report.dart';
import '../../core/theme/app_reveal.dart';

class MonthlyPdfReportScreen extends ConsumerStatefulWidget {
  const MonthlyPdfReportScreen({super.key});

  @override
  ConsumerState<MonthlyPdfReportScreen> createState() =>
      _MonthlyPdfReportScreenState();
}

class _MonthlyPdfReportScreenState
    extends ConsumerState<MonthlyPdfReportScreen> {
  late YearMonth _ym;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ym = YearMonth.now();
  }

  String _m(int paise) => MoneyFormatter.formatCompact(Money(paise));

  Future<MonthlyReportData> _collect() async {
    final auth = ref.read(authStateProvider).valueOrNull;
    final hh = auth?.householdId ?? 'local';
    final db = ref.read(appDatabaseProvider);

    final vm = await ref.read(dashboardProvider((_ym, hh)).future);
    final w = vm.waterfall;

    final entries = await db.entryDao.getMonth(_ym.toString(), householdId: hh);
    final cats = await (db.select(db.categoriesTable)
          ..where((c) => c.householdId.equals(hh)))
        .get();
    final names = {for (final c in cats) c.id: c.name};
    final byCat = <String, int>{};
    var spendTotal = 0;
    for (final e in entries) {
      if (e.kind != 'spending') continue;
      byCat[e.categoryId] = (byCat[e.categoryId] ?? 0) + e.amountPaise;
      spendTotal += e.amountPaise;
    }
    final sorted = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = <List<String>>[
      for (final e in sorted.take(10))
        [
          names[e.key] ?? 'Other',
          _m(e.value),
          spendTotal == 0
              ? '-'
              : '${(e.value * 100 / spendTotal).toStringAsFixed(1)}%',
        ],
    ];

    final accounts =
        await db.accountDao.watchActiveAccounts(householdId: hh).first;
    final cards = await db.cardDao.watchActiveCards(householdId: hh).first;
    final cardRows = <List<String>>[];
    for (final c in cards) {
      final txns = await (db.select(db.cardTransactionsTable)
            ..where((t) => t.cardId.equals(c.id)))
          .get();
      var owed = c.previousOutstandingPaise;
      for (final t in txns) {
        owed += t.amountPaise;
      }
      cardRows.add([c.name, _m(owed)]);
    }

    final closed = vm.snapshot?.isClosed == true;
    return MonthlyReportData(
      monthLabel: DateFormat('MMMM yyyy').format(DateTime(_ym.year, _ym.month)),
      statusLabel: closed ? 'Month closed' : 'Month still open',
      generatedOn: DateFormat('d MMM yyyy, h:mm a').format(DateTime.now()),
      summary: [
        ['Opening balance', _m(w.opening.paise)],
        ['Income', _m(w.income.paise)],
        ['Adjustments', _m(w.adjustments.paise)],
        ['Spending', _m(w.spending.paise)],
        ['Protection', _m(w.protection.paise)],
        ['Saving', _m(w.saving.paise)],
        ['Reserves', _m(w.reserves.paise)],
        ['Remaining', _m(w.remaining.paise)],
      ],
      waterfall: [
        for (final s in w.steps)
          [s.label, '${s.isAddition ? '+' : '-'}${_m(s.amount.paise.abs())}'],
      ],
      layers: [
        for (final l in vm.layerBudgets)
          [
            l.name,
            _m(l.budget.paise),
            _m(l.actual.paise),
            MoneyFormatter.formatSigned(l.difference),
          ],
      ],
      topCategories: top,
      accounts: [
        for (final a in accounts) [a.name, _m(a.currentBalancePaise)],
      ],
      cards: cardRows,
    );
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await _collect();
      final regular = pw.Font.ttf(
          await rootBundle.load('assets/fonts/PlusJakartaSans-Regular.ttf'));
      final bold = pw.Font.ttf(
          await rootBundle.load('assets/fonts/PlusJakartaSans-Bold.ttf'));
      final bytes =
          await buildMonthlyReportPdf(data, regular: regular, bold: bold);

      final dir = await getTemporaryDirectory();
      final name = 'CalBudget_${_ym.toString()}.pdf';
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf', name: name)],
          text: 'CalBudget report ${data.monthLabel}',
          subject: 'CalBudget report ${data.monthLabel}',
        ),
      );
      if (mounted) AppFeedback.showSuccess(context, 'Report ready');
    } catch (e) {
      if (mounted) {
        AppFeedback.showError(context, 'Could not create the report', error: e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = DateFormat('MMMM yyyy').format(DateTime(_ym.year, _ym.month));
    final now = YearMonth.now();
    final canNext = _ym.toString().compareTo(now.toString()) < 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Monthly PDF report')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: AppReveal.stagger([
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Choose a month',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous month',
                        onPressed: _busy
                            ? null
                            : () => setState(() => _ym = _ym.addMonths(-1)),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next month',
                        onPressed: (_busy || !canNext)
                            ? null
                            : () => setState(() => _ym = _ym.addMonths(1)),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'The report has your summary, where the money went, budget vs '
                    'actual, top spending categories, and account and card balances. '
                    'Balances are as of today.',
                    style: TextStyle(fontSize: 13, height: 1.4, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _create,
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.picture_as_pdf_rounded),
                      label: Text(_busy ? 'Creating…' : 'Create and share PDF'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
