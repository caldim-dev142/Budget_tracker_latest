import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/database.dart';

const _uuid = Uuid();

/// One part of a split transaction.
class SplitLine {
  const SplitLine({this.entryId, required this.categoryId, required this.amountPaise});

  /// Existing entry id, or null for a new part.
  final String? entryId;
  final String categoryId;
  final int amountPaise;
}

/// A split group: the anchor entry plus the entries whose parentId = anchor.id.
///
/// HOW SPLITS AVOID DOUBLE COUNTING
/// Every row of a group (anchor AND children) is an ordinary financial entry
/// holding ONE part of the money. Nothing in the group stores the total, so
/// the unchanged engine/waterfall/budgets/reports sum each part exactly once:
///   ₹1,000 → anchor Groceries ₹600 + child Household ₹250 + child Personal ₹150.
/// The "total" is always derived: sum of the group's rows.
class SplitGroup {
  const SplitGroup({required this.anchor, required this.children});

  final EntriesTableData anchor;
  final List<EntriesTableData> children;

  bool get isSplit => children.isNotEmpty;

  int get totalPaise =>
      anchor.amountPaise + children.fold<int>(0, (s, c) => s + c.amountPaise);

  List<EntriesTableData> get rows => [anchor, ...children];
}

class SplitException implements Exception {
  SplitException(this.message);
  final String message;
  @override
  String toString() => message;
}

final splitServiceProvider = Provider<SplitService>(
  (ref) => SplitService(ref.watch(appDatabaseProvider)),
);

class SplitService {
  SplitService(this._db);

  final AppDatabase _db;

  /// Only Expense and Income can be split. Protection / Saving / Adjustment
  /// entries drive fund, goal and borrow/lend side-records, which a split
  /// must not disturb.
  static const splittableKinds = {'spending', 'income'};

  static String anchorIdOf(EntriesTableData e) => e.parentId ?? e.id;

  /// Pure validation. Returns an error message, or null when valid.
  static String? validate(List<SplitLine> lines, int totalPaise) {
    if (lines.length < 2) return 'A split needs at least two parts.';
    for (final l in lines) {
      if (l.categoryId.isEmpty) return 'Choose a category for every part.';
      if (l.amountPaise <= 0) return 'Every part must be more than zero.';
    }
    final sum = lines.fold<int>(0, (s, l) => s + l.amountPaise);
    if (sum != totalPaise) {
      return 'Parts must add up to the total exactly.';
    }
    return null;
  }

  /// Loads the group that [entryId] belongs to (works from the anchor or any part).
  Future<SplitGroup?> loadGroup(String entryId) async {
    final entry = await _db.entryDao.getById(entryId);
    if (entry == null || entry.deletedAt != null) return null;
    final anchorId = anchorIdOf(entry);
    final anchor = anchorId == entry.id ? entry : await _db.entryDao.getById(anchorId);
    if (anchor == null || anchor.deletedAt != null) return null;
    final children = await (_db.select(_db.entriesTable)
          ..where((e) => e.parentId.equals(anchorId) & e.deletedAt.isNull())
          ..orderBy([(e) => OrderingTerm.asc(e.createdAt)]))
        .get();
    return SplitGroup(anchor: anchor, children: children);
  }

  Future<void> _ensureEditable(EntriesTableData anchor) async {
    if (!splittableKinds.contains(anchor.kind)) {
      throw SplitException('Only expenses and income can be split.');
    }
    final d = anchor.entryDate.toLocal();
    final ym = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    final open = await _db.snapshotDao.isMonthOpen(ym, householdId: anchor.householdId);
    if (!open) throw SplitException('This month is closed. Reopen it to change the split.');
  }

  /// Saves the split for the group of [entryId].
  ///
  /// lines[0] is applied to the anchor; the other lines update existing parts
  /// (matched by entryId) or create new ones; parts no longer listed are
  /// soft-deleted. The total must stay equal to the group's current total.
  Future<void> saveSplit({required String entryId, required List<SplitLine> lines}) async {
    final group = await loadGroup(entryId);
    if (group == null) throw SplitException('Transaction not found.');
    await _ensureEditable(group.anchor);

    final error = validate(lines, group.totalPaise);
    if (error != null) throw SplitException(error);

    final anchor = group.anchor;
    final existingChildren = {for (final c in group.children) c.id: c};
    final now = DateTime.now();

    await _db.transaction(() async {
      final first = lines.first;
      await (_db.update(_db.entriesTable)..where((e) => e.id.equals(anchor.id))).write(
        EntriesTableCompanion(
          categoryId: Value(first.categoryId),
          amountPaise: Value(first.amountPaise),
          version: Value(anchor.version + 1),
          updatedAt: Value(now),
        ),
      );

      final kept = <String>{};
      for (final line in lines.skip(1)) {
        final existing = line.entryId == null ? null : existingChildren[line.entryId];
        if (existing != null) {
          kept.add(existing.id);
          if (existing.categoryId != line.categoryId ||
              existing.amountPaise != line.amountPaise) {
            await (_db.update(_db.entriesTable)..where((e) => e.id.equals(existing.id))).write(
              EntriesTableCompanion(
                categoryId: Value(line.categoryId),
                amountPaise: Value(line.amountPaise),
                version: Value(existing.version + 1),
                updatedAt: Value(now),
              ),
            );
          }
        } else {
          await _db.into(_db.entriesTable).insert(
                EntriesTableCompanion.insert(
                  id: _uuid.v4(),
                  householdId: anchor.householdId,
                  categoryId: line.categoryId,
                  kind: anchor.kind,
                  accountId: Value(anchor.accountId),
                  cardId: Value(anchor.cardId),
                  entryDate: anchor.entryDate,
                  amountPaise: line.amountPaise,
                  note: Value(anchor.note),
                  parentId: Value(anchor.id),
                  createdBy: anchor.createdBy,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        }
      }

      for (final c in group.children) {
        if (kept.contains(c.id)) continue;
        await (_db.update(_db.entriesTable)..where((e) => e.id.equals(c.id))).write(
          EntriesTableCompanion(
            deletedAt: Value(now),
            version: Value(c.version + 1),
            updatedAt: Value(now),
          ),
        );
      }
    });

    await _db.accountDao.recalculateAllAccountBalances();
  }

  /// Merges a split back into a single transaction on the anchor's category.
  Future<void> removeSplit(String entryId) async {
    final group = await loadGroup(entryId);
    if (group == null || !group.isSplit) return;
    await _ensureEditable(group.anchor);
    final now = DateTime.now();
    final total = group.totalPaise;
    await _db.transaction(() async {
      await (_db.update(_db.entriesTable)..where((e) => e.id.equals(group.anchor.id))).write(
        EntriesTableCompanion(
          amountPaise: Value(total),
          version: Value(group.anchor.version + 1),
          updatedAt: Value(now),
        ),
      );
      for (final c in group.children) {
        await (_db.update(_db.entriesTable)..where((e) => e.id.equals(c.id))).write(
          EntriesTableCompanion(
            deletedAt: Value(now),
            version: Value(c.version + 1),
            updatedAt: Value(now),
          ),
        );
      }
    });
    await _db.accountDao.recalculateAllAccountBalances();
  }
}
