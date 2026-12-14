import 'package:budget_tracker/features/transactions/duplicate_check.dart';
import 'package:flutter_test/flutter_test.dart';

ExistingEntry e(String id, String cat, int paise, DateTime d, {String? parent}) =>
    ExistingEntry(id: id, categoryId: cat, amountPaise: paise, date: d, parentId: parent);

void main() {
  final day = DateTime(2026, 12, 10, 9, 0);
  final existing = [
    e('1', 'food', 25000, DateTime(2026, 12, 10, 20, 15)),
    e('2', 'food', 25000, DateTime(2026, 12, 9, 12, 0)),
    e('3', 'rent', 1500000, DateTime(2026, 12, 10)),
    e('4', 'food', 5000, DateTime(2026, 12, 10), parent: '9'),
  ];

  test('same category, amount and day is a likely duplicate', () {
    final d = findLikelyDuplicate(
        categoryId: 'food', amountPaise: 25000, date: day, existing: existing);
    expect(d?.id, '1');
  });

  test('a different day, amount or category is not', () {
    expect(findLikelyDuplicate(categoryId: 'food', amountPaise: 25001, date: day, existing: existing), isNull);
    expect(findLikelyDuplicate(categoryId: 'travel', amountPaise: 25000, date: day, existing: existing), isNull);
    expect(findLikelyDuplicate(categoryId: 'food', amountPaise: 25000, date: DateTime(2026, 12, 11), existing: existing), isNull);
  });

  test('split parts are ignored', () {
    expect(findLikelyDuplicate(categoryId: 'food', amountPaise: 5000, date: day, existing: existing), isNull);
  });

  test('zero amount and an empty list never match', () {
    expect(findLikelyDuplicate(categoryId: 'food', amountPaise: 0, date: day, existing: existing), isNull);
    expect(findLikelyDuplicate(categoryId: 'food', amountPaise: 25000, date: day, existing: const []), isNull);
  });
}
