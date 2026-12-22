// Paste / share bank SMS (Tier 2 #13).
// Run: flutter test test/features/sms_parser_test.dart

import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/features/sms_capture/sms_parser.dart';

void main() {
  final now = DateTime(2026, 12, 4, 10);

  test('UPI app: "<name> paid you" is income, with the sender as merchant', () {
    final p = parseSms('Mr VIMAL ARUMUGAM paid you ₹1.00. Tap to view.', now: now);
    expect(p.usable, isTrue);
    expect(p.amountPaise, 100);
    expect(p.kind, 'income');
    expect(p.merchant, 'VIMAL ARUMUGAM');
  });

  test('"You paid <name>" is still an expense', () {
    final p = parseSms('You paid ₹250.00 to Ravi Kumar', now: now);
    expect(p.kind, 'spending');
  });

  test('UPI debit with VPA', () {
    final p = parseSms(
      'Rs.450.00 debited from A/c XX1234 on 12-10-26 to VPA swiggy@icici (UPI Ref No 123456789012). Not you? Call 1800',
      now: now,
    );
    expect(p.usable, isTrue);
    expect(p.amountPaise, 45000);
    expect(p.kind, 'spending');
    expect(p.merchant, 'swiggy@icici');
    expect(p.date, DateTime(2026, 10, 12, 12));
    expect(p.accountHint, '1234');
  });

  test('SBI style: debited ... credited to MERCHANT is an expense', () {
    final p = parseSms(
      'Your A/c XXXXXX1234 is debited for INR 1,250.00 on 03/12/2026 13:45:12 and credited to MERCHANT (UPI Ref no 4567). -SBI',
      now: now,
    );
    expect(p.kind, 'spending');
    expect(p.amountPaise, 125000);
    expect(p.merchant, 'MERCHANT');
    expect(p.date, DateTime(2026, 12, 3, 12));
  });

  test('card spend ignores the available-limit amount', () {
    final p = parseSms(
      'INR 2,000.00 spent on HDFC Bank Card XX1234 at AMAZON on 2026-12-03:10:11:12.Avl Lmt: INR 50,000',
      now: now,
    );
    expect(p.amountPaise, 200000);
    expect(p.merchant, 'AMAZON');
    expect(p.kind, 'spending');
  });

  test('"Credit Card ... used for" is an expense, not income', () {
    final p = parseSms('Your HDFC Bank Credit Card XX5678 has been used for Rs 1,499 at FLIPKART on 02-12-2026.', now: now);
    expect(p.kind, 'spending');
    expect(p.amountPaise, 149900);
    expect(p.merchant, 'FLIPKART');
  });

  test('salary credit with month-name date, balance amount ignored', () {
    final p = parseSms(
      'Dear Customer, Rs 50,000.00 credited to your A/c XX1234 on 01-Dec-26 by NEFT from ACME PVT LTD. Avl Bal Rs 1,23,456.78',
      now: now,
    );
    expect(p.kind, 'income');
    expect(p.amountPaise, 5000000);
    expect(p.merchant, 'ACME PVT LTD');
    expect(p.date, DateTime(2026, 12, 1, 12));
  });

  test('balance mentioned first does not become the amount', () {
    final p = parseSms('Avl Bal Rs 5,000. Rs 300 withdrawn at ATM on 30-11-26', now: now);
    expect(p.amountPaise, 30000);
    expect(p.merchant, 'ATM');
  });

  test('received from UPI id', () {
    final p = parseSms('You have received Rs. 500 from abc@okaxis', now: now);
    expect(p.kind, 'income');
    expect(p.merchant, 'abc@okaxis');
    expect(p.date, isNull);
    expect(p.warnings.any((w) => w.contains('today')), isTrue);
  });

  test('refund is flagged', () {
    final p = parseSms('Refund of Rs 200.00 has been credited to your account on 01/12/2026', now: now);
    expect(p.kind, 'income');
    expect(p.isRefund, isTrue);
  });

  test('OTP and messages without an amount are rejected', () {
    expect(parseSms('123456 is your OTP for a txn of Rs 500. Do not share.', now: now).usable, isFalse);
    expect(parseSms('Your KYC is pending, update now', now: now).usable, isFalse);
  });

  test('unknown direction is reported, not guessed silently', () {
    final p = parseSms('Txn of Rs 99 on 03-12-26 at CAFE COFFEE on card XX12', now: now);
    expect(p.usable, isTrue);
    expect(p.kind, isNull);
    expect(p.warnings, isNotEmpty);
  });

  test('impossible / very old dates are ignored', () {
    expect(parseSms('Rs 10 debited on 31/02/2026', now: now).date, isNull);
    expect(parseSms('Rs 10 debited on 01/01/2015', now: now).date, isNull);
  });

  test('several messages separated by a blank line', () {
    final list = parseSmsBatch('Rs 10 debited on 01/12/2026\n\n  \nRs 20 credited on 02/12/2026', now: now);
    expect(list, hasLength(2));
    expect(list[0].amountPaise, 1000);
    expect(list[1].kind, 'income');
  });
}
