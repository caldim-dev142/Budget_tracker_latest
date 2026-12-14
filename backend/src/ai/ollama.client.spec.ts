import { ConfigService } from '@nestjs/config';
import { isPrivateOllamaUrl, OllamaClient, OllamaUnavailableError, stripThinking } from './ollama.client';

function make(env: Record<string, string> = {}) {
  const cfg = new ConfigService({ OLLAMA_MODEL: 'test-model', ...env });
  return new OllamaClient(cfg);
}
const ok = (content: string) =>
  jest.fn().mockResolvedValue({ ok: true, status: 200, json: async () => ({ message: { content } }) });

describe('isPrivateOllamaUrl', () => {
  it.each([
    'http://127.0.0.1:11434',
    'http://localhost:11434',
    'http://10.0.0.5:11434',
    'http://172.16.4.1:11434',
    'http://192.168.1.9:11434',
    'http://[::1]:11434',
  ])('allows %s', (u) => expect(isPrivateOllamaUrl(u)).toBe(true));
  it.each([
    'https://ollama.com',
    'http://8.8.8.8:11434',
    'http://172.32.0.1:11434',
    'http://example.com:11434',
    'ftp://127.0.0.1',
    'not a url',
  ])('refuses %s', (u) => expect(isPrivateOllamaUrl(u)).toBe(false));
});

describe('stripThinking', () => {
  it('removes reasoning blocks', () => {
    expect(stripThinking('<think>hmm\nok</think>{"a":1}')).toBe('{"a":1}');
  });
});

describe('OllamaClient', () => {
  it('is not configured without a model, with a public URL, or with a cloud model', () => {
    expect(make({ OLLAMA_MODEL: '' }).isConfigured()).toBe(false);
    expect(make({ OLLAMA_URL: 'https://ollama.com' }).isConfigured()).toBe(false);
    expect(make({ OLLAMA_MODEL: 'gpt-oss:120b-cloud' }).isConfigured()).toBe(false);
    expect(make().isConfigured()).toBe(true);
  });

  it('refuses to call when not configured, without any network request', async () => {
    const c = make({ OLLAMA_URL: 'https://ollama.com' });
    c.fetchImpl = jest.fn() as any;
    await expect(c.chat('s', 'u', 10)).rejects.toMatchObject({ reason: 'blocked' });
    expect(c.fetchImpl).not.toHaveBeenCalled();
  });

  it('sends a non-streaming request and returns the text', async () => {
    const c = make({ OLLAMA_KEEP_ALIVE: '10m' });
    const f = ok('hello');
    c.fetchImpl = f as any;
    await expect(c.chat('sys', 'usr', 50)).resolves.toBe('hello');
    const [url, init] = f.mock.calls[0];
    expect(url).toBe('http://127.0.0.1:11434/api/chat');
    const body = JSON.parse(init.body);
    expect(body.stream).toBe(false);
    expect(body.keep_alive).toBe('10m');
    expect(body.options).toEqual({ temperature: 0, num_predict: 50 });
    expect(c.stats().completed).toBe(1);
  });

  it('maps connection failures and HTTP errors to a clear error', async () => {
    const c = make();
    c.fetchImpl = jest.fn().mockRejectedValue(new Error('ECONNREFUSED')) as any;
    await expect(c.chat('s', 'u', 5)).rejects.toMatchObject({ reason: 'unreachable' });
    c.fetchImpl = jest.fn().mockResolvedValue({ ok: false, status: 503 }) as any;
    await expect(c.chat('s', 'u', 5)).rejects.toMatchObject({ reason: 'queue_full' });
    c.fetchImpl = jest.fn().mockResolvedValue({ ok: true, json: async () => ({}) }) as any;
    await expect(c.chat('s', 'u', 5)).rejects.toBeInstanceOf(OllamaUnavailableError);
    expect(c.stats().failed).toBe(3);
  });

  it('times out a hung request', async () => {
    const c = make({ OLLAMA_TIMEOUT_MS: '1000' });
    c.fetchImpl = ((_u: any, init: any) =>
      new Promise((_r, rej) => {
        init.signal.addEventListener('abort', () => rej(Object.assign(new Error('x'), { name: 'AbortError' })));
      })) as any;
    await expect(c.chat('s', 'u', 5)).rejects.toMatchObject({ reason: 'timeout' });
  }, 5000);

  it('limits concurrency and rejects when the queue is full', async () => {
    const c = make({ OLLAMA_MAX_CONCURRENT: '1', OLLAMA_MAX_QUEUE: '1' });
    const releases: Array<() => void> = [];
    let running = 0;
    let peak = 0;
    c.fetchImpl = (() =>
      new Promise((resolve) => {
        running += 1;
        peak = Math.max(peak, running);
        releases.push(() => {
          running -= 1;
          resolve({ ok: true, status: 200, json: async () => ({ message: { content: 'x' } }) });
        });
      })) as any;
    const a = c.chat('s', 'u', 5); // runs
    const b = c.chat('s', 'u', 5); // waits
    await Promise.resolve();
    await expect(c.chat('s', 'u', 5)).rejects.toMatchObject({ reason: 'queue_full' });
    expect(c.stats()).toMatchObject({ inFlight: 1, queued: 1, rejectedQueueFull: 1 });
    releases.shift()!();
    await a;
    await new Promise((r) => setImmediate(r));
    releases.shift()!();
    await b;
    expect(peak).toBe(1);
    expect(c.stats()).toMatchObject({ inFlight: 0, queued: 0, completed: 2 });
  });

  it('health reports reachability and whether the model is installed', async () => {
    const c = make({ OLLAMA_MODEL: 'm1' });
    c.fetchImpl = jest.fn().mockResolvedValue({ ok: true, json: async () => ({ models: [{ name: 'm1:latest' }] }) }) as any;
    await expect(c.health()).resolves.toEqual({ ok: true, modelInstalled: true });
    c.fetchImpl = jest.fn().mockRejectedValue(new Error('down')) as any;
    await expect(c.health()).resolves.toEqual({ ok: false, modelInstalled: false });
  });
});
