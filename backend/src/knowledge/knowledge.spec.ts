import { readdirSync, readFileSync } from 'fs';
import { join } from 'path';
import { ConfigService } from '@nestjs/config';
import { OllamaClient } from '../ai/ollama.client';
import { chunkMarkdown, containsSecret } from './knowledge.chunker';
import { KnowledgeService } from './knowledge.service';

const DIR = join(__dirname, '..', '..', 'knowledge');

function svc(env: Record<string, string> = {}) {
  const cfg = new ConfigService({ KNOWLEDGE_DIR: DIR, ...env });
  const ollama = new OllamaClient(cfg);
  return { s: new KnowledgeService(cfg, ollama), ollama };
}

describe('knowledge files', () => {
  const files = readdirSync(DIR).filter((f) => f.endsWith('.md'));

  it('exist', () => expect(files.length).toBeGreaterThan(3));

  it.each(files)('%s has no secrets or personal data and every chunk is a sensible size', (f) => {
    const text = readFileSync(join(DIR, f), 'utf8');
    expect(containsSecret(text)).toBe(false);
    for (const c of chunkMarkdown(f, text)) {
      expect(c.text.length).toBeLessThan(1200);
      expect(containsSecret(c.text)).toBe(false);
    }
  });
});

describe('containsSecret', () => {
  it.each([
    'sk-abcdefghijklmnopqrstuvwx',
    'password = hunter22222',
    'postgresql://u:p@host/db',
    'write to a@b.co',
    'call 9876543210',
    '-----BEGIN RSA PRIVATE KEY-----',
  ])('flags %s', (t) => expect(containsSecret(t)).toBe(true));
  it('allows ordinary text', () => expect(containsSecret('Open the Transactions tab to add an expense.')).toBe(false));
});

describe('chunkMarkdown', () => {
  it('keeps headings and splits long sections', () => {
    const long = Array.from({ length: 30 }, (_, i) => `Paragraph ${i} ${'word '.repeat(20)}`).join('\n\n');
    const cs = chunkMarkdown('x.md', `# T\n\n## A\nshort\n\n## B\n${long}`);
    expect(cs[0].heading).toBe('T / A');
    expect(cs.length).toBeGreaterThan(2);
    expect(cs.every((c) => c.text.length <= 1000)).toBe(true);
  });
});

describe('KnowledgeService search (keyword mode)', () => {
  const cases: Array<[string, string]> = [
    ['how do I add an expense', 'transactions-and-import.md'],
    ['where can i import my bank statement', 'transactions-and-import.md'],
    ['when will I be debt free', 'debts-cards-lending.md'],
    ['does the app work without internet', 'sync-offline-privacy.md'],
    ['what is a sinking fund', 'budget-planning-and-goals.md'],
    ['show low balance days before they happen', 'insights-reports-forecast.md'],
    ['how to close a month', 'app-overview.md'],
  ];
  it.each(cases)('"%s" finds %s', async (q, file) => {
    const { s } = svc();
    const hits = await s.search(q, 3);
    expect(hits.length).toBeGreaterThan(0);
    expect(hits.map((h) => h.chunk.source)).toContain(file);
  });

  it('returns nothing for unrelated questions', async () => {
    const { s } = svc();
    expect(await s.search('who won the cricket world cup', 3)).toEqual([]);
    expect(await s.search('write me a python script', 3)).toEqual([]);
  });

  it('works when the knowledge folder is missing', async () => {
    const { s } = svc({ KNOWLEDGE_DIR: join(DIR, 'nope') });
    expect(await s.search('add expense')).toEqual([]);
  });
});

describe('KnowledgeService with embeddings', () => {
  it('blends in embedding scores and falls back to keywords if embedding fails', async () => {
    const { s, ollama } = svc({ OLLAMA_EMBED_MODEL: 'embed-test', OLLAMA_MODEL: 'm' });
    const n = s.size();
    ollama.embed = jest.fn(async (_m: string, inputs: string[]) => inputs.map(() => Array(n ? 4 : 4).fill(0.5))) as any;
    expect((await s.search('how do I add an expense', 3)).length).toBeGreaterThan(0);
    expect(ollama.embed).toHaveBeenCalled();

    const b = svc({ OLLAMA_EMBED_MODEL: 'embed-test' });
    b.ollama.embed = jest.fn().mockRejectedValue(new Error('down')) as any;
    expect((await b.s.search('how do I add an expense', 3)).length).toBeGreaterThan(0);
  });
});
