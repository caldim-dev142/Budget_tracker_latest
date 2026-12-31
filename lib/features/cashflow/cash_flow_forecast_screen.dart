// Tier 3: Cash-flow Forecast. Projects your balance for the next 30, 60 or 90
// days from your accounts, bills, card bills, EMIs, repeating items and money
// owed to you, and warns before the balance runs low.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_reveal.dart';
import 'cash_flow_data.dart';
import 'cash_flow_engine.dart';
import 'cash_flow_ui.dart';
import '../../shared/widgets/app_states.dart';
import '../../core/theme/app_theme.dart';

class CashFlowForecastScreen extends ConsumerStatefulWidget {
  const CashFlowForecastScreen({super.key});

  @override
  ConsumerState<CashFlowForecastScreen> createState() =>
      _CashFlowForecastScreenState();
}

class _CashFlowForecastScreenState
    extends ConsumerState<CashFlowForecastScreen> {
  int _days = 30;
  bool _includeSpend = true;

  @override
  Widget build(BuildContext context) {
    final inputs = ref.watch(cashFlowInputsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Cash-flow forecast')),
      body: inputs.when(
        loading: () => const AppLoadingList(),
        error: (e, _) =>
            const Center(child: Text('Could not load the forecast.')),
        data: (data) => _body(context, data),
      ),
    );
  }

  Widget _body(BuildContext context, CashFlowInputs data) {
    final cs = Theme.of(context).colorScheme;
    final spend = _includeSpend ? data.avgDailySpendPaise : 0;
    final f = buildForecast(
      startBalancePaise: data.startBalancePaise,
      today: data.today,
      horizonDays: _days,
      events: data.events,
      dailySpendPaise: spend,
    );
    final endDate = f.days.last.date;

    // Upcoming events with the running balance after each day.
    final rows = <Widget>[];
    for (final d in f.days) {
      if (d.events.isEmpty) continue;
      for (var i = 0; i < d.events.length; i++) {
        rows.add(EventTile(
          event: d.events[i],
          trailingNote: i == d.events.length - 1
              ? 'Balance ${rupees(d.closingPaise)}'
              : null,
        ));
      }
      if (rows.length >= 60) break;
    }

    final low = f.firstLowDate;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: AppReveal.stagger([
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 30, label: Text('30 days')),
            ButtonSegment(value: 60, label: Text('60 days')),
            ButtonSegment(value: 90, label: Text('90 days')),
          ],
          selected: {_days},
          onSelectionChanged: (s) => setState(() => _days = s.first),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Balance on ${shortDate(endDate)}',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Text(
                  rupees(f.endPaise),
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: f.endPaise < 0 ? const Color(0xFFB3261E) : cs.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Today ${rupees(f.startPaise)} · in ${rupees(f.totalInPaise)} · out ${rupees(f.totalOutPaise)}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 150,
                  width: double.infinity,
                  child: Semantics(
                    label: 'Line chart of your forecast balance',
                    child: CustomPaint(
                      painter: _BalanceChartPainter(
                        values: [for (final d in f.days) d.closingPaise],
                        lineColor: cs.primary,
                        zeroColor: const Color(0xFFB3261E),
                        gridColor: cs.outlineVariant,
                        lowIndex: f.days.indexWhere((d) => d.date == f.lowestDate),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(shortDate(data.today),
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    Text(shortDate(endDate),
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (low != null)
          NoticeBox(
            icon: Icons.warning_amber_rounded,
            color: const Color(0xFFB3261E),
            text:
                'Low balance on ${longDate(low)}. Your balance drops to '
                '${rupees(f.lowestPaise)} around ${shortDate(f.lowestDate)}. '
                'Move money in or delay a payment before then.',
          )
        else
          NoticeBox(
            icon: Icons.check_circle_outline_rounded,
            color: LayerPalette.income,
            text:
                'You stay above zero for the next $_days days. '
                'Lowest point: ${rupees(f.lowestPaise)} on ${shortDate(f.lowestDate)}.',
          ),
        Card(
          child: SwitchListTile(
            value: _includeSpend,
            onChanged: data.avgDailySpendPaise == 0
                ? null
                : (v) => setState(() => _includeSpend = v),
            title: const Text('Include usual daily spending',
                style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              data.avgDailySpendPaise == 0
                  ? 'Not enough spending history yet.'
                  : 'About ${rupees(data.avgDailySpendPaise)} a day, from your last 60 days.',
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('What is coming',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                if (rows.isEmpty)
                  Text('Nothing planned in this period.',
                      style: TextStyle(color: cs.onSurfaceVariant))
                else
                  ...rows,
              ],
            ),
          ),
        ),
        if (data.cardsWithoutDueDay.isNotEmpty)
          NoticeBox(
            icon: Icons.info_outline_rounded,
            color: const Color(0xFFF2994A),
            text:
                'Card bills for ${data.cardsWithoutDueDay.join(', ')} are not included. '
                'Set their payment due day in More → Reminders.',
          ),
        if (data.loanEmiAssumed)
          const NoticeBox(
            icon: Icons.info_outline_rounded,
            text:
                'Loan EMIs are placed on the 5th of each month until you can set an exact EMI day.',
          ),
        Text(
          'This is an estimate based on what you have entered. It does not change any balance.',
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ], stepMs: 60),
    );
  }
}

class _BalanceChartPainter extends CustomPainter {
  _BalanceChartPainter({
    required this.values,
    required this.lineColor,
    required this.zeroColor,
    required this.gridColor,
    required this.lowIndex,
  });

  final List<int> values;
  final Color lineColor;
  final Color zeroColor;
  final Color gridColor;
  final int lowIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    var minV = values.reduce((a, b) => a < b ? a : b);
    var maxV = values.reduce((a, b) => a > b ? a : b);
    if (minV > 0) minV = 0;
    if (maxV < 0) maxV = 0;
    if (maxV == minV) maxV = minV + 1;
    final range = (maxV - minV).toDouble();

    double x(int i) => size.width * i / (values.length - 1);
    double y(int v) => size.height - (v - minV) / range * size.height;

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), grid);

    // Zero line when the balance can go below it.
    if (minV < 0) {
      final z = Paint()
        ..color = zeroColor.withValues(alpha: 0.6)
        ..strokeWidth = 1;
      final zy = y(0);
      var dx = 0.0;
      while (dx < size.width) {
        canvas.drawLine(Offset(dx, zy), Offset(dx + 4, zy), z);
        dx += 8;
      }
    }

    final path = Path()..moveTo(x(0), y(values[0]));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(x(i), y(values[i]));
    }

    final fill = Path.from(path)
      ..lineTo(x(values.length - 1), size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: 0.22),
            lineColor.withValues(alpha: 0.0),
          ],
        ).createShader(Offset.zero & size),
    );

    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    if (lowIndex >= 0 && lowIndex < values.length) {
      final c = Offset(x(lowIndex), y(values[lowIndex]));
      canvas.drawCircle(c, 5, Paint()..color = Colors.white);
      canvas.drawCircle(
        c,
        4,
        Paint()..color = values[lowIndex] < 0 ? zeroColor : lineColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BalanceChartPainter old) =>
      old.values != values || old.lineColor != lineColor;
}
