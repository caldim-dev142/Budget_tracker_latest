import 'package:drift/drift.dart';
// Keep WebDatabase until sqlite3.wasm and drift_worker.js are bundled in web/.
// ignore: deprecated_member_use
import 'package:drift/web.dart';

QueryExecutor openConnection() {
  return WebDatabase('budget_tracker');
}
