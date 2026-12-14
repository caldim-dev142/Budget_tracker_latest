// Shared helper for writing insight sentences. It formats numbers and records
// every number it wrote, so the number check can verify the sentence later.

import '../../core/utils/money.dart';
import 'insights_models.dart';

const List<String> monthShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Collects the numbers used in one sentence while it is written.
class LineBuilder {
  final List<int> _paise = [];
  final List<int> _percents = [];
  final List<int> _rates = [];

  /// Formats an amount as rupees and records it. Amounts are written as
  /// absolute values; the wording around them says higher/lower/below zero.
  String m(int paise) {
    final a = paise.abs();
    _paise.add(a);
    return MoneyFormatter.formatCompact(Money(a));
  }

  /// Writes a whole-number percentage and records it.
  String p(int percent) {
    _percents.add(percent);
    return '$percent%';
  }

  /// Writes a yearly interest rate given in basis points (4250 = 42.5%).
  /// Whole percentages are written as "42%"; others keep up to two decimals.
  String rate(int bps) {
    final whole = bps ~/ 100;
    final frac = bps % 100;
    if (frac == 0) return p(whole);
    _rates.add(bps);
    var f = frac.toString().padLeft(2, '0');
    if (f.endsWith('0')) f = f.substring(0, 1);
    return '$whole.$f%';
  }

  InsightLine build(String text, InsightTone tone) => InsightLine(
        text: text,
        tone: tone,
        paise: List<int>.of(_paise),
        percents: List<int>.of(_percents),
        ratesBps: List<int>.of(_rates),
      );
}

/// "Mar 2028" for the first day of a month.
String monthYear(DateTime d) => '${monthShort[d.month - 1]} ${d.year}';

/// "12 Jan".
String dayMonth(DateTime d) => '${d.day} ${monthShort[d.month - 1]}';
