import 'package:flutter_test/flutter_test.dart';
import 'package:budget_tracker/core/utils/month.dart';
import 'package:budget_tracker/features/ask/ask_answers.dart';
import 'package:budget_tracker/features/ask/ask_help.dart';
import 'package:budget_tracker/features/ask/ask_intents.dart';
import 'package:budget_tracker/features/ask/ask_matcher.dart';
import 'package:budget_tracker/features/ask/ask_suggestions.dart';
import 'package:budget_tracker/features/insights/insights_models.dart';
import 'package:budget_tracker/features/insights/number_guard.dart';

const now = YearMonth(2026, 12);

AskIntent? intent(String q, {List<String> cats = const []}) =>
    matchQuestion(q, now: now, categoryNames: cats)?.intent;

MonthFigures fig(String label,
        {int income = 0, int spend = 0, int saving = 0, int prot = 0, Map<String, int> cats = const {}}) =>
    MonthFigures(
      label: label,
      openingPaise: 0,
      incomePaise: income,
      adjustmentsPaise: 0,
      spendingPaise: spend,
      protectionPaise: prot,
      savingPaise: saving,
      reservesPaise: 0,
      remainingPaise: 0,
      spendByCategory: cats,
    );

void main() {
  group('everyday phrases', () {
    test('total spending', () {
      for (final q in [
        'how much did I spend this month',
        'total expenses',
        'my spending',
        'What did I spend in October?',
        'how much have i spent',
      ]) {
        expect(intent(q), AskIntent.totalSpend, reason: q);
      }
    });
    test('total saved', () {
      for (final q in ['how much did I save', 'my savings', 'total saved', 'how much have I saved this month']) {
        expect(intent(q), AskIntent.totalSaved, reason: q);
      }
    });
    test('account balances', () {
      for (final q in ['balance', 'what is my balance', 'how much cash do I have', 'account balances', 'bank balance']) {
        expect(intent(q), AskIntent.accountBalances, reason: q);
      }
    });
    test('upcoming bills and card dues', () {
      expect(intent('upcoming bills'), AskIntent.cashFlow);
      expect(intent('which bills are upcoming'), AskIntent.cashFlow);
      expect(intent('my credit card dues'), AskIntent.debts);
      expect(intent('card bill'), AskIntent.debts);
    });
    test('existing questions still go where they went', () {
      expect(intent('Why is my Remaining low?'), AskIntent.explainRemaining);
      expect(intent('why is my balance low'), AskIntent.explainRemaining);
      expect(intent('Where did my money go?'), AskIntent.topCategories);
      expect(intent('Compare spending with last month'), AskIntent.compareSpending);
    });
    test('a spend question about one thing is not the total', () {
      expect(intent('how much did I spend on food'), isNot(AskIntent.totalSpend));
    });
    test('the month is read', () {
      expect(matchQuestion('how much did I spend last month', now: now)!.month, now.previous);
    });
  });

  group('partial category matching', () {
    const cats = ['Hotel/Restaurant Food', 'Electricity Bill 1', 'Electricity Bill 2', 'Rent'];
    test('a short word finds a longer name', () {
      expect(matchCategory('how much did I spend on food', cats), 'food');
      expect(intent('how much did I spend on food', cats: cats), AskIntent.categorySpend);
    });
    test('electricity fits both bills', () {
      final r = matchQuestion('electricity spend this month', now: now, categoryNames: cats)!;
      expect(r.intent, AskIntent.categorySpend);
      expect(r.category, 'electricity');
    });
    test('a full name still wins', () {
      expect(matchCategory('spend on electricity bill 2', cats), 'Electricity Bill 2');
    });
    test('ordinary words do not match a category', () {
      expect(matchCategory('how much did I spend this month', cats), isNull);
      expect(matchCategory('banana purple monkey', cats), isNull);
    });
    test('findCategories returns every fit', () {
      expect(findCategories('electricity', cats), ['Electricity Bill 1', 'Electricity Bill 2']);
      expect(findCategories('food', cats), ['Hotel/Restaurant Food']);
      expect(findCategories('rent', cats), ['Rent']);
      expect(findCategories('zzz', cats), isEmpty);
    });
    test('the answer adds the matching categories', () {
      final cur = fig('Dec 2026', income: 100000, spend: 30000, cats: {'Electricity Bill 1': 12000, 'Electricity Bill 2': 8000, 'Rent': 10000});
      final r = AskAnswers.categorySpend(cur, 'electricity');
      expect(r.lines.first.text, contains('200'));
      expect(r.lines.map((l) => l.text).join(' '), contains('Electricity Bill 1'));
      for (final l in r.lines) {
        expect(
            NumberGuard.isSafe(l.text,
                allowedPaise: l.paise.toSet(),
                allowedPercents: l.percents.toSet(),
                allowedRatesBps: l.ratesBps.toSet()),
            isTrue,
            reason: l.text);
      }
    });
  });

  group('new answers', () {
    bool safe(InsightReport r) => r.lines.every((l) => NumberGuard.isSafe(l.text,
        allowedPaise: l.paise.toSet(), allowedPercents: l.percents.toSet(), allowedRatesBps: l.ratesBps.toSet()));

    test('total spend', () {
      final r = AskAnswers.totalSpend(fig('Dec 2026', income: 100000, spend: 40000),
          previous: fig('Nov 2026', income: 100000, spend: 30000));
      expect(r.lines.first.text, contains('spent'));
      expect(safe(r), isTrue);
      expect(AskAnswers.totalSpend(fig('Dec 2026')).lines.single.text, contains('no entries'));
    });
    test('total saved', () {
      final r = AskAnswers.totalSaved(fig('Dec 2026', income: 1, saving: 5000, prot: 2000));
      expect(r.lines.length, 2);
      expect(safe(r), isTrue);
      expect(AskAnswers.totalSaved(fig('Dec 2026', income: 1)).lines.single.text, contains('not put anything'));
    });
    test('account balances', () {
      final r = AskAnswers.accountBalances(const [AccountBalance('HDFC', 150000), AccountBalance('Cash', 20000)]);
      expect(r.lines.first.text, contains('across your accounts'));
      expect(r.lines.length, 3);
      expect(safe(r), isTrue);
      expect(AskAnswers.accountBalances(const []).lines.single.text, contains('not added any accounts'));
      expect(safe(AskAnswers.accountBalances(const [AccountBalance('Card', -5000)])), isTrue);
    });
  });

  group('suggestion chips', () {
    test('nothing typed: the whole pool in order', () {
      expect(rankSuggestions('').length, kAskPool.length);
      expect(rankSuggestions('').first, kAskPool.first.text);
    });
    test('"bill" brings bills and debts first', () {
      final top = rankSuggestions('bill').take(3).join('|').toLowerCase();
      expect(top, contains('bills'));
      expect(top, contains('debts'));
    });
    test('"sav" finds saving', () => expect(rankSuggestions('sav').first, 'How much did I save?'));
    test('"balan" finds balances', () => expect(rankSuggestions('balan').first, 'What are my account balances?'));
    test('nothing fits: still some chips', () => expect(rankSuggestions('zzzz'), isNotEmpty));
    test('the closest questions are two or three', () {
      for (final q in ['bill', 'my money', 'zzzz', 'electricity thing', 'savings please']) {
        final c = closestQuestions(q);
        expect(c.length, inInclusiveRange(2, 3), reason: q);
        expect(c.toSet().length, c.length, reason: q);
      }
    });
    test('every chip leads to an answer, not a dead end', () {
      for (final s in kAskPool) {
        final ok = matchQuestion(s.text, now: now) != null || matchHelp(s.text) != null;
        expect(ok, isTrue, reason: s.text);
      }
    });
  });
}
