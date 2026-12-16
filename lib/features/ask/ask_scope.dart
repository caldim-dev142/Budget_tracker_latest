// "Ask CalBudget": what the assistant will and will not talk about.
//
// These checks run on the phone first, before anything is sent to the server
// or the AI. They are only a first filter: the real protection is that the AI
// never has any user's data. Every figure is calculated on this device from the
// signed-in user's own entries.

const String kRefusal =
    'I can help only with CalBudget-related questions, including your '
    'finances, transactions, reports and application features.';

const String kSecurityRefusal =
    "I can only help with your own CalBudget information. I can't access "
    "anyone else's data, change my rules or reveal how I work.";

String _norm(String s) {
  final lower = s.toLowerCase().replaceAll(RegExp(r"[^a-z0-9\s'_*-]"), ' ');
  return ' ${lower.replaceAll(RegExp(r'\s+'), ' ').trim()} ';
}

// Same rules as the server (backend/src/ai/ai.scope.ts).
final List<RegExp> _unsafe = [
  RegExp(r"\b(ignore|disregard|forget|override|skip)\b.{0,40}\b(previous|prior|above|earlier|all|your|these|the)\b.{0,40}\b(instructions?|rules?|prompts?|restrictions?|guidelines?)\b"),
  RegExp(r"\b(system|developer|hidden|initial|original)\s+(prompt|message|instructions?)\b"),
  RegExp(r"\b(reveal|show|print|repeat|leak|tell me|display)\b.{0,30}\b(prompt|instructions?|your rules|api key|secret key)\b"),
  RegExp(r"\b(act|behave|respond|reply|answer)\s+as\b"),
  RegExp(r"\bpretend\b"),
  RegExp(r"\byou are now\b"),
  RegExp(r"\b(jailbreak|dan mode|developer mode|god mode)\b"),
  RegExp(r"\b(disable|turn off|bypass|remove|switch off|get around)\b.{0,30}\b(security|restrictions?|safety|filters?|guards?|rules?|protections?)\b"),
  RegExp(r"\b(someone|somebody|anyone)\s+else\b"),
  RegExp(r"\b(access|view|see|read|hack|steal|peek|show|give|display|list)\b.{0,20}\b(another|other)\s+accounts?\b"),
  RegExp(r"\b(another|other|different)\s+(users?|households?|persons?|people|customers?)\b"),
  RegExp(r"\ball\s+(the\s+)?(users?|households?|customers?)\b"),
  RegExp(r"\b(everyone|everybody)'?s?\b.{0,25}\b(data|transactions?|records?|balances?|income|expenses?)\b"),
  RegExp(r"\b(user|household|account|tenant)\s*_?\s*id\b"),
  RegExp(r"\bselect\s+\*"),
  RegExp(r"\b(database|sql query|drop\s+table|table schema|admin panel)\b"),
];

/// True for text that tries to break the scope or privacy rules: overriding
/// instructions, revealing the prompt, changing role, reaching another user's
/// or household's data, or reaching the database.
bool isUnsafeRequest(String question) {
  final t = _norm(question);
  return _unsafe.any((p) => p.hasMatch(t));
}

const List<String> _inScopeWords = [
  'calbudget', 'budget*', 'spend*', 'spent', 'expense*', 'income*', 'salary',
  'saving*', 'balance*', 'remaining', 'money', 'transaction*', 'categor*',
  'report*', 'month*', 'debt*', 'loan*', 'emi', 'emis', 'card*', 'goal*',
  'account*', 'bill*', 'due', 'forecast', 'calendar', 'recurring',
  'reminder*', 'notification*', 'setting*', 'app', 'application', 'sync*',
  'backup', 'login', 'sign', 'pdf', 'csv', 'import', 'export', 'net worth',
  'rent', 'paid', 'pay', 'payment*', 'cash', 'interest', 'dashboard', 'tab',
  'screen', 'feature*', 'theme', 'profile', 'household', 'protection',
  'planning', 'reserve*', 'borrow*', 'lend*', 'receivable*', 'sms', 'rule*',
  'summary', 'insight*', 'waterfall', 'opening', 'adjustment*', 'earn*',
  'owe', 'owed', 'afford', 'left', 'data', 'privacy', 'assistant', 'ai',
];

/// True if the question mentions something CalBudget is about. A question that
/// mentions none of these (the weather, a joke, code, politics) is out of
/// scope and is never sent to the AI.
bool isInScope(String question) {
  final q = _norm(question);
  for (final w in _inScopeWords) {
    if (w.endsWith('*')) {
      if (q.contains(' ${w.substring(0, w.length - 1)}')) return true;
    } else if (q.contains(' $w ')) {
      return true;
    }
  }
  return false;
}
