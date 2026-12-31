// Shared look for the Tier 3 screens: event colours, icons and small widgets.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/utils/money.dart';
import 'cash_flow_engine.dart';
import '../../core/theme/app_theme.dart';

Color eventColor(CashEventKind k) => switch (k) {
      CashEventKind.income => LayerPalette.income,
      CashEventKind.receivable => LayerPalette.income,
      CashEventKind.recurringIn => LayerPalette.income,
      CashEventKind.recurringOut => const Color(0xFFF2994A),
      CashEventKind.bill => const Color(0xFFF2A93B),
      CashEventKind.cardDue => const Color(0xFFB3261E),
      CashEventKind.emi => LayerPalette.protection,
    };

IconData eventIcon(CashEventKind k) => switch (k) {
      CashEventKind.income => Icons.south_west_rounded,
      CashEventKind.receivable => Icons.handshake_outlined,
      CashEventKind.recurringIn => Icons.autorenew_rounded,
      CashEventKind.recurringOut => Icons.autorenew_rounded,
      CashEventKind.bill => Icons.receipt_long_outlined,
      CashEventKind.cardDue => Icons.credit_card_rounded,
      CashEventKind.emi => Icons.account_balance_outlined,
    };

String eventLabel(CashEventKind k) => switch (k) {
      CashEventKind.income => 'Income',
      CashEventKind.receivable => 'Money owed to you',
      CashEventKind.recurringIn => 'Repeating income',
      CashEventKind.recurringOut => 'Repeating payment',
      CashEventKind.bill => 'Bill',
      CashEventKind.cardDue => 'Card bill',
      CashEventKind.emi => 'Loan EMI',
    };

String rupees(int paise) => MoneyFormatter.formatCompact(Money(paise));

final DateFormat _dayMonth = DateFormat('d MMM');
final DateFormat _dayMonthWeekday = DateFormat('EEE, d MMM');

String shortDate(DateTime d) => _dayMonth.format(d);
String longDate(DateTime d) => _dayMonthWeekday.format(d);

/// One row describing a dated money movement.
class EventTile extends StatelessWidget {
  const EventTile({super.key, required this.event, this.trailingNote});

  final CashEvent event;

  /// Optional small line under the amount (e.g. the balance after it).
  final String? trailingNote;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = eventColor(event.kind);
    final inflow = event.isInflow;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(eventIcon(event.kind), size: 20, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                Text(
                  '${eventLabel(event.kind)} · ${shortDate(event.date)}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${inflow ? '+' : '-'}${rupees(event.amountPaise.abs())}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: inflow ? LayerPalette.income : cs.onSurface,
                ),
              ),
              if (trailingNote != null)
                Text(
                  trailingNote!,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A rounded info box with an icon (used for tips and warnings).
class NoticeBox extends StatelessWidget {
  const NoticeBox({
    super.key,
    required this.icon,
    required this.text,
    this.color,
  });

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 13, height: 1.35)),
          ),
        ],
      ),
    );
  }
}
