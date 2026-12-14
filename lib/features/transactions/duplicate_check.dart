// Add-time duplicate warning: before a NEW entry is saved, check whether the
// same amount in the same category was already entered on the same day. It is
// only a warning; the user can always add the entry anyway. Read-only.

class ExistingEntry {
  const ExistingEntry({
    required this.id,
    required this.categoryId,
    required this.amountPaise,
    required this.date,
    this.parentId,
  });

  final String id;
  final String categoryId;
  final int amountPaise;
  final DateTime date;

  /// Set for the parts of a split; those are not counted.
  final String? parentId;
}

/// The first existing entry that looks like the one being added, or null.
ExistingEntry? findLikelyDuplicate({
  required String categoryId,
  required int amountPaise,
  required DateTime date,
  required Iterable<ExistingEntry> existing,
}) {
  if (amountPaise == 0) return null;
  for (final e in existing) {
    if (e.parentId != null) continue;
    if (e.categoryId != categoryId || e.amountPaise != amountPaise) continue;
    final d = e.date;
    if (d.year == date.year && d.month == date.month && d.day == date.day) {
      return e;
    }
  }
  return null;
}
