import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'xlsx_writer.dart';

/// What the export needs from one entry (plain data, no database).
typedef ExportInput = ({
  DateTime date,
  String kind,
  String categoryId,
  String? accountId,
  String? note,
  int amountPaise,
});

class ExportRow {
  const ExportRow({
    required this.date,
    required this.type,
    required this.category,
    required this.account,
    required this.note,
    required this.amountPaise,
    required this.isIncome,
  });

  final DateTime date;
  final String type;
  final String category;
  final String account;
  final String note;
  final int amountPaise;
  final bool isIncome;
}

const exportKindLabels = <String, String>{
  'spending': 'Expense',
  'income': 'Income',
  'incomeDeduction': 'Deduction',
  'saving': 'Saving',
  'protection': 'Protection',
  'adjustment': 'Adjustment',
};

/// Turns entries into export rows, oldest first. Unknown categories and
/// accounts become "Uncategorized" and "" so a row is never dropped.
List<ExportRow> buildExportRows(
  List<ExportInput> entries, {
  required Map<String, String> categoryNames,
  required Map<String, String> accountNames,
}) {
  final rows = [
    for (final e in entries)
      ExportRow(
        date: e.date,
        type: exportKindLabels[e.kind] ?? e.kind,
        category: categoryNames[e.categoryId] ?? 'Uncategorized',
        account: e.accountId == null ? '' : (accountNames[e.accountId] ?? ''),
        note: (e.note ?? '').trim(),
        amountPaise: e.amountPaise.abs(),
        isIncome: e.kind == 'income',
      ),
  ]..sort((a, b) => a.date.compareTo(b.date));
  return rows;
}

/// Sum of money going out (everything except income and adjustments) and of
/// income. Adjustments (lent / borrowed) are listed but not totalled, the same
/// way search treats them.
({int spent, int income}) exportTotals(List<ExportRow> rows) {
  var spent = 0;
  var income = 0;
  for (final r in rows) {
    if (r.isIncome) {
      income += r.amountPaise;
    } else if (r.type != 'Adjustment') {
      spent += r.amountPaise;
    }
  }
  return (spent: spent, income: income);
}

String _d(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Excel file: Date, Type, Category, Account, Note, Amount (a real number
/// shown as ₹), then the total spent and total income.
Uint8List buildTransactionsXlsx(List<ExportRow> rows) {
  final t = exportTotals(rows);
  final n = rows.length;
  return buildXlsx(
    sheetName: 'Transactions',
    columnWidths: const [12, 12, 22, 20, 40, 16],
    // Header is row 0, entries 1..n, then a blank row and the totals.
    boldRows: n == 0 ? const {} : {n + 2, n + 3},
    rows: [
      ['Date', 'Type', 'Category', 'Account', 'Note', 'Amount'],
      for (final r in rows) [_d(r.date), r.type, r.category, r.account, r.note, XlsxMoney(r.amountPaise)],
      if (n > 0) ...[
        <Object?>[],
        ['Total spent', null, null, null, null, XlsxMoney(t.spent)],
        ['Total income', null, null, null, null, XlsxMoney(t.income)],
        ['Lent and borrowed entries are listed but not included in these totals.'],
      ],
    ],
  );
}

/// CSV text with the same columns. Fields with commas, quotes or line breaks
/// are quoted, and text that would be run as a formula is neutralised.
String buildTransactionsCsv(List<ExportRow> rows) {
  String f(String s) {
    var t = s;
    if (t.isNotEmpty && '=+-@'.contains(t[0])) t = "'$t";
    if (t.contains(',') || t.contains('"') || t.contains('\n') || t.contains('\r')) {
      t = '"${t.replaceAll('"', '""')}"';
    }
    return t;
  }

  final sb = StringBuffer('Date,Type,Category,Account,Note,Amount\n');
  for (final r in rows) {
    sb.write('${_d(r.date)},${f(r.type)},${f(r.category)},${f(r.account)},${f(r.note)},${paiseToDecimal(r.amountPaise)}\n');
  }
  return sb.toString();
}

const _maxPdfRows = 5000;

/// A readable PDF list. [format] turns paise into text (so the amounts match
/// the rest of the app). Very long lists are cut at 5,000 rows with a note.
Future<Uint8List> buildTransactionsPdf(
  List<ExportRow> rows, {
  required String title,
  required String rangeLabel,
  required String generatedOn,
  required String Function(int paise) format,
  required pw.Font regular,
  required pw.Font bold,
}) async {
  const ink = PdfColor.fromInt(0xFF14141A);
  const muted = PdfColor.fromInt(0xFF5C5C57);
  const line = PdfColor.fromInt(0xFFE4E2DB);
  const tint = PdfColor.fromInt(0xFFDDF3F0);

  final shown = rows.length > _maxPdfRows ? rows.sublist(0, _maxPdfRows) : rows;
  final totals = exportTotals(rows);
  final doc = pw.Document(title: title);

  pw.Widget cell(String t, {bool isBold = false, pw.TextAlign align = pw.TextAlign.left}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: pw.Text(
          t,
          textAlign: align,
          maxLines: 2,
          style: pw.TextStyle(font: isBold ? bold : regular, fontSize: 8.5, color: ink),
        ),
      );

  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 36),
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
      ),
      footer: (ctx) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('CalBudget · generated $generatedOn', style: pw.TextStyle(font: regular, fontSize: 8, color: muted)),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: pw.TextStyle(font: regular, fontSize: 8, color: muted)),
        ],
      ),
      build: (ctx) => [
        pw.Text(title, style: pw.TextStyle(font: bold, fontSize: 18, color: ink)),
        pw.SizedBox(height: 2),
        pw.Text(rangeLabel, style: pw.TextStyle(font: regular, fontSize: 10, color: muted)),
        pw.SizedBox(height: 6),
        pw.Text(
          '${rows.length} transactions · Spent ${format(totals.spent)} · Income ${format(totals.income)}',
          style: pw.TextStyle(font: bold, fontSize: 10, color: ink),
        ),
        pw.SizedBox(height: 10),
        if (shown.isEmpty)
          pw.Text('No transactions in this period.', style: pw.TextStyle(font: regular, fontSize: 10, color: muted))
        else
          pw.Table(
            columnWidths: const {
              0: pw.FixedColumnWidth(54),
              1: pw.FixedColumnWidth(54),
              2: pw.FlexColumnWidth(2),
              3: pw.FlexColumnWidth(3),
              4: pw.FixedColumnWidth(66),
            },
            border: const pw.TableBorder(
              horizontalInside: pw.BorderSide(color: line, width: 0.5),
              bottom: pw.BorderSide(color: line, width: 0.5),
            ),
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: tint),
                children: [
                  cell('Date', isBold: true),
                  cell('Type', isBold: true),
                  cell('Category', isBold: true),
                  cell('Note', isBold: true),
                  cell('Amount', isBold: true, align: pw.TextAlign.right),
                ],
              ),
              for (final r in shown)
                pw.TableRow(
                  children: [
                    cell(_d(r.date)),
                    cell(r.type),
                    cell(r.category),
                    cell(r.note),
                    cell('${r.isIncome ? '+' : '-'}${format(r.amountPaise)}', align: pw.TextAlign.right),
                  ],
                ),
            ],
          ),
        if (rows.length > _maxPdfRows)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'Showing the first $_maxPdfRows of ${rows.length}. Use a shorter date range or the Excel export for the rest.',
              style: pw.TextStyle(font: regular, fontSize: 9, color: muted),
            ),
          ),
      ],
    ),
  );
  return doc.save();
}
