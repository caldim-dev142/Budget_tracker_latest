// The first Ask screen shows topic buttons. Every suggestion must still be
// reachable from exactly one of them.
// Run: flutter test test/features/ask_groups_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/features/ask/ask_screen.dart';
import 'package:budget_tracker/features/ask/ask_suggestions.dart';

void main() {
  test('every suggestion is in exactly one topic', () {
    final grouped = [for (final g in kAskGroups) ...g.questions];
    final pool = [for (final s in kAskPool) s.text];
    expect(grouped.toSet().length, grouped.length, reason: 'a question is in two topics');
    expect(grouped.toSet(), pool.toSet());
  });

  test('a topic never lists more than a handful of questions', () {
    for (final g in kAskGroups) {
      expect(g.questions.length, inInclusiveRange(2, 6), reason: g.title);
    }
    expect(kAskGroups.length, lessThanOrEqualTo(6));
  });
}
