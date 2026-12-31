import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A money cell: written as a number with 2 decimals and a number format, from
/// whole paise, so no floating point rounding can change an amount.
class XlsxMoney {
  const XlsxMoney(this.paise);
  final int paise;
}

/// Minimal .xlsx writer (one sheet). Text is stored inline, numbers as numbers,
/// the first row is bold. Opens in Excel, Google Sheets and LibreOffice.
///
/// Cell values: String, int, double, [XlsxMoney] or null (empty cell).
Uint8List buildXlsx({
  required String sheetName,
  required List<List<Object?>> rows,
  List<double>? columnWidths,
  Set<int> boldRows = const {},
}) {
  final archive = Archive();
  void add(String path, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  add('[Content_Types].xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>''');
  add('_rels/.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>''');
  add('xl/workbook.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="${_xml(safeSheetName(sheetName))}" sheetId="1" r:id="rId1"/></sheets></workbook>''');
  add('xl/_rels/workbook.xml.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>''');
  // Style 0 = normal, 1 = bold, 2 = rupee amount (₹#,##0.00), 3 = bold rupee amount.
  add('xl/styles.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="&quot;₹&quot;#,##0.00;[Red]-&quot;₹&quot;#,##0.00"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/></cellXfs></styleSheet>''');

  final sb = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');
  if (columnWidths != null && columnWidths.isNotEmpty) {
    sb.write('<cols>');
    for (var i = 0; i < columnWidths.length; i++) {
      sb.write('<col min="${i + 1}" max="${i + 1}" width="${columnWidths[i]}" customWidth="1"/>');
    }
    sb.write('</cols>');
  }
  sb.write('<sheetData>');
  for (var r = 0; r < rows.length; r++) {
    sb.write('<row r="${r + 1}">');
    final row = rows[r];
    for (var c = 0; c < row.length; c++) {
      final v = row[c];
      if (v == null) continue;
      final ref = '${columnName(c)}${r + 1}';
      final header = r == 0 || boldRows.contains(r);
      if (v is XlsxMoney) {
        sb.write('<c r="$ref" s="${header ? 3 : 2}"><v>${paiseToDecimal(v.paise)}</v></c>');
      } else if (v is int) {
        sb.write('<c r="$ref"${header ? ' s="1"' : ''}><v>$v</v></c>');
      } else if (v is double) {
        if (!v.isFinite) continue;
        sb.write('<c r="$ref"${header ? ' s="1"' : ''}><v>$v</v></c>');
      } else {
        sb.write('<c r="$ref" t="inlineStr"${header ? ' s="1"' : ''}><is><t xml:space="preserve">${_xml(_guardFormula(v.toString()))}</t></is></c>');
      }
    }
    sb.write('</row>');
  }
  sb.write('</sheetData></worksheet>');
  add('xl/worksheets/sheet1.xml', sb.toString());

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Column letters: 0 → A, 25 → Z, 26 → AA.
String columnName(int index) {
  var n = index;
  var s = '';
  do {
    s = String.fromCharCode(65 + n % 26) + s;
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return s;
}

/// Excel sheet names: at most 31 characters, none of  [ ] : * ? / \ .
String safeSheetName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').trim();
  final s = cleaned.isEmpty ? 'Sheet1' : cleaned;
  return s.length > 31 ? s.substring(0, 31) : s;
}

/// 12345 → "123.45", -5 → "-0.05" (no floating point).
String paiseToDecimal(int paise) {
  final neg = paise < 0;
  final a = paise.abs();
  final s = '${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  return neg ? '-$s' : s;
}

/// Text that starts with = + - @ would be run as a formula when the file is
/// opened (a known spreadsheet attack on exported notes). A leading apostrophe
/// keeps it plain text. Real numbers are written as numbers, never as text.
String _guardFormula(String s) {
  if (s.isEmpty) return s;
  const risky = {'=', '+', '-', '@'};
  return risky.contains(s[0]) ? "'$s" : s;
}

String _xml(String s) => _stripBad(s)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _stripBad(String s) => s.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
