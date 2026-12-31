import 'package:budget_tracker/features/dashboard/providers/dashboard_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int reserves({
    required bool current,
    bool closed = false,
    int? snap,
    int funds = 0,
    int manual = 0,
    int cc = 120000,
    int owed = 0,
  }) =>
      dashboardReservesPaise(
        isCurrentMonth: current,
        isClosed: closed,
        closedSnapshotReservesPaise: snap,
        fundReservesPaise: funds,
        manualReservesPaise: manual,
        ccOutstandingPaise: cc,
        returnAwaitedPaise: owed,
      );

  test('current month: unpaid card bill is set aside', () {
    expect(reserves(current: true), 120000);
  });

  test('current month: money friends owe you reduces it', () {
    expect(reserves(current: true, cc: 120000, owed: 20000), 100000);
  });

  test('a past or future month does not get today\'s card bill', () {
    expect(reserves(current: false), 0);
    expect(reserves(current: false, owed: 50000), 0);
  });

  test('a past or future month keeps its own fund and manual reserves', () {
    expect(reserves(current: false, funds: 30000, manual: 5000), 35000);
  });

  test('a closed month keeps the reserves it was closed with', () {
    expect(reserves(current: false, closed: true, snap: 77700), 77700);
    expect(reserves(current: true, closed: true, snap: 77700), 77700);
  });

  test('an open snapshot does not freeze anything', () {
    expect(reserves(current: true, closed: false, snap: 5), 120000);
    expect(reserves(current: false, closed: false, snap: 5), 0);
  });

  test('paying the bill lowers the current month reserve', () {
    expect(reserves(current: true, cc: 120000), 120000);
    expect(reserves(current: true, cc: 0), 0);
  });
}
