import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/database.dart';
import '../../categorize/category_rules.dart';
import 'csv_import_parser.dart';
import 'statement_categorizer.dart';
import 'statement_hints.dart';

const _uuid = Uuid();

enum DuplicateLevel { none, inFile, exact, possible }

/// A mapped row plus checks that need the database.
class PreviewRow {
  PreviewRow({
    required this.row,
    required this.duplicate,
    required this.monthClosed,
    this.matchNote,
    this.matchDate,
    this.hint,
  }) : include = row.isValid &&
            duplicate == DuplicateLevel.none &&
            !monthClosed &&
            hint?.hint != StatementHint.transfer;

  final MappedRow row;
  final DuplicateLevel duplicate;
  final bool monthClosed;

  /// The entry already in the app that this row looks like (set when
  /// [duplicate] is exact or possible), so the preview can say why.
  final String? matchNote;
  final DateTime? matchDate;

  /// "Looks like a transfer / SIP / insurance / EMI" hint. Never changes the
  /// entry type or amount; transfers are left unticked so the user decides.
  final HintMatch? hint;

  /// User's choice. Invalid and closed-month rows can never be imported.
  bool include;

  /// What the user chose this row to be, when not the plain default:
  /// 'saving' or 'protection' for a debit. Null means the row's own kind
  /// ('spending' for a debit, 'income' for a credit).
  String? kindOverride;

  /// Set when the row is money lent (a debit) or borrowed (a credit): the
  /// other person's name. Saved as a Borrow & Lending record.
  String? person;

  /// Set when this payment repeats every month in the statement.
  RepeatInfo? repeat;

  /// The type this row will be saved as.
  String get effectiveKind => kindOverride ?? row.kind ?? 'spending';
  bool get isLend => person != null && row.kind == 'spending';
  bool get isBorrow => person != null && row.kind == 'income';

  /// Short name for the type chip.
  String get typeLabel {
    if (isLend) return 'Lent to $person';
    if (isBorrow) return 'Borrowed from $person';
    return switch (effectiveKind) {
      'saving' => 'Saving',
      'protection' => 'Protection',
      'income' => 'Income',
      _ => 'Spending',
    };
  }

  /// True when the row is saved as an ordinary spending or income entry, so
  /// category rules and suggestions apply.
  bool get usesRules => person == null && kindOverride == null;

  /// Picks the type: 'spending' / 'income' (the row's own kind), 'saving' or
  /// 'protection'. Clears any lend / borrow choice and the rule category,
  /// because that category belongs to the old type.
  void setType(String kind) {
    person = null;
    kindOverride = (kind == row.kind) ? null : kind;
    if (kindOverride != null) {
      ruleCategoryId = null;
      rulePattern = null;
      categorySource = null;
    }
  }

  /// Marks the row as lent (debit) or borrowed (credit) with [name].
  void setPerson(String name) {
    person = name.trim();
    kindOverride = null;
    ruleCategoryId = null;
    rulePattern = null;
    categorySource = null;
  }

  /// Category picked by an auto-categorisation rule (Tier 2 #11); null means
  /// the default category chosen on the mapping screen is used.
  String? ruleCategoryId;
  String? rulePattern;

  /// Where [ruleCategoryId] came from: 'rule' (the user's own rule),
  /// 'learned' (what the user did with this merchant before) or 'suggested'
  /// (built-in merchant list). Null when the default category is used.
  String? categorySource;

  /// Short label for the preview line.
  String get sourceLabel => switch (categorySource) {
        'rule' => ' (rule)',
        'learned' => ' (learned)',
        'suggested' => ' (suggested - check)',
        _ => '',
      };

  /// Re-applies [matcher] (e.g. after the user created a rule from a row).
  void applyRules(CategoryMatcher? matcher, {StatementCategorizer? fallback}) {
    if (!usesRules) return; // saving / protection / lent / borrowed rows keep their own type
    final rule = (matcher == null || row.kind == null) ? null : matcher.match(row.description, row.kind!);
    ruleCategoryId = rule?.categoryId;
    rulePattern = rule?.pattern;
    categorySource = rule == null ? null : 'rule';
    if (rule == null && fallback != null && row.kind != null) {
      final s = fallback.suggest(row.description, row.kind!);
      if (s != null) {
        ruleCategoryId = s.categoryId;
        categorySource = s.source;
      }
    }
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

  /// Builds the learned + built-in category suggester from this household's
  /// own categories and its past entries (last 12 months). Never throws.
  Future<StatementCategorizer?> loadCategorizer(String householdId) async {
    try {
      final cats = await (_db.select(_db.categoriesTable)
            ..where((c) => c.householdId.equals(householdId) & c.archivedAt.isNull()))
          .get();
      final since = DateTime.now().subtract(const Duration(days: 365));
      final past = await (_db.select(_db.entriesTable)
            ..where((e) =>
                e.householdId.equals(householdId) &
                e.deletedAt.isNull() &
                e.parentId.isNull() &
                e.entryDate.isBiggerOrEqualValue(since)))
          .get();
      final history = learnFromHistory([
        for (final e in past)
          if ((e.note ?? '').isNotEmpty && (e.kind == 'spending' || e.kind == 'income'))
            (note: e.note!, kind: e.kind, categoryId: e.categoryId),
      ]);
      return StatementCategorizer(
        [
          for (final c in cats)
            if (!c.isSystem && (c.kind == 'spending' || c.kind == 'income'))
              CatInfo(id: c.id, name: c.name, kind: c.kind),
        ],
        history: history,
      );
    } catch (_) {
      return null; // suggestions are optional
    }
  }

  /// Flags duplicates (inside the file and against existing entries) and rows
  /// that fall in closed months.
  Future<List<PreviewRow>> annotate(
    List<MappedRow> rows, {
    required String householdId,
    CategoryMatcher? matcher,
    StatementCategorizer? fallback,
    String? accountId,
  }) async {
    final dated = rows.where((r) => r.isValid && r.date != null).toList();
    // Existing entries in the file's date range (plus the 2-day window).
    final existingRows = <_Existing>[];
    final closedMonths = <String>{};

    if (dated.isNotEmpty) {
      var minD = dated.first.date!;
      var maxD = dated.first.date!;
      for (final r in dated) {
        if (r.date!.isBefore(minD)) minD = r.date!;
        if (r.date!.isAfter(maxD)) maxD = r.date!;
      }
      final from = DateTime(minD.year, minD.month, minD.day - duplicateDayWindow);
      final to = DateTime(maxD.year, maxD.month, maxD.day + 1 + duplicateDayWindow);
      final existing = await (_db.select(_db.entriesTable)
            ..where((e) =>
                e.householdId.equals(householdId) &
                e.deletedAt.isNull() &
                e.entryDate.isBiggerOrEqualValue(from) &
                e.entryDate.isSmallerThanValue(to)))
          .get();
      for (final e in existing) {
        // Child entries (splits) are parts of a parent, not separate payments.
        if (e.parentId != null) continue;
        existingRows.add(_Existing(
          date: e.entryDate.toLocal(),
          amountPaise: e.amountPaise.abs(),
          kind: e.kind,
          note: (e.note ?? '').trim(),
          accountId: e.accountId,
        ));
      }

      final snaps = await (_db.select(_db.monthSnapshotsTable)
            ..where((s) => s.householdId.equals(householdId) & s.status.equals('closed')))
          .get();
      closedMonths.addAll(snaps.map((s) => s.yearMonth));
    }

    // An existing entry can explain only ONE statement row, so two real
    // purchases of the same amount on the same day are not both flagged
    // against a single entry.
    bool sameAccountOrNone(_Existing e) => accountId == null || e.accountId == null || e.accountId == accountId;

    final matchOf = List<_Existing?>.filled(rows.length, null);
    final levelOf = List<DuplicateLevel>.filled(rows.length, DuplicateLevel.none);
    final candidates = existingRows.where(sameAccountOrNone).toList();

    // Pass 1: same day, same amount, same type, same description.
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (!r.isValid || r.date == null || r.kind == null) continue;
      for (final e in candidates) {
        if (e.used || !e.sameSideAs(r.kind!) || e.amountPaise != r.amountPaise) continue;
        if (dayDistance(e.date, r.date!) != 0) continue;
        // Imported notes are cut at 200 characters, so compare the same way.
        final desc = r.description.trim();
        final shown = (desc.length > 200 ? desc.substring(0, 200) : desc).trim().toLowerCase();
        if (e.note.toLowerCase() != shown) continue;
        e.used = true;
        matchOf[i] = e;
        levelOf[i] = DuplicateLevel.exact;
        break;
      }
    }
    // Pass 2: same amount and type within the date window, any description.
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (levelOf[i] != DuplicateLevel.none || !r.isValid || r.date == null || r.kind == null) continue;
      _Existing? best;
      var bestDist = duplicateDayWindow + 1;
      for (final e in candidates) {
        if (e.used || !e.sameSideAs(r.kind!) || e.amountPaise != r.amountPaise) continue;
        final dist = dayDistance(e.date, r.date!);
        if (dist < bestDist) {
          best = e;
          bestDist = dist;
        }
      }
      if (best != null) {
        best.used = true;
        matchOf[i] = best;
        levelOf[i] = DuplicateLevel.possible;
      }
    }

    // Money that left one account and arrived in another within the window
    // is most likely a transfer, not spending or income.
    final others = accountId == null ? <_Existing>[] : existingRows.where((e) => e.accountId != null && e.accountId != accountId).toList();
    bool oppositeInOtherAccount(MappedRow r) {
      if (others.isEmpty || r.date == null || r.kind == null) return false;
      final wantSide = r.kind == 'spending' ? 'in' : 'out';
      return others.any((e) =>
          e.side == wantSide && e.amountPaise == r.amountPaise && dayDistance(e.date, r.date!) <= duplicateDayWindow);
    }

    final seenInFile = <String>{};
    final out = <PreviewRow>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (!r.isValid || r.date == null || r.kind == null) {
        out.add(PreviewRow(row: r, duplicate: DuplicateLevel.none, monthClosed: false));
        continue;
      }
      final exactKey = duplicateKey(r.date!, r.amountPaise, r.kind!, r.description);
      final ym = '${r.date!.year}-${r.date!.month.toString().padLeft(2, '0')}';
      var dup = levelOf[i];
      if (dup == DuplicateLevel.none && !seenInFile.add(exactKey)) {
        dup = DuplicateLevel.inFile;
      } else if (dup != DuplicateLevel.none) {
        seenInFile.add(exactKey);
      }
      HintMatch? hint = hintFor(r.description, r.kind!);
      if (hint == null && oppositeInOtherAccount(r)) {
        hint = const HintMatch(
          StatementHint.transfer,
          'Looks like a transfer: same amount recorded in another account',
        );
      }
      final m = matchOf[i];
      out.add(PreviewRow(
        row: r,
        duplicate: dup,
        monthClosed: closedMonths.contains(ym),
        matchNote: m == null ? null : m.note,
        matchDate: m?.date,
        hint: hint,
      )..applyRules(matcher, fallback: fallback));
    }

    final repeats = detectMonthly([
      for (var i = 0; i < rows.length; i++)
        if (rows[i].isValid && rows[i].date != null && rows[i].kind != null)
          (
            index: i,
            kind: rows[i].kind!,
            date: rows[i].date!,
            amountPaise: rows[i].amountPaise,
            description: rows[i].description,
          ),
    ]);
    for (final e in repeats.entries) {
      out[e.key].repeat = e.value;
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
    String? savingCategoryId,
    String? protectionCategoryId,
    String? accountId,
  }) async {
    final toWrite = rows.where((r) => r.include && r.importable).toList();
    final skipped = rows.length - toWrite.length;

    // Re-check closed months at write time.
    final snaps = await (_db.select(_db.monthSnapshotsTable)
          ..where((s) => s.householdId.equals(householdId) & s.status.equals('closed')))
        .get();
    final closed = snaps.map((s) => s.yearMonth).toSet();

    // Lent / borrowed rows use the app's own system categories; without them
    // those rows are counted as failed instead of being saved wrongly.
    final lendCatId = 'lend-system-cat-$householdId';
    final borrowCatId = 'borrow-system-cat-$householdId';
    final sysCats = await (_db.select(_db.categoriesTable)
          ..where((c) => c.householdId.equals(householdId) & c.id.isIn([lendCatId, borrowCatId])))
        .get();
    final hasLendCat = sysCats.any((c) => c.id == lendCatId);
    final hasBorrowCat = sysCats.any((c) => c.id == borrowCatId);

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
          final entryId = _uuid.v4();
          final entryDate = DateTime(d.year, d.month, d.day, 12);

          // Money lent to / borrowed from a person: same records the Borrow &
          // Lending screen makes. They carry no bank account, exactly like
          // ones added there; the full sync pushes them.
          if (p.person != null && p.person!.isNotEmpty) {
            final name = p.person!.length > 60 ? p.person!.substring(0, 60) : p.person!;
            if (r.kind == 'spending' && hasLendCat) {
              await _db.into(_db.entriesTable).insert(EntriesTableCompanion.insert(
                    id: entryId,
                    householdId: householdId,
                    categoryId: lendCatId,
                    kind: 'adjustment',
                    entryDate: entryDate,
                    amountPaise: r.amountPaise,
                    note: Value('Lent to: $name'),
                    createdBy: userId,
                    createdAt: now,
                    updatedAt: now,
                  ));
              await _db.into(_db.receivablesTable).insert(ReceivablesTableCompanion.insert(
                    id: _uuid.v4(),
                    householdId: householdId,
                    personName: name,
                    amountPaise: r.amountPaise,
                    entryId: Value(entryId),
                  ));
              imported++;
            } else if (r.kind == 'income' && hasBorrowCat) {
              await _db.into(_db.entriesTable).insert(EntriesTableCompanion.insert(
                    id: entryId,
                    householdId: householdId,
                    categoryId: borrowCatId,
                    kind: 'adjustment',
                    entryDate: entryDate,
                    amountPaise: r.amountPaise,
                    note: Value('Borrowed: $name'),
                    createdBy: userId,
                    createdAt: now,
                    updatedAt: now,
                  ));
              await _db.into(_db.plannedBillsTable).insert(PlannedBillsTableCompanion.insert(
                    id: _uuid.v4(),
                    householdId: householdId,
                    name: name,
                    amountPaise: r.amountPaise,
                    entryId: Value(entryId),
                  ));
              imported++;
            } else {
              failed++;
            }
            continue;
          }

          final kind = p.effectiveKind;
          final String? categoryId = switch (kind) {
            'saving' => savingCategoryId,
            'protection' => protectionCategoryId,
            'income' => p.ruleCategoryId ?? incomeCategoryId,
            _ => p.ruleCategoryId ?? spendingCategoryId,
          };
          if (categoryId == null) {
            failed++;
            continue;
          }
          final cleanNote = note.isEmpty ? null : note;
          await _db.into(_db.entriesTable).insert(
                EntriesTableCompanion.insert(
                  id: entryId,
                  householdId: householdId,
                  categoryId: categoryId,
                  kind: kind,
                  accountId: Value(accountId),
                  entryDate: entryDate,
                  amountPaise: r.amountPaise,
                  note: Value(cleanNote),
                  createdBy: userId,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
          await _db.syncQueueDao.enqueue(
            id: _uuid.v4(),
            op: 'insert',
            entity: 'entry',
            entityId: entryId,
            payload: {
              'id': entryId,
              'householdId': householdId,
              'categoryId': categoryId,
              'kind': kind,
              'accountId': accountId,
              'cardId': null,
              'entryDate': entryDate.toIso8601String(),
              'amountPaise': r.amountPaise,
              'note': cleanNote,
              'parentId': null,
              'version': 1,
              'createdAt': now.toIso8601String(),
              'updatedAt': now.toIso8601String(),
            },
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

/// An entry already in the app, used while checking for duplicates.
class _Existing {
  _Existing({
    required this.date,
    required this.amountPaise,
    required this.kind,
    required this.note,
    required this.accountId,
  });

  final DateTime date;
  final int amountPaise;
  final String kind;
  final String note;
  final String? accountId;

  /// 'out' = money going out (spending, saving, protection, deductions),
  /// 'in' = income, 'both' = an adjustment (lent / borrowed), which could be
  /// either way.
  String get side => switch (kind) {
        'income' => 'in',
        'adjustment' => 'both',
        _ => 'out',
      };

  /// A statement debit ('spending') matches any money-out entry, so a SIP
  /// already entered as Saving is still recognised. A credit ('income')
  /// matches income.
  bool sameSideAs(String rowKind) {
    final rowSide = rowKind == 'income' ? 'in' : 'out';
    return side == 'both' || side == rowSide;
  }

  /// True once it has been matched to a statement row.
  bool used = false;
}
