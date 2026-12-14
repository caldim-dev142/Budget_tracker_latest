import 'package:budget_tracker/features/ask/ask_help.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('subscription and reconciliation questions find their screens', () {
    expect(matchHelp('where can i see my subscriptions')?.id, 'subscriptions');
    expect(matchHelp('when does netflix renew')?.id, 'subscriptions');
    expect(matchHelp('my bank balance does not match')?.id, 'reconcile');
    expect(matchHelp('how do i reconcile an account')?.id, 'reconcile');
    expect(matchHelp('how do i add a recurring salary')?.id, 'recurring');
  });
}
