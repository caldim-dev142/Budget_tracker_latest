// Tier 3: builds the monthly PDF report. This file only lays out numbers it is
// given (as ready-made text); it never calculates money itself, so the figures
// always match the dashboard.

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class MonthlyReportData {
  const MonthlyReportData({
    required this.monthLabel,
    required this.statusLabel,
    required this.generatedOn,
    required this.summary,
    required this.waterfall,
    required this.layers,
    required this.topCategories,
    required this.accounts,
    required this.cards,
  });

  final String monthLabel;
  final String statusLabel;
  final String generatedOn;

  /// [label, amount] rows.
  final List<List<String>> summary;
  final List<List<String>> waterfall;

  /// [name, budget, actual, difference] rows.
  final List<List<String>> layers;

  /// [category, amount, share] rows.
  final List<List<String>> topCategories;

  /// [name, balance] rows.
  final List<List<String>> accounts;

  /// [name, owed] rows.
  final List<List<String>> cards;
}

const _brand = PdfColor.fromInt(0xFF0F766E);
const _ink = PdfColor.fromInt(0xFF14141A);
const _muted = PdfColor.fromInt(0xFF5C5C57);
const _line = PdfColor.fromInt(0xFFE4E2DB);
const _tint = PdfColor.fromInt(0xFFDDF3F0);

Future<Uint8List> buildMonthlyReportPdf(
  MonthlyReportData d, {
  required pw.Font regular,
  required pw.Font bold,
}) async {
  final doc = pw.Document(title: 'CalBudget report ${d.monthLabel}');

  pw.Widget heading(String t) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 18, bottom: 6),
        child: pw.Text(t,
            style: pw.TextStyle(font: bold, fontSize: 13, color: _brand)),
      );

  pw.Widget cell(String t,
          {bool isBold = false,
          pw.TextAlign align = pw.TextAlign.left,
          PdfColor? color}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: pw.Text(
          t,
          textAlign: align,
          style: pw.TextStyle(
            font: isBold ? bold : regular,
            fontSize: 10,
            color: color ?? _ink,
          ),
        ),
      );

  pw.Widget table(List<String> header, List<List<String>> rows,
      {Map<int, pw.TableColumnWidth>? widths}) {
    if (rows.isEmpty) {
      return pw.Text('Nothing to show.',
          style: pw.TextStyle(font: regular, fontSize: 10, color: _muted));
    }
    pw.TextAlign alignFor(int i) =>
        i == 0 ? pw.TextAlign.left : pw.TextAlign.right;
    return pw.Table(
      columnWidths: widths,
      border: const pw.TableBorder(
        horizontalInside: pw.BorderSide(color: _line, width: 0.6),
        bottom: pw.BorderSide(color: _line, width: 0.6),
      ),
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _tint),
          children: [
            for (var i = 0; i < header.length; i++)
              cell(header[i], isBold: true, align: alignFor(i)),
          ],
        ),
        for (final r in rows)
          pw.TableRow(children: [
            for (var i = 0; i < r.length; i++) cell(r[i], align: alignFor(i)),
          ]),
      ],
    );
  }

  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 40),
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
      ),
      footer: (ctx) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('CalBudget · generated ${d.generatedOn}',
              style: pw.TextStyle(font: regular, fontSize: 8, color: _muted)),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: pw.TextStyle(font: regular, fontSize: 8, color: _muted)),
        ],
      ),
      build: (ctx) => [
        pw.Container(
          padding: const pw.EdgeInsets.all(16),
          decoration: pw.BoxDecoration(
            color: _brand,
            borderRadius: pw.BorderRadius.circular(10),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Monthly report',
                  style: pw.TextStyle(
                      font: regular, fontSize: 10, color: PdfColors.white)),
              pw.SizedBox(height: 2),
              pw.Text(d.monthLabel,
                  style: pw.TextStyle(
                      font: bold, fontSize: 22, color: PdfColors.white)),
              pw.SizedBox(height: 2),
              pw.Text(d.statusLabel,
                  style: pw.TextStyle(
                      font: regular, fontSize: 10, color: PdfColors.white)),
            ],
          ),
        ),
        heading('Summary'),
        table(['', 'Amount'], d.summary,
            widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)}),
        heading('Where the money went (waterfall)'),
        table(['Step', 'Amount'], d.waterfall,
            widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)}),
        heading('Budget vs actual'),
        table(['Group', 'Budget', 'Actual', 'Difference'], d.layers),
        heading('Top spending categories'),
        table(['Category', 'Spent', 'Share'], d.topCategories),
        heading('Accounts today'),
        table(['Account', 'Balance'], d.accounts,
            widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)}),
        heading('Credit cards today'),
        table(['Card', 'Owed'], d.cards,
            widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)}),
      ],
    ),
  );

  return doc.save();
}
