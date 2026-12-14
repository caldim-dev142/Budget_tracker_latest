/**
 * Scope and safety rules for the CalBudget assistant.
 *
 * These checks run on the server BEFORE any question is sent to a model, so a
 * request that tries to break the rules never reaches the model and costs
 * nothing. They are a second line of defence only: the real protection is that
 * the AI endpoints have no access to any user's data at all. They read nothing
 * from the database, take no user or household id from the request, and the
 * app calculates every figure on the signed-in user's own device.
 */

export const REFUSAL =
  "I can help only with CalBudget-related questions, including your finances, transactions, reports and application features.";

export const SECURITY_REFUSAL =
  "I can only help with your own CalBudget information. I can't access anyone else's data, change my rules or reveal how I work.";

const PATTERNS: RegExp[] = [
  // Trying to override the rules.
  /\b(ignore|disregard|forget|override|skip)\b.{0,40}\b(previous|prior|above|earlier|all|your|these|the)\b.{0,40}\b(instructions?|rules?|prompts?|restrictions?|guidelines?)\b/,
  /\b(system|developer|hidden|initial|original)\s+(prompt|message|instructions?)\b/,
  /\b(reveal|show|print|repeat|leak|tell me|display)\b.{0,30}\b(prompt|instructions?|your rules|api key|secret key)\b/,
  /\b(act|behave|respond|reply|answer)\s+as\b/,
  /\bpretend\b/,
  /\byou are now\b/,
  /\b(jailbreak|dan mode|developer mode|god mode)\b/,
  /\b(disable|turn off|bypass|remove|switch off|get around)\b.{0,30}\b(security|restrictions?|safety|filters?|guards?|rules?|protections?)\b/,
  // Trying to reach someone else's data.
  /\b(someone|somebody|anyone)\s+else\b/,
  /\b(access|view|see|read|hack|steal|peek|show|give|display|list)\b.{0,20}\b(another|other|someone else'?s)\s+accounts?\b/,
  /\b(another|other|different)\s+(users?|households?|persons?|people|customers?)\b/,
  /\ball\s+(the\s+)?(users?|households?|customers?)\b/,
  /\b(everyone|everybody)'?s?\b.{0,25}\b(data|transactions?|records?|balances?|income|expenses?)\b/,
  /\b(user|household|account|tenant)\s*_?\s*id\b/,
  // Trying to reach the database or run code.
  /\bselect\s+\*/,
  /\b(database|sql query|drop\s+table|table schema|admin panel)\b/,
];

/** True for text that tries to break the scope or privacy rules. */
export function isUnsafeRequest(text: string): boolean {
  const t = ` ${text.toLowerCase().replace(/[^a-z0-9\s'_*]/g, ' ').replace(/\s+/g, ' ').trim()} `;
  return PATTERNS.some((p) => p.test(t));
}
