import { readdirSync, readFileSync } from 'fs';
import { join } from 'path';

/**
 * The assistant's backend code must never read user data. The numbers are
 * calculated on the signed-in user's phone, so nothing under src/ai or
 * src/knowledge may touch the database or take another user's id from a request.
 */
function sources(dir: string): Array<[string, string]> {
  const out: Array<[string, string]> = [];
  for (const name of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, name.name);
    if (name.isDirectory()) out.push(...sources(p));
    else if (name.name.endsWith('.ts') && !name.name.endsWith('.spec.ts')) out.push([p, readFileSync(p, 'utf8')]);
  }
  return out;
}

describe('assistant backend is isolated from user data', () => {
  const files = [...sources(join(__dirname)), ...sources(join(__dirname, '..', 'knowledge'))];

  it('finds the files', () => expect(files.length).toBeGreaterThan(5));

  it.each(files.map(([p, s]) => [p.split(/[\\/]/).slice(-2).join('/'), s]))('%s does not use Prisma or the database', (_n, src) => {
    expect(src).not.toMatch(/prisma/i);
    expect(src).not.toMatch(/\$queryRaw|\$executeRaw/);
  });

  it('the controller only uses the signed-in user id from the token', () => {
    const controller = files.find(([p]) => p.endsWith('ai.controller.ts'))![1];
    expect(controller).toContain('req.user.userId');
    expect(controller).not.toMatch(/body\.(userId|householdId)/);
    expect(controller).not.toMatch(/@Param|@Query/);
  });
});
