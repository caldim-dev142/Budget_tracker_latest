import 'package:budget_tracker/features/guide/guide_gate.dart';
import 'package:budget_tracker/features/guide/guide_pages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('guide has a short, complete set of pages', () {
    expect(kGuidePages.length, inInclusiveRange(5, 8));
    for (final p in kGuidePages) {
      expect(p.title.trim(), isNotEmpty);
      expect(p.body.trim(), isNotEmpty);
      expect(p.steps, isNotEmpty);
      expect(p.steps.every((s) => s.trim().isNotEmpty), isTrue);
    }
  });

  test('page titles are unique', () {
    final titles = kGuidePages.map((p) => p.title).toSet();
    expect(titles.length, kGuidePages.length);
  });

  test('guide never mentions amounts or personal data', () {
    final all = kGuidePages
        .expand((p) => [p.title, p.body, ...p.steps])
        .join(' ');
    expect(all.contains('₹'), isFalse);
    expect(RegExp(r'\d{3,}').hasMatch(all), isFalse);
  });

  test('seen flag is stored per user', () {
    expect(guideSeenKey('a'), isNot(guideSeenKey('b')));
    expect(guideSeenKey('a'), guideSeenKey('a'));
  });
}
