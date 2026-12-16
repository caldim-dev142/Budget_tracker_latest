import '../../../core/services/recurring_service.dart';
import '../../../data/local/database.dart';
import 'subscription_summary.dart';

/// Reads the active recurring SPENDING rules into the plain inputs the
/// subscription summary and the assistant use. Read-only.
List<SubInput> subInputsFromRules(
  Iterable<RecurringRulesTableData> rules,
  Map<String, String> categoryNames,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  final out = <SubInput>[];
  for (final r in rules) {
    if (!r.isActive || r.kind != 'spending' || r.deletedAt != null) continue;
    final category = categoryNames[r.categoryId] ?? 'Other';
    final note = (r.note ?? '').trim();
    final occ = RecurringService.scheduledOccurrences(
      r,
      from: today,
      to: today.add(const Duration(days: 365)),
    );
    out.add(SubInput(
      title: note.isEmpty ? category : note,
      category: category,
      amountPaise: r.amountPaise,
      next: occ.isEmpty ? null : occ.first,
      occurrencesNext12Months: occ.length > 12 ? 12 : occ.length,
    ));
  }
  out.sort((a, b) {
    final an = a.next, bn = b.next;
    if (an == null && bn == null) return a.title.compareTo(b.title);
    if (an == null) return 1;
    if (bn == null) return -1;
    return an.compareTo(bn);
  });
  return out;
}
