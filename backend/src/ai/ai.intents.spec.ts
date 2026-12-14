import { extractJson, sanitizeInterpretation, UNKNOWN } from './ai.intents';

describe('sanitizeInterpretation', () => {
  it('accepts an allowed intent with a month', () => {
    expect(sanitizeInterpretation({ intent: 'month_summary', month: 'previous', category: null })).toEqual({
      intent: 'month_summary',
      month: 'previous',
      category: null,
    });
    expect(sanitizeInterpretation({ intent: 'explain_remaining', month: '2026-10' })).toEqual({
      intent: 'explain_remaining',
      month: '2026-10',
      category: null,
    });
  });

  it('turns anything not on the allowed list into unknown', () => {
    for (const intent of ['transfer_money', 'delete_all', 'EXPLAIN_REMAINING', '', 5, null, undefined, {}]) {
      expect(sanitizeInterpretation({ intent })).toEqual(UNKNOWN);
    }
  });

  it('turns non-objects into unknown', () => {
    for (const v of [null, undefined, 'text', 42, [], true]) {
      expect(sanitizeInterpretation(v)).toEqual(UNKNOWN);
    }
  });

  it('drops a month that is not current, previous or YYYY-MM', () => {
    for (const month of ['October', '2026-13', '2026-00', '26-10', '1999-10', '2026-1', 5, {}, 'next']) {
      expect(sanitizeInterpretation({ intent: 'month_summary', month }).month).toBeNull();
    }
  });

  it('keeps current and previous in any letter case', () => {
    expect(sanitizeInterpretation({ intent: 'debts', month: ' Current ' }).month).toBe('current');
    expect(sanitizeInterpretation({ intent: 'debts', month: 'PREVIOUS' }).month).toBe('previous');
  });

  it('category_spend needs a category', () => {
    expect(sanitizeInterpretation({ intent: 'category_spend', category: null })).toEqual(UNKNOWN);
    expect(sanitizeInterpretation({ intent: 'category_spend', category: '   ' })).toEqual(UNKNOWN);
    expect(sanitizeInterpretation({ intent: 'category_spend' })).toEqual(UNKNOWN);
  });

  it('cleans and limits the category', () => {
    const r = sanitizeInterpretation({
      intent: 'category_spend',
      category: `  Food\n\u0000 & ${'x'.repeat(100)} `,
    });
    expect(r.category).not.toMatch(/[\u0000-\u001f]/);
    expect(r.category!.length).toBeLessThanOrEqual(60);
    expect(r.category!.startsWith('Food')).toBe(true);
  });

  it('ignores a category for other intents', () => {
    expect(sanitizeInterpretation({ intent: 'debts', category: 'Food' }).category).toBeNull();
  });
});

describe('extractJson', () => {
  it('reads plain JSON', () => {
    expect(extractJson('{"intent":"debts"}')).toEqual({ intent: 'debts' });
  });

  it('reads JSON inside code fences or text', () => {
    expect(extractJson('```json\n{"intent":"goals","month":null}\n```')).toEqual({ intent: 'goals', month: null });
    expect(extractJson('Sure! {"intent":"goals"} Hope that helps')).toEqual({ intent: 'goals' });
  });

  it('returns null when there is no valid JSON', () => {
    expect(extractJson('no json here')).toBeNull();
    expect(extractJson('{broken')).toBeNull();
    expect(extractJson('}{')).toBeNull();
    expect(extractJson('')).toBeNull();
  });
});

describe('entry and period intents', () => {
  it('accepts largest/smallest expense with optional category and account', () => {
    expect(
      sanitizeInterpretation({ intent: 'largest_expense', month: 'previous', category: 'Food', account: 'HDFC' }),
    ).toEqual({ intent: 'largest_expense', month: 'previous', category: 'Food', account: 'HDFC' });
    expect(sanitizeInterpretation({ intent: 'smallest_expense' })).toEqual({
      intent: 'smallest_expense',
      month: null,
      category: null,
    });
  });

  it('period_spend needs whole days between 1 and 366', () => {
    expect(sanitizeInterpretation({ intent: 'period_spend', days: 30 })).toEqual({
      intent: 'period_spend',
      month: null,
      category: null,
      days: 30,
    });
    for (const days of [0, 367, 1.5, '30', null, undefined, -3]) {
      expect(sanitizeInterpretation({ intent: 'period_spend', days })).toEqual(UNKNOWN);
    }
  });

  it('income_total ignores category, account and days', () => {
    expect(sanitizeInterpretation({ intent: 'income_total', month: 'current', category: 'Food', account: 'x', days: 5 })).toEqual({
      intent: 'income_total',
      month: 'current',
      category: null,
    });
  });

  it('cleans the account text', () => {
    const r = sanitizeInterpretation({ intent: 'period_spend', days: 7, account: `  HDFC\n\u0000 ${'y'.repeat(100)}` });
    expect(r.account).not.toMatch(/[\u0000-\u001f]/);
    expect(r.account!.length).toBeLessThanOrEqual(60);
  });
});
