import 'dart:convert';

/// Filters for "Search all transactions". Pure Dart (no database, no UI) so it
/// is easy to test. Every part is optional; an empty filter matches everything.
class EntryFilter {
  const EntryFilter({
    this.text = '',
    this.minPaise,
    this.maxPaise,
    this.from,
    this.to,
    this.accountId,
    this.kinds = const {},
  });

  /// Words to look for in the note or the category name. Every word must be
  /// found (any order, any case).
  final String text;

  /// Amount range in paise, both ends included.
  final int? minPaise;
  final int? maxPaise;

  /// Date range, both days included (time of day is ignored).
  final DateTime? from;
  final DateTime? to;

  /// A single bank / cash account. Null means any account.
  final String? accountId;

  /// Entry kinds to include, e.g. {'spending', 'saving'}. Empty means all.
  final Set<String> kinds;

  bool get isEmpty =>
      text.trim().isEmpty &&
      minPaise == null &&
      maxPaise == null &&
      from == null &&
      to == null &&
      accountId == null &&
      kinds.isEmpty;

  EntryFilter copyWith({
    String? text,
    Object? minPaise = _keep,
    Object? maxPaise = _keep,
    Object? from = _keep,
    Object? to = _keep,
    Object? accountId = _keep,
    Set<String>? kinds,
  }) {
    return EntryFilter(
      text: text ?? this.text,
      minPaise: identical(minPaise, _keep) ? this.minPaise : minPaise as int?,
      maxPaise: identical(maxPaise, _keep) ? this.maxPaise : maxPaise as int?,
      from: identical(from, _keep) ? this.from : from as DateTime?,
      to: identical(to, _keep) ? this.to : to as DateTime?,
      accountId: identical(accountId, _keep) ? this.accountId : accountId as String?,
      kinds: kinds ?? this.kinds,
    );
  }

  /// True when one entry passes every part of the filter.
  bool matches({
    required String note,
    required String categoryName,
    required int amountPaise,
    required DateTime date,
    required String kind,
    required String? accountId,
  }) {
    final words = text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isNotEmpty) {
      final hay = '${note.toLowerCase()} ${categoryName.toLowerCase()}';
      if (!words.every(hay.contains)) return false;
    }
    final amount = amountPaise.abs();
    if (minPaise != null && amount < minPaise!) return false;
    if (maxPaise != null && amount > maxPaise!) return false;

    final day = DateTime(date.year, date.month, date.day);
    if (from != null && day.isBefore(DateTime(from!.year, from!.month, from!.day))) return false;
    if (to != null && day.isAfter(DateTime(to!.year, to!.month, to!.day))) return false;

    if (this.accountId != null && accountId != this.accountId) return false;
    if (kinds.isNotEmpty && !kinds.contains(kind)) return false;
    return true;
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'minPaise': minPaise,
        'maxPaise': maxPaise,
        'from': from?.toIso8601String(),
        'to': to?.toIso8601String(),
        'accountId': accountId,
        'kinds': kinds.toList()..sort(),
      };

  factory EntryFilter.fromJson(Map<String, dynamic> j) {
    DateTime? d(Object? v) => v is String ? DateTime.tryParse(v) : null;
    int? n(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
    return EntryFilter(
      text: j['text'] is String ? j['text'] as String : '',
      minPaise: n(j['minPaise']),
      maxPaise: n(j['maxPaise']),
      from: d(j['from']),
      to: d(j['to']),
      accountId: j['accountId'] is String ? j['accountId'] as String : null,
      kinds: j['kinds'] is List ? {for (final k in j['kinds'] as List) k.toString()} : const {},
    );
  }
}

const Object _keep = Object();

/// A filter the user saved under a name.
class SavedFilter {
  const SavedFilter(this.name, this.filter);
  final String name;
  final EntryFilter filter;
}

/// Reads the saved list. Bad or missing data gives an empty list, never an error.
List<SavedFilter> decodeSavedFilters(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    final raw = jsonDecode(json);
    if (raw is! List) return const [];
    final out = <SavedFilter>[];
    for (final item in raw) {
      if (item is Map && item['name'] is String && item['filter'] is Map) {
        out.add(SavedFilter(
          item['name'] as String,
          EntryFilter.fromJson(Map<String, dynamic>.from(item['filter'] as Map)),
        ));
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

String encodeSavedFilters(List<SavedFilter> list) =>
    jsonEncode([for (final s in list) {'name': s.name, 'filter': s.filter.toJson()}]);

/// Adds [f] to [list]; a filter with the same name (any case) is replaced.
/// Keeps at most [max] filters, dropping the oldest.
List<SavedFilter> upsertSavedFilter(List<SavedFilter> list, SavedFilter f, {int max = 20}) {
  final out = [
    for (final s in list)
      if (s.name.toLowerCase() != f.name.toLowerCase()) s,
    f,
  ];
  return out.length > max ? out.sublist(out.length - max) : out;
}
