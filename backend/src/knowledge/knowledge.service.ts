import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { existsSync, readdirSync, readFileSync } from 'fs';
import { join } from 'path';
import { OllamaClient } from '../ai/ollama.client';
import { Chunk, chunkMarkdown, containsSecret } from './knowledge.chunker';

const STOP = new Set(
  'a an the is are was were be been am do does did i me my we you your it its of to in on at for from with and or but if then so as by this that these those can could should would will how what where when why which who whom about into out up down not no yes please tell show give get'.split(
    ' ',
  ),
);

export function tokenize(text: string): string[] {
  return text
    .toLowerCase()
    .replace(/[^a-z0-9\s]/g, ' ')
    .split(/\s+/)
    .filter((w) => w.length > 1 && !STOP.has(w))
    .map((w) => (w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w));
}

function cosine(a: number[], b: number[]): number {
  let dot = 0;
  let na = 0;
  let nb = 0;
  for (let i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  return na && nb ? dot / Math.sqrt(na * nb) : 0;
}

export interface Hit {
  chunk: Chunk;
  score: number;
}

/**
 * Local knowledge base ("RAG") over the curated CalBudget help files in
 * backend/knowledge. Search is keyword (BM25) based and always works; when an
 * embedding model is configured and reachable (OLLAMA_EMBED_MODEL) the two
 * scores are blended. Only the app's own documentation is indexed: files are
 * scanned and any chunk that looks like a secret or personal data is dropped.
 * It never contains user data.
 */
@Injectable()
export class KnowledgeService {
  private readonly logger = new Logger(KnowledgeService.name);
  private chunks: Chunk[] = [];
  private df = new Map<string, number>();
  private tf: Map<string, number>[] = [];
  private len: number[] = [];
  private avgLen = 0;
  private loaded = false;
  private vectors: number[][] | null = null;
  private embedRetryAt = 0;

  constructor(
    private readonly config: ConfigService,
    private readonly ollama: OllamaClient,
  ) {}

  private get dir(): string {
    return String(this.config.get('KNOWLEDGE_DIR') || join(process.cwd(), 'knowledge'));
  }
  private get embedModel(): string {
    return String(this.config.get('OLLAMA_EMBED_MODEL') || '');
  }

  /** Load and index the files. Safe to call many times. */
  load(): void {
    if (this.loaded) return;
    this.loaded = true;
    if (!existsSync(this.dir)) {
      this.logger.warn('Knowledge folder not found; answers will have no reference notes.');
      return;
    }
    const all: Chunk[] = [];
    for (const f of readdirSync(this.dir).filter((n) => n.endsWith('.md')).sort()) {
      for (const c of chunkMarkdown(f, readFileSync(join(this.dir, f), 'utf8'))) {
        if (containsSecret(c.text)) {
          this.logger.warn(`Dropped a chunk from ${f} that looks like a secret or personal data.`);
          continue;
        }
        all.push(c);
      }
    }
    this.index(all);
  }

  /** Visible for tests. */
  index(chunks: Chunk[]): void {
    this.chunks = chunks;
    this.df.clear();
    this.tf = chunks.map((c) => {
      const m = new Map<string, number>();
      for (const t of tokenize(c.text)) m.set(t, (m.get(t) ?? 0) + 1);
      for (const t of m.keys()) this.df.set(t, (this.df.get(t) ?? 0) + 1);
      return m;
    });
    this.len = this.tf.map((m) => [...m.values()].reduce((a, b) => a + b, 0));
    this.avgLen = this.len.length ? this.len.reduce((a, b) => a + b, 0) / this.len.length : 0;
    this.vectors = null;
  }

  size(): number {
    this.load();
    return this.chunks.length;
  }

  private bm25(query: string[]): number[] {
    const N = this.chunks.length;
    const k1 = 1.4;
    const b = 0.75;
    return this.chunks.map((_, i) => {
      let s = 0;
      for (const t of new Set(query)) {
        const f = this.tf[i].get(t);
        if (!f) continue;
        const n = this.df.get(t) ?? 0;
        const idf = Math.log(1 + (N - n + 0.5) / (n + 0.5));
        s += (idf * f * (k1 + 1)) / (f + k1 * (1 - b + (b * this.len[i]) / (this.avgLen || 1)));
      }
      return s;
    });
  }

  private async ensureVectors(): Promise<boolean> {
    if (this.vectors) return true;
    if (!this.embedModel || Date.now() < this.embedRetryAt) return false;
    try {
      this.vectors = await this.ollama.embed(this.embedModel, this.chunks.map((c) => c.text));
      return true;
    } catch {
      this.embedRetryAt = Date.now() + 5 * 60_000; // try again later
      return false;
    }
  }

  /**
   * Best chunks for a question (at most `k`). Returns [] when nothing is
   * relevant, so the caller can say it is not sure instead of guessing.
   */
  async search(question: string, k = 3): Promise<Hit[]> {
    this.load();
    if (!this.chunks.length) return [];
    const q = tokenize(question);
    if (!q.length) return [];
    const lex = this.bm25(q);
    const maxLex = Math.max(...lex, 0);
    let score = lex.map((s) => (maxLex > 0 ? s / maxLex : 0));
    let relevant = lex.map((s) => s >= 1.0);

    if (await this.ensureVectors()) {
      try {
        const [qv] = await this.ollama.embed(this.embedModel, [question]);
        const sem = this.vectors!.map((v) => cosine(qv, v));
        score = score.map((s, i) => 0.5 * s + 0.5 * sem[i]);
        relevant = relevant.map((r, i) => r || sem[i] >= 0.55);
      } catch {
        /* keyword result only */
      }
    }
    return score
      .map((s, i) => ({ chunk: this.chunks[i], score: s, ok: relevant[i] }))
      .filter((h) => h.ok && h.score > 0)
      .sort((a, b) => b.score - a.score)
      .slice(0, k)
      .map(({ chunk, score }) => ({ chunk, score }));
  }
}
