// "Ask CalBudget": help about the app itself ("where do I find...", "what is...").
// These are fixed, written answers. They contain no figures, need no internet
// and are never produced by an AI. Each one can open the screen it talks about.

class HelpTopic {
  const HelpTopic({
    required this.id,
    required this.keywords,
    required this.title,
    required this.answer,
    this.path,
  });

  final String id;

  /// Lower-case words. A word ending in '*' matches any word starting with it.
  /// A phrase of several words counts double.
  final List<String> keywords;

  /// Name of the screen, used on the "Open ..." button.
  final String title;
  final String answer;

  /// Screen to open, or null.
  final String? path;
}

const List<HelpTopic> kHelpTopics = [
  HelpTopic(
    id: 'add_entry',
    keywords: [
      'add expense', 'add an expense', 'add transaction', 'add income',
      'add entry', 'new entry', 'log an expense', 'record an expense',
      'enter an expense', 'enter expense', 'new transaction',
    ],
    title: 'Transactions',
    answer: 'Open the Transactions tab (bottom bar) to see and add your '
        'entries. The Dashboard also has an add button.',
    path: '/transactions',
  ),
  HelpTopic(
    id: 'close_month',
    keywords: [
      'close month', 'close the month', 'month close', 'rollover', 'roll over',
      're-open', 'reopen', 'open a closed month',
    ],
    title: 'More',
    answer: 'In the More tab you can close a month, which rolls it over, and '
        're-open it later. CalBudget asks you to confirm before it does '
        'either.',
    path: '/more',
  ),
  HelpTopic(
    id: 'sms',
    keywords: ['sms', 'upi message', 'bank message', 'bank sms', 'paste a message'],
    title: 'Add from bank SMS',
    answer: 'Add from bank SMS (More tab) lets you paste or share a bank or '
        'UPI message and turn it into an entry.',
    path: '/more/sms-capture',
  ),
  HelpTopic(
    id: 'csv',
    keywords: ['csv', 'import', 'bank statement', 'statement'],
    title: 'Import CSV',
    answer: 'Import CSV (More tab) turns a bank statement into transactions.',
    path: '/more/import-csv',
  ),
  HelpTopic(
    id: 'rules',
    keywords: [
      'auto-categor*', 'autocategor*', 'auto categor*', 'category rule*',
      'categorise automatically', 'categorize automatically',
    ],
    title: 'Auto-categorise',
    answer: 'Auto-categorise (More tab) lets you set rules such as "swiggy" '
        'goes to Food, so matching entries are categorised for you.',
    path: '/more/category-rules',
  ),
  HelpTopic(
    id: 'debt_planner',
    keywords: ['debt planner', 'payoff', 'pay off', 'debt free', 'debt-free'],
    title: 'Debt Payoff Planner',
    answer: 'The Debt Payoff Planner (More tab) shows when you will be '
        'debt-free for your cards and loans.',
    path: '/more/debt-planner',
  ),
  HelpTopic(
    id: 'calendar',
    keywords: ['calendar', 'due dates', 'emi dates'],
    title: 'Financial calendar',
    answer: 'The Financial calendar (More tab) shows card bills, bills and '
        'EMIs on a calendar.',
    path: '/more/financial-calendar',
  ),
  HelpTopic(
    id: 'forecast',
    keywords: ['forecast', 'low balance', 'low-balance', 'cash flow', 'cash-flow', 'cashflow'],
    title: 'Cash-flow forecast',
    answer: 'The Cash-flow forecast (More tab) shows low-balance days before '
        'they happen.',
    path: '/more/cash-flow-forecast',
  ),
  HelpTopic(
    id: 'explain',
    keywords: ['explain this month', 'smart insights', 'insights'],
    title: 'Explain this month',
    answer: 'Explain this month (More tab, and the Smart insights card on the '
        'Dashboard) describes your month in plain words. Every figure comes '
        'from your own entries.',
    path: '/more/explain-month',
  ),
  HelpTopic(
    id: 'pdf',
    keywords: ['pdf', 'monthly report', 'share a report', 'download a report', 'export'],
    title: 'Monthly PDF report',
    answer: 'Monthly PDF report (More tab) creates a report for any month that '
        'you can share.',
    path: '/more/pdf-report',
  ),
  HelpTopic(
    id: 'recurring',
    keywords: ['recurring', 'salary', 'sip', 'repeat*', 'standing'],
    title: 'Recurring',
    answer: 'Recurring (More tab) is for rent, salary, SIPs and bills that '
        'repeat.',
    path: '/more/recurring',
  ),
  HelpTopic(
    id: 'subscriptions',
    keywords: ['subscription*', 'renew*', 'netflix', 'spotify', 'ott', 'monthly cost*'],
    title: 'Subscriptions',
    answer: 'Subscriptions (More tab) lists what repeats every month, what it '
        'costs over a year and what renews in the coming week. It reads your '
        'Recurring items.',
    path: '/more/subscriptions',
  ),
  HelpTopic(
    id: 'reconcile',
    keywords: [
      'reconcil*', 'match my bank', 'bank balance', 'balance does not match',
      'balance doesn\'t match', 'balance mismatch', 'check my balance',
    ],
    title: 'Accounts',
    answer: 'In Accounts (More tab), open the menu next to an account and '
        'choose "Check against bank". Type the balance your bank shows and '
        'CalBudget tells you the difference. It does not change anything.',
    path: '/more/accounts',
  ),
  HelpTopic(
    id: 'cards',
    keywords: ['credit card*', 'card bill*', 'card ledger*'],
    title: 'Credit Cards',
    answer: 'Credit Cards (More tab) keeps a ledger for each card.',
    path: '/more/cards',
  ),
  HelpTopic(
    id: 'net_worth',
    keywords: ['net worth', 'assets', 'liabilit*'],
    title: 'Net Worth',
    answer: 'Net Worth (More tab) shows your assets minus your liabilities.',
    path: '/more/net-worth',
  ),
  HelpTopic(
    id: 'accounts',
    keywords: ['bank account*', 'accounts', 'account', 'cash tracking'],
    title: 'Accounts',
    answer: 'Accounts (More tab) is where you track your cash and bank '
        'accounts.',
    path: '/more/accounts',
  ),
  HelpTopic(
    id: 'goals',
    keywords: ['saving goal*', 'goal*', 'retirement', 'education'],
    title: 'Saving Goals',
    answer: 'Saving Goals (More tab) is for goals such as retirement and '
        'education.',
    path: '/more/saving',
  ),
  HelpTopic(
    id: 'protection',
    keywords: ['protection', 'sinking fund*', 'buffer*', 'emergency fund'],
    title: 'Protection',
    answer: 'Protection (More tab) holds your sinking funds and buffers.',
    path: '/more/protection',
  ),
  HelpTopic(
    id: 'planning',
    keywords: ['planning', 'reserve*', 'annual plan', 'annual'],
    title: 'Planning',
    answer: 'Planning (More tab) is for reserves and the annual plan.',
    path: '/more/planning',
  ),
  HelpTopic(
    id: 'borrow',
    keywords: ['borrow*', 'lend*', 'lent', 'receivable*', 'money owed', 'owed to me'],
    title: 'Borrow & Lending',
    answer: 'Borrow & Lending (More tab) covers loans, receivables and money '
        'owed.',
    path: '/more/borrow-lending',
  ),
  HelpTopic(
    id: 'reminders',
    keywords: ['reminder*'],
    title: 'Reminders',
    answer: 'Reminders (More tab) sets phone alerts for bills and dues.',
    path: '/more/reminders',
  ),
  HelpTopic(
    id: 'notifications',
    keywords: ['notification*', 'alert*', 'overspend*'],
    title: 'Notifications',
    answer: 'Notifications (More tab) shows your alerts and overspend '
        'warnings.',
    path: '/notifications',
  ),
  HelpTopic(
    id: 'settings',
    keywords: [
      'setting*', 'theme', 'dark mode', 'backup', 'profile', 'log out',
      'logout', 'sign out',
    ],
    title: 'Settings',
    answer: 'Settings (More tab) has your profile, theme and backup.',
    path: '/settings',
  ),
  HelpTopic(
    id: 'budget_tab',
    keywords: ['budget tab', 'set a budget', 'set budget', 'budgets'],
    title: 'Budget',
    answer: 'The Budget tab (bottom bar) is where you work with your budget '
        'for the month.',
    path: '/budget',
  ),
  HelpTopic(
    id: 'reports_tab',
    keywords: ['reports', 'chart*', 'graph*'],
    title: 'Reports',
    answer: 'The Reports tab (bottom bar) shows your spending in charts.',
    path: '/reports',
  ),
  HelpTopic(
    id: 'sync_help',
    keywords: [
      'sync', 'syncing', 'not syncing', 'not updating', 'out of date', 'missing',
      'not showing', 'offline', 'no internet',
    ],
    title: 'Settings',
    answer: 'CalBudget keeps your entries on your phone and syncs them to '
        'your account when you are signed in and online. If something looks '
        'out of date or missing, check your internet connection and that you '
        'are signed in, then reopen the app. Entries that have not synced yet '
        'stay on your phone.',
    path: '/settings',
  ),
  HelpTopic(
    id: 'ai_privacy',
    keywords: [
      'is my data', 'data sent', 'privacy', 'private', 'safe', 'secure',
      'does the ai', 'ai see', 'how does ai', 'how does the ai', 'ai work',
    ],
    title: 'Ask CalBudget',
    answer: 'Your answers are calculated on your phone from your own entries. '
        'The two AI switches (the sliders icon on this screen) are off by '
        'default. "AI understanding" sends only the question you type. '
        '"Friendlier wording" sends the already-calculated answer to be '
        'reworded, and the result is thrown away if it contains any figure '
        'CalBudget did not calculate. The AI never does the maths.',
  ),
  HelpTopic(
    id: 'capabilities',
    keywords: [
      'what can you', 'what can i ask', 'what do you do', 'help', 'features',
      'how to use', 'how do i use',
    ],
    title: 'Ask CalBudget',
    answer: 'I can explain your month in plain words, say where your money '
        'went, tell you what you spent on a category, compare months, point '
        'out unusual spending or repeated charges, and describe your cash '
        'flow, debts and goals. I can also tell you where to find things in '
        'the app. Try the suggestions below.',
  ),
  HelpTopic(
    id: 'bank_alerts',
    keywords: [
      'bank alert', 'bank alerts', 'auto alert*', 'review and add',
      'alerts auto',
    ],
    title: 'Bank alerts (auto)',
    answer: 'Bank alerts (auto), in the More tab, lists the payments your bank '
        'told you about, one card for each. A card shows who, how much and '
        'when. Tap Review and add to save it: CalBudget opens the right '
        'section (Income, Savings, Protection or Expense) and suggests a '
        'category, and you can change either before saving. Tap Dismiss to '
        'drop an alert you do not want.',
    path: '/more/bank-alerts',
  ),
  HelpTopic(
    id: 'bank_alert_missing',
    keywords: [
      'bank alert', 'bank alerts', 'bank alert missing', 'alert missing',
      'alerts missing', 'alert not show', 'alert not showing',
      'alerts not showing', 'missed alert', 'missed bank alert',
      'missed a message', 'message not read', 'message not showing',
      'message not show', 'was not read', 'not read', 'did not read', 'did not show', 'not captured',
      'hidden message', 'hidden alert', 'hidden by android', 'not reading',
      'sensitive*',
    ],
    title: 'Bank alerts (auto)',
    answer: 'The usual reason is that Android hid the message text from apps. '
        'It does this for some bank messages it treats as sensitive, for '
        'example ones with codes, and CalBudget cannot read hidden text. '
        'You can still add it: copy the SMS, open Bank alerts (auto) and tap '
        '"Add one I copied". You can also share the SMS to CalBudget. '
        'If no alert ever shows, check that Notification access is switched '
        'on for CalBudget in your phone settings.',
    path: '/more/bank-alerts',
  ),
  HelpTopic(
    id: 'bank_alert_duplicate',
    keywords: [
      'two alerts', 'duplicate alert', 'duplicate alerts', 'alert twice',
      'alerts twice', 'same payment twice', 'two cards', 'double alert*',
    ],
    title: 'Bank alerts (auto)',
    answer: 'Some banks send two messages for one payment. CalBudget joins '
        'them into one card when they carry the same amount and the same '
        'bank reference. If your bank leaves the reference out, you may see '
        'two cards: save one and dismiss the other.',
    path: '/more/bank-alerts',
  ),
  HelpTopic(
    id: 'bank_alert_category',
    keywords: [
      'wrong category', 'wrong section', 'wrong type', 'change category',
      'change the category', 'suggested category', 'change the type',
      'savings instead', 'bank alert category',
    ],
    title: 'Auto-categorise',
    answer: 'CalBudget suggests a section and category from words in the '
        'message, such as mutual fund, insurance or salary. If it is wrong, '
        'change the type or the category on the Review and add screen before '
        'you save. An entry you already saved can be opened and changed the '
        'same way. To make your own choice stick, add a rule in '
        'Auto-categorise (More tab): your rules are used before the '
        'suggestions.',
    path: '/more/category-rules',
  ),
  HelpTopic(
    id: 'bank_alert_access',
    keywords: [
      'read my sms', 'reading my sms', 'read my messages', 'read sms',
      'sms permission', 'notification access', 'do you read my',
      'does it read', 'stop reading', 'turn off bank alert*',
    ],
    title: 'Bank alerts (auto)',
    answer: 'CalBudget does not open your SMS inbox. It only sees bank '
        'notifications that Android shows to it, through Notification '
        'access, and only the ones that look like payments. The alert text '
        'stays on your phone, and only an entry you choose to add is saved '
        'and synced like any other entry. You can switch this off at any '
        'time in your phone settings under Notification access.',
    path: '/more/bank-alerts',
  ),
];

String _norm(String s) {
  final lower = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ');
  return ' ${lower.replaceAll(RegExp(r'\s+'), ' ').trim()} ';
}

bool _has(String q, String w) {
  if (w.endsWith('*')) return q.contains(' ${w.substring(0, w.length - 1)}');
  return q.contains(' $w ');
}

/// True for questions about how to use the app ("how do I...", "where can I
/// find...", "what is..."), as opposed to questions about the user's numbers.
bool looksLikeHowQuestion(String question) {
  final q = _norm(question);
  const starters = [
    'how do i', 'how to', 'how can i', 'how does', 'where do i', 'where can i',
    'where is the', 'where are the', 'where to', 'what is the', 'what does',
    'can i', 'is there', 'does it', 'does the app',
  ];
  return starters.any((s) => q.contains(' $s '));
}

/// The best matching topic, or null if none matches.
HelpTopic? matchHelp(String question) {
  final q = _norm(question);
  if (q.trim().isEmpty) return null;
  HelpTopic? best;
  var bestScore = 0;
  for (final t in kHelpTopics) {
    var score = 0;
    for (final k in t.keywords) {
      if (_has(q, k)) score += k.contains(' ') ? 2 : 1;
    }
    if (score > bestScore) {
      best = t;
      bestScore = score;
    }
  }
  return best;
}
