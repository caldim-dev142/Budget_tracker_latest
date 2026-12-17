// Turns the text of a bank-statement PDF into the same table the CSV / Excel
// import uses (Date, Description, Debit, Credit, Balance). Pure Dart: the text
// comes from pdf_text_extractor.dart, so this file is unit-tested directly.
//
// Accuracy comes from the Balance column: money in or out is decided by
// whether the balance went up or down, and every row is checked against the
// running balance. Rows that do not add up are still returned (the preview
// lets the user review them) but are counted as "not verified".

import 'csv_import_parser.dart';
import 'statement_reader.dart';

class PdfStatementResult {
  const PdfStatementResult({
    required this.file,
    required this.totalRows,
    required this.verifiedRows,
    required this.usedBalance,
  });

  final ParsedStatementFile file;
  final int totalRows;

  /// Rows whose amount matched the change in the running balance.
  final int verifiedRows;

  /// True when the statement has a Balance column (direction and checks are
  /// then reliable); false when direction came only from Dr/Cr markers.
  final bool usedBalance;
}

final _dateRe = RegExp(
  r'^\s*(\d{4}-\d{2}-\d{2}|\d{1,2}[\/\-\.]\d{1,2}[\/\-\.]\d{2,4}|\d{1,2}[\s\-]+[A-Za-z]{3,9}[\s\-,]+\d{2,4})',
);
// Money with exactly two decimals (so reference numbers are not mistaken for
// amounts), optional Indian/western grouping and an optional Dr/Cr suffix.
final _moneyRe = RegExp(r'(?<![\w.])-?\d[\d,]*\.\d{2}(?!\d)(?:\s?(?:Dr|Cr)\b\.?)?', caseSensitive: false);
final _skipRe = RegExp(
  r'(opening balance|closing balance|brought forward|carried forward|statement of|page \d|total debit|total credit|^\s*total\b|date\s+(narration|description|particulars)|generated on|this is a computer)',
  caseSensitive: false,
);
final _creditWords = RegExp(
  r'\b(salary|credit|refund|interest|cashback|received|reversal|deposit|dividend)\b',
  caseSensitive: false,
);

class _Txn {
  _Txn(this.date, this.description);
  final String date;
  String description;
  final List<String> money = [];
  bool get hasAmount => money.isNotEmpty;
}

String _paiseToText(int paise) {
  final a = paise.abs();
  return '${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
}

/// Parses statement [lines]. Throws [FormatException] with a plain message
/// when nothing usable is found.
PdfStatementResult parsePdfStatementLines(List<String> lines) {
  final txns = <_Txn>[];
  int? openingBalance;
  _Txn? current;

  for (final raw in lines) {
    final line = raw.replaceAll('\u00A0', ' ').trim();
    if (line.isEmpty) continue;

    final dateMatch = _dateRe.firstMatch(line);
    if (dateMatch != null) {
      var rest = line.substring(dateMatch.end).trim();
      // Optional second (value) date right after the first.
      final second = _dateRe.firstMatch(rest);
      if (second != null) rest = rest.substring(second.end).trim();
      final moneys = _moneyRe.allMatches(rest).toList();
      final desc = moneys.isEmpty ? rest : rest.substring(0, moneys.first.start).trim();
      current = _Txn(dateMatch.group(1)!.trim(), desc);
      for (final m in moneys) {
        current.money.add(m.group(0)!);
      }
      txns.add(current);
      continue;
    }

    final lower = line.toLowerCase();
    if (lower.contains('opening balance')) {
      final m = _moneyRe.firstMatch(line);
      if (m != null) openingBalance ??= parseAmountPaise(m.group(0)!);
      continue;
    }
    if (_skipRe.hasMatch(line)) continue;

    if (current != null) {
      final moneys = _moneyRe.allMatches(line).toList();
      if (!current.hasAmount && moneys.isNotEmpty) {
        // Amounts wrapped onto the next line.
        final before = line.substring(0, moneys.first.start).trim();
        if (before.isNotEmpty) current.description = '${current.description} $before'.trim();
        for (final m in moneys) {
          current.money.add(m.group(0)!);
        }
      } else if (moneys.isEmpty && current.description.length < 200) {
        // Wrapped description.
        current.description = '${current.description} $line'.trim();
      }
    }
  }

  final withAmounts = txns.where((t) => t.hasAmount).toList();
  if (withAmounts.isEmpty) {
    throw const FormatException(
      'Could not find any transactions in this PDF. Download the statement as CSV or Excel from your bank and import that instead.',
    );
  }

  final hasBalance = withAmounts.where((t) => t.money.length >= 2).length * 2 >= withAmounts.length;

  final rows = <List<String>>[
    ['Date', 'Description', 'Debit', 'Credit', 'Balance'],
  ];
  var verified = 0;
  int? prevBalance = openingBalance;

  for (var i = 0; i < withAmounts.length; i++) {
    final t = withAmounts[i];
    final amtRaw = hasBalance && t.money.length >= 2 ? t.money[t.money.length - 2] : t.money.first;
    final balRaw = hasBalance && t.money.length >= 2 ? t.money.last : null;
    final amt = parseAmountPaise(amtRaw)?.abs();
    final bal = balRaw == null ? null : parseAmountPaise(balRaw);
    if (amt == null || amt == 0) continue;

    String? dir; // 'dr' | 'cr'
    var checked = false;
    if (bal != null && prevBalance != null) {
      if (prevBalance + amt == bal) {
        dir = 'cr';
        checked = true;
      } else if (prevBalance - amt == bal) {
        dir = 'dr';
        checked = true;
      }
    }
    dir ??= drCrOf(amtRaw);
    if (dir == null && bal != null && i + 1 < withAmounts.length && prevBalance == null) {
      // First row without an opening balance: the next row tells us the
      // balance after this one, but not before. Use the description.
      dir = _creditWords.hasMatch(t.description) ? 'cr' : null;
    }
    if (dir == null && !hasBalance) {
      throw const FormatException(
        'This PDF does not show a balance or Dr/Cr marker, so money in and money out cannot be told apart reliably. Download the statement as CSV or Excel instead.',
      );
    }
    if (checked) verified++;
    prevBalance = bal ?? prevBalance;

    rows.add([
      t.date,
      t.description,
      dir == 'dr' ? _paiseToText(amt) : '',
      dir == 'cr' ? _paiseToText(amt) : '',
      bal == null ? '' : _paiseToText(bal),
    ]);
  }

  if (rows.length == 1) {
    throw const FormatException(
      'Could not read the amounts in this PDF. Download the statement as CSV or Excel from your bank and import that instead.',
    );
  }

  return PdfStatementResult(
    file: ParsedStatementFile(
      format: 'pdf',
      sheets: [ParsedStatementSheet(name: 'PDF statement', rows: rows)],
    ),
    totalRows: rows.length - 1,
    verifiedRows: verified,
    usedBalance: hasBalance,
  );
}
