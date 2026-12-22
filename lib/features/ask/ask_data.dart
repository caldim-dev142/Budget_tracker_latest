// "Ask CalBudget": the controller that ties the pieces together.
//
//   question -> local matcher -> (optional AI understanding) -> app calculates
//   -> every sentence checked by NumberGuard -> (optional friendlier wording,
//   checked again, otherwise the original sentences are kept).
//
// The AI never sees a rupee figure and never calculates anything. With both AI
// switches off (the default) nothing leaves the phone.

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_store.dart';
import '../../core/utils/month.dart';
import '../../data/local/database.dart';
import '../auth/providers/auth_providers.dart';
import '../insights/insights_data.dart';
import '../insights/insights_engine.dart';
import '../insights/insights_models.dart';
import '../insights/number_guard.dart';
import 'ask_answers.dart';
import 'ask_help.dart';
import 'ask_intents.dart';
import 'ask_matcher.dart';
import '../recurring/presentation/recurring_inputs.dart';
import '../recurring/providers/recurring_providers.dart';
import 'ask_queries.dart';
import 'ask_scope.dart';
import 'ask_suggestions.dart';

// ---------------------------------------------------------------------------
// Consent. Both switches are off until the user turns them on.
// ---------------------------------------------------------------------------

class AskConsent {
  const AskConsent({
    this.understanding = false,
    this.wording = false,
    this.loaded = false,
  });

  /// "AI understanding": sends only the typed question text.
  final bool understanding;

  /// "Friendlier wording": sends the already-calculated sentences (with the
  /// figures in them) to be reworded.
  final bool wording;

  final bool loaded;

  AskConsent copyWith({bool? understanding, bool? wording, bool? loaded}) =>
      AskConsent(
        understanding: understanding ?? this.understanding,
        wording: wording ?? this.wording,
        loaded: loaded ?? this.loaded,
      );
}

const _kUnderstanding = 'ask_ai_understanding';
const _kWording = 'ask_ai_wording';

class AskConsentNotifier extends StateNotifier<AskConsent> {
  AskConsentNotifier() : super(const AskConsent()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final u = await SecureStore.read(_kUnderstanding);
      final w = await SecureStore.read(_kWording);
      state = AskConsent(
        understanding: u == 'true',
        wording: w == 'true',
        loaded: true,
      );
    } catch (_) {
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> setUnderstanding(bool on) async {
    state = state.copyWith(understanding: on);
    // Turning the base switch off also turns the wording switch off.
    if (!on) state = state.copyWith(wording: false);
    try {
      await SecureStore.write(_kUnderstanding, on ? 'true' : 'false');
      if (!on) await SecureStore.write(_kWording, 'false');
    } catch (_) {}
  }

  Future<void> setWording(bool on) async {
    state = state.copyWith(wording: on);
    try {
      await SecureStore.write(_kWording, on ? 'true' : 'false');
    } catch (_) {}
  }
}

final askConsentProvider =
    StateNotifierProvider<AskConsentNotifier, AskConsent>(
        (_) => AskConsentNotifier());

// ---------------------------------------------------------------------------
// Server client
// ---------------------------------------------------------------------------

enum AiFailure { disabled, limit, unavailable }

class AiException implements Exception {
  const AiException(this.kind);
  final AiFailure kind;
}

class AskClient {
  AskClient(this._ref);
  final Ref _ref;

  Dio get _dio => _ref.read(authenticatedDioProvider);

  Options get _options {
    final token = _ref.read(authStateProvider).valueOrNull?.token;
    return Options(
      headers: {if (token != null) 'Authorization': 'Bearer $token'},
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    );
  }

  bool get canTry {
    final auth = _ref.read(authStateProvider).valueOrNull;
    return auth != null &&
        auth.authMode == AuthMode.authenticated &&
        auth.token != null &&
        _ref.read(serverUrlProvider).isNotEmpty;
  }

  Map? _body(Response res) {
    final d = res.data;
    if (d is Map && d['data'] is Map) return d['data'] as Map;
    return d is Map ? d : null;
  }

  AiException _fail(Object e) {
    if (e is DioException) {
      final code = e.response?.statusCode;
      if (code == 503) return const AiException(AiFailure.disabled);
      if (code == 429) return const AiException(AiFailure.limit);
    }
    return const AiException(AiFailure.unavailable);
  }

  Future<bool> isEnabled() async {
    if (!canTry) return false;
    try {
      final res = await _dio.get('${_ref.read(serverUrlProvider)}/ai/status',
          options: _options);
      return _body(res)?['enabled'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Sends only the typed question. Returns the raw JSON map.
  Future<Object?> interpret(String question, {AskRequest? last}) async {
    try {
      final res = await _dio.post('${_ref.read(serverUrlProvider)}/ai/interpret',
          data: {
            'question': question,
            if (last != null && last.isKnown) 'previous': previousContext(last),
          },
          options: _options);
      return _body(res);
    } catch (e) {
      throw _fail(e);
    }
  }

  /// Sends only the typed question. The server answers CalBudget questions
  /// only; anything else comes back with refused = true.
  Future<({String text, bool refused})?> answer(String question) async {
    try {
      final res = await _dio.post('${_ref.read(serverUrlProvider)}/ai/answer',
          data: {'question': question}, options: _options);
      final b = _body(res);
      final t = b?['text'];
      if (t is! String) return null;
      return (text: t, refused: b?['refused'] != false);
    } catch (e) {
      throw _fail(e);
    }
  }

  /// Sends already-calculated sentences. Returns the reworded text or null.
  Future<String?> rephrase(List<String> facts) async {
    try {
      final res = await _dio.post('${_ref.read(serverUrlProvider)}/ai/rephrase',
          data: {'facts': facts}, options: _options);
      final t = _body(res)?['text'];
      return t is String ? t : null;
    } catch (e) {
      throw _fail(e);
    }
  }
}

final askClientProvider = Provider<AskClient>((ref) => AskClient(ref));

// ---------------------------------------------------------------------------
// Conversation
// ---------------------------------------------------------------------------

class AskMessage {
  const AskMessage.user(this.text)
      : isUser = true,
        report = null,
        reworded = null,
        note = null,
        openPath = null,
        openLabel = null,
        suggestions = const [];

  const AskMessage.answer({
    required this.text,
    this.report,
    this.reworded,
    this.note,
    this.openPath,
    this.openLabel,
    this.suggestions = const [],
  }) : isUser = false;

  final bool isUser;

  /// The question, or the plain answer text.
  final String text;

  /// Verified sentences (shown under "See the numbers" when [reworded] is set).
  final InsightReport? report;

  /// Friendlier wording, only when it passed the number check.
  final String? reworded;

  /// Small grey line, e.g. "AI limit reached today; used the built-in matcher."
  final String? note;

  /// A screen the answer talks about, with the button label ("Open ...").
  final String? openPath;
  final String? openLabel;

  /// Tappable questions shown under the answer when the question was too vague.
  final List<String> suggestions;
}

class AskState {
  const AskState({this.messages = const [], this.busy = false});
  final List<AskMessage> messages;
  final bool busy;
}

const String kCantAnswer =
    'I cannot answer that yet. Try one of the suggestions below, ask about a '
    'month, a category, your debts, goals or cash flow, or ask where to find '
    'something in the app.';

class AskController extends StateNotifier<AskState> {
  AskController(this._ref) : super(const AskState());
  final Ref _ref;

  /// The last question that was answered from the user's own data, so that a
  /// short follow-up ("and last month?") can build on it.
  AskRequest? _last;

  void clear() {
    _last = null;
    state = const AskState();
  }

  void _add(AskMessage m) =>
      state = AskState(messages: [...state.messages, m], busy: state.busy);

  Future<void> ask(String raw) async {
    final question = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (question.isEmpty || state.busy) return;
    if (question.length > 300) {
      _add(AskMessage.user(question.substring(0, 300)));
      _add(const AskMessage.answer(
          text: 'Please keep the question under 300 characters.'));
      return;
    }
    state = AskState(
        messages: [...state.messages, AskMessage.user(question)], busy: true);
    try {
      final answer = await _answer(question);
      if (!mounted) return;
      state = AskState(messages: [...state.messages, answer], busy: false);
    } catch (_) {
      if (!mounted) return;
      state = AskState(messages: [
        ...state.messages,
        const AskMessage.answer(
            text: 'Something went wrong while reading your numbers. Nothing '
                'was changed. Please try again.'),
      ], busy: false);
    }
  }

  Future<AskMessage> _answer(String question) async {
    final now = YearMonth.now();
    final consent = _ref.read(askConsentProvider);
    final client = _ref.read(askClientProvider);

    List<String> categories;
    try {
      final inputs = await _ref.read(insightsInputsProvider(now).future);
      categories = {
        ...inputs.current.spendByCategory.keys,
        for (final h in inputs.history) ...h.spendByCategory.keys,
      }.toList();
    } catch (_) {
      categories = const [];
    }

    List<String> accounts;
    try {
      accounts = await _accountNames();
    } catch (_) {
      accounts = const [];
    }

    // Attempts to break the rules or reach other people's data stop here and
    // never go anywhere else.
    if (isUnsafeRequest(question)) {
      return const AskMessage.answer(text: kSecurityRefusal);
    }

    // "How do I..." / "Where is..." questions about the app itself.
    if (looksLikeHowQuestion(question)) {
      final h = matchHelp(question);
      if (h != null) return _help(h);
    }

    String? note;
    var req = matchQuestion(question,
        now: now, categoryNames: categories, accountNames: accounts);

    if (req == null) {
      final h = matchHelp(question);
      if (h != null) return _help(h);
    }

    // "And last month?", "What about food?"
    if (req == null && _last != null) {
      req = matchFollowUp(question,
          last: _last!,
          now: now,
          categoryNames: categories,
          accountNames: accounts);
    }

    // Nothing here is about CalBudget: refuse, and do not send it to the AI.
    if (req == null && !isInScope(question)) {
      return const AskMessage.answer(text: kRefusal);
    }

    if (req == null && consent.understanding && client.canTry) {
      try {
        if (await client.isEnabled()) {
          req = parseInterpretation(
              await client.interpret(question, last: _last), now);
          if (!req.isKnown) {
            // Not a question about the user's numbers: answer it in words.
            return await _generalAnswer(question, client);
          }
        } else {
          note = 'AI help is not available right now, so only the built-in '
              'answers were used. Your own numbers and help topics still work.';
        }
      } on AiException catch (e) {
        note = e.kind == AiFailure.limit
            ? 'AI help has reached its limit for today, so only the built-in '
                'question matcher was used.'
            : 'AI help is not available right now, so only the built-in '
                'answers were used. Your own numbers and help topics still work.';
      }
    }

    if (req == null || !req.isKnown) {
      return AskMessage.answer(
        text: kCantAnswer,
        suggestions: closestQuestions(question),
        note: note ??
            (consent.understanding
                ? null
                : 'Turn on "AI understanding" (the sliders icon) to ask '
                    'general questions.'),
      );
    }

    final month = req.month ?? now;
    if (month.isAfter(now)) {
      return AskMessage.answer(
          text: '${month.toDisplayString()} has not happened yet, so there is '
              'nothing to report.');
    }

    _last = req;
    final report = await _compute(req, month);
    final safe = InsightReport(
      title: report.title,
      lines: report.lines.where(_verified).toList(),
    );
    if (safe.lines.isEmpty) {
      return const AskMessage.answer(
          text: 'I could not check those numbers properly, so I will not '
              'show them. Nothing was changed.');
    }

    String? reworded;
    if (consent.wording && consent.understanding && client.canTry) {
      reworded = await _reword(safe, client);
    }
    return AskMessage.answer(
      text: safe.lines.map((l) => l.text).join(' '),
      report: safe,
      reworded: reworded,
      note: note,
    );
  }

  /// A general answer from the AI. It never had the user's data, and a reply
  /// containing any amount or percentage is withheld.
  Future<AskMessage> _generalAnswer(String question, AskClient client) async {
    final r = await client.answer(question);
    if (r == null) {
      return AskMessage.answer(text: kCantAnswer, suggestions: closestQuestions(question));
    }
    if (r.refused) return const AskMessage.answer(text: kRefusal);
    final text = r.text.trim();
    if (text.isEmpty) {
      return AskMessage.answer(text: kCantAnswer, suggestions: closestQuestions(question));
    }
    if (!_hasNoFigures(text)) {
      return const AskMessage.answer(
        text: 'The AI reply was withheld because it contained figures that '
            'CalBudget cannot verify. Try asking about your own numbers '
            'instead, for example "how much did I spend on food last month".',
      );
    }
    return AskMessage.answer(
      text: text,
      note: 'General guidance from AI, not from your own entries. It is not '
          'financial advice.',
    );
  }

  AskMessage _help(HelpTopic h) => AskMessage.answer(
        text: h.answer,
        openPath: h.path,
        openLabel: h.path == null ? null : 'Open ${h.title}',
      );

  bool _hasNoFigures(String t) =>
      !t.contains('₹') &&
      !t.contains('%') &&
      !RegExp(r'\b(rs\.?|inr)\s*[0-9]', caseSensitive: false).hasMatch(t) &&
      NumberGuard.moneyIn(t).isEmpty &&
      NumberGuard.percentsIn(t).isEmpty &&
      NumberGuard.ratesIn(t).isEmpty;

  bool _verified(InsightLine l) => NumberGuard.isSafe(
        l.text,
        allowedPaise: l.paise.toSet(),
        allowedPercents: l.percents.toSet(),
        allowedRatesBps: l.ratesBps.toSet(),
      );

  /// Returns the reworded text only if every figure in it is one the app
  /// calculated. Any problem at all returns null and the original is kept.
  Future<String?> _reword(InsightReport report, AskClient client) async {
    try {
      if (!await client.isEnabled()) return null;
      final text = await client.rephrase(report.lines.map((l) => l.text).toList());
      if (text == null) return null;
      final t = text.trim();
      if (t.isEmpty || t.length > 1200) return null;
      final ok = NumberGuard.isSafe(
        t,
        allowedPaise: report.allowedPaise,
        allowedPercents: report.allowedPercents,
        allowedRatesBps: report.allowedRatesBps,
      );
      return ok ? t : null;
    } catch (_) {
      return null;
    }
  }

  String get _household =>
      _ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';

  /// Names of the signed-in user's accounts (read from the phone).
  Future<List<String>> _accountNames() async {
    final db = _ref.read(appDatabaseProvider);
    final hh = _household;
    final rows = await (db.select(db.accountsTable)
          ..where((a) => a.householdId.equals(hh)))
        .get();
    return [for (final a in rows) a.name];
  }

  /// Spending entries of the given months, from the phone's own database.
  /// Split parts are left out (the main entry carries the amount) and notes
  /// are never read.
  Future<List<QueryEntry>> _queryEntries(Iterable<YearMonth> months) async {
    final db = _ref.read(appDatabaseProvider);
    final hh = _household;
    final cats = await (db.select(db.categoriesTable)
          ..where((c) => c.householdId.equals(hh)))
        .get();
    final catNames = {for (final c in cats) c.id: c.name};
    final accs = await (db.select(db.accountsTable)
          ..where((a) => a.householdId.equals(hh)))
        .get();
    final accNames = {for (final a in accs) a.id: a.name};
    final out = <QueryEntry>[];
    for (final m in months) {
      final rows = await db.entryDao.getMonth(m.toString(), householdId: hh);
      for (final e in rows) {
        if (e.kind != 'spending' || e.parentId != null) continue;
        out.add(QueryEntry(
          category: catNames[e.categoryId] ?? 'Other',
          amountPaise: e.amountPaise,
          date: e.entryDate,
          account: e.accountId == null ? null : accNames[e.accountId],
        ));
      }
    }
    return out;
  }

  /// The active accounts and what each holds now. Read-only.
  Future<List<AccountBalance>> _accountBalances() async {
    final hh = _ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';
    final db = _ref.read(appDatabaseProvider);
    final rows = await (db.select(db.accountsTable)
          ..where((a) => a.householdId.equals(hh) & a.isActive.equals(true)))
        .get();
    return [for (final a in rows) AccountBalance(a.name, a.currentBalancePaise)];
  }

  Future<InsightReport> _compute(AskRequest req, YearMonth month) async {
    switch (req.intent) {
      case AskIntent.cashFlow:
        return _ref.read(cashFlowInsightProvider.future);
      case AskIntent.debts:
        return _ref.read(debtInsightProvider.future);
      case AskIntent.goals:
        return _ref.read(goalInsightProvider.future);
      case AskIntent.accountBalances:
        return AskAnswers.accountBalances(await _accountBalances());
      case AskIntent.recurringOverview:
        final rules = await _ref.read(recurringRulesProvider.future);
        final names = await _ref.read(recurringCategoryNamesProvider.future);
        return AskQueries.recurringOverview(
          subInputsFromRules(rules, names, DateTime.now()),
          DateTime.now(),
        );
      case AskIntent.largestExpense:
      case AskIntent.smallestExpense:
        return AskQueries.extremeExpenses(
          await _queryEntries([month]),
          month.toDisplayString(),
          smallest: req.intent == AskIntent.smallestExpense,
          category: req.category,
          account: req.account,
        );
      case AskIntent.periodSpend:
        final today = DateTime.now();
        final days = req.days ?? 7;
        final start = DateTime(today.year, today.month, today.day)
            .subtract(Duration(days: days - 1));
        final months = <YearMonth>[];
        for (var m = YearMonth.fromDate(start);
            m.isSameOrBefore(YearMonth.fromDate(today));
            m = m.next) {
          months.add(m);
        }
        return AskQueries.periodSpend(
          await _queryEntries(months),
          days: days,
          today: today,
          category: req.category,
          account: req.account,
        );
      default:
        break;
    }
    final inputs = await _ref.read(insightsInputsProvider(month).future);
    switch (req.intent) {
      case AskIntent.explainRemaining:
        return InsightsEngine.explainRemaining(inputs.current,
            previous: inputs.previous);
      case AskIntent.monthSummary:
        return InsightsEngine.monthlySummary(inputs.current,
            previous: inputs.previous);
      case AskIntent.categorySpend:
        return AskAnswers.categorySpend(inputs.current, req.category ?? '',
            previous: inputs.previous);
      case AskIntent.topCategories:
        return AskAnswers.topCategories(inputs.current);
      case AskIntent.compareSpending:
        return AskAnswers.compareSpending(inputs.current, inputs.previous);
      case AskIntent.unusualSpending:
        return InsightsEngine.unusualSpending(inputs.current, inputs.history);
      case AskIntent.duplicates:
        return InsightsEngine.duplicateCharges(inputs.entries);
      case AskIntent.incomeTotal:
        return AskQueries.incomeTotal(inputs.current);
      case AskIntent.totalSpend:
        return AskAnswers.totalSpend(inputs.current, previous: inputs.previous);
      case AskIntent.totalSaved:
        return AskAnswers.totalSaved(inputs.current, previous: inputs.previous);
      default:
        return const InsightReport(title: '', lines: []);
    }
  }
}

final askControllerProvider =
    StateNotifierProvider.autoDispose<AskController, AskState>(
        (ref) => AskController(ref));
