import { JwtService } from '@nestjs/jwt';
import { resolveBodyLimitBytes } from '../src/common/body-limit';
import { trackerFor } from '../src/common/user-throttler.guard';

describe('Audit 2026-12-07 — request body limit', () => {
  it('defaults to 10 MiB and accepts 1–50 MB', () => {
    expect(resolveBodyLimitBytes(undefined)).toBe(10 * 1024 * 1024);
    expect(resolveBodyLimitBytes('')).toBe(10 * 1024 * 1024);
    expect(resolveBodyLimitBytes('25')).toBe(25 * 1024 * 1024);
  });
  it('ignores invalid or out-of-range values', () => {
    expect(resolveBodyLimitBytes('0')).toBe(10 * 1024 * 1024);
    expect(resolveBodyLimitBytes('500')).toBe(10 * 1024 * 1024);
    expect(resolveBodyLimitBytes('abc')).toBe(10 * 1024 * 1024);
  });
});

describe('Audit 2026-12-07 — per-user rate-limit tracker', () => {
  const secret = 'x'.repeat(40);
  const jwt = new JwtService({});
  const verify = (t: string) => jwt.verify(t, { secret }) as any;

  it('keys signed-in requests by user id (CGNAT / proxy safe)', () => {
    const token = jwt.sign({ sub: 'user-1' }, { secret });
    expect(trackerFor({ headers: { authorization: `Bearer ${token}` }, ip: '1.2.3.4' }, verify)).toBe('user:user-1');
  });
  it('falls back to IP for a forged, expired or missing token', () => {
    const forged = new JwtService({}).sign({ sub: 'victim' }, { secret: 'y'.repeat(40) });
    expect(trackerFor({ headers: { authorization: `Bearer ${forged}` }, ip: '1.2.3.4' }, verify)).toBe('ip:1.2.3.4');
    const expired = jwt.sign({ sub: 'u', exp: Math.floor(Date.now() / 1000) - 10 }, { secret });
    expect(trackerFor({ headers: { authorization: `Bearer ${expired}` }, ip: '1.2.3.4' }, verify)).toBe('ip:1.2.3.4');
    expect(trackerFor({ headers: {}, ip: '5.6.7.8' }, verify)).toBe('ip:5.6.7.8');
  });
});
