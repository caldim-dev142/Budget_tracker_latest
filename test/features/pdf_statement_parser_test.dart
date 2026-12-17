import 'package:flutter_test/flutter_test.dart';
import 'package:budget_tracker/features/transactions/csv_import/pdf_statement_parser.dart';

void main() {
  test('reads rows, decides debit/credit from the balance and verifies them', () {
    final r = parsePdfStatementLines([
      'Account Statement',
      'Date Narration Debit Credit Balance',
      'Opening Balance 10,000.00',
      '01/12/2026 UPI/412345678901/SWIGGY/swiggy@icici 450.00 9,550.00',
      '02/12/2026 NEFT SALARY ACME LTD 50,000.00 59,550.00',
      '03/12/2026 POS 4512XXXXXX1234 BIGBASKET',
      'BANGALORE 1,200.50 58,349.50',
      'Closing Balance 58,349.50',
    ]);
    final rows = r.file.sheets.first.rows;
    expect(rows.first, ['Date', 'Description', 'Debit', 'Credit', 'Balance']);
    expect(rows.length, 4);
    expect(rows[1][2], '450.00'); // debit
    expect(rows[1][3], '');
    expect(rows[2][3], '50000.00'); // credit
    expect(rows[3][1], contains('BIGBASKET'));
    expect(rows[3][1], contains('BANGALORE'));
    expect(rows[3][2], '1200.50');
    expect(r.totalRows, 3);
    expect(r.verifiedRows, 3);
    expect(r.usedBalance, isTrue);
  });

  test('reference numbers are not mistaken for amounts', () {
    final r = parsePdfStatementLines([
      'Opening Balance 1,000.00',
      '05-12-2026 UPI REF 123456789012 SHOP 100.00 900.00',
    ]);
    expect(r.file.sheets.first.rows[1][2], '100.00');
  });

  test('a row that does not match the balance is kept but not verified', () {
    final r = parsePdfStatementLines([
      'Opening Balance 1,000.00',
      '05/12/2026 SHOP A 100.00 900.00',
      '06/12/2026 SHOP B 100.00 500.00 Cr',
    ]);
    expect(r.totalRows, 2);
    expect(r.verifiedRows, 1);
  });

  test('no transactions gives a plain message', () {
    expect(() => parsePdfStatementLines(['Hello', 'World']), throwsFormatException);
  });

  test('no balance and no Dr/Cr marker is refused instead of guessed', () {
    expect(
      () => parsePdfStatementLines(['05/12/2026 SHOP A 100.00', '06/12/2026 SHOP B 250.00']),
      throwsFormatException,
    );
  });

  test('Dr/Cr markers work without a balance column', () {
    final r = parsePdfStatementLines([
      '05/12/2026 SHOP A 100.00 Dr',
      '06/12/2026 SALARY 25,000.00 Cr',
    ]);
    final rows = r.file.sheets.first.rows;
    expect(rows[1][2], '100.00');
    expect(rows[2][3], '25000.00');
    expect(r.usedBalance, isFalse);
  });
}
