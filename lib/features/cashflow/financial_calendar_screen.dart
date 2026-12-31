// Tier 3: Financial Calendar. Shows card bills, bills, EMIs, repeating items and
// money owed to you on a month grid. Tap a day to see what is planned.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_reveal.dart';
import 'cash_flow_data.dart';
import 'cash_flow_engine.dart';
import 'cash_flow_ui.dart';
import '../../shared/widgets/app_states.dart';
import '../../core/theme/app_theme.dart';

class FinancialCalendarScreen extends ConsumerStatefulWidget {
  const FinancialCalendarScreen({super.key});

  @override
  ConsumerState<FinancialCalendarScreen> createState() =>
      _FinancialCalendarScreenState();
}

class _FinancialCalendarScreenState
    extends ConsumerState<FinancialCalendarScreen> {
  late DateTime _month;
  DateTime? _selected;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _selected = dateOnly(now);
  }

  void _shift(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selected = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final inputs = ref.watch(cashFlowInputsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Financial calendar')),
      body: inputs.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => const Center(child: Text('Could not load the calendar.')),
        data: (data) => _body(context, data),
      ),
    );
  }

  Widget _body(BuildContext context, CashFlowInputs data) {
    final cs = Theme.of(context).colorScheme;
    final today = data.today;
    final thisMonth = DateTime(today.year, today.month);
    final lastMonth = DateTime(today.year, today.month + 2);
    final canPrev = _month.isAfter(thisMonth);
    final canNext = _month.isBefore(lastMonth);

    final byDay = groupEventsByDay(data.events);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leading = DateTime(_month.year, _month.month, 1).weekday - 1;

    final monthEvents = data.events.where((e) =>
        e.date.year == _month.year && e.date.month == _month.month);
    var monthIn = 0;
    var monthOut = 0;
    for (final e in monthEvents) {
      if (e.amountPaise > 0) {
        monthIn += e.amountPaise;
      } else {
        monthOut += -e.amountPaise;
      }
    }

    final cells = <Widget>[
      for (var i = 0; i < leading; i++) const SizedBox.shrink(),
      for (var d = 1; d <= daysInMonth; d++)
        _DayCell(
          date: DateTime(_month.year, _month.month, d),
          today: today,
          events: byDay[DateTime(_month.year, _month.month, d)] ?? const [],
          selected: _selected == DateTime(_month.year, _month.month, d),
          onTap: () => setState(
              () => _selected = DateTime(_month.year, _month.month, d)),
        ),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const SizedBox.shrink());
    }

    final rows = <Widget>[];
    for (var i = 0; i < cells.length; i += 7) {
      rows.add(Row(
        children: [for (final c in cells.sublist(i, i + 7)) Expanded(child: c)],
      ));
    }

    final selectedEvents =
        _selected == null ? const <CashEvent>[] : (byDay[_selected] ?? const []);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: AppReveal.stagger([
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Previous month',
                      onPressed: canPrev ? () => _shift(-1) : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Text(
                        DateFormat('MMMM yyyy').format(_month),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next month',
                      onPressed: canNext ? () => _shift(1) : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
                Row(
                  children: [
                    for (final w in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                      Expanded(
                        child: Center(
                          child: Text(
                            w,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                ...rows,
                const SizedBox(height: 10),
                const Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    _LegendDot(color: Color(0xFFB3261E), label: 'Card bill'),
                    _LegendDot(color: Color(0xFFF2A93B), label: 'Bill'),
                    _LegendDot(color: Color(0xFFF2994A), label: 'Repeating'),
                    _LegendDot(color: LayerPalette.protection, label: 'EMI'),
                    _LegendDot(color: LayerPalette.income, label: 'Money in'),
                  ],
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: _MonthStat(
                    label: 'Coming in',
                    value: rupees(monthIn),
                    color: LayerPalette.income,
                  ),
                ),
                Container(width: 1, height: 32, color: cs.outlineVariant),
                Expanded(
                  child: _MonthStat(
                    label: 'Going out',
                    value: rupees(monthOut),
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _selected == null ? 'Pick a day' : longDate(_selected!),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                if (selectedEvents.isEmpty)
                  Text(
                    'Nothing planned for this day.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  )
                else
                  for (final e in selectedEvents) EventTile(event: e),
              ],
            ),
          ),
        ),
        if (data.cardsWithoutDueDay.isNotEmpty)
          NoticeBox(
            icon: Icons.info_outline_rounded,
            color: const Color(0xFFF2994A),
            text:
                'Set a payment due day for ${data.cardsWithoutDueDay.join(', ')} '
                '(More → Reminders) to see the card bill here.',
          ),
        if (data.loanEmiAssumed)
          const NoticeBox(
            icon: Icons.info_outline_rounded,
            text:
                'Loan EMIs are shown on the 5th of each month until you can set an exact EMI day.',
          ),
      ], stepMs: 60),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.today,
    required this.events,
    required this.selected,
    required this.onTap,
  });

  final DateTime date;
  final DateTime today;
  final List<CashEvent> events;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isToday = date == today;
    final kinds = events.map((e) => e.kind).toSet().take(3).toList();
    final past = date.isBefore(today);
    return Semantics(
      button: true,
      label: '${longDate(date)}${events.isEmpty ? '' : ', ${events.length} planned'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          height: 48,
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer
                : (isToday ? cs.primary.withValues(alpha: 0.10) : null),
            borderRadius: BorderRadius.circular(14),
            border: isToday ? Border.all(color: cs.primary, width: 1.2) : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${date.day}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isToday || selected ? FontWeight.w800 : FontWeight.w600,
                  color: past ? cs.onSurfaceVariant : cs.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final k in kinds)
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: eventColor(k),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _MonthStat extends StatelessWidget {
  const _MonthStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color),
        ),
      ],
    );
  }
}
