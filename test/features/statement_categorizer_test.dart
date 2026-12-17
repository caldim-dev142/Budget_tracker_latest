import 'package:flutter_test/flutter_test.dart';
import 'package:budget_tracker/features/transactions/csv_import/statement_categorizer.dart';

void main() {
  const cats = [
    CatInfo(id: 'c-food', name: 'Food & Dining', kind: 'spending'),
    CatInfo(id: 'c-groc', name: 'Groceries', kind: 'spending'),
    CatInfo(id: 'c-trans', name: 'Transport', kind: 'spending'),
    CatInfo(id: 'c-sal', name: 'Salary', kind: 'income'),
    CatInfo(id: 'c-other', name: 'Miscellaneous', kind: 'spending'),
  ];

  test('cleanMerchant strips UPI noise', () {
    expect(cleanMerchant('UPI/412345678901/SWIGGY/swiggy@icici/Payment'), 'swiggy');
    expect(cleanMerchant('POS 4512XXXXXX1234 SWIGGY BANGALORE'), 'swiggy bangalore');
  });

  test('built-in list maps to the user\'s own category names', () {
    final c = StatementCategorizer(cats);
    expect(c.suggest('UPI/123456789012/ZOMATO/zomato@hdfc', 'spending')?.categoryId, 'c-food');
    expect(c.suggest('BIGBASKET ORDER 99887766', 'spending')?.categoryId, 'c-groc');
    expect(c.suggest('UBER INDIA', 'spending')?.categoryId, 'c-trans');
    expect(c.suggest('NEFT SALARY ACME LTD', 'income')?.categoryId, 'c-sal');
    expect(c.suggest('UBER INDIA', 'spending')?.source, 'suggested');
  });

  test('no matching user category means no suggestion', () {
    final c = StatementCategorizer(const [CatInfo(id: 'x', name: 'Misc', kind: 'spending')]);
    expect(c.suggest('SWIGGY', 'spending'), isNull);
  });

  test('unknown merchants and wrong kind give nothing', () {
    final c = StatementCategorizer(cats);
    expect(c.suggest('RAMESH KUMAR', 'spending'), isNull);
    expect(c.suggest('SWIGGY', 'income'), isNull);
    expect(c.suggest('SWIGGY', 'adjustment'), isNull);
  });

  test('whole-word matching: "rent" does not match "parent"', () {
    final c = StatementCategorizer(const [CatInfo(id: 'r', name: 'Rent', kind: 'spending')]);
    expect(c.suggest('PARENT TRANSFER', 'spending'), isNull);
    expect(c.suggest('HOUSE RENT DEC', 'spending')?.categoryId, 'r');
  });

  test('history wins over the built-in list', () {
    final history = learnFromHistory([
      for (var i = 0; i < 3; i++) (note: 'UPI/1234567890$i/SWIGGY/x@y', kind: 'spending', categoryId: 'c-groc'),
    ]);
    final c = StatementCategorizer(cats, history: history);
    final s = c.suggest('SWIGGY INSTAMART', 'spending');
    expect(s?.categoryId, 'c-groc');
    expect(s?.source, 'learned');
  });

  test('history needs enough agreeing entries', () {
    expect(learnFromHistory([(note: 'SWIGGY', kind: 'spending', categoryId: 'a')]), isEmpty);
    expect(
      learnFromHistory([
        (note: 'SWIGGY', kind: 'spending', categoryId: 'a'),
        (note: 'SWIGGY', kind: 'spending', categoryId: 'b'),
      ]),
      isEmpty,
    );
  });

  test('history pointing at a deleted category is ignored', () {
    final c = StatementCategorizer(cats, history: {'spending|swiggy': 'gone'});
    expect(c.suggest('SWIGGY', 'spending')?.categoryId, 'c-food');
  });
}
