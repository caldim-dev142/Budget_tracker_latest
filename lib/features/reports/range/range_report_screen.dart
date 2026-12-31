import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/money.dart';
import 'range_report.dart';
import '../../../core/theme/app_reveal.dart';
import '../../../core/theme/app_theme.dart';

/// Report for a user-chosen period (e.g. 1 Oct – 15 Oct). Monthly and yearly
/// reports are unchanged.
class RangeReportScreen extends ConsumerStatefulWidget {
  const RangeReportScreen({super.key});

  @override
  ConsumerState<RangeReportScreen> createState() => _RangeReportScreenState();
}

class _RangeReportScreenState extends ConsumerState<RangeReportScreen> {
  late DateRange _range;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _range = DateRange(DateTime(now.year, now.month, 1), DateTime(now.year, now.month, now.day));
  }

  static String _fmt(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: DateTimeRange(start: _range.from, end: _range.to),
      helpText: 'Report period',
    );
    if (picked != null) {
      setState(() => _range = DateRange(picked.start, picked.end));
    }
  }

  void _preset(String p) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      switch (p) {
        case 'last7':
          _range = DateRange(today.subtract(const Duration(days: 6)), today);
        case 'last30':
          _range = DateRange(today.subtract(const Duration(days: 29)), today);
        case 'thisMonth':
          _range = DateRange(DateTime(now.year, now.month, 1), today);
        case 'lastMonth':
          _range = DateRange(DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0));
        case 'fy':
          // Indian financial year: 1 April – 31 March.
          final fyStart = now.month >= 4 ? DateTime(now.year, 4, 1) : DateTime(now.year - 1, 4, 1);
          _range = DateRange(fyStart, today);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final async = ref.watch(rangeReportProvider(_range));

    return Scaffold(
      appBar: AppBar(title: const Text('Custom Date Range')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: AppReveal.stagger([
          OutlinedButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.date_range_rounded),
            label: Text('${_fmt(_range.from)}  →  ${_fmt(_range.to)}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final p in const [
                ('last7', 'Last 7 days'),
                ('last30', 'Last 30 days'),
                ('thisMonth', 'This month'),
                ('lastMonth', 'Last month'),
                ('fy', 'This financial year'),
              ])
                ActionChip(label: Text(p.$2), onPressed: () => _preset(p.$1)),
            ],
          ),
          const SizedBox(height: 16),
          async.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text(AppFeedback.formatError(e), style: TextStyle(color: cs.error)),
            data: (r) => r.entryCount == 0
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text('No transactions in this period.',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  )
                : _ReportBody(report: r),
          ),
        ]),
      ),
    );
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({required this.report});
  final RangeReport report;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = report;
    String m(int p) => MoneyFormatter.formatCompact(Money(p));

    Widget row(String label, int paise, {bool bold = false, Color? color, String prefix = ''}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500))),
              Text('$prefix${m(paise)}',
                  style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: color)),
            ],
          ),
        );

    const kinds = [
      ('income', 'Income'),
      ('spending', 'Spending'),
      ('protection', 'Protection'),
      ('saving', 'Saving'),
      ('adjustment', 'Adjustments'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
          ),
          child: Column(
            children: [
              row('Income', r.netIncomePaise, color: LayerPalette.income),
              if (r.incomeDeductionPaise != 0)
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text(
                    'Gross ${m(r.grossIncomePaise)} − deductions ${m(r.incomeDeductionPaise)}',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
              row('Adjustments', r.adjustmentsPaise, prefix: r.adjustmentsPaise > 0 ? '+' : ''),
              row('Spending', r.spendingPaise, prefix: '−'),
              row('Protection', r.protectionPaise, prefix: '−'),
              row('Saving', r.savingPaise, prefix: '−'),
              const Divider(height: 20),
              row('Net flow for this period', r.netFlowPaise,
                  bold: true, color: r.netFlowPaise < 0 ? cs.error : LayerPalette.income),
              const SizedBox(height: 4),
              Text(
                'Remaining is only shown for whole months, because it depends on the month\'s opening balance '
                'and reserves. ${r.entryCount} transactions in this period.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (final k in kinds)
          if ((r.byKind[k.$1] ?? const []).isNotEmpty) _CategorySection(title: k.$2, items: r.byKind[k.$1]!),
      ],
    );
  }
}

class _CategorySection extends StatelessWidget {
  const _CategorySection({required this.title, required this.items});
  final String title;
  final List<CategoryTotal> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = items.fold<int>(0, (s, i) => s + i.paise);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title.toUpperCase(),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cs.onSurfaceVariant)),
                ),
                Text(MoneyFormatter.formatCompact(Money(total)), style: const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 6),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('${i.name} (${i.count})', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        Text(MoneyFormatter.formatCompact(Money(i.paise)),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: total == 0 ? 0 : (i.paise.abs() / total.abs()).clamp(0.0, 1.0),
                        minHeight: 5,
                        backgroundColor: cs.surfaceContainerHighest,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
