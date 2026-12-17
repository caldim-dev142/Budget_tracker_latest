// Pure CSV parsing + row mapping for bank-statement import.
// No Flutter / DB imports: everything here runs inside a background isolate
// (compute) and is unit-tested directly.

/// Splits CSV text into rows of cells (RFC 4180: quoted fields, escaped
/// quotes, commas/newlines inside quotes, CRLF/LF). Auto-detects ',', ';' or
/// TAB from the first line. Strips a UTF-8 BOM. Blank lines are dropped.
List<List<String>> parseCsv(String input) {
  var text = input;
  if (text.startsWith('﻿')) text = text.substring(1);
  final delimiter = detectDelimiter(text);

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (!(row.length == 1 && row.first.trim().isEmpty)) rows.add(row);
    row = <String>[];
  }

  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == delimiter) {
      endField();
    } else if (ch == '\r') {
      // handled with the following \n (or alone, old Mac line ends)
      endRow();
      if (i + 1 < text.length && text[i + 1] == '\n') i++;
    } else if (ch == '\n') {
      endRow();
    } else {
      field.write(ch);
    }
    i++;
  }
  if (field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

String detectDelimiter(String text) {
  final nl = text.indexOf('\n');
  final first = nl == -1 ? text : text.substring(0, nl);
  int count(String d) => first.split(d).length - 1;
  final candidates = {',': count(','), ';': count(';'), '\t': count('\t')};
  var best = ',';
  var bestCount = -1;
  candidates.forEach((d, c) {
    if (c > bestCount) {
      best = d;
      bestCount = c;
    }
  });
  return bestCount <= 0 ? ',' : best;
}

/// Parses a money string to integer paise WITHOUT floating point.
/// Accepts: "1,234.50", "₹ 1,23,456", "-500", "(250.00)", "500 Dr", "500 CR",
/// "INR 99.9". Returns null if it is not a valid amount with at most 2 decimals.
/// The sign is returned as-is: "(x)" and a leading '-' are negative;
/// Dr/Cr suffixes are reported separately via [drCrOf].
int? parseAmountPaise(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  var negative = false;
  if (s.startsWith('(') && s.endsWith(')')) {
    negative = true;
    s = s.substring(1, s.length - 1).trim();
  }
  s = s.replaceAll(RegExp(r'\b(dr|cr)\.?$', caseSensitive: false), '').trim();
  s = s.replaceAll(RegExp(r'(inr|rs\.?|₹)', caseSensitive: false), '').trim();
  s = s.replaceAll(',', '').replaceAll(' ', '');
  if (s.startsWith('-')) {
    negative = !negative;
    s = s.substring(1);
  } else if (s.startsWith('+')) {
    s = s.substring(1);
  }
  if (s.endsWith('-')) {
    negative = !negative;
    s = s.substring(0, s.length - 1);
  }
  final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return null;
  final rupees = int.parse(m.group(1)!);
  final frac = m.group(2) ?? '';
  final paise = rupees * 100 + (frac.isEmpty ? 0 : int.parse(frac.padRight(2, '0')));
  return negative ? -paise : paise;
}

/// 'dr' / 'cr' marker at the end of an amount string, or null.
String? drCrOf(String raw) {
  final m = RegExp(r'\b(dr|cr)\.?\s*$', caseSensitive: false).firstMatch(raw.trim());
  return m?.group(1)?.toLowerCase();
}

enum CsvDateFormat { dmy, mdy, ymd }

const _monthNames = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'sept': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// Parses a statement date. Supports separators / - . and space, 2- or
/// 4-digit years, month names (12-Oct-2026, 12 Oct 26), and ISO with time.
/// Returns a LOCAL date at 12:00 (noon) or null when invalid.
DateTime? parseStatementDate(String raw, CsvDateFormat format) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  // Drop a time part ("2026-10-12 14:30", "12/10/2026 10:00:00", ISO 'T').
  s = s.split(RegExp(r'[T ]\d{1,2}:\d{2}')).first.trim();
  final parts = s.split(RegExp(r'[\/\-\.\s]+')).where((p) => p.isNotEmpty).toList();
  if (parts.length != 3) return null;

  int? y, m, d;
  int? asMonth(String p) => int.tryParse(p) ?? _monthNames[p.toLowerCase()];

  if (parts[0].length == 4) {
    // Year first is always Y-M-D.
    y = int.tryParse(parts[0]);
    m = asMonth(parts[1]);
    d = int.tryParse(parts[2]);
  } else if (int.tryParse(parts[1]) == null) {
    // Month name in the middle: D-Mon-Y.
    d = int.tryParse(parts[0]);
    m = _monthNames[parts[1].toLowerCase()];
    y = int.tryParse(parts[2]);
  } else {
    switch (format) {
      case CsvDateFormat.dmy:
      case CsvDateFormat.ymd:
        d = int.tryParse(parts[0]);
        m = int.tryParse(parts[1]);
      case CsvDateFormat.mdy:
        m = int.tryParse(parts[0]);
        d = int.tryParse(parts[1]);
    }
    y = int.tryParse(parts[2]);
  }
  if (y == null || m == null || d == null) return null;
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1 || d > 31 || y < 1990 || y > 2100) return null;
  final dt = DateTime(y, m, d, 12);
  if (dt.month != m || dt.day != d) return null; // e.g. 31 Feb
  return dt;
}

/// How amounts are laid out in the file.
enum AmountLayout {
  /// One signed column: negative = expense, positive = income
  /// (or the reverse when [CsvMapping.positiveIsExpense]).
  signed,

  /// Separate Debit (money out) and Credit (money in) columns.
  debitCredit,
}

/// Column mapping chosen by the user. Plain data so it can cross isolates.
class CsvMapping {
  const CsvMapping({
    required this.hasHeader,
    required this.dateCol,
    required this.descriptionCol,
    required this.dateFormat,
    required this.layout,
    this.headerRowIndex = 0,
    this.amountCol,
    this.debitCol,
    this.creditCol,
    this.typeCol,
    this.positiveIsExpense = false,
  });

  final bool hasHeader;
  final int headerRowIndex;
  final int dateCol;
  final int descriptionCol;
  final CsvDateFormat dateFormat;
  final AmountLayout layout;
  final int? amountCol;
  final int? debitCol;
  final int? creditCol;

  /// Optional column whose text says Debit/Credit (Dr/Cr, withdrawal/deposit).
  final int? typeCol;
  final bool positiveIsExpense;
}

/// One mapped row ready for preview.
class MappedRow {
  MappedRow({
    required this.line,
    required this.date,
    required this.description,
    required this.amountPaise,
    required this.kind,
    required this.errors,
  });

  /// 1-based line number in the file (for messages).
  final int line;
  final DateTime? date;
  final String description;

  /// Always positive when valid.
  final int amountPaise;

  /// 'spending' | 'income' (null when it could not be determined).
  final String? kind;
  final List<String> errors;

  bool get isValid => errors.isEmpty;
}

String? _kindFromText(String t) {
  final s = t.trim().toLowerCase();
  if (s.isEmpty) return null;
  if (RegExp(r'^(dr|debit|withdrawal|withdraw|paid|out|expense|d)\b').hasMatch(s)) return 'spending';
  if (RegExp(r'^(cr|credit|deposit|received|in|income|c)\b').hasMatch(s)) return 'income';
  return null;
}

/// Maps parsed CSV rows to [MappedRow]s. Pure: safe to run in an isolate.
List<MappedRow> mapRows(List<List<String>> rows, CsvMapping map) {
  final out = <MappedRow>[];
  final start = map.headerRowIndex + (map.hasHeader ? 1 : 0);
  String cell(List<String> r, int? c) => (c == null || c < 0 || c >= r.length) ? '' : r[c].trim();

  for (var i = start; i < rows.length; i++) {
    final r = rows[i];
    if (r.every((c) => c.trim().isEmpty)) continue;
    final errors = <String>[];

    final rawDate = cell(r, map.dateCol);
    final date = parseStatementDate(rawDate, map.dateFormat);
    if (date == null) errors.add(rawDate.isEmpty ? 'Missing date' : 'Invalid date "$rawDate"');

    final description = cell(r, map.descriptionCol);

    int? signed; // negative = money out
    String? kind;
    if (map.layout == AmountLayout.debitCredit) {
      final dr = cell(r, map.debitCol);
      final cr = cell(r, map.creditCol);
      final drP = dr.isEmpty ? null : parseAmountPaise(dr);
      final crP = cr.isEmpty ? null : parseAmountPaise(cr);
      if (dr.isNotEmpty && drP == null) errors.add('Invalid debit "$dr"');
      if (cr.isNotEmpty && crP == null) errors.add('Invalid credit "$cr"');
      final hasDr = (drP ?? 0) != 0;
      final hasCr = (crP ?? 0) != 0;
      if (hasDr && hasCr) {
        errors.add('Both debit and credit filled');
      } else if (hasDr) {
        signed = -drP!.abs();
      } else if (hasCr) {
        signed = crP!.abs();
      } else if (errors.isEmpty) {
        errors.add('No amount');
      }
    } else {
      final raw = cell(r, map.amountCol);
      final p = parseAmountPaise(raw);
      if (raw.isEmpty) {
        errors.add('Missing amount');
      } else if (p == null) {
        errors.add('Invalid amount "$raw"');
      } else if (p == 0) {
        errors.add('Amount is zero');
      } else {
        final marker = drCrOf(raw);
        if (marker == 'dr') {
          signed = -p.abs();
        } else if (marker == 'cr') {
          signed = p.abs();
        } else {
          signed = map.positiveIsExpense ? -p : p;
        }
      }
    }

    // An explicit type column wins over the sign.
    final typeText = cell(r, map.typeCol);
    final typeKind = map.typeCol == null ? null : _kindFromText(typeText);
    if (map.typeCol != null && typeText.isNotEmpty && typeKind == null) {
      errors.add('Unknown type "$typeText"');
    }
    if (signed != null) {
      kind = typeKind ?? (signed < 0 ? 'spending' : 'income');
    }

    out.add(MappedRow(
      line: i + 1,
      date: date,
      description: description,
      amountPaise: signed?.abs() ?? 0,
      kind: kind,
      errors: errors,
    ));
  }
  return out;
}

/// Duplicate key: same calendar day, amount, kind and (case-insensitive) description.
String duplicateKey(DateTime date, int amountPaise, String kind, String description) =>
    '${date.year}-${date.month}-${date.day}|$amountPaise|$kind|${description.trim().toLowerCase()}';

/// Isolate entry: (csvText, mapping) → mapped rows.
List<MappedRow> parseAndMap((String, CsvMapping) args) => mapRows(parseCsv(args.$1), args.$2);

/// Isolate entry: (already-parsed rows, mapping) → mapped rows.
List<MappedRow> mapRowsInIsolate((List<List<String>>, CsvMapping) args) => mapRows(args.$1, args.$2);

/// Best-guess column for a header, by keywords. Returns -1 when none match.
int guessColumn(List<String> header, List<String> keywords, {Set<int> exclude = const {}}) {
  for (final k in keywords) {
    for (var i = 0; i < header.length; i++) {
      if (exclude.contains(i)) continue;
      final h = header[i].trim().toLowerCase();
      if (h == k || h.contains(k)) return i;
    }
  }
  return -1;
}

/// Finds the most likely table header row in statements that have account summary
/// or title lines above the transaction table. Returns 0 if unsure.
int detectHeaderRowIndex(List<List<String>> rows) {
  final limit = rows.length < 25 ? rows.length : 25;
  var bestIdx = 0;
  var bestScore = 0;
  const headerKeywords = [
    'date', 'txn date', 'transaction date', 'value date',
    'narration', 'description', 'particulars', 'details', 'remarks',
    'withdrawal', 'debit', 'deposit', 'credit', 'amount', 'amt', 'balance',
  ];

  for (var i = 0; i < limit; i++) {
    final row = rows[i];
    final nonEmpty = row.where((c) => c.trim().isNotEmpty).length;
    if (nonEmpty < 2) continue;
    var score = 0;
    for (final cell in row) {
      final lower = cell.trim().toLowerCase();
      if (lower.isEmpty || lower.length > 40) continue;
      if (headerKeywords.any((k) => lower == k || lower.contains(k))) {
        score += 2;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      bestIdx = i;
    }
  }
  return bestScore >= 2 ? bestIdx : 0;
}
