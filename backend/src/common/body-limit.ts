/** BODY_LIMIT_MB (1–50, default 10) → bytes. Invalid values fall back to the default. */
export function resolveBodyLimitBytes(raw: string | undefined): number {
  const mb = Number(raw);
  const safe = raw !== undefined && raw !== '' && Number.isFinite(mb) && mb >= 1 && mb <= 50 ? Math.floor(mb) : 10;
  return safe * 1024 * 1024;
}
