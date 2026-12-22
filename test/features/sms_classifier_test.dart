// Which section a bank alert belongs to, and the cleaned-up alert text.
// Run: flutter test test/features/sms_classifier_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/features/sms_capture/sms_classifier.dart';
import 'package:budget_tracker/features/sms_capture/sms_parser.dart';

void main() {
  AlertClass c(String t, [String? d = 'spending']) => classifyAlert(t, direction: d);

  test('mutual fund and SIP debits are Savings', () {
    expect(c('Rs.1000.00 debited from A/c XX1234 to MUTUAL FUNDS').kind, 'saving');
    expect(c('Rs.500 debited for SIP via Groww').kind, 'saving');
    expect(c('Rs.2000 paid to ZERODHA BROKING').kind, 'saving');
  });

  test('PPF / NPS pick their own category', () {
    expect(c('Rs.5000 debited PPF contribution').categoryName, 'EPF/PPF Contribution');
    expect(c('Rs.5000 debited NPS Tier 1').categoryName, 'NPS Contribution');
  });

  test('insurance is Protection', () {
    final r = c('Rs.12000 debited LIC premium policy 123456');
    expect(r.kind, 'protection');
    expect(r.categoryName, 'Spending for Insurance');
    expect(c('Rs.800 debited HDFC LIFE').kind, 'protection');
  });

  test('a plain "premium" (YouTube Premium) is NOT insurance', () {
    expect(c('Rs.129 debited to YouTube Premium').kind, 'spending');
  });

  test('everything else stays Expense with no guessed category', () {
    final r = c('Rs.250 debited to SWIGGY');
    expect(r.kind, 'spending');
    expect(r.categoryName, isNull);
  });

  test('credits: salary, interest, redemption are Income', () {
    expect(c('Rs.50000 credited SALARY for Dec', 'income').categoryName, 'Person 1 Salary & Allowance');
    expect(c('Rs.12 credited interest', 'income').categoryName, 'Bank Interest');
    expect(c('Rs.9000 credited mutual fund redemption', 'income').categoryName, 'Income from Investments');
    expect(c('Rs.2.00 credited from A/c 9312', 'income').kind, 'income');
    expect(c('Rs.2.00 credited from A/c 9312', 'income').categoryName, isNull);
  });

  test('bank reference and cleaned text', () {
    const a = 'JD-CUBANK-S. Your a/c no. XXXXXXXX6693 is debited for Rs.1.00 on 22-12-2026 and credited to a/c no. XXXXXXXX6855 (UPI Ref no 134496312915)';
    expect(extractRefId(a), '134496312915');
    expect(hasSenderPrefix(a), isTrue);
    expect(cleanSmsText(a).startsWith('Your a/c no.'), isTrue);

    const b = 'JD-HDFCBK-T. Sent Rs.1.10 From HDFC Bank A/C *6855 To Mr Aashif Shadin K N On 22/12/26 Ref 134496301463 Not You? Call 18002586161/SMS BLOCK UPI to 7308080808';
    expect(extractRefId(b), '134496301463');
    final cleaned = cleanSmsText(b);
    expect(cleaned.contains('Not You'), isFalse);
    expect(cleaned.contains('SMS BLOCK'), isFalse);
    expect(cleaned.endsWith('Ref 134496301463'), isTrue);

    const d = 'Credited Rs.2.00 from A/c *9312 on 21-12-26 to AASHIF SHADIN K N.RRN 206300585313.Avl Bal 100.Not you?SMS BLOCK to 9289592895-Indian Bank';
    expect(extractRefId(d), '206300585313');
    expect(cleanSmsText(d).contains('SMS BLOCK'), isFalse);
  });
}
