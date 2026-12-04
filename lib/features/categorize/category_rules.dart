/// Tier 2 #11 - Auto-categorisation rules.
///
/// A rule says: "when a transaction's note / statement description contains
/// <pattern>, use <category>" for one entry kind (Expense or Income).
///
/// Rules only PICK a category for a new or imported transaction. They never
/// change amounts, existing transactions or any calculation, and the user can
/// always change the picked category before saving.
library;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/services/sync_service.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';

const _uuid = Uuid();

/// Kinds a rule can be created for (same as split / recurring).
const ruleKinds = {'spending', 'income'};

const minPatternLength = 3;
const maxPatternLength = 60;

/// Lower-case, trimmed, inner whitespace collapsed. Matching uses the same
/// normalisation on both sides so "SWIGGY  Instamart" matches "swiggy instamart".
String normalizeForMatch(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

class RuleValidationException implements Exception {
  RuleValidationException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Returns a user-facing problem with [pattern], or null if it is usable.
String? validatePattern(String pattern) {
  final p = normalizeForMatch(pattern);
  if (p.length < minPatternLength) {
    return 'Use at least $minPatternLength characters so the rule does not match everything.';
  }
  if (p.length > maxPatternLength) {
    return 'Keep the text under $maxPatternLength characters.';
  }
  return null;
}

/// Picks the best rule for a text. Pure; safe to use in tests and isolates.
class CategoryMatcher {
  CategoryMatcher(Iterable<CategoryRulesTableData> rules, {Set<String>? validCategoryIds})
      : _rules = rules
            .where((r) => r.deletedAt == null)
            .where((r) => validCategoryIds == null || validCategoryIds.contains(r.categoryId))
            .toList()
          // Longest (most specific) pattern first; newest edit breaks ties.
          ..sort((a, b) {
            final byLen = b.pattern.length.compareTo(a.pattern.length);
            if (byLen != 0) return byLen;
            return b.updatedAt.compareTo(a.updatedAt);
          });

  final List<CategoryRulesTableData> _rules;

  bool get isEmpty => _rules.isEmpty;

  /// Best rule whose pattern occurs in [text] for [kind], or null.
  CategoryRulesTableData? match(String? text, String kind) {
    if (text == null || text.trim().isEmpty) return null;
    final t = normalizeForMatch(text);
    for (final r in _rules) {
      if (r.kind == kind && t.contains(r.pattern)) return r;
    }
    return null;
  }
}

// ─── Data access ─────────────────────────────────────────────────────────────

Stream<List<CategoryRulesTableData>> watchCategoryRules(AppDatabase db, String householdId) {
  return (db.select(db.categoryRulesTable)
        ..where((r) => r.householdId.equals(householdId) & r.deletedAt.isNull())
        ..orderBy([(r) => OrderingTerm.asc(r.pattern)]))
      .watch();
}

Future<List<CategoryRulesTableData>> loadCategoryRules(AppDatabase db, String householdId) {
  return (db.select(db.categoryRulesTable)
        ..where((r) => r.householdId.equals(householdId) & r.deletedAt.isNull()))
      .get();
}

/// Creates a rule, or - if a live rule with the same text and kind already
/// exists - points that rule at the new category (no duplicates).
/// Returns the rule id.
Future<String> saveCategoryRule(
  AppDatabase db, {
  required String householdId,
  String? id,
  required String pattern,
  required String kind,
  required String categoryId,
  DateTime? now,
}) async {
  final problem = validatePattern(pattern);
  if (problem != null) throw RuleValidationException(problem);
  if (!ruleKinds.contains(kind)) throw RuleValidationException('Rules work for Expense and Income only.');
  final normalized = normalizeForMatch(pattern);
  final stamp = (now ?? DateTime.now()).toUtc();

  return db.transaction(() async {
    final sameText = await (db.select(db.categoryRulesTable)
          ..where((r) =>
              r.householdId.equals(householdId) &
              r.deletedAt.isNull() &
              r.kind.equals(kind) &
              r.pattern.equals(normalized)))
        .get();
    final clash = sameText.where((r) => r.id != id).toList();

    if (clash.isNotEmpty) {
      // Keep the existing rule, retarget it, and drop the one being edited.
      final keep = clash.first;
      await (db.update(db.categoryRulesTable)..where((r) => r.id.equals(keep.id)))
          .write(CategoryRulesTableCompanion(categoryId: Value(categoryId), updatedAt: Value(stamp)));
      if (id != null) {
        await (db.update(db.categoryRulesTable)..where((r) => r.id.equals(id)))
            .write(CategoryRulesTableCompanion(deletedAt: Value(stamp), updatedAt: Value(stamp)));
      }
      return keep.id;
    }

    final ruleId = id ?? _uuid.v4();
    await db.into(db.categoryRulesTable).insertOnConflictUpdate(CategoryRulesTableCompanion.insert(
          id: ruleId,
          householdId: householdId,
          pattern: normalized,
          kind: kind,
          categoryId: categoryId,
          updatedAt: stamp,
          deletedAt: const Value(null),
        ));
    return ruleId;
  });
}

/// Soft delete (kept as a tombstone so the deletion syncs to other phones).
Future<void> deleteCategoryRule(AppDatabase db, String id, {DateTime? now}) async {
  final stamp = (now ?? DateTime.now()).toUtc();
  await (db.update(db.categoryRulesTable)..where((r) => r.id.equals(id)))
      .write(CategoryRulesTableCompanion(deletedAt: Value(stamp), updatedAt: Value(stamp)));
}

/// Undo for [deleteCategoryRule].
Future<void> restoreCategoryRule(AppDatabase db, String id, {DateTime? now}) async {
  final stamp = (now ?? DateTime.now()).toUtc();
  await (db.update(db.categoryRulesTable)..where((r) => r.id.equals(id)))
      .write(CategoryRulesTableCompanion(deletedAt: const Value(null), updatedAt: Value(stamp)));
}

// ─── Sync helpers (used by SyncService) ──────────────────────────────────────

Map<String, dynamic> categoryRuleToSyncPayload(CategoryRulesTableData r) => {
      'id': r.id,
      'pattern': r.pattern,
      'kind': r.kind,
      'categoryId': r.categoryId,
      'updatedAt': r.updatedAt.toUtc().toIso8601String(),
      'deletedAt': r.deletedAt?.toUtc().toIso8601String(),
    };

/// Last-write-wins merge of rules pulled from the server.
Future<void> mergePulledCategoryRules(AppDatabase db, String householdId, List<dynamic> rows) async {
  for (final raw in rows) {
    if (raw is! Map) continue;
    final id = raw['id'] as String?;
    final updatedRaw = raw['updatedAt'] as String?;
    if (id == null || updatedRaw == null) continue;
    final incomingUpdated = DateTime.parse(updatedRaw).toUtc();
    final local = await (db.select(db.categoryRulesTable)..where((r) => r.id.equals(id))).getSingleOrNull();
    if (local != null && !incomingUpdated.isAfter(local.updatedAt.toUtc())) continue;
    final deletedRaw = raw['deletedAt'] as String?;
    await db.into(db.categoryRulesTable).insertOnConflictUpdate(CategoryRulesTableCompanion.insert(
          id: id,
          householdId: householdId,
          pattern: normalizeForMatch((raw['pattern'] ?? '') as String),
          kind: (raw['kind'] ?? 'spending') as String,
          categoryId: (raw['categoryId'] ?? '') as String,
          updatedAt: incomingUpdated,
          deletedAt: Value(deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc()),
        ));
  }
}

// ─── Providers ───────────────────────────────────────────────────────────────

final categoryRulesHouseholdIdProvider = Provider<String>((ref) {
  return ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
});

final categoryRulesProvider = StreamProvider<List<CategoryRulesTableData>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return watchCategoryRules(db, ref.watch(categoryRulesHouseholdIdProvider));
});

/// Live matcher limited to categories that still exist and are not archived,
/// so a rule pointing at an archived category is simply ignored.
final categoryMatcherProvider = StreamProvider<CategoryMatcher>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(categoryRulesHouseholdIdProvider);
  return db
      .customSelect('SELECT 1', readsFrom: {db.categoryRulesTable, db.categoriesTable})
      .watch()
      .asyncMap((_) => loadCategoryMatcher(db, householdId));
});

/// One-off read of the current rules (used where a fresh value is needed
/// right after a write, e.g. CSV preview after creating a rule).
Future<CategoryMatcher> loadCategoryMatcher(AppDatabase db, String householdId) async {
  final rules = await loadCategoryRules(db, householdId);
  final cats = await (db.select(db.categoriesTable)
        ..where((c) => c.householdId.equals(householdId) & c.archivedAt.isNull()))
      .get();
  return CategoryMatcher(rules, validCategoryIds: {for (final c in cats) c.id});
}

void triggerRulesSync(WidgetRef ref) => ref.read(syncServiceProvider).triggerSync();
