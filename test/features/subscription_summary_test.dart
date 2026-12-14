import 'package:budget_tracker/features/recurring/presentation/subscription_summary.dart';
import 'package:flutter_test/flutter_test.dart';

SubInput item(int paise, DateTime? next, int occ, {String title = 'x'}) => SubInput(
      title: title,
      category: 'Other',
      amountPaise: paise,
      next: next,
      occurrencesNext12Months: occ,
    );

void main() {
  final today = DateTime(2026, 12, 10, 18, 30);

  group('summarise', () {
    test('monthly, yearly and due-soon counts', () {
      final t = summarise([
        item(19900, DateTime(2026, 12, 12, 12), 12), // soon
        item(50000, DateTime(2026, 12, 18, 12), 12), // day 8: not soon
        item(120000, DateTime(2027, 1, 5, 12), 12),
      ], today);
      expect(t.monthlyPaise, 19900 + 50000 + 120000);
      expect(t.yearlyPaise, (19900 + 50000 + 120000) * 12);
      expect(t.count, 3);
      expect(t.dueSoon, 1);
    });

    test('a rule that ends soon counts only its remaining charges', () {
      final t = summarise([item(100000, DateTime(2026, 12, 20, 12), 3)], today);
      expect(t.yearlyPaise, 300000);
      expect(t.monthlyPaise, 100000);
    });

    test('a rule with nothing left adds no cost', () {
      final t = summarise([item(100000, null, 0)], today);
      expect(t.monthlyPaise, 0);
      expect(t.yearlyPaise, 0);
    });

    test('today counts as due soon; yesterday does not', () {
      expect(summarise([item(100, DateTime(2026, 12, 10, 12), 12)], today).dueSoon, 1);
      expect(summarise([item(100, DateTime(2026, 12, 9, 12), 12)], today).dueSoon, 0);
      expect(summarise([item(100, DateTime(2026, 12, 17, 12), 12)], today).dueSoon, 1);
    });

    test('ignores zero or negative amounts and empty list', () {
      expect(summarise([item(0, DateTime(2026, 12, 11), 12)], today).monthlyPaise, 0);
      final t = summarise(const [], today);
      expect(t.count, 0);
      expect(t.yearlyPaise, 0);
    });
  });

  test('daysUntil and renewsIn', () {
    expect(daysUntil(DateTime(2026, 12, 10, 12), today), 0);
    expect(daysUntil(DateTime(2026, 12, 11, 12), today), 1);
    expect(daysUntil(DateTime(2027, 1, 10, 12), today), 31);
    expect(renewsIn(0), 'Today');
    expect(renewsIn(1), 'Tomorrow');
    expect(renewsIn(5), 'in 5 days');
    expect(renewsIn(21), 'in 3 weeks');
    expect(renewsIn(90), 'in 3 months');
  });

  test('looksLikeSubscription uses whole words only', () {
    expect(looksLikeSubscription('Netflix', 'Entertainment'), isTrue);
    expect(looksLikeSubscription('Rent', 'Subscription'), isTrue);
    expect(looksLikeSubscription('Cotton shirt', 'Shopping'), isFalse); // not "ott"
    expect(looksLikeSubscription('Home loan EMI', 'Loans'), isFalse);
    expect(looksLikeSubscription('Spotify Premium', 'Other'), isTrue);
  });
}
