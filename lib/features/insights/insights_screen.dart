// Phase 1 of AI insights: "Explain this month" screen.
//
// Shows plain-language insights worked out from your own entries. Nothing here
// uses an AI model, nothing is sent anywhere and nothing is changed.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_reveal.dart';
import '../../core/utils/money.dart';
import '../../core/utils/month.dart';
import 'insights_data.dart';
import 'insights_engine.dart';
import 'insights_models.dart';
import 'number_guard.dart';
import '../../shared/widgets/app_states.dart';
import '../../core/theme/app_theme.dart';

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  late YearMonth _ym;

  @override
  void initState() {
    super.initState();
    _ym = YearMonth.now();
  }

  @override
  Widget build(BuildContext context) {
    final inputs = ref.watch(insightsInputsProvider(_ym));
    final canGoNext = _ym.isBefore(YearMonth.now());

    return Scaffold(
      appBar: AppBar(title: const Text('Explain this month')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: () => setState(() => _ym = _ym.previous),
                ),
                SizedBox(
                  width: 140,
                  child: Text(
                    _ym.toDisplayString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed:
                      canGoNext ? () => setState(() => _ym = _ym.next) : null,
                ),
              ],
            ),
          ),
          Expanded(
            child: inputs.when(
              loading: () => const AppLoadingList(),
              error: (e, _) => const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Could not load the insights.',
                      textAlign: TextAlign.center),
                ),
              ),
              data: (data) => _body(context, data),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, InsightsInputs data) {
    final cs = Theme.of(context).colorScheme;
    final remaining = InsightsEngine.explainRemaining(
        data.current, previous: data.previous);
    final summary = InsightsEngine.monthlySummary(
        data.current, previous: data.previous);
    final unusual = InsightsEngine.unusualSpending(data.current, data.history);
    final duplicates = InsightsEngine.duplicateCharges(data.entries);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: AppReveal.stagger([
        _ReportCard(report: remaining),
        _ReportCard(report: summary),
        _AsyncReportCard(
            title: 'Cash-flow outlook', value: ref.watch(cashFlowInsightProvider)),
        _AsyncReportCard(title: 'Debts', value: ref.watch(debtInsightProvider)),
        _AsyncReportCard(
            title: 'Saving goals', value: ref.watch(goalInsightProvider)),
        _ReportCard(report: unusual),
        _ReportCard(report: duplicates),
        _NumbersCard(figures: data.current),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'The cash-flow outlook, debts and saving goals show your position '
            'today, not only the month above. These insights are worked out '
            'on your phone from your own entries. Nothing is sent anywhere, '
            'and nothing is changed. They explain your numbers; they are not '
            'financial advice.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      ]),
    );
  }
}

/// Shows a line only if every number in it matches the numbers the engine
/// recorded for it.
bool _verified(InsightLine l) => NumberGuard.isSafe(
      l.text,
      allowedPaise: l.paise.toSet(),
      allowedPercents: l.percents.toSet(),
      allowedRatesBps: l.ratesBps.toSet(),
    );

/// A report that loads on its own. If it cannot load, only this card shows a
/// message and the rest of the screen still works.
class _AsyncReportCard extends StatelessWidget {
  const _AsyncReportCard({required this.title, required this.value});

  final String title;
  final AsyncValue<InsightReport> value;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: (report) => _ReportCard(report: report),
      loading: () => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text(title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
      error: (_, __) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('$title: could not be loaded right now.'),
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final InsightReport report;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              report.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            for (final l in report.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(_icon(l.tone),
                          size: 18, color: _color(l.tone, cs)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _verified(l)
                            ? l.text
                            : 'One line was hidden because its numbers could '
                                'not be verified.',
                        style: const TextStyle(fontSize: 14, height: 1.35),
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

  IconData _icon(InsightTone t) => switch (t) {
        InsightTone.good => Icons.check_circle_outline_rounded,
        InsightTone.watch => Icons.error_outline_rounded,
        InsightTone.info => Icons.info_outline_rounded,
      };

  Color _color(InsightTone t, ColorScheme cs) => switch (t) {
        InsightTone.good => LayerPalette.income,
        InsightTone.watch => const Color(0xFFF2A93B),
        InsightTone.info => cs.onSurfaceVariant,
      };
}

/// The exact figures behind the sentences, so the user can check them.
class _NumbersCard extends StatelessWidget {
  const _NumbersCard({required this.figures});

  final MonthFigures figures;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, int)>[
      ('Opening balance + last month\'s reserves', figures.openingPaise),
      ('Income', figures.incomePaise),
      ('Adjustments', figures.adjustmentsPaise),
      ('Spending', figures.spendingPaise),
      ('Protection', figures.protectionPaise),
      ('Saving', figures.savingPaise),
      ('Reserves', figures.reservesPaise),
      ('Remaining', figures.remainingPaise),
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: const Text('See the numbers',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        subtitle: Text('The exact figures for ${figures.label}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(child: Text(r.$1)),
                  Text(
                    MoneyFormatter.formatCompact(Money(r.$2)),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
