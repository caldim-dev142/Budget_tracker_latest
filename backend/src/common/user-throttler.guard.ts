import { Injectable } from '@nestjs/common';
import { ThrottlerGuard } from '@nestjs/throttler';
import { JwtService } from '@nestjs/jwt';

/**
 * Rate limiting keyed by USER for signed-in requests, by IP otherwise.
 *
 * Why: the default tracker is the client IP. Mobile carriers in India put many
 * phones behind one public IP (CGNAT), and behind a reverse proxy without
 * TRUST_PROXY every request has the proxy's IP — so a per-IP 100/min limit
 * turns into a shared bucket that throttles unrelated users. Keying by the
 * user id from a VALID access token gives each user their own bucket.
 *
 * The token signature is verified (cheap HMAC) so a client cannot dodge the
 * limit by sending made-up user ids; an invalid/expired token falls back to IP.
 */
export function trackerFor(
  req: { headers?: Record<string, any>; ip?: string },
  verify: (token: string) => { sub?: unknown } | null,
): string {
  const auth = req?.headers?.authorization;
  if (typeof auth === 'string' && auth.startsWith('Bearer ')) {
    try {
      const payload = verify(auth.slice(7).trim());
      if (payload && typeof payload.sub === 'string' && payload.sub.length > 0) {
        return `user:${payload.sub}`;
      }
    } catch {
      // fall through to IP
    }
  }
  // With TRUST_PROXY=true Fastify already resolves req.ip to the real client.
  return `ip:${req?.ip ?? 'unknown'}`;
}

@Injectable()
export class UserAwareThrottlerGuard extends ThrottlerGuard {
  private readonly jwt = new JwtService({});

  protected async getTracker(req: Record<string, any>): Promise<string> {
    const secret = process.env.JWT_ACCESS_SECRET;
    return trackerFor(req as any, (token) =>
      secret ? (this.jwt.verify(token, { secret }) as { sub?: unknown }) : null,
    );
  }
}
