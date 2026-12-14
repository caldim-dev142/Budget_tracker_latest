import 'package:budget_tracker/features/accounts/presentation/reconcile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('reconcile', () {
    test('matched', () {
      final r = reconcile(appPaise: 125000, bankPaise: 125000);
      expect(r.matches, isTrue);
      expect(r.differencePaise, 0);
    });

    test('bank higher and lower, difference is positive', () {
      final hi = reconcile(appPaise: 100000, bankPaise: 112550);
      expect(hi.status, ReconcileStatus.bankHigher);
      expect(hi.differencePaise, 12550);
      final lo = reconcile(appPaise: 100000, bankPaise: 99999);
      expect(lo.status, ReconcileStatus.bankLower);
      expect(lo.differencePaise, 1);
    });

    test('works with negative balances (overdraft)', () {
      final r = reconcile(appPaise: -50000, bankPaise: -40000);
      expect(r.status, ReconcileStatus.bankHigher);
      expect(r.differencePaise, 10000);
    });
  });

  group('parseRupeesToPaise', () {
    test('plain, grouped and symbol forms', () {
      expect(parseRupeesToPaise('500'), 50000);
      expect(parseRupeesToPaise('1,55,419.50'), 15541950);
      expect(parseRupeesToPaise('₹ 12,500'), 1250000);
      expect(parseRupeesToPaise('-1200.5'), -120050);
      expect(parseRupeesToPaise('0.05'), 5);
      expect(parseRupeesToPaise('10.1'), 1010);
    });

    test('no floating-point drift', () {
      // 0.1 + 0.2 style values stay exact.
      expect(parseRupeesToPaise('19.99'), 1999);
      expect(parseRupeesToPaise('1000000.07'), 100000007);
    });

    test('rejects anything that is not a plain amount', () {
      for (final bad in ['', ' ', 'abc', '12.345', '1.2.3', '--5', '5-', '₹', '.5', '12a', '1e5']) {
        expect(parseRupeesToPaise(bad), isNull, reason: bad);
      }
    });
  });
}
