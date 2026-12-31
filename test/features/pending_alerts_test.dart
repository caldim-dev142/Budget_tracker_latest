import 'package:flutter_test/flutter_test.dart';
import 'package:budget_tracker/features/bank_alerts/pending_alerts.dart';

PendingAlert a(String t, int at) => PendingAlert(text: t, pkg: 'x', atMs: at);

void main() {
  const now = 1800000000000;
  test('encode/decode round trip', () {
    final list = [a('Rs 250 debited', now), a('Rs 10 credited', now - 1)];
    final back = decodeAlerts(encodeAlerts(list));
    expect(back.map((e) => e.text), ['Rs 250 debited', 'Rs 10 credited']);
  });
  test('decode survives garbage', () {
    expect(decodeAlerts(null), isEmpty);
    expect(decodeAlerts('not json'), isEmpty);
    expect(decodeAlerts('{"a":1}'), isEmpty);
    expect(decodeAlerts('[{"text":"","at":1},{"x":1},5]'), isEmpty);
  });
  test('same text within 5 minutes is one alert', () {
    final m = mergeAlerts([a('Rs 250 debited', now)], [a('Rs 250 debited', now + 60000)], nowMs: now);
    expect(m, hasLength(1));
  });
  test('same text 10 minutes apart stays as two (two real payments)', () {
    final m = mergeAlerts([a('Rs 250 debited', now)], [a('Rs 250 debited', now + 600000)], nowMs: now + 600000);
    expect(m, hasLength(2));
  });
  test('old alerts are dropped and the list is newest first', () {
    final old = now - 31 * 24 * 3600 * 1000;
    final m = mergeAlerts([a('old', old), a('b', now - 5000000)], [a('c', now)], nowMs: now);
    expect(m.map((e) => e.text), ['c', 'b']);
  });
  test('capped at 100', () {
    final many = [for (var i = 0; i < 150; i++) a('t$i', now - i * 1000000)];
    expect(mergeAlerts(const [], many, nowMs: now), hasLength(maxPendingAlerts));
  });

  test('two templates of one bank payment become one card (same amount + reference)', () {
    const generic = 'Your a/c no. XXXXXXXX6693 is debited for Rs.1.00 on 22-12-2026 and credited to a/c no. XXXXXXXX6855 (UPI Ref no 134496312915)';
    const coded = 'JD-CUBANK-S. $generic';
    final m = mergeAlerts([a(coded, now)], [a(generic, now + 2000)], nowMs: now + 2000);
    expect(m, hasLength(1));
    expect(m.single.text, generic); // the copy without the sender code reads better
  });
  test('same amount but a different reference stays as two cards', () {
    const one = 'Your a/c no. XXXXXXXX6693 is debited for Rs.1.00 on 22-12-2026 and credited to a/c no. XXXXXXXX6855 (UPI Ref no 134496312915)';
    final two = one.replaceAll('134496312915', '134496312999');
    final m = mergeAlerts([a(one, now)], [a(two, now + 2000)], nowMs: now + 2000);
    expect(m, hasLength(2));
  });

  group('two templates for one payment, only one with a reference', () {
    const withRef = 'Rs.95.00 debited from a/c XX6855 on 22-12-26 to VPA pradeep@upi. UPI Ref 612345678901';
    const noRef = 'Rs.95.00 debited from a/c XX6855 on 22-12-26. Payee details not available';

    test('close together: kept as one, the one with the reference', () {
      final m = mergeAlerts([a(noRef, now)], [a(withRef, now + 40000)], nowMs: now + 60000);
      expect(m, hasLength(1));
      expect(m.single.text, withRef);
    });
    test('far apart (10 minutes): two real payments stay two', () {
      final m = mergeAlerts([a(noRef, now)], [a(withRef, now + 600000)], nowMs: now + 700000);
      expect(m, hasLength(2));
    });
    test('different amounts stay two', () {
      final other = withRef.replaceAll('95.00', '96.00');
      final m = mergeAlerts([a(noRef, now)], [a(other, now + 30000)], nowMs: now + 60000);
      expect(m, hasLength(2));
    });
    test('two different references stay two', () {
      final other = withRef.replaceAll('612345678901', '612345678999');
      final m = mergeAlerts([a(withRef, now)], [a(other, now + 30000)], nowMs: now + 60000);
      expect(m, hasLength(2));
    });
  });
}
