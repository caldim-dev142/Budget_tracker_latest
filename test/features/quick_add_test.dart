import 'package:budget_tracker/core/widgets/quick_add_shortcuts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shortcuts open the normal Add entry screen with the right type', () {
    expect(quickAddRoute(quickAddExpense), '/transactions/add?kind=spending');
    expect(quickAddRoute(quickAddIncome), '/transactions/add?kind=income');
  });

  test('an unknown shortcut opens nothing', () {
    expect(quickAddRoute('something_else'), isNull);
    expect(quickAddRoute(''), isNull);
  });
}
