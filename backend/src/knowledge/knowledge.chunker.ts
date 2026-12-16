/**
 * Turns the markdown knowledge files into small, searchable chunks and keeps
 * anything that looks like a secret or personal data out of the index.
 */
export interface Chunk {
  id: string;
  source: string; // file name
  heading: string;
  text: string;
}

const MAX_CHARS = 900;

/** Patterns that must never be indexed. */
const SECRET_PATTERNS: RegExp[] = [
  /\bsk-[A-Za-z0-9_-]{16,}/, // API keys
  /\bAKIA[0-9A-Z]{16}\b/, // AWS access keys
  /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\./, // JWTs
  /\b(?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?):\/\/\S+/i, // connection strings
  /\b(?:api[_ -]?key|secret|password|passwd|token)\s*[:=]\s*\S{6,}/i,
  /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/, // e-mail addresses
  /(?<!\d)(?:\+?91[\s-]?)?[6-9]\d{9}(?!\d)/, // Indian mobile numbers
  /-----BEGIN [A-Z ]*PRIVATE KEY-----/,
];

export function containsSecret(text: string): boolean {
  return SECRET_PATTERNS.some((re) => re.test(text));
}

export function chunkMarkdown(source: string, markdown: string): Chunk[] {
  const out: Chunk[] = [];
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');
  let title = '';
  let heading = '';
  let buf: string[] = [];

  const flush = () => {
    const body = buf.join('\n').trim();
    buf = [];
    if (!body) return;
    const label = [title, heading].filter(Boolean).join(' / ');
    // Split long sections on paragraph borders.
    const paras = body.split(/\n{2,}/);
    let cur = '';
    const emit = (t: string) => {
      const text = `${label}\n${t}`.trim();
      out.push({ id: `${source}#${out.length}`, source, heading: label, text });
    };
    for (const p of paras) {
      if (cur && (cur + '\n\n' + p).length > MAX_CHARS) {
        emit(cur);
        cur = p;
      } else {
        cur = cur ? `${cur}\n\n${p}` : p;
      }
    }
    if (cur) emit(cur);
  };

  for (const line of lines) {
    const h1 = /^#\s+(.+)/.exec(line);
    const h2 = /^##\s+(.+)/.exec(line);
    if (h1) {
      flush();
      title = h1[1].trim();
      heading = '';
    } else if (h2) {
      flush();
      heading = h2[1].trim();
    } else {
      buf.push(line);
    }
  }
  flush();
  return out;
}
