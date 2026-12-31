import 'package:budget_tracker/features/transactions/search/entry_filter.dart';
import 'package:flutter_test/flutter_test.dart';

bool _m(
  EntryFilter f, {
  String note = 'Lunch at Swiggy',
  String cat = 'Food',
  int paise = 25000,
  DateTime? date,
  String kind = 'spending',
  String? account = 'a1',
}) =>
    f.matches(
      note: note,
      categoryName: cat,
      amountPaise: paise,
      date: date ?? DateTime(2026, 12, 5, 18, 30),
      kind: kind,
      accountId: account,
    );

void main() {
  test('an empty filter matches everything', () {
    expect(const EntryFilter().isEmpty, isTrue);
    expect(_m(const EntryFilter()), isTrue);
  });

  group('text', () {
    test('every word must be found, any order and case, in note or category', () {
      expect(_m(const EntryFilter(text: 'swiggy lunch')), isTrue);
      expect(_m(const EntryFilter(text: 'FOOD swiggy')), isTrue);
      expect(_m(const EntryFilter(text: 'swiggy dinner')), isFalse);
    });
  });

  group('amount', () {
    test('both ends are included', () {
      const f = EntryFilter(minPaise: 25000, maxPaise: 25000);
      expect(_m(f), isTrue);
      expect(_m(f, paise: 24999), isFalse);
      expect(_m(f, paise: 25001), isFalse);
    });
    test('only a minimum', () {
      expect(_m(const EntryFilter(minPaise: 30000)), isFalse);
      expect(_m(const EntryFilter(minPaise: 20000)), isTrue);
    });
  });

  group('dates', () {
    test('first and last day are included, time of day is ignored', () {
      final f = EntryFilter(from: DateTime(2026, 12, 5), to: DateTime(2026, 12, 5));
      expect(_m(f, date: DateTime(2026, 12, 5, 0, 1)), isTrue);
      expect(_m(f, date: DateTime(2026, 12, 5, 23, 59)), isTrue);
      expect(_m(f, date: DateTime(2026, 12, 4, 23, 59)), isFalse);
      expect(_m(f, date: DateTime(2026, 12, 6)), isFalse);
    });
  });

  group('account and kind', () {
    test('account must match', () {
      expect(_m(const EntryFilter(accountId: 'a1')), isTrue);
      expect(_m(const EntryFilter(accountId: 'a2')), isFalse);
      expect(_m(const EntryFilter(accountId: 'a1'), account: null), isFalse);
    });
    test('kinds', () {
      expect(_m(const EntryFilter(kinds: {'income'})), isFalse);
      expect(_m(const EntryFilter(kinds: {'income', 'spending'})), isTrue);
    });
  });

  group('saved filters', () {
    test('survive a save and load round trip', () {
      final f = EntryFilter(
        text: 'rent',
        minPaise: 100,
        maxPaise: 900000,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31),
        accountId: 'a1',
        kinds: const {'spending'},
      );
      final back = decodeSavedFilters(encodeSavedFilters([SavedFilter('Rent', f)]));
      expect(back.single.name, 'Rent');
      expect(back.single.filter.text, 'rent');
      expect(back.single.filter.minPaise, 100);
      expect(back.single.filter.maxPaise, 900000);
      expect(back.single.filter.from, DateTime(2026, 1, 1));
      expect(back.single.filter.accountId, 'a1');
      expect(back.single.filter.kinds, {'spending'});
    });

    test('bad data gives an empty list instead of an error', () {
      expect(decodeSavedFilters(null), isEmpty);
      expect(decodeSavedFilters('not json'), isEmpty);
      expect(decodeSavedFilters('{"a":1}'), isEmpty);
      expect(decodeSavedFilters('[1,2]'), isEmpty);
    });

    test('saving under an existing name replaces it', () {
      var list = upsertSavedFilter(const [], const SavedFilter('Rent', EntryFilter(text: 'a')));
      list = upsertSavedFilter(list, const SavedFilter('rent', EntryFilter(text: 'b')));
      expect(list.length, 1);
      expect(list.single.filter.text, 'b');
    });

    test('keeps at most 20, dropping the oldest', () {
      var list = <SavedFilter>[];
      for (var i = 0; i < 25; i++) {
        list = upsertSavedFilter(list, SavedFilter('f$i', const EntryFilter()));
      }
      expect(list.length, 20);
      expect(list.first.name, 'f5');
    });
  });

  test('copyWith can clear a value', () {
    final f = EntryFilter(minPaise: 5, from: DateTime(2026, 1, 1)).copyWith(minPaise: null, from: null);
    expect(f.minPaise, isNull);
    expect(f.from, isNull);
  });
}
