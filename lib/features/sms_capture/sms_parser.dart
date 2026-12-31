/// Tier 2 #13 - Read a bank / UPI SMS that the user pasted or shared.
///
/// No SMS permission is used: the user copies the message (or shares it from
/// their Messages app) and CalBudget turns it into a DRAFT transaction that
/// the user reviews and saves. Pure Dart, no I/O; amounts are exact paise.
library;

import '../transactions/csv_import/csv_import_parser.dart' show parseAmountPaise;

/// Longest text accepted (a few messages); longer input is cut.
const maxSmsInput = 5000;

class ParsedSms {
  const ParsedSms({
    required this.source,
    this.amountPaise,
    this.kind,
    this.merchant,
    this.date,
    this.accountHint,
    this.refId,
    this.warnings = const [],
    this.rejectReason,
  });

  /// The message this was read from (shown to the user, never stored).
  final String source;
  final int? amountPaise;

  /// 'spending' | 'income' | null (could not tell).
  final String? kind;
  final String? merchant;

  /// Local date at noon, or null when the message has no readable date.
  final DateTime? date;

  /// Last digits of the account / card, e.g. "1234".
  final String? accountHint;

  /// Bank reference (UPI Ref / RRN / UTR), the same on every copy of one transaction.
  final String? refId;
  final List<String> warnings;

  /// Set when this is not a usable transaction message (OTP, no amount...).
  final String? rejectReason;

  bool get usable => rejectReason == null && amountPaise != null && amountPaise! > 0;
  bool get isRefund => warnings.contains(refundWarning);
}

const refundWarning = 'This looks like a refund or cashback. It will be added as income unless you change it.';

final _amountRe = RegExp(
  r'(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  caseSensitive: false,
);

// Words just before an amount that mean it is a balance / limit, not the
// transaction amount.
final _balanceBefore = RegExp(r'(bal|balance|lmt|limit|avl|available|outstanding|due)\W*\s*[:\-]?\s*$', caseSensitive: false);

final _debitRe = RegExp(
  r'\b(debited|debit|spent|paid|sent|withdrawn|withdrawal|purchase|deducted|used|transferred to|dr)\b',
  caseSensitive: false,
);
final _creditRe = RegExp(
  r'\b(credited|credit|received|deposited|refund(?:ed)?|cashback|reversal|reversed|cr)\b',
  caseSensitive: false,
);
final _refundRe = RegExp(r'\b(refund(?:ed)?|cashback|reversal|reversed)\b', caseSensitive: false);
final _otpRe = RegExp(r'\b(otp|one[\s-]?time[\s-]?password|verification code)\b', caseSensitive: false);

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

final _refRe = RegExp(
  r'\b(?:upi\s*ref(?:erence)?(?:\s*(?:no|number|id))?\.?|ref(?:erence)?(?:\s*(?:no|number|id))?\.?|rrn|utr|txn\s*id)\s*[:#\-]?\s*(\d{9,18})\b',
  caseSensitive: false,
);

/// The bank reference number in a message, if it has one.
String? extractRefId(String message) => _refRe.firstMatch(message)?.group(1);

/// The message without the sender code at the front ("JD-CUBANK-S.") and
/// without the bank's legal tail ("Not you? Call 1800.../SMS BLOCK UPI to ...").
String cleanSmsText(String text) {
  var t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  t = t.replaceFirst(RegExp(r'^[A-Za-z]{2}-[A-Za-z][A-Za-z0-9]{2,9}(?:-[A-Za-z])?\s*[.:\-]\s*'), '');
  t = t.replaceFirst(RegExp(r'\s*(?:not you|if not you|if you did not)\b.*$', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'\s*(?:call|dial)\s+\d[\d/ -]{6,}.*$', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'\s*sms\s+block\b.*$', caseSensitive: false), '');
  return t.trim();
}

/// True when the text starts with a sender code like "JD-CUBANK-S.".
bool hasSenderPrefix(String text) =>
    RegExp(r'^\s*[A-Za-z]{2}-[A-Za-z][A-Za-z0-9]{2,9}(?:-[A-Za-z])?\s*[.:\-]').hasMatch(text);

/// Splits pasted text into separate messages (blank line between messages).
List<String> splitMessages(String text) {
  final t = text.length > maxSmsInput ? text.substring(0, maxSmsInput) : text;
  return t
      .replaceAll('\r\n', '\n')
      .split(RegExp(r'\n\s*\n'))
      .map((m) => m.trim())
      .where((m) => m.isNotEmpty)
      .toList();
}

List<ParsedSms> parseSmsBatch(String text, {DateTime? now}) =>
    [for (final m in splitMessages(text)) parseSms(m, now: now)];

ParsedSms parseSms(String message, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final msg = message.replaceAll(RegExp(r'\s+'), ' ').trim();

  if (_otpRe.hasMatch(msg)) {
    return ParsedSms(source: message, rejectReason: 'This looks like an OTP / verification message, not a transaction.');
  }

  // ── Amount: first currency amount that is not a balance / limit ──
  int? amount;
  for (final m in _amountRe.allMatches(msg)) {
    final before = msg.substring(0, m.start);
    final window = before.length > 20 ? before.substring(before.length - 20) : before;
    if (_balanceBefore.hasMatch(window)) continue;
    amount = parseAmountPaise(m.group(1)!);
    if (amount != null) break;
  }
  if (amount == null || amount <= 0) {
    return ParsedSms(source: message, rejectReason: 'No amount found (look for "Rs", "INR" or "₹").');
  }

  final warnings = <String>[];

  // ── Direction: the earliest debit / credit word wins ──
  // "Credit Card" / "Debit Card" name the card, not the direction.
  // "Priya paid you ₹1.00" / "sent you" is money coming IN, even though it says "paid".
  final dirText = msg
      .replaceAll(RegExp(r'\b(credit|debit)\s*card\b', caseSensitive: false), 'card')
      .replaceAll(RegExp(r'\b(paid|sent|transferred)\s+you\b', caseSensitive: false), 'received from');
  final d = _debitRe.firstMatch(dirText);
  final c = _creditRe.firstMatch(dirText);
  String? kind;
  if (d != null && (c == null || d.start < c.start)) {
    kind = 'spending';
  } else if (c != null) {
    kind = 'income';
  }
  if (kind == null) {
    warnings.add('Could not tell if money went out or came in. Check Expense / Income.');
  }
  if (kind == 'income' && _refundRe.hasMatch(dirText)) warnings.add(refundWarning);

  // ── Date ──
  final date = _parseDate(msg, today);
  if (date == null) {
    warnings.add('No date found in the message, so today is used.');
  } else if (date.isAfter(DateTime(today.year, today.month, today.day + 1))) {
    warnings.add('The date in the message is in the future. Please check it.');
  }

  return ParsedSms(
    source: message,
    amountPaise: amount,
    kind: kind,
    merchant: _merchant(msg, kind),
    date: date,
    refId: extractRefId(msg),
    accountHint: RegExp(r'(?:a/c|ac|acct|account|card)\s*(?:no\.?\s*)?(?:ending\s*)?[x*•]+\s*(\d{3,6})', caseSensitive: false)
        .firstMatch(msg)
        ?.group(1),
    warnings: warnings,
  );
}

DateTime? _parseDate(String msg, DateTime today) {
  DateTime? valid(int y, int m, int d) {
    if (y < 100) y += 2000;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d, 12);
    if (dt.month != m || dt.day != d) return null; // e.g. 31/02
    // Sanity: bank SMS dates are recent.
    if (dt.isBefore(DateTime(today.year - 2, today.month, today.day))) return null;
    return dt;
  }

  // 2026-12-03
  var m = RegExp(r'\b(20\d{2})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(msg);
  if (m != null) {
    final r = valid(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
    if (r != null) return r;
  }
  // 03-Dec-26, 03 Dec 2026, 3-DEC-2026
  m = RegExp(r'\b(\d{1,2})[-\s/]?([A-Za-z]{3})[a-z]*[-\s/,]*(\d{2,4})\b').firstMatch(msg);
  if (m != null) {
    final mon = _months[m.group(2)!.toLowerCase()];
    if (mon != null) {
      final r = valid(int.parse(m.group(3)!), mon, int.parse(m.group(1)!));
      if (r != null) return r;
    }
  }
  // 03/12/2026, 03-12-26 (India: day first)
  m = RegExp(r'\b(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})\b').firstMatch(msg);
  if (m != null) {
    final r = valid(int.parse(m.group(3)!), int.parse(m.group(2)!), int.parse(m.group(1)!));
    if (r != null) return r;
  }
  return null;
}

const _stop = r'(?:on|ref|refno|upi|via|avl|using|not|for|is|has|txn|transaction|dated|thru|through|from|info|bal)';

String? _merchant(String msg, String? kind) {
  String? clean(String? s) {
    if (s == null) return null;
    var t = s.trim().replaceAll(RegExp(r'[\s.,:;\-]+$'), '');
    final low = t.toLowerCase();
    if (t.length < 2 ||
        low.startsWith('your') ||
        low.startsWith('a/c') ||
        low.startsWith('ac ') ||
        low.startsWith('account') ||
        low.startsWith('card') ||
        RegExp(r'^[x*\d\s]+$', caseSensitive: false).hasMatch(t)) {
      return null;
    }
    if (t.length > 60) t = t.substring(0, 60);
    return t;
  }

  // UPI app alerts: "Mr VIMAL ARUMUGAM paid you ₹1.00" -> the sender's name.
  if (kind == 'income') {
    final payer = RegExp(
      r"^\s*(?:(?:mr|mrs|ms|dr)\.?\s+)?([A-Za-z][A-Za-z .'\-]{1,40}?)\s+(?:paid|sent)\s+you\b",
      caseSensitive: false,
    ).firstMatch(msg);
    final name = clean(payer?.group(1));
    if (name != null) return name;
  }

  // "VPA swiggy@icici" or any UPI id.
  final vpa = RegExp(r'vpa\s*[:\-]?\s*([\w.\-]+@[\w.\-]+)', caseSensitive: false).firstMatch(msg);
  if (vpa != null) return clean(vpa.group(1));

  // "Info: UPI/P2M/1234/SWIGGY" style.
  final info = RegExp(r'info\s*[:\-]\s*(?:upi|imps|neft)?/?(?:p2[ma]/)?(?:\d+/)?([A-Za-z][\w &.\-]{1,40})', caseSensitive: false)
      .firstMatch(msg);

  final preposition = kind == 'income' ? r'(?:from|by)' : r'(?:at|to|towards)';
  final named = RegExp(
    '\\b$preposition\\s+(?:neft\\s+|imps\\s+|upi\\s+)?(?:from\\s+)?'
    '([A-Za-z0-9][A-Za-z0-9 &.\'\\-]{1,40}?)'
    '(?=\\s+$_stop\\b|\\s*[(,]|\\.\\s|\\.?\\s*\$)',
    caseSensitive: false,
  ).firstMatch(msg);
  final namedClean = clean(named?.group(1));
  if (namedClean != null) return namedClean;
  if (info != null) {
    final i = clean(info.group(1));
    if (i != null) return i;
  }
  final anyUpi = RegExp(r'\b([\w.\-]{2,}@[a-z]{2,})\b', caseSensitive: false).firstMatch(msg);
  return clean(anyUpi?.group(1));
}
