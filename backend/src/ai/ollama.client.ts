import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';

/** Thrown when the local model server is busy, down, slow or misconfigured. */
export class OllamaUnavailableError extends Error {
  constructor(public readonly reason: 'queue_full' | 'timeout' | 'unreachable' | 'bad_response' | 'blocked') {
    super(`ollama_${reason}`);
  }
}

/**
 * True only for loopback / private-network hosts. The model server must never
 * be reached over the public internet, so anything else is refused.
 */
export function isPrivateOllamaUrl(raw: string): boolean {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    return false;
  }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
  const h = u.hostname.replace(/^\[|\]$/g, '').toLowerCase();
  if (h === 'localhost' || h === '::1') return true;
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (!m) return false; // public host names are not allowed
  const [a, b] = [Number(m[1]), Number(m[2])];
  return (
    a === 127 ||
    a === 10 ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168)
  );
}

/** Reasoning models print their thinking first; it is never shown or parsed. */
export function stripThinking(text: string): string {
  return text.replace(/<think>[\s\S]*?<\/think>/gi, '').trim();
}

export interface OllamaStats {
  inFlight: number;
  queued: number;
  completed: number;
  failed: number;
  rejectedQueueFull: number;
  lastLatencyMs: number | null;
  avgLatencyMs: number | null;
}

/**
 * Minimal client for a self-hosted Ollama server (no external AI APIs).
 *  - private/loopback address only, cloud ("-cloud") models refused;
 *  - hard timeout per request;
 *  - bounded concurrency with a small waiting queue (overload = fast, clear error);
 *  - latency counters for monitoring. Question text is never logged.
 *
 * Settings: OLLAMA_URL (default http://127.0.0.1:11434), OLLAMA_MODEL,
 * OLLAMA_TIMEOUT_MS (30000), OLLAMA_MAX_CONCURRENT (1), OLLAMA_MAX_QUEUE (8),
 * OLLAMA_KEEP_ALIVE (e.g. "10m").
 */
@Injectable()
export class OllamaClient {
  private readonly logger = new Logger(OllamaClient.name);
  private inFlight = 0;
  private waiters: Array<() => void> = [];
  private completed = 0;
  private failed = 0;
  private rejected = 0;
  private lastLatency: number | null = null;
  private totalLatency = 0;

  /** Replaceable in tests. */
  fetchImpl: typeof fetch = (input, init) => fetch(input, init);

  constructor(private readonly config: ConfigService) {}

  private num(name: string, fallback: number, min: number): number {
    const v = Number(this.config.get(name));
    return Number.isFinite(v) && v >= min ? v : fallback;
  }

  get baseUrl(): string {
    return String(this.config.get('OLLAMA_URL') || 'http://127.0.0.1:11434').replace(/\/+$/, '');
  }
  get model(): string {
    return String(this.config.get('OLLAMA_MODEL') || '');
  }
  private get timeoutMs(): number {
    return this.num('OLLAMA_TIMEOUT_MS', 30_000, 1000);
  }
  private get maxConcurrent(): number {
    return Math.floor(this.num('OLLAMA_MAX_CONCURRENT', 1, 1));
  }
  private get maxQueue(): number {
    return Math.floor(this.num('OLLAMA_MAX_QUEUE', 8, 0));
  }

  /** Configured, private address, and not a cloud model. */
  isConfigured(): boolean {
    const m = this.model;
    return !!m && !/(:|-)cloud$/i.test(m) && isPrivateOllamaUrl(this.baseUrl);
  }

  stats(): OllamaStats {
    return {
      inFlight: this.inFlight,
      queued: this.waiters.length,
      completed: this.completed,
      failed: this.failed,
      rejectedQueueFull: this.rejected,
      lastLatencyMs: this.lastLatency,
      avgLatencyMs: this.completed ? Math.round(this.totalLatency / this.completed) : null,
    };
  }

  private async acquire(): Promise<void> {
    if (this.inFlight < this.maxConcurrent) {
      this.inFlight += 1;
      return;
    }
    if (this.waiters.length >= this.maxQueue) {
      this.rejected += 1;
      throw new OllamaUnavailableError('queue_full');
    }
    await new Promise<void>((resolve) => this.waiters.push(resolve));
    // The releasing request handed its slot straight to us.
  }

  private release(): void {
    const next = this.waiters.shift();
    if (next) next();
    else this.inFlight -= 1;
  }

  /** Is the server reachable, and is the configured model installed? */
  async health(): Promise<{ ok: boolean; modelInstalled: boolean }> {
    if (!this.isConfigured()) return { ok: false, modelInstalled: false };
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3000);
    try {
      const res = await this.fetchImpl(`${this.baseUrl}/api/tags`, { signal: ctrl.signal });
      if (!res.ok) return { ok: false, modelInstalled: false };
      const json: any = await res.json();
      const names: string[] = Array.isArray(json?.models) ? json.models.map((m: any) => String(m?.name)) : [];
      const want = this.model;
      return { ok: true, modelInstalled: names.some((n) => n === want || n === `${want}:latest`) };
    } catch {
      return { ok: false, modelInstalled: false };
    } finally {
      clearTimeout(timer);
    }
  }

  /** Embeddings for a list of texts (same queue, timeout and address rules as chat). */
  async embed(model: string, inputs: string[]): Promise<number[][]> {
    if (!model || !isPrivateOllamaUrl(this.baseUrl)) throw new OllamaUnavailableError('blocked');
    if (/(:|-)cloud$/i.test(model)) throw new OllamaUnavailableError('blocked');
    await this.acquire();
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), this.timeoutMs);
    try {
      let res: Response;
      try {
        res = await this.fetchImpl(`${this.baseUrl}/api/embed`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ model, input: inputs }),
          signal: ctrl.signal,
        });
      } catch (e: any) {
        throw new OllamaUnavailableError(e?.name === 'AbortError' ? 'timeout' : 'unreachable');
      }
      if (!res.ok) throw new OllamaUnavailableError('bad_response');
      const json: any = await res.json().catch(() => null);
      const vecs = json?.embeddings;
      if (
        !Array.isArray(vecs) ||
        vecs.length !== inputs.length ||
        !vecs.every((v: unknown) => Array.isArray(v) && v.length > 0)
      ) {
        throw new OllamaUnavailableError('bad_response');
      }
      return vecs as number[][];
    } finally {
      clearTimeout(timer);
      this.release();
    }
  }

  /** One chat completion. Temperature 0 for repeatable classification. */
  async chat(system: string, user: string, maxTokens: number): Promise<string> {
    if (!this.isConfigured()) throw new OllamaUnavailableError('blocked');
    await this.acquire();
    const started = Date.now();
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), this.timeoutMs);
    try {
      const body: Record<string, unknown> = {
        model: this.model,
        stream: false,
        messages: [
          { role: 'system', content: system },
          { role: 'user', content: user },
        ],
        options: { temperature: 0, num_predict: maxTokens },
      };
      const keep = this.config.get<string>('OLLAMA_KEEP_ALIVE');
      if (keep) body.keep_alive = keep;

      let res: Response;
      try {
        res = await this.fetchImpl(`${this.baseUrl}/api/chat`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify(body),
          signal: ctrl.signal,
        });
      } catch (e: any) {
        throw new OllamaUnavailableError(e?.name === 'AbortError' ? 'timeout' : 'unreachable');
      }
      if (!res.ok) {
        this.logger.warn(`Ollama returned HTTP ${res.status}`); // status only
        throw new OllamaUnavailableError(res.status === 503 ? 'queue_full' : 'bad_response');
      }
      let json: any;
      try {
        json = await res.json();
      } catch (e: any) {
        throw new OllamaUnavailableError(e?.name === 'AbortError' ? 'timeout' : 'bad_response');
      }
      const content = json?.message?.content;
      if (typeof content !== 'string') throw new OllamaUnavailableError('bad_response');
      const text = stripThinking(content);
      if (!text) throw new OllamaUnavailableError('bad_response');
      const ms = Date.now() - started;
      this.completed += 1;
      this.totalLatency += ms;
      this.lastLatency = ms;
      if (ms > this.timeoutMs * 0.8) this.logger.warn(`Ollama slow response: ${ms} ms`);
      return text;
    } catch (e) {
      this.failed += 1;
      throw e;
    } finally {
      clearTimeout(timer);
      this.release();
    }
  }
}
