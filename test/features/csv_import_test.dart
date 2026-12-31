// CSV import (Tier 1 Feature 4).
// Run: flutter test test/features/csv_import_test.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_parser.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_service.dart';

void main() {
  group('parseCsv', () {
    test('quotes, escaped quotes, commas and newlines inside quotes, CRLF, BOM', () {
      const text = '﻿Date,Narration,Amount\r\n'
          '12/10/2026,"SWIGGY, Bangalore",-450.50\r\n'
          '13/10/2026,"Said ""hi""\nsecond line",1000\r\n'
          '\r\n';
      final rows = parseCsv(text);
      expect(rows.length, 3);
      expect(rows[0], ['Date', 'Narration', 'Amount']);
      expect(rows[1], ['12/10/2026', 'SWIGGY, Bangalore', '-450.50']);
      expect(rows[2][1], 'Said "hi"\nsecond line');
    });

    test('detects ; and tab delimiters', () {
      expect(parseCsv('a;b;c\n1;2;3')[1], ['1', '2', '3']);
      expect(parseCsv('a\tb\n1\t2')[1], ['1', '2']);
    });
  });

  group('parseAmountPaise — exact, no floating point', () {
    test('valid formats', () {
      expect(parseAmountPaise('1,234.50'), 123450);
      expect(parseAmountPaise('₹ 1,23,456'), 12345600);
      expect(parseAmountPaise('-500'), -50000);
      expect(parseAmountPaise('(250.00)'), -25000);
      expect(parseAmountPaise('500 Dr'), 50000);
      expect(parseAmountPaise('INR 99.9'), 9990);
      expect(parseAmountPaise('0.07'), 7);
      expect(parseAmountPaise('19.99'), 1999);
    });
    test('rejects invalid amounts instead of guessing', () {
      expect(parseAmountPaise(''), isNull);
      expect(parseAmountPaise('abc'), isNull);
      expect(parseAmountPaise('12.345'), isNull);
      expect(parseAmountPaise('1.2.3'), isNull);
      expect(parseAmountPaise('1e5'), isNull);
    });
    test('Dr/Cr markers', () {
      expect(drCrOf('500 Dr'), 'dr');
      expect(drCrOf('500 CR'), 'cr');
      expect(drCrOf('500'), isNull);
    });
  });

  group('parseStatementDate', () {
    test('formats', () {
      expect(parseStatementDate('12/10/2026', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('10/12/2026', CsvDateFormat.mdy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('2026-10-12', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('12-Oct-2026', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('12 Oct 26', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('12.10.26', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
      expect(parseStatementDate('2026-10-12T14:30:00', CsvDateFormat.dmy), DateTime(2026, 10, 12, 12));
    });
    test('invalid dates', () {
      expect(parseStatementDate('31/02/2026', CsvDateFormat.dmy), isNull);
      expect(parseStatementDate('13/13/2026', CsvDateFormat.dmy), isNull);
      expect(parseStatementDate('hello', CsvDateFormat.dmy), isNull);
      expect(parseStatementDate('', CsvDateFormat.dmy), isNull);
    });
  });

  group('mapRows', () {
    test('signed amount column', () {
      final rows = parseCsv('Date,Desc,Amount\n12/10/2026,Rent,-15000\n13/10/2026,Salary,50000\n14/10/2026,Bad,12.345');
      final m = mapRows(
        rows,
        const CsvMapping(
          hasHeader: true,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.dmy,
          layout: AmountLayout.signed,
          amountCol: 2,
        ),
      );
      expect(m.length, 3);
      expect(m[0].kind, 'spending');
      expect(m[0].amountPaise, 1500000);
      expect(m[1].kind, 'income');
      expect(m[1].line, 3);
      expect(m[2].isValid, isFalse);
    });

    test('debit / credit columns', () {
      final rows = parseCsv('Date,Narration,Withdrawal,Deposit\n'
          '12/10/2026,ATM,2000.00,\n'
          '13/10/2026,NEFT,,45000.00\n'
          '14/10/2026,Both,10,20\n'
          '15/10/2026,None,,');
      final m = mapRows(
        rows,
        const CsvMapping(
          hasHeader: true,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.dmy,
          layout: AmountLayout.debitCredit,
          debitCol: 2,
          creditCol: 3,
        ),
      );
      expect(m[0].kind, 'spending');
      expect(m[0].amountPaise, 200000);
      expect(m[1].kind, 'income');
      expect(m[2].isValid, isFalse);
      expect(m[3].isValid, isFalse);
    });

    test('type column wins over sign', () {
      final rows = parseCsv('Date,Desc,Amount,Type\n12/10/2026,Card,500,DR\n12/10/2026,Refund,500,CR');
      final m = mapRows(
        rows,
        const CsvMapping(
          hasHeader: true,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.dmy,
          layout: AmountLayout.signed,
          amountCol: 2,
          typeCol: 3,
        ),
      );
      expect(m[0].kind, 'spending');
      expect(m[1].kind, 'income');
    });
  });

  group('CsvImportService', () {
    late AppDatabase db;
    late CsvImportService service;

    setUp(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
      service = CsvImportService(db);
      for (final c in [('misc', 'spending'), ('other-inc', 'income')]) {
        await db.into(db.categoriesTable).insert(
              CategoriesTableCompanion.insert(id: c.$1, householdId: 'hh-1', kind: c.$2, name: c.$1),
            );
      }
    });
    tearDown(() => db.close());

    List<MappedRow> rowsOf(String csv) => mapRows(
          parseCsv(csv),
          const CsvMapping(
            hasHeader: true,
            dateCol: 0,
            descriptionCol: 1,
            dateFormat: CsvDateFormat.dmy,
            layout: AmountLayout.signed,
            amountCol: 2,
          ),
        );

    test('flags duplicates against existing entries and inside the file', () async {
      await db.into(db.entriesTable).insert(EntriesTableCompanion.insert(
            id: 'e1',
            householdId: 'hh-1',
            categoryId: 'misc',
            kind: 'spending',
            entryDate: DateTime(2026, 10, 12, 9),
            amountPaise: 45000,
            note: const Value('Swiggy'),
            createdBy: 'u',
            createdAt: DateTime(2026, 10, 12),
            updatedAt: DateTime(2026, 10, 12),
          ));
      final preview = await service.annotate(
        rowsOf('Date,Desc,Amount\n12/10/2026,Swiggy,-450\n12/10/2026,Zomato,-450\n'
            '13/10/2026,Cab,-200\n13/10/2026,Cab,-200\n14/10/2026,Salary,50000'),
        householdId: 'hh-1',
      );
      expect(preview[0].duplicate, DuplicateLevel.exact);
      // One existing entry explains only one statement row: the Swiggy entry is
      // used by row 0, so a different ₹450 payment the same day is new.
      expect(preview[1].duplicate, DuplicateLevel.none);
      expect(preview[2].duplicate, DuplicateLevel.none);
      expect(preview[3].duplicate, DuplicateLevel.inFile);
      expect(preview[4].duplicate, DuplicateLevel.none);
      // Ticked: Zomato (new), the first Cab, and Salary. Swiggy and the repeated Cab start unticked.
      expect(preview.where((p) => p.include).length, 3, reason: 'duplicates start unticked');
    });

    test('imports only included valid rows with exact amounts; closed months refused', () async {
      await db.into(db.monthSnapshotsTable).insert(MonthSnapshotsTableCompanion.insert(
            id: 's', householdId: 'hh-1', yearMonth: '2026-09', status: const Value('closed')));
      final preview = await service.annotate(
        rowsOf('Date,Desc,Amount\n12/10/2026,Rent,-15000.50\n13/10/2026,Salary,50000\n'
            '14/10/2026,Bad,abc\n20/09/2026,Old,-100'),
        householdId: 'hh-1',
      );
      expect(preview[3].monthClosed, isTrue);
      expect(preview[3].importable, isFalse);

      final summary = await service.import(
        rows: preview,
        householdId: 'hh-1',
        userId: 'u',
        spendingCategoryId: 'misc',
        incomeCategoryId: 'other-inc',
      );
      expect(summary.imported, 2);
      expect(summary.skipped, 2);

      final entries = await db.select(db.entriesTable).get();
      expect(entries.length, 2);
      final rent = entries.firstWhere((e) => e.note == 'Rent');
      expect(rent.amountPaise, 1500050);
      expect(rent.kind, 'spending');
      expect(rent.categoryId, 'misc');
      expect(rent.entryDate, DateTime(2026, 10, 12, 12));
      expect(entries.firstWhere((e) => e.note == 'Salary').kind, 'income');
    });
  });
}
