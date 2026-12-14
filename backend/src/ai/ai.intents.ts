/**
 * The only things the AI is allowed to ask the app to do.
 *
 * The AI never answers a budget question and never sees the user's figures. It
 * only turns a typed question into one of these intents (plus an optional month
 * and category). The app then works out the answer itself from the user's own
 * data. Anything the AI returns that is not on this list is thrown away.
 */
export const INTENTS = [
  'explain_remaining',
  'month_summary',
  'category_spend',
  'top_categories',
  'compare_spending',
  'cash_flow',
  'debts',
  'goals',
  'unusual_spending',
  'duplicates',
  'largest_expense',
  'smallest_expense',
  'period_spend',
  'income_total',
  'recurring_overview',
  'unknown',
] as const;

export type Intent = (typeof INTENTS)[number];

export interface Interpretation {
  intent: Intent;
  /** 'current', 'previous' or 'YYYY-MM'; null when no month was asked for. */
  month: string | null;
  /** For category_spend; optional for largest/smallest_expense and period_spend. */
  category: string | null;
  /** Only for period_spend: the last N days (1 to 366). */
  days?: number;
  /** Optional account name for largest/smallest_expense and period_spend. */
  account?: string;
}

export const UNKNOWN: Interpretation = { intent: 'unknown', month: null, category: null };

const MONTH_RE = /^20[0-9]{2}-(0[1-9]|1[0-2])$/;

/**
 * Turns whatever the model returned into a safe Interpretation. Unknown or
 * malformed input always becomes `unknown`.
 */
export function sanitizeInterpretation(raw: unknown): Interpretation {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return { ...UNKNOWN };
  const o = raw as Record<string, unknown>;

  const intent =
    typeof o.intent === 'string' && (INTENTS as readonly string[]).includes(o.intent)
      ? (o.intent as Intent)
      : 'unknown';
  if (intent === 'unknown') return { ...UNKNOWN };

  let month: string | null = null;
  if (typeof o.month === 'string') {
    const m = o.month.trim().toLowerCase();
    if (m === 'current' || m === 'previous' || MONTH_RE.test(m)) month = m;
  }

  const clean = (v: unknown): string | null => {
    if (typeof v !== 'string') return null;
    // eslint-disable-next-line no-control-regex
    const c = v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 60);
    return c.length > 0 ? c : null;
  };

  let category: string | null = null;
  if (intent === 'category_spend') {
    category = clean(o.category);
    if (!category) return { ...UNKNOWN };
    return { intent, month, category };
  }

  const entryIntent = intent === 'largest_expense' || intent === 'smallest_expense' || intent === 'period_spend';
  if (!entryIntent) return { intent, month, category };

  category = clean(o.category);
  const result: Interpretation = { intent, month, category };
  const account = clean(o.account);
  if (account) result.account = account;
  if (intent === 'period_spend') {
    const d = o.days;
    if (typeof d !== 'number' || !Number.isInteger(d) || d < 1 || d > 366) return { ...UNKNOWN };
    result.days = d;
  }
  return result;
}

/** Finds the first JSON object in the model's text (it may add code fences). */
export function extractJson(text: string): unknown {
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    return JSON.parse(text.slice(start, end + 1));
  } catch {
    return null;
  }
}
