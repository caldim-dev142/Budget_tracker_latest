import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../data/local/database.dart';

/// Receipt photos, stored in the app's private storage (not visible to other
/// apps or the gallery), one compressed JPEG per transaction:
///   <app support dir>/receipts/<entryId>.jpg
///
/// Device-only for now: syncing photos to other devices needs server file
/// storage, which is not set up yet. Saving a receipt never blocks or undoes
/// saving the transaction itself.
class ReceiptStore {
  ReceiptStore({Future<Directory> Function()? baseDir}) : _baseDir = baseDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDir;

  static String safeName(String entryId) => entryId.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  Future<Directory> _dir() async {
    final base = await _baseDir();
    final d = Directory('${base.path}${Platform.pathSeparator}receipts');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<File> _fileFor(String entryId) async {
    final d = await _dir();
    return File('${d.path}${Platform.pathSeparator}${safeName(entryId)}.jpg');
  }

  /// Every receipt photo on this device (used by the backup file).
  Future<List<File>> allFiles() async {
    final d = await _dir();
    final out = <File>[];
    await for (final e in d.list()) {
      if (e is File && e.uri.pathSegments.last.endsWith('.jpg')) out.add(e);
    }
    return out;
  }

  /// The receipt file for [entryId], or null when there is none.
  Future<File?> find(String entryId) async {
    final f = await _fileFor(entryId);
    return await f.exists() ? f : null;
  }

  /// Saves (or replaces) the receipt atomically: write a temp file, then rename.
  Future<File> save(String entryId, Uint8List bytes) async {
    if (bytes.isEmpty) throw ArgumentError('Empty image');
    final f = await _fileFor(entryId);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    return tmp.rename(f.path);
  }

  Future<void> remove(String entryId) async {
    final f = await _fileFor(entryId);
    if (await f.exists()) await f.delete();
  }

  /// Deletes receipts whose transaction was DELETED. Receipts of transactions
  /// that are simply not on this device right now (e.g. after logout, before
  /// the next sync pull) are kept, so they reappear when the data returns.
  /// Returns how many files were removed.
  Future<int> cleanOrphans(AppDatabase db) async {
    final d = await _dir();
    final rows = await (db.select(db.entriesTable)..where((x) => x.deletedAt.isNotNull())).get();
    final deleted = {for (final r in rows) safeName(r.id)};
    var removed = 0;
    await for (final e in d.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (name.endsWith('.tmp')) {
        await e.delete();
        continue;
      }
      if (!name.endsWith('.jpg')) continue;
      final stem = name.substring(0, name.length - 4);
      if (deleted.contains(stem)) {
        await e.delete();
        removed++;
      }
    }
    return removed;
  }
}

final receiptStoreProvider = Provider<ReceiptStore>((ref) => ReceiptStore());

/// Receipt file of a transaction (null = none). Invalidate after changes.
final receiptFileProvider = FutureProvider.autoDispose.family<File?, String>((ref, entryId) async {
  try {
    return await ref.watch(receiptStoreProvider).find(entryId);
  } catch (e) {
    debugPrint('[Receipts] lookup failed: $e');
    return null;
  }
});
