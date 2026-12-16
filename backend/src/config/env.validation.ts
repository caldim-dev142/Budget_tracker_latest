import Joi from 'joi';

/**
 * Known template / documentation JWT secret values. These are public (they appear in
 * .env.example and docs) and must never be accepted when NODE_ENV=production.
 */
export const KNOWN_PLACEHOLDER_SECRETS: readonly string[] = [
  'REPLACE_WITH_RANDOM_HEX_MIN_32_CHARS',
  'REPLACE_WITH_DIFFERENT_RANDOM_HEX_MIN_32_CHARS',
  'your-super-secure-jwt-secret-key-change-me',
];

/** Substrings that identify an unfilled template value. */
const PLACEHOLDER_MARKERS = ['REPLACE_WITH', 'your-super-secure', 'CHANGE_ME', 'changeme'];

export function isPlaceholderSecret(value: string | undefined | null): boolean {
  if (!value) return true;
  const v = value.trim();
  if (KNOWN_PLACEHOLDER_SECRETS.includes(v)) return true;
  return PLACEHOLDER_MARKERS.some((m) => v.toLowerCase().includes(m.toLowerCase()));
}

const productionSecret = Joi.string()
  .min(32)
  .required()
  .custom((value: string, helpers) => {
    if (isPlaceholderSecret(value)) {
      return helpers.message({
        custom: '{{#label}} is a template/placeholder value and is not allowed when NODE_ENV=production',
      });
    }
    return value;
  });

export const envValidationSchema = Joi.object({
  NODE_ENV: Joi.string()
    .valid('local', 'development', 'staging', 'production')
    .default('local'),
  PORT: Joi.number().default(3000),
  DATABASE_URL: Joi.string().uri().required(),
  JWT_ACCESS_SECRET: Joi.when('NODE_ENV', {
    is: 'production',
    then: productionSecret,
    otherwise: Joi.string().min(32).required(),
  }),
  JWT_REFRESH_SECRET: Joi.when('NODE_ENV', {
    is: 'production',
    then: productionSecret.invalid(Joi.ref('JWT_ACCESS_SECRET')).messages({
      'any.invalid': 'JWT_REFRESH_SECRET must differ from JWT_ACCESS_SECRET when NODE_ENV=production',
    }),
    otherwise: Joi.string().min(32).required(),
  }),
  JWT_ACCESS_EXPIRY: Joi.string().default('15m'),
  JWT_REFRESH_EXPIRY: Joi.string().default('30d'),
  CORS_ORIGINS: Joi.string().default('http://localhost:3000'),
  REDIS_URL: Joi.string().optional(),
  SENTRY_DSN: Joi.string().optional(),

  // ─── Security switches (each independent — see main.ts) ─────────────────────
  // Opt-in wildcard CORS for LAN development. Ignored in production.
  CORS_ALLOW_ALL: Joi.string().valid('true', 'false').default('false'),
  // Explicit Swagger switch; defaults to on outside production, off in production.
  ENABLE_SWAGGER: Joi.string().valid('true', 'false').optional(),
  // Set true ONLY when running behind a reverse proxy you control, so the
  // throttler reads the real client IP from X-Forwarded-For.
  TRUST_PROXY: Joi.string().valid('true', 'false').default('false'),
  // Largest accepted request body in MB (full-state sync payloads). 1–50.
  BODY_LIMIT_MB: Joi.number().integer().min(1).max(50).default(10),

  // ─── Firebase / Google Sign-In ──────────────────────────────────────────────
  // Optional so local development without Google Sign-In still boots, but the
  // auth service fails closed at verification time when they are absent.
  FIREBASE_PROJECT_ID: Joi.string().optional(),
  FIREBASE_CLIENT_EMAIL: Joi.string().optional(),
  FIREBASE_PRIVATE_KEY: Joi.string().optional(),

  // Comma-separated OAuth client IDs accepted by the direct-Google ID token
  // fallback. When empty, that fallback is disabled entirely (fail closed) —
  // never verify a Google ID token without pinning its audience.
  GOOGLE_OAUTH_CLIENT_IDS: Joi.string().optional().allow(''),

  // ─── Optional AI help ("Ask CalBudget") ─────────────────────────────────────
  // OFF by default. Nothing is sent to an AI provider and no cost is incurred
  // unless AI_ENABLED=true AND a key and model are set. See src/ai/.
  AI_ENABLED: Joi.string().valid('true', 'false').default('false'),
  // 'anthropic' keeps the existing behaviour. 'ollama' uses a self-hosted model
  // on a private address (no external AI API, no per-use cost).
  AI_PROVIDER: Joi.string().valid('anthropic', 'ollama').default('anthropic'),
  ANTHROPIC_API_KEY: Joi.when('AI_ENABLED', {
    is: 'true',
    then: Joi.when('AI_PROVIDER', {
      is: 'ollama',
      then: Joi.string().optional().allow(''),
      otherwise: Joi.string().min(10).required(),
    }),
    otherwise: Joi.string().optional().allow(''),
  }),
  AI_MODEL: Joi.when('AI_ENABLED', {
    is: 'true',
    then: Joi.when('AI_PROVIDER', {
      is: 'ollama',
      then: Joi.string().optional().allow(''),
      otherwise: Joi.string().min(1).required(),
    }),
    otherwise: Joi.string().optional().allow(''),
  }),
  // Self-hosted Ollama (used when AI_PROVIDER=ollama). Must be a loopback or
  // private-network address; the client refuses anything public.
  OLLAMA_URL: Joi.string().uri().default('http://127.0.0.1:11434'),
  OLLAMA_MODEL: Joi.when('AI_PROVIDER', {
    is: 'ollama',
    then: Joi.when('AI_ENABLED', {
      is: 'true',
      then: Joi.string().min(1).required(),
      otherwise: Joi.string().optional().allow(''),
    }),
    otherwise: Joi.string().optional().allow(''),
  }),
  OLLAMA_TIMEOUT_MS: Joi.number().integer().min(1000).max(120000).default(30000),
  OLLAMA_MAX_CONCURRENT: Joi.number().integer().min(1).max(8).default(1),
  OLLAMA_MAX_QUEUE: Joi.number().integer().min(0).max(100).default(8),
  OLLAMA_KEEP_ALIVE: Joi.string().optional().allow(''),
  // Optional local embedding model for knowledge search (keyword search always works).
  OLLAMA_EMBED_MODEL: Joi.string().optional().allow(''),
  KNOWLEDGE_DIR: Joi.string().optional().allow(''),
  // Per user, per day (India date). In memory: resets when the server restarts.
  AI_DAILY_LIMIT: Joi.number().integer().min(0).max(1000).default(30),
  AI_REPHRASE_DAILY_LIMIT: Joi.number().integer().min(0).max(1000).default(30),
  AI_ANSWER_DAILY_LIMIT: Joi.number().integer().min(0).max(1000).default(20),
  // All users together, per day: a cost safety net.
  AI_GLOBAL_DAILY_LIMIT: Joi.number().integer().min(0).max(1000000).default(3000),
});
