/// Pure logic for "Bank alerts": the list of money alerts captured from
/// notifications that wait for the user's decision. No I/O here.
library;

import 'dart:convert';

import '../sms_capture/sms_parser.dart' show ParsedSms, extractRefId, hasSenderPrefix, parseSms;

const maxPendingAlerts = 100;
const alertKeepDays = 30;
const _dedupeWindowMs = 5 * 60 * 1000;

class PendingAlert {
  const PendingAlert({required this.text, required this.pkg, required this.atMs});
  final String text;
  final String pkg;
  final int atMs;

  String get id => '$atMs-${text.hashCode}';
  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);

  Map<String, dynamic> toJson() => {'text': text, 'pkg': pkg, 'at': atMs};
}

List<PendingAlert> decodeAlerts(String? json) {
  if (json == null || json.trim().isEmpty) return const [];
  try {
    final raw = jsonDecode(json);
    if (raw is! List) return const [];
    final out = <PendingAlert>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final text = e['text'];
      final at = e['at'];
      if (text is! String || text.trim().isEmpty || at is! num) continue;
      out.add(PendingAlert(text: text, pkg: (e['pkg'] as String?) ?? '', atMs: at.toInt()));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

String encodeAlerts(List<PendingAlert> alerts) => jsonEncode([for (final a in alerts) a.toJson()]);

/// Same bank transaction = same amount + same bank reference, whatever the
/// wording (banks send two templates for one payment). Null when there is no reference.
String? alertKey(String text) {
  final ref = extractRefId(text);
  if (ref == null) return null;
  final p = parseSms(text);
  if (!p.usable) return null;
  return '${p.amountPaise}|$ref';
}

/// Keeps one alert per bank transaction: the newest, preferring the copy
/// without a sender code in front (it reads better).
List<PendingAlert> _onePerTransaction(List<PendingAlert> sortedNewestFirst) {
  final best = <String, PendingAlert>{};
  for (final a in sortedNewestFirst) {
    final k = alertKey(a.text);
    if (k == null) continue;
    final cur = best[k];
    if (cur == null || (hasSenderPrefix(cur.text) && !hasSenderPrefix(a.text))) best[k] = a;
  }
  final byRef = [
    for (final a in sortedNewestFirst)
      if (alertKey(a.text) == null || identical(best[alertKey(a.text)], a)) a,
  ];
  return _dropWeakTwins(byRef);
}

const _twinWindowMs = 3 * 60 * 1000;

int _strength(ParsedSms p) => (p.refId != null ? 2 : 0) + (p.merchant != null && p.merchant!.trim().isNotEmpty ? 1 : 0);

/// Some banks send two messages for one payment, and only one of them has the
/// reference number. When two alerts have the same amount, direction and account,
/// arrive within 3 minutes, and do NOT both carry a (different) reference, keep the
/// one with more detail (reference, payee).
List<PendingAlert> _dropWeakTwins(List<PendingAlert> alerts) {
  final parsed = [for (final a in alerts) parseSms(a.text)];
  final drop = <int>{};
  for (var i = 0; i < alerts.length; i++) {
    if (drop.contains(i) || !parsed[i].usable) continue;
    for (var j = i + 1; j < alerts.length; j++) {
      if (drop.contains(j) || !parsed[j].usable) continue;
      if ((alerts[i].atMs - alerts[j].atMs).abs() > _twinWindowMs) continue;
      final a = parsed[i], b = parsed[j];
      if (a.amountPaise != b.amountPaise || a.kind != b.kind) continue;
      if (a.accountHint != null && b.accountHint != null && a.accountHint != b.accountHint) continue;
      if (a.refId != null && b.refId != null) continue; // two real references = two payments
      final sa = _strength(a), sb = _strength(b);
      if (sa == sb) continue;
      drop.add(sa > sb ? j : i);
      if (drop.contains(i)) break;
    }
  }
  return [for (var i = 0; i < alerts.length; i++) if (!drop.contains(i)) alerts[i]];
}

/// Adds [drained] to [existing]: skips repeats of the same text within 5
/// minutes, drops alerts older than 30 days, keeps the newest 100, newest first.
List<PendingAlert> mergeAlerts(List<PendingAlert> existing, List<PendingAlert> drained, {required int nowMs}) {
  final all = <PendingAlert>[...existing];
  for (final d in drained) {
    final dup = all.any((a) => a.text == d.text && (a.atMs - d.atMs).abs() < _dedupeWindowMs);
    if (!dup) all.add(d);
  }
  final cutoff = nowMs - alertKeepDays * 24 * 60 * 60 * 1000;
  final sorted = all.where((a) => a.atMs >= cutoff).toList()..sort((a, b) => b.atMs.compareTo(a.atMs));
  final kept = _onePerTransaction(sorted);
  return kept.length > maxPendingAlerts ? kept.sublist(0, maxPendingAlerts) : kept;
}
