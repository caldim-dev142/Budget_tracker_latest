import 'package:flutter/material.dart';

/// One page of the welcome guide. Plain text only: the guide never reads or
/// shows any of the user's own data.
class GuidePage {
  const GuidePage({
    required this.title,
    required this.body,
    required this.icon,
    required this.steps,
  });

  final String title;
  final String body;
  final IconData icon;

  /// Short "where to tap" hints, shown under the body.
  final List<String> steps;
}

const kGuidePages = <GuidePage>[
  GuidePage(
    title: 'Welcome to CalBudget',
    body: 'A calm place to see where your money comes from and where it goes. '
        'This quick tour shows you how to start. It takes about a minute.',
    icon: Icons.waving_hand_rounded,
    steps: [
      'Swipe left or tap Next to move on',
      'Tap Skip any time',
      'Find this tour again under More > App guide',
    ],
  ),
  GuidePage(
    title: 'Add what you spend and earn',
    body: 'Write each expense or income down as it happens. '
        'Small entries add up to a clear picture.',
    icon: Icons.add_circle_outline_rounded,
    steps: [
      'Open Transactions and tap the add button',
      'Choose income or expense, the amount and a category',
      'No typing? Use More > Add from bank SMS or Import CSV',
    ],
  ),
  GuidePage(
    title: 'Plan your month',
    body: 'Decide how this month\'s income will be used before you spend it. '
        'You can see how you are doing against that plan any time.',
    icon: Icons.bar_chart_rounded,
    steps: [
      'Open Budget and enter your expected income',
      'Give each category an amount',
      'Check back during the month to stay on track',
    ],
  ),
  GuidePage(
    title: 'Bills, cards and subscriptions',
    body: 'Add the things that repeat so you are never surprised. '
        'CalBudget shows what is coming up and can remind you.',
    icon: Icons.event_repeat_rounded,
    steps: [
      'More > Recurring for rent, salary, SIPs and bills',
      'More > Subscriptions to see what renews soon',
      'More > Financial calendar and Cash-flow forecast for what is ahead',
    ],
  ),
  GuidePage(
    title: 'Accounts and your real balance',
    body: 'Add your bank accounts, cash and cards so balances match real life.',
    icon: Icons.account_balance_wallet_outlined,
    steps: [
      'More > Accounts to add bank, cash or wallet',
      'Use Check against bank to compare with your bank app',
      'More > Credit Cards and Net Worth for the bigger picture',
    ],
  ),
  GuidePage(
    title: 'Understand it in plain words',
    body: 'Reports and insights explain your month, and Ask CalBudget answers '
        'questions about your own numbers and about the app.',
    icon: Icons.auto_awesome_rounded,
    steps: [
      'Reports for charts and month-by-month detail',
      'More > Explain this month for a short summary',
      'More > Ask CalBudget, for example "How much did I spend on food?"',
    ],
  ),
  GuidePage(
    title: 'Your data stays yours',
    body: 'Your entries are stored encrypted on this phone and the app keeps '
        'working without internet.',
    icon: Icons.lock_outline_rounded,
    steps: [
      'Entries are saved on your phone first',
      'They sync when you are online',
      'You are ready. Tap Get started and add your first entry',
    ],
  ),
];
