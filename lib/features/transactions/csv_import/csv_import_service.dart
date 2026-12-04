import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/database.dart';
import '../../categorize/category_rules.dart';
import 'csv_import_parser.dart';

const _uuid = Uuid();

enum DuplicateLevel { none, inFile, exact, possible }

/// A mapped row plus checks that need the database.
class PreviewRow {
  PreviewRow({required this.row, required this.duplicate, required this.monthClosed})
      : include = row.isValid && duplicate == DuplicateLevel.none && !monthClosed;

  final MappedRow row;
  final DuplicateLevel duplicate;
  final bool monthClosed;

  /// User's choice. Invalid and closed-month rows can never be imported.
  bool include;

  /// Category picked by an auto-categorisation rule (Tier 2 #11); null means
  /// the default category chosen on the mapping screen is used.
  String? ruleCategoryId;
  String? rulePattern;

  /// Re-applies [matcher] (e.g. after the user created a rule from a row).
  void applyRules(CategoryMatcher? matcher) {
    final rule = (matcher == null || row.kind == null) ? null : matcher.match(row.description, row.kind!);
    ruleCategoryId = rule?.categoryId;
    rulePattern = rule?.pattern;
  }

  bool get importable => row.isValid && !monthClosed;
}

class CsvImportSummary {
  const CsvImportSummary({required this.imported, required this.skipped, required this.failed});
  final int imported;
  final int skipped;
  final int failed;
}

final csvImportServiceProvider = Provider<CsvImportService>(
  (ref) => CsvImportService(ref.watch(appDatabaseProvider)),
);

class CsvImportService {
  CsvImportService(this._db);

  final AppDatabase _db;

  /// Flags duplicates (inside the file and against existing entries) and rows
  /// that fall in closed months.
  Future<List<PreviewRow>> annotate(
    List<MappedRow> rows, {
    required String householdId,
    CategoryMatcher? matcher,
  }) async {
    final dated = rows.where((r) => r.isValid && r.date != null).toList();
    final exactExisting = <String>{};
    final looseExisting = <String>{};
    final closedMonths = <String>{};

    if (dated.isNotEmpty) {
      var minD = dated.first.date!;
      var maxD = dated.first.date!;
      for (final r in dated) {
        if (r.date!.isBefore(minD)) minD = r.date!;
        if (r.date!.isAfter(maxD)) maxD = r.date!;
      }
      final from = DateTime(minD.year, minD.month, minD.day);
      final to = DateTime(maxD.year, maxD.month, maxD.day + 1);
      final existing = await (_db.select(_db.entriesTable)
            ..where((e) =>
                e.householdId.equals(householdId) &
                e.deletedAt.isNull() &
                e.entryDate.isBiggerOrEqualValue(from) &
                e.entryDate.isSmallerThanValue(to)))
          .get();
      for (final e in existing) {
        final d = e.entryDate.toLocal();
        exactExisting.add(duplicateKey(d, e.amountPaise.abs(), e.kind, e.note ?? ''));
        looseExisting.add(duplicateKey(d, e.amountPaise.abs(), e.kind, ''));
      }

      final snaps = await (_db.select(_db.monthSnapshotsTable)
            ..where((s) => s.householdId.equals(householdId) & s.status.equals('closed')))
          .get();
      closedMonths.addAll(snaps.map((s) => s.yearMonth));
    }

    final seenInFile = <String>{};
    final out = <PreviewRow>[];
    for (final r in rows) {
      if (!r.isValid || r.date == null || r.kind == null) {
        out.add(PreviewRow(row: r, duplicate: DuplicateLevel.none, monthClosed: false));
        continue;
      }
      final exact = duplicateKey(r.date!, r.amountPaise, r.kind!, r.description);
      final loose = duplicateKey(r.date!, r.amountPaise, r.kind!, '');
      final ym = '${r.date!.year}-${r.date!.month.toString().padLeft(2, '0')}';
      DuplicateLevel dup;
      if (exactExisting.contains(exact)) {
        dup = DuplicateLevel.exact;
      } else if (!seenInFile.add(exact)) {
        dup = DuplicateLevel.inFile;
      } else if (looseExisting.contains(loose)) {
        dup = DuplicateLevel.possible;
      } else {
        dup = DuplicateLevel.none;
      }
      out.add(PreviewRow(row: r, duplicate: dup, monthClosed: closedMonths.contains(ym))..applyRules(matcher));
    }
    return out;
  }

  /// Imports the included rows as ordinary entries (same table and sync path as
  /// manually added ones). Writes in chunks inside transactions. Rows that are
  /// invalid or in a closed month are never written.
  Future<CsvImportSummary> import({
    required List<PreviewRow> rows,
    required String householdId,
    required String userId,
    required String spendingCategoryId,
    required String incomeCategoryId,
    String? accountId,
  }) async {
    final toWrite = rows.where((r) => r.include && r.importable).toList();
    final skipped = rows.length - toWrite.length;

    // Re-check closed months at write time.
    final snaps = await (_db.select(_db.monthSnapshotsTable)
          ..where((s) => s.householdId.equals(householdId) & s.status.equals('closed')))
        .get();
    final closed = snaps.map((s) => s.yearMonth).toSet();

    var imported = 0;
    var failed = 0;
    final now = DateTime.now();
    const chunk = 300;
    for (var i = 0; i < toWrite.length; i += chunk) {
      final part = toWrite.sublist(i, (i + chunk).clamp(0, toWrite.length));
      await _db.transaction(() async {
        for (final p in part) {
          final r = p.row;
          final d = r.date!;
          final ym = '${d.year}-${d.month.toString().padLeft(2, '0')}';
          if (closed.contains(ym) || r.amountPaise <= 0) {
            failed++;
            continue;
          }
          final note = r.description.length > 200 ? r.description.substring(0, 200) : r.description;
          await _db.into(_db.entriesTable).insert(
                EntriesTableCompanion.insert(
                  id: _uuid.v4(),
                  householdId: householdId,
                  categoryId: p.ruleCategoryId ?? (r.kind == 'income' ? incomeCategoryId : spendingCategoryId),
                  kind: r.kind!,
                  accountId: Value(accountId),
                  entryDate: DateTime(d.year, d.month, d.day, 12),
                  amountPaise: r.amountPaise,
                  note: Value(note.isEmpty ? null : note),
                  createdBy: userId,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
          imported++;
        }
      });
    }

    if (accountId != null && imported > 0) {
      await _db.accountDao.recalculateAccountBalance(accountId);
    }
    return CsvImportSummary(imported: imported, skipped: skipped, failed: failed);
  }
}
