import 'package:budget_tracker/core/utils/month.dart';
import 'package:budget_tracker/features/ask/ask_intents.dart';
import 'package:budget_tracker/features/ask/ask_matcher.dart';
import 'package:budget_tracker/features/ask/ask_queries.dart';
import 'package:budget_tracker/features/insights/insights_models.dart';
import 'package:budget_tracker/features/insights/number_guard.dart';
import 'package:budget_tracker/features/recurring/presentation/subscription_summary.dart';
import 'package:flutter_test/flutter_test.dart';

bool safe(InsightReport r) => r.lines.every((l) => NumberGuard.isSafe(
      l.text,
      allowedPaise: l.paise.toSet(),
      allowedPercents: l.percents.toSet(),
      allowedRatesBps: l.ratesBps.toSet(),
    ));

QueryEntry e(String cat, int paise, DateTime d, {String? account}) =>
    QueryEntry(category: cat, amountPaise: paise, date: d, account: account);

void main() {
  recurringAndTypoTests();
  final entries = [
    e('Rent', 1500000, DateTime(2026, 12, 1), account: 'HDFC'),
    e('Food', 250000, DateTime(2026, 12, 5), account: 'Cash'),
    e('Food', 2500, DateTime(2026, 12, 8), account: 'Cash'),
    e('Travel', 120000, DateTime(2026, 12, 9), account: 'HDFC'),
    e('Food', 40000, DateTime(2026, 11, 28)),
  ];

  group('extremeExpenses', () {
    test('largest lists the top three, each number recorded', () {
      final r = AskQueries.extremeExpenses(entries, 'Dec 2026');
      expect(r.lines.length, 3);
      expect(r.lines[0].paise, [1500000]);
      expect(r.lines[0].text, contains('Rent'));
      expect(r.lines[1].paise, [250000]);
      expect(safe(r), isTrue);
    });

    test('smallest', () {
      final r = AskQueries.extremeExpenses(entries, 'Dec 2026', smallest: true);
      expect(r.lines[0].paise, [2500]);
      expect(r.lines[0].text, contains('smallest'));
    });

    test('category and account filters', () {
      final food = AskQueries.extremeExpenses(entries, 'Dec 2026', category: 'food');
      expect(food.lines[0].paise, [250000]);
      final hdfc = AskQueries.extremeExpenses(entries, 'Dec 2026', account: 'hdfc');
      expect(hdfc.lines.length, 2);
      expect(hdfc.lines[0].paise, [1500000]);
    });

    test('nothing matches', () {
      final r = AskQueries.extremeExpenses(entries, 'Dec 2026', category: 'Pets');
      expect(r.lines.single.text, contains('no matching'));
      expect(r.lines.single.paise, isEmpty);
    });
  });

  group('periodSpend', () {
    final today = DateTime(2026, 12, 10, 15, 30);

    test('adds only the entries inside the window', () {
      final r = AskQueries.periodSpend(entries, days: 7, today: today);
      // 4 Dec to 10 Dec: Food 250000 + Food 2500 + Travel 120000.
      expect(r.lines[0].paise, [372500]);
      expect(r.lines[0].text, contains('3 entries'));
      expect(safe(r), isTrue);
    });

    test('a longer window includes older entries', () {
      final r = AskQueries.periodSpend(entries, days: 30, today: today);
      expect(r.lines[0].paise, [1500000 + 250000 + 2500 + 120000 + 40000]);
    });

    test('category and account', () {
      final r = AskQueries.periodSpend(entries,
          days: 30, today: today, category: 'Food', account: 'Cash');
      expect(r.lines[0].paise, [252500]);
    });

    test('empty period', () {
      final r = AskQueries.periodSpend(entries, days: 1, today: today);
      expect(r.lines.single.text, contains('no spending'));
    });

    test('excludes zero or negative amounts', () {
      final r = AskQueries.periodSpend([e('X', 0, today), e('X', -500, today)],
          days: 3, today: today);
      expect(r.lines.single.text, contains('no spending'));
    });
  });

  group('incomeTotal', () {
    MonthFigures figs(int income, {bool partial = false}) => MonthFigures(
          label: 'Dec 2026',
          openingPaise: 0,
          incomePaise: income,
          adjustmentsPaise: 0,
          spendingPaise: 100,
          protectionPaise: 0,
          savingPaise: 0,
          reservesPaise: 0,
          remainingPaise: 0,
          isPartial: partial,
        );

    test('reports income', () {
      final r = AskQueries.incomeTotal(figs(5000000, partial: true));
      expect(r.lines.single.paise, [5000000]);
      expect(r.lines.single.text, contains('so far'));
      expect(safe(r), isTrue);
    });

    test('no income', () {
      expect(AskQueries.incomeTotal(figs(0)).lines.single.text, contains('No income'));
    });
  });

  group('matcher', () {
    const now = YearMonth(2026, 12);
    AskRequest? ask(String q,
            {List<String> cats = const [], List<String> accounts = const []}) =>
        matchQuestion(q, now: now, categoryNames: cats, accountNames: accounts);

    test('largest and smallest expense', () {
      final a = ask('what was my biggest expense last month')!;
      expect(a.intent, AskIntent.largestExpense);
      expect(a.month, const YearMonth(2026, 11));
      expect(ask('smallest transaction in october')!.intent, AskIntent.smallestExpense);
      expect(ask('my most expensive purchase')!.intent, AskIntent.largestExpense);
    });

    test('a category question is not an entry question', () {
      expect(ask('what is my highest spending category')!.intent, AskIntent.topCategories);
    });

    test('period spending', () {
      final a = ask('how much did I spend in the last 30 days')!;
      expect(a.intent, AskIntent.periodSpend);
      expect(a.days, 30);
      final b = ask('how much did I spend on food in the past week', cats: ['Food'])!;
      expect(b.days, 7);
      expect(b.category, 'Food');
      expect(ask('what did I spend today')!.days, 1);
      expect(matchDays('last 400 days'), isNull);
      expect(matchDays('this week'), isNull);
    });

    test('account filter', () {
      final a = ask('largest expense from hdfc last month', accounts: ['HDFC', 'Cash'])!;
      expect(a.account, 'HDFC');
    });

    test('income questions', () {
      expect(ask('how much income did I get this month')!.intent, AskIntent.incomeTotal);
      expect(ask('what is my total salary for november')!.month, const YearMonth(2026, 11));
      expect(ask('why is my income low')?.intent, isNot(AskIntent.incomeTotal));
    });

    test('follow-ups', () {
      const last = AskRequest(AskIntent.periodSpend, days: 7, category: 'Food');
      final a = matchFollowUp('and the last 30 days?',
          last: last, now: now, categoryNames: const ['Food']);
      expect(a!.intent, AskIntent.periodSpend);
      expect(a.days, 30);
      expect(a.category, 'Food');

      const big = AskRequest(AskIntent.largestExpense, month: null);
      final b = matchFollowUp('and in october?', last: big, now: now);
      expect(b!.intent, AskIntent.largestExpense);
      expect(b.month, const YearMonth(2026, 10));
    });
  });

  group('parseInterpretation', () {
    const now = YearMonth(2026, 12);
    test('period_spend needs valid whole days', () {
      expect(parseInterpretation({'intent': 'period_spend', 'days': 30}, now).days, 30);
      for (final d in [0, 367, 1.5, '30', null]) {
        expect(parseInterpretation({'intent': 'period_spend', 'days': d}, now).isKnown,
            isFalse);
      }
    });

    test('entry intents keep a cleaned category and account', () {
      final r = parseInterpretation({
        'intent': 'largest_expense',
        'category': ' Food\n',
        'account': 'HDFC',
        'month': 'previous',
      }, now);
      expect(r.intent, AskIntent.largestExpense);
      expect(r.category, 'Food');
      expect(r.account, 'HDFC');
      expect(r.month, const YearMonth(2026, 11));
    });

    test('income_total is accepted without extras', () {
      final r = parseInterpretation({'intent': 'income_total', 'category': 'x'}, now);
      expect(r.intent, AskIntent.incomeTotal);
      expect(r.category, isNull);
    });
  });
}

void recurringAndTypoTests() {
  group('recurring overview', () {
    final today = DateTime(2026, 12, 10);
    SubInput sub(String t, int paise, DateTime? next, int occ) => SubInput(
          title: t,
          category: 'Other',
          amountPaise: paise,
          next: next,
          occurrencesNext12Months: occ,
        );

    test('summarises the count, monthly cost and the next three charges', () {
      final r = AskQueries.recurringOverview([
        sub('Rent', 1500000, DateTime(2026, 12, 15, 12), 12),
        sub('Netflix', 64900, DateTime(2026, 12, 12, 12), 12),
        sub('Gym', 100000, DateTime(2027, 1, 1, 12), 12),
        sub('Water', 20000, DateTime(2027, 1, 5, 12), 12),
      ], today);
      expect(r.lines.length, 4);
      expect(r.lines[0].paise, [1500000 + 64900 + 100000 + 20000, (1500000 + 64900 + 100000 + 20000) * 12]);
      expect(r.lines[0].text, contains('4 recurring payments'));
      expect(r.lines[1].text, contains('Rent')); // order given by the caller
      expect(safe(r), isTrue);
    });

    test('nothing set up', () {
      expect(AskQueries.recurringOverview(const [], today).lines.single.text,
          contains('no recurring'));
    });
  });

  group('matcher: recurring and typos', () {
    const now = YearMonth(2026, 12);
    AskRequest? ask(String q) => matchQuestion(q, now: now);

    test('recurring questions', () {
      expect(ask('what are my recurring payments')!.intent, AskIntent.recurringOverview);
      expect(ask('list my subscriptions')!.intent, AskIntent.recurringOverview);
      expect(ask('show my autopay items')!.intent, AskIntent.recurringOverview);
    });

    test('one-letter typos in known words are understood', () {
      expect(ask('what was my biggst expense last month')!.intent, AskIntent.largestExpense);
      expect(ask('how much income did i recieve this month')?.intent, AskIntent.incomeTotal);
      expect(ask('give me a sumary of october')!.intent, AskIntent.monthSummary);
      expect(ask('show my recuring payments')!.intent, AskIntent.recurringOverview);
      expect(matchMonth('spending in octobr', now), const YearMonth(2026, 10));
    });

    test('correct words and unrelated words are left alone', () {
      expect(ask('tell me a joke'), isNull);
      expect(ask('what is the weather today'), isNull);
    });
  });
}
