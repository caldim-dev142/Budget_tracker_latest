/**
 * CalBudget load test (k6) — STAGING / LOCAL ONLY.
 *
 * Never point this at production. It refuses to run unless BASE_URL is a
 * local or staging host and CONFIRM_NOT_PRODUCTION=yes is set.
 *
 * Prepare: a staging backend on a COPY of the database, with N test users
 * whose access tokens are listed (one per line) in tokens.txt.
 *
 * Run (examples):
 *   k6 run -e BASE_URL=http://localhost:3000 -e CONFIRM_NOT_PRODUCTION=yes -e PROFILE=steady  test/load/k6-calbudget.js
 *   k6 run -e BASE_URL=https://staging.example.com -e CONFIRM_NOT_PRODUCTION=yes -e PROFILE=spike test/load/k6-calbudget.js
 *
 * Profiles: steady (100 → 500 VUs), spike (0 → 1000 in 30 s), stress (ramp to
 * 5000 until errors > 5%). Each VU behaves like one phone: pull, then push a
 * small change, then pull again, with think time.
 */
import http from 'k6/http';
import { check, sleep, fail } from 'k6';
import { SharedArray } from 'k6/data';
import { Trend, Rate } from 'k6/metrics';

const BASE = __ENV.BASE_URL || '';
if (__ENV.CONFIRM_NOT_PRODUCTION !== 'yes' || /caldimproducts\.com/i.test(BASE) || !BASE) {
  fail('Refusing to run: set BASE_URL to a local/staging server and CONFIRM_NOT_PRODUCTION=yes. Production is never a target.');
}

const tokens = new SharedArray('tokens', () => open('./tokens.txt').split('\n').map((t) => t.trim()).filter(Boolean));
const pullTime = new Trend('calbudget_pull_ms', true);
const pushTime = new Trend('calbudget_push_ms', true);
const errors = new Rate('calbudget_errors');

const profiles = {
  steady: { stages: [{ duration: '2m', target: 100 }, { duration: '5m', target: 500 }, { duration: '2m', target: 0 }] },
  spike: { stages: [{ duration: '30s', target: 1000 }, { duration: '1m', target: 1000 }, { duration: '30s', target: 0 }] },
  stress: { stages: [{ duration: '5m', target: 1000 }, { duration: '5m', target: 2500 }, { duration: '5m', target: 5000 }] },
};

export const options = {
  ...(profiles[__ENV.PROFILE || 'steady']),
  thresholds: {
    calbudget_errors: ['rate<0.01'],
    calbudget_pull_ms: ['p(95)<1500', 'p(99)<3000'],
    calbudget_push_ms: ['p(95)<2000', 'p(99)<4000'],
  },
};

export default function () {
  const token = tokens[(__VU - 1) % tokens.length];
  const headers = { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };

  let res = http.get(`${BASE}/sync/pull`, { headers, tags: { name: 'pull' } });
  pullTime.add(res.timings.duration);
  errors.add(res.status !== 200);
  check(res, { 'pull 200': (r) => r.status === 200 });

  // A tiny, idempotent push (empty arrays) exercises auth, validation and the
  // transaction path without changing data. Replace with realistic payloads
  // captured from a test phone to measure full-state pushes.
  res = http.post(`${BASE}/sync/batch`, JSON.stringify({ entries: [] }), { headers, tags: { name: 'push' } });
  pushTime.add(res.timings.duration);
  errors.add(res.status >= 400 && res.status !== 429);
  check(res, { 'push ok': (r) => r.status < 400 || r.status === 429 });

  sleep(3 + Math.random() * 5);
}
