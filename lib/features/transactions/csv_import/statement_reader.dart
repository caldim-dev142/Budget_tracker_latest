import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'csv_import_parser.dart';

/// A single worksheet or table extracted from a CSV or Excel statement file.
class ParsedStatementSheet {
  const ParsedStatementSheet({
    required this.name,
    required this.rows,
  });

  final String name;
  final List<List<String>> rows;
}

/// Result of decoding a bank statement file (`.csv`, `.txt`, or `.xlsx`).
class ParsedStatementFile {
  const ParsedStatementFile({
    required this.format,
    required this.sheets,
  });

  /// `'csv'` or `'xlsx'`
  final String format;
  final List<ParsedStatementSheet> sheets;
}

/// Isolate-safe entry point: parses `.csv`, `.txt`, or `.xlsx` bytes into sheets.
ParsedStatementFile parseStatementBytes((Uint8List bytes, String fileName) args) {
  final bytes = args.$1;
  final lowerName = args.$2.trim().toLowerCase();

  if (bytes.isEmpty) {
    throw const FormatException('The selected file is empty.');
  }

  // Legacy binary Excel (.xls OLE2 Compound Document) signature: D0 CF 11 E0 A1 B1 1A E1
  if (bytes.length >= 8 &&
      bytes[0] == 0xD0 &&
      bytes[1] == 0xCF &&
      bytes[2] == 0x11 &&
      bytes[3] == 0xE0) {
    throw const FormatException(
      'Legacy .xls files are not supported directly. Open the file in Excel or Google Sheets and Save As .xlsx or .csv.',
    );
  }

  final isZip = bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07);

  if (isZip || lowerName.endsWith('.xlsx')) {
    return _parseXlsxBytes(bytes);
  }

  final text = decodeCsvTextBytes(bytes);
  final rows = parseCsv(text);
  return ParsedStatementFile(
    format: 'csv',
    sheets: [
      if (rows.isNotEmpty) ParsedStatementSheet(name: 'Statement', rows: rows),
    ],
  );
}

/// Decodes CSV/TXT bytes supporting UTF-8 (with optional BOM), UTF-16LE/BE BOM,
/// and Latin-1 / Windows-1252 fallback (common in Indian bank exports).
String decodeCsvTextBytes(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    // UTF-16LE
    final codeUnits = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      codeUnits.add(bytes[i] | (bytes[i + 1] << 8));
    }
    return String.fromCharCodes(codeUnits);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    // UTF-16BE
    final codeUnits = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      codeUnits.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(codeUnits);
  }
  var slice = bytes;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    slice = bytes.sublist(3);
  }
  try {
    return utf8.decode(slice);
  } on FormatException {
    return latin1.decode(slice);
  }
}

ParsedStatementFile _parseXlsxBytes(Uint8List bytes) {
  late final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException(
      'Could not open this Excel file. Make sure it is a valid, unencrypted .xlsx workbook.',
    );
  }

  final filesByPath = <String, ArchiveFile>{
    for (final f in archive.files)
      if (f.isFile) f.name.replaceAll('\\', '/').toLowerCase(): f,
  };

  if (!filesByPath.containsKey('xl/workbook.xml')) {
    throw const FormatException(
      'This file does not look like a valid Excel .xlsx workbook.',
    );
  }

  final sharedStrings = _readSharedStrings(filesByPath['xl/sharedstrings.xml']);
  final dateStyleIndices = _readDateStyleIndices(filesByPath['xl/styles.xml']);
  final sheetDescriptors = _readSheetDescriptors(
    filesByPath['xl/workbook.xml']!,
    filesByPath['xl/_rels/workbook.xml.rels'],
    filesByPath,
  );

  final sheets = <ParsedStatementSheet>[];
  for (final desc in sheetDescriptors) {
    final file = filesByPath[desc.path.toLowerCase()];
    if (file == null) continue;
    final rows = _parseWorksheetXml(file, sharedStrings, dateStyleIndices);
    if (rows.isNotEmpty) {
      sheets.add(ParsedStatementSheet(name: desc.name, rows: rows));
    }
  }

  return ParsedStatementFile(format: 'xlsx', sheets: sheets);
}

List<String> _readSharedStrings(ArchiveFile? file) {
  if (file == null) return const [];
  final xmlText = _decodeArchiveXml(file);
  final doc = XmlDocument.parse(xmlText);
  final out = <String>[];
  for (final si in doc.findAllElements('si')) {
    final buf = StringBuffer();
    for (final t in si.findAllElements('t')) {
      buf.write(t.innerText);
    }
    out.add(buf.toString());
  }
  return out;
}

Set<int> _readDateStyleIndices(ArchiveFile? file) {
  if (file == null) return const {};
  try {
    final doc = XmlDocument.parse(_decodeArchiveXml(file));
    final customDateFmtIds = <int>{};
    for (final numFmt in doc.findAllElements('numFmt')) {
      final id = int.tryParse(numFmt.getAttribute('numFmtId') ?? '');
      final code = (numFmt.getAttribute('formatCode') ?? '').toLowerCase();
      if (id != null && _looksLikeExcelDateFormat(code)) {
        customDateFmtIds.add(id);
      }
    }

    final dateXfs = <int>{};
    final cellXfs = doc.findAllElements('cellXfs').firstOrNull;
    if (cellXfs != null) {
      var idx = 0;
      for (final xf in cellXfs.findElements('xf')) {
        final fmtId = int.tryParse(xf.getAttribute('numFmtId') ?? '');
        if (fmtId != null &&
            (_isBuiltinExcelDateFormatId(fmtId) ||
                customDateFmtIds.contains(fmtId))) {
          dateXfs.add(idx);
        }
        idx++;
      }
    }
    return dateXfs;
  } catch (_) {
    return const {};
  }
}

bool _isBuiltinExcelDateFormatId(int id) =>
    (id >= 14 && id <= 22) ||
    (id >= 27 && id <= 36) ||
    (id >= 45 && id <= 47) ||
    (id >= 50 && id <= 58);

bool _looksLikeExcelDateFormat(String formatCode) {
  // Strip quoted literals and [color] markers before scanning date tokens.
  final stripped = formatCode
      .replaceAll(RegExp(r'"[^"]*"'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'\\.'), '');
  return RegExp(r'[ymd]').hasMatch(stripped) &&
      !RegExp(r'^[#0.,?\s%e+-]+$').hasMatch(stripped);
}

class _SheetDescriptor {
  const _SheetDescriptor({required this.name, required this.path});
  final String name;
  final String path;
}

List<_SheetDescriptor> _readSheetDescriptors(
  ArchiveFile workbookFile,
  ArchiveFile? relsFile,
  Map<String, ArchiveFile> filesByPath,
) {
  final relTargets = <String, String>{};
  if (relsFile != null) {
    try {
      final relDoc = XmlDocument.parse(_decodeArchiveXml(relsFile));
      for (final rel in relDoc.findAllElements('Relationship')) {
        final id = rel.getAttribute('Id');
        var target = rel.getAttribute('Target');
        if (id != null && target != null) {
          target = target.replaceAll('\\', '/');
          while (target!.startsWith('/')) {
            target = target.substring(1);
          }
          if (!target.toLowerCase().startsWith('xl/')) {
            target = 'xl/$target';
          }
          relTargets[id] = target;
        }
      }
    } catch (_) {}
  }

  final out = <_SheetDescriptor>[];
  try {
    final wbDoc = XmlDocument.parse(_decodeArchiveXml(workbookFile));
    var fallbackIndex = 1;
    for (final s in wbDoc.findAllElements('sheet')) {
      final name = s.getAttribute('name')?.trim();
      final rId = s.getAttribute('r:id') ?? s.getAttribute('id');
      final resolvedPath = (rId != null ? relTargets[rId] : null) ??
          'xl/worksheets/sheet$fallbackIndex.xml';
      out.add(_SheetDescriptor(
        name: (name == null || name.isEmpty) ? 'Sheet $fallbackIndex' : name,
        path: resolvedPath,
      ));
      fallbackIndex++;
    }
  } catch (_) {}

  if (out.isEmpty) {
    final paths = filesByPath.keys
        .where((p) => p.startsWith('xl/worksheets/sheet') && p.endsWith('.xml'))
        .toList()
      ..sort();
    for (var i = 0; i < paths.length; i++) {
      out.add(_SheetDescriptor(name: 'Sheet ${i + 1}', path: paths[i]));
    }
  }
  return out;
}

List<List<String>> _parseWorksheetXml(
  ArchiveFile file,
  List<String> sharedStrings,
  Set<int> dateStyleIndices,
) {
  final doc = XmlDocument.parse(_decodeArchiveXml(file));
  final rows = <List<String>>[];

  for (final rowEl in doc.findAllElements('row')) {
    final cellMap = <int, String>{};
    var fallbackCol = 0;
    var maxCol = -1;

    for (final c in rowEl.findElements('c')) {
      final ref = c.getAttribute('r');
      final col = ref != null ? _colIndexFromCellRef(ref) : fallbackCol;
      fallbackCol = col + 1;

      final type = c.getAttribute('t');
      final styleIdx = int.tryParse(c.getAttribute('s') ?? '');
      var val = '';

      if (type == 'inlineStr') {
        final isEl = c.findElements('is').firstOrNull;
        if (isEl != null) {
          val = isEl.findAllElements('t').map((t) => t.innerText).join();
        }
      } else {
        final vEl = c.findElements('v').firstOrNull;
        final rawV = vEl?.innerText ?? '';
        if (type == 's') {
          final idx = int.tryParse(rawV.trim());
          if (idx != null && idx >= 0 && idx < sharedStrings.length) {
            val = sharedStrings[idx];
          }
        } else if (type == 'b') {
          val = rawV.trim() == '1' ? 'TRUE' : 'FALSE';
        } else if (type == 'str' || type == 'e') {
          val = rawV;
        } else if (rawV.isNotEmpty) {
          // Numeric cell: convert Excel serial date if style is a date format.
          final numVal = double.tryParse(rawV.trim());
          if (numVal != null &&
              styleIdx != null &&
              dateStyleIndices.contains(styleIdx) &&
              numVal >= 1 &&
              numVal < 2958466) {
            val = formatExcelSerialDate(numVal);
          } else if (numVal != null) {
            val = _cleanExcelNumber(rawV.trim(), numVal);
          } else {
            val = rawV;
          }
        }
      }

      if (val.trim().isNotEmpty) {
        cellMap[col] = val;
        if (col > maxCol) maxCol = col;
      }
    }

    if (maxCol >= 0) {
      rows.add([
        for (var col = 0; col <= maxCol; col++) cellMap[col] ?? '',
      ]);
    }
  }
  return rows;
}

int _colIndexFromCellRef(String ref) {
  var col = 0;
  for (var i = 0; i < ref.length; i++) {
    final code = ref.codeUnitAt(i);
    if (code >= 65 && code <= 90) {
      col = col * 26 + (code - 64);
    } else if (code >= 97 && code <= 122) {
      col = col * 26 + (code - 96);
    } else {
      break;
    }
  }
  return col > 0 ? col - 1 : 0;
}

/// Converts an Excel 1900-epoch serial date (e.g. `46312`) into `YYYY-MM-DD`.
String formatExcelSerialDate(double serial) {
  final wholeDays = serial.floor();
  // Excel treats 1900 as a leap year (serial 60 = bogus 1900-02-29); 1899-12-30
  // aligns every date on or after 1900-03-01 (serial >= 61).
  final base = DateTime(1899, 12, 30);
  final dt = base.add(Duration(days: wholeDays));
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _cleanExcelNumber(String raw, double value) {
  // Preserve exact integer representation when possible.
  if (value.isFinite && value == value.roundToDouble() && !raw.contains('E') && !raw.contains('e')) {
    return value.round().toString();
  }
  // Remove IEEE-754 representation tails like 450.50000000000006 -> 450.50.
  if (raw.contains('.')) {
    final fixed = value.toStringAsFixed(2);
    final parsedFixed = double.tryParse(fixed);
    if (parsedFixed != null && (parsedFixed - value).abs() < 1e-9) {
      return fixed;
    }
  }
  return raw;
}

String _decodeArchiveXml(ArchiveFile file) {
  return utf8.decode(file.content, allowMalformed: true);
}
