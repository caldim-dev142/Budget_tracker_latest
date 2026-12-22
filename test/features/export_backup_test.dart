import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:budget_tracker/features/export/backup_codec.dart';
import 'package:budget_tracker/features/export/transaction_export.dart';
import 'package:budget_tracker/features/export/xlsx_writer.dart';
import 'package:budget_tracker/features/transactions/csv_import/statement_reader.dart';
import 'package:flutter_test/flutter_test.dart';

ExportInput _in(String kind, int paise, {String cat = 'c1', String? acc, String? note, DateTime? date}) =>
    (date: date ?? DateTime(2026, 12, 5), kind: kind, categoryId: cat, accountId: acc, note: note, amountPaise: paise);

void main() {
  group('xlsx writer', () {
    test('column letters', () {
      expect(columnName(0), 'A');
      expect(columnName(25), 'Z');
      expect(columnName(26), 'AA');
      expect(columnName(701), 'ZZ');
      expect(columnName(702), 'AAA');
    });

    test('paise become exact decimals', () {
      expect(paiseToDecimal(12345), '123.45');
      expect(paiseToDecimal(5), '0.05');
      expect(paiseToDecimal(-5), '-0.05');
      expect(paiseToDecimal(100), '1.00');
    });

    test('sheet names are made safe', () {
      expect(safeSheetName('a/b:c'), 'a b c');
      expect(safeSheetName('   '), 'Sheet1');
      expect(safeSheetName('x' * 40).length, 31);
    });

    test('the file reads back through the app\'s own statement reader', () {
      final bytes = buildXlsx(sheetName: 'T', rows: [
        ['Date', 'Note', 'Amount'],
        ['2026-12-05', 'Tea & "snacks" <fresh>', XlsxMoney(25050)],
        ['2026-12-06', 'Plain', XlsxMoney(100)],
      ]);
      final parsed = parseStatementBytes((bytes, 'export.xlsx'));
      final rows = parsed.sheets.first.rows;
      expect(rows[0], ['Date', 'Note', 'Amount']);
      expect(rows[1][1], 'Tea & "snacks" <fresh>');
      expect(double.parse(rows[1][2]), 250.5);
      expect(double.parse(rows[2][2]), 1.0);
    });

    test('text that looks like a formula is kept as text', () {
      final bytes = buildXlsx(sheetName: 'T', rows: [
        ['Note'],
        ['=HYPERLINK("http://bad")'],
      ]);
      final rows = parseStatementBytes((bytes, 'x.xlsx')).sheets.first.rows;
      expect(rows[1][0].startsWith("'="), isTrue);
    });

    test('control characters cannot break the file', () {
      final bytes = buildXlsx(sheetName: 'T', rows: [
        ['Note'],
        ['bad\u0001char'],
      ]);
      final rows = parseStatementBytes((bytes, 'x.xlsx')).sheets.first.rows;
      expect(rows[1][0], 'badchar');
    });
  });

  group('transaction rows', () {
    test('names, sorting and unknown ids', () {
      final rows = buildExportRows(
        [
          _in('spending', 25000, cat: 'food', acc: 'a1', note: ' Lunch ', date: DateTime(2026, 12, 6)),
          _in('income', 5000000, cat: 'sal', date: DateTime(2026, 12, 1)),
          _in('saving', 100000, cat: 'gone', acc: 'missing'),
        ],
        categoryNames: {'food': 'Food', 'sal': 'Salary'},
        accountNames: {'a1': 'HDFC'},
      );
      expect(rows.map((r) => r.type), ['Income', 'Saving', 'Expense']);
      expect(rows[1].category, 'Uncategorized');
      expect(rows[1].account, '');
      expect(rows[2].account, 'HDFC');
      expect(rows[2].note, 'Lunch');
    });

    test('totals leave adjustments out', () {
      final rows = buildExportRows(
        [_in('spending', 100), _in('saving', 200), _in('income', 1000), _in('adjustment', 5000)],
        categoryNames: const {},
        accountNames: const {},
      );
      final t = exportTotals(rows);
      expect(t.spent, 300);
      expect(t.income, 1000);
    });

    test('csv quotes commas, quotes and formulas', () {
      final rows = buildExportRows(
        [_in('spending', 25050, note: 'a, "b"'), _in('spending', 100, note: '=SUM(A1)')],
        categoryNames: const {},
        accountNames: const {},
      );
      final csv = buildTransactionsCsv(rows);
      final lines = csv.trim().split('\n');
      expect(lines.first, 'Date,Type,Category,Account,Note,Amount');
      expect(lines[1], contains('"a, ""b"""'));
      expect(lines[1], endsWith(',250.50'));
      expect(lines[2], contains("'=SUM(A1)"));
    });

    test('the Excel export has a header and one row per entry', () {
      final rows = buildExportRows([_in('spending', 25000, note: 'Tea')], categoryNames: const {}, accountNames: const {});
      final sheet = parseStatementBytes((buildTransactionsXlsx(rows), 'x.xlsx')).sheets.first.rows;
      expect(sheet.first, ['Date', 'Type', 'Category', 'Account', 'Note', 'Amount']);
      expect(sheet[1][0], '2026-12-05');
      expect(sheet[1][4], 'Tea');
    });

    test('the Excel export shows rupees and ends with the totals', () {
      final rows = buildExportRows(
          [_in('spending', 25000, note: 'Tea'), _in('income', 100000, note: 'Pay')],
          categoryNames: const {}, accountNames: const {});
      final bytes = buildTransactionsXlsx(rows);
      final sheet = parseStatementBytes((bytes, 'x.xlsx')).sheets.first.rows;
      final labels = [for (final r in sheet) r.isEmpty ? '' : r.first];
      expect(labels, contains('Total spent'));
      expect(labels, contains('Total income'));
      final spent = sheet.firstWhere((r) => r.isNotEmpty && r.first == 'Total spent');
      expect(spent.last, contains('250'));
      final styles = ZipDecoder().decodeBytes(bytes).files.firstWhere((f) => f.name == 'xl/styles.xml');
      expect(utf8.decode(styles.content as List<int>), contains('₹'));
      // No rows, no totals.
      expect(parseStatementBytes((buildTransactionsXlsx(const []), 'x.xlsx')).sheets.first.rows.length, 1);
    });
  });

  group('encrypted backup', () {
    final plain = Uint8List.fromList(utf8.encode('{"hello":"world"}'));

    test('round trip with the right passphrase', () async {
      final enc = await encryptBackup(plain, 'correct horse', iterations: 1000);
      expect(enc.length, greaterThan(plain.length));
      expect(utf8.decode(enc.sublist(0, 6)), 'CALBK1');
      final back = await decryptBackup(enc, 'correct horse');
      expect(back, plain);
    });

    test('the file does not contain the plain text', () async {
      final enc = await encryptBackup(plain, 'correct horse', iterations: 1000);
      expect(utf8.decode(enc, allowMalformed: true).contains('hello'), isFalse);
    });

    test('wrong passphrase is refused', () async {
      final enc = await encryptBackup(plain, 'correct horse', iterations: 1000);
      expect(() => decryptBackup(enc, 'wrong passphrase'), throwsA(isA<BackupError>()));
    });

    test('a changed byte is detected', () async {
      final enc = await encryptBackup(plain, 'correct horse', iterations: 1000);
      final tampered = Uint8List.fromList(enc)..[enc.length - 3] ^= 0x01;
      expect(() => decryptBackup(tampered, 'correct horse'), throwsA(isA<BackupError>()));
      final header = Uint8List.fromList(enc)..[8] ^= 0x01; // the iteration count
      expect(() => decryptBackup(header, 'correct horse'), throwsA(isA<BackupError>()));
    });

    test('files that are not backups are refused', () async {
      expect(() => decryptBackup(Uint8List(5), 'correct horse'), throwsA(isA<BackupError>()));
      expect(() => decryptBackup(Uint8List.fromList(List.filled(80, 7)), 'correct horse'), throwsA(isA<BackupError>()));
    });

    test('short passphrases are not accepted', () async {
      expect(() => encryptBackup(plain, 'short'), throwsA(isA<BackupError>()));
    });

    test('two backups of the same data differ (fresh salt and nonce)', () async {
      final a = await encryptBackup(plain, 'correct horse', iterations: 1000);
      final b = await encryptBackup(plain, 'correct horse', iterations: 1000);
      expect(a, isNot(b));
    });

    test('a crazy iteration count in the header is refused without hanging', () async {
      final enc = await encryptBackup(plain, 'correct horse', iterations: 1000);
      final evil = Uint8List.fromList(enc);
      ByteData.sublistView(evil, 6, 10).setUint32(0, 4000000000);
      expect(() => decryptBackup(evil, 'correct horse'), throwsA(isA<BackupError>()));
    });
  });

  group('backup package', () {
    test('files go in and come out unchanged', () {
      final zip = packBackup({
        'manifest.json': utf8.encode('{"v":1}'),
        'receipts/abc.jpg': [1, 2, 3, 255],
      });
      final out = unpackBackup(zip);
      expect(utf8.decode(out['manifest.json']!), '{"v":1}');
      expect(out['receipts/abc.jpg'], [1, 2, 3, 255]);
    });

    test('names that try to leave the folder are dropped', () {
      final archive = Archive()
        ..addFile(ArchiveFile('ok.txt', 1, [65]))
        ..addFile(ArchiveFile('../evil.txt', 1, [66]))
        ..addFile(ArchiveFile('/abs.txt', 1, [67]));
      final out = unpackBackup(Uint8List.fromList(ZipEncoder().encode(archive)));
      expect(out.keys, ['ok.txt']);
    });

    test('garbage is a clean error', () {
      expect(() => unpackBackup(Uint8List.fromList([1, 2, 3, 4, 5])), throwsA(isA<BackupError>()));
    });
  });
}
