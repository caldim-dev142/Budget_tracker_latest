import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:budget_tracker/core/services/app_init_service.dart';
import 'package:budget_tracker/data/local/database.dart';
import 'package:budget_tracker/features/auth/providers/auth_providers.dart';
import 'package:budget_tracker/features/budget/presentation/budget_screen.dart';
import 'package:budget_tracker/features/dashboard/presentation/dashboard_screen.dart';
import 'package:budget_tracker/features/reports/presentation/reports_screen.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_parser.dart';
import 'package:budget_tracker/features/transactions/csv_import/csv_import_service.dart';
import 'package:budget_tracker/features/transactions/csv_import/statement_reader.dart';
import 'package:budget_tracker/features/transactions/presentation/transactions_screen.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAuthNotifier extends StateNotifier<AsyncValue<AuthState>>
    implements AuthStateNotifier {
  _TestAuthNotifier()
      : super(const AsyncValue.data(
          AuthState(
            authMode: AuthMode.authenticated,
            userId: 'user-xlsx-test',
            householdId: 'hh-xlsx-test',
            token: 'tok',
          ),
        ));

  @override
  Dio get dio => Dio();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _buildMinimalXlsx() {
  final archive = Archive();

  void addXml(String path, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addXml('[Content_Types].xml', '''<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
</Types>''');

  addXml('xl/workbook.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
          xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="Bank Statement" sheetId="1" r:id="rId1"/>
    <sheet name="Notes" sheetId="2" r:id="rId2"/>
  </sheets>
</workbook>''');

  addXml('xl/_rels/workbook.xml.rels', '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>
</Relationships>''');

  addXml('xl/sharedStrings.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <si><t>Txn Date</t></si>
  <si><t>Description</t></si>
  <si><t>Withdrawal</t></si>
  <si><t>Deposit</t></si>
  <si><t>Account: Main Bank</t></si>
  <si><t>SWIGGY ORDER</t></si>
  <si><t>SALARY</t></si>
</sst>''');

  // Style index 1 uses built-in Excel date format id 14 (mm-dd-yy).
  addXml('xl/styles.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <cellXfs count="2">
    <xf numFmtId="0"/>
    <xf numFmtId="14"/>
  </cellXfs>
</styleSheet>''');

  // Row 1 has leading metadata; Row 2 is the real header; Row 3-4 are debit/credit rows
  // where cell D3 / C4 are skipped via explicit column references.
  // Excel serial 46312 == 2026-10-17.
  addXml('xl/worksheets/sheet1.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1"><c r="A1" t="s"><v>4</v></c></row>
    <row r="2">
      <c r="A2" t="s"><v>0</v></c>
      <c r="B2" t="s"><v>1</v></c>
      <c r="C2" t="s"><v>2</v></c>
      <c r="D2" t="s"><v>3</v></c>
    </row>
    <row r="3">
      <c r="A3" s="1"><v>46312</v></c>
      <c r="B3" t="s"><v>5</v></c>
      <c r="C3"><v>450.5</v></c>
    </row>
    <row r="4">
      <c r="A4" s="1"><v>46313</v></c>
      <c r="B4" t="s"><v>6</v></c>
      <c r="D4"><v>75000</v></c>
    </row>
  </sheetData>
</worksheet>''');

  addXml('xl/worksheets/sheet2.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1"><c r="A1" t="inlineStr"><is><t>Extra Sheet</t></is></c></row>
  </sheetData>
</worksheet>''');

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  group('Excel (.xlsx) & multi-encoding CSV reader', () {
    test('parses multi-sheet .xlsx, serial dates, metadata banner rows, and debit/credit gaps', () {
      final bytes = _buildMinimalXlsx();
      final parsed = parseStatementBytes((bytes, 'hdfc_oct.xlsx'));

      expect(parsed.format, 'xlsx');
      expect(parsed.sheets.map((s) => s.name).toList(), ['Bank Statement', 'Notes']);

      final rows = parsed.sheets.first.rows;
      expect(rows.length, 4);
      final headerIdx = detectHeaderRowIndex(rows);
      expect(headerIdx, 1);

      final mapped = mapRows(
        rows,
        CsvMapping(
          hasHeader: true,
          headerRowIndex: headerIdx,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.ymd,
          layout: AmountLayout.debitCredit,
          debitCol: 2,
          creditCol: 3,
        ),
      );

      expect(mapped, hasLength(2));
      expect(mapped[0].isValid, isTrue);
      expect(mapped[0].date, DateTime(2026, 10, 17, 12));
      expect(mapped[0].description, 'SWIGGY ORDER');
      expect(mapped[0].kind, 'spending');
      expect(mapped[0].amountPaise, 45050);

      expect(mapped[1].isValid, isTrue);
      expect(mapped[1].date, DateTime(2026, 10, 18, 12));
      expect(mapped[1].kind, 'income');
      expect(mapped[1].amountPaise, 7500000);
    });

    test('decodes UTF-16LE CSV bytes cleanly and rejects legacy .xls with clear guidance', () {
      const sample = 'Date,Narration,Amount\n17/10/2026,Chai,-20';
      final utf16 = <int>[0xFF, 0xFE];
      for (final cu in sample.codeUnits) {
        utf16.add(cu & 0xFF);
        utf16.add((cu >> 8) & 0xFF);
      }
      final parsed = parseStatementBytes((Uint8List.fromList(utf16), 'export.csv'));
      expect(parsed.format, 'csv');
      expect(parsed.sheets.first.rows[1], ['17/10/2026', 'Chai', '-20']);

      final xlsMagic = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0x00]);
      expect(
        () => parseStatementBytes((xlsMagic, 'old.xls')),
        throwsA(isA<FormatException>()),
      );
    });

    test('CsvImportService.import enqueues imported rows for sync', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await AppInitService.ensureUserHouseholdSeed(db, 'hh-xlsx-test');
      final service = CsvImportService(db);

      final parsed = parseStatementBytes((_buildMinimalXlsx(), 'statement.xlsx'));
      final rows = parsed.sheets.first.rows;
      final headerIdx = detectHeaderRowIndex(rows);
      final mapped = mapRows(
        rows,
        CsvMapping(
          hasHeader: true,
          headerRowIndex: headerIdx,
          dateCol: 0,
          descriptionCol: 1,
          dateFormat: CsvDateFormat.ymd,
          layout: AmountLayout.debitCredit,
          debitCol: 2,
          creditCol: 3,
        ),
      );
      final preview = await service.annotate(mapped, householdId: 'hh-xlsx-test');
      final summary = await service.import(
        rows: preview,
        householdId: 'hh-xlsx-test',
        userId: 'user-xlsx-test',
        spendingCategoryId: 'hh-xlsx-test-spd-f01',
        incomeCategoryId: 'hh-xlsx-test-inc-01',
      );

      expect(summary.imported, 2);
      expect(await db.syncQueueDao.pendingCount(), 2);
    });
  });

  group('Landscape layout checks (844x390)', () {
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      await AppInitService.ensureUserHouseholdSeed(db, 'hh-xlsx-test');
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          authStateNotifierProvider.overrideWith((_) => _TestAuthNotifier()),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    testWidgets('Dashboard, Transactions, Budget, and Reports render without overflow in landscape',
        (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        for (final screen in const [
          DashboardScreen(),
          TransactionsScreen(),
          BudgetScreen(),
          ReportsScreen(),
        ]) {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(home: screen),
            ),
          );
          await _settle(tester);
        }
      } finally {
        FlutterError.onError = prevOnError;
      }

      final overflows = errors.where((e) => e.toString().contains('overflowed'));
      expect(overflows, isEmpty);
    });
  });
}
