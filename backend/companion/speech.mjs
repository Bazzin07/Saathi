import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Only use a locally installed voice. Never put the caption into arguments,
// a shell command, a persistent cache or a network speech service.
export async function localSpeech({ text, locale }, signal) {
  if (
    process.platform !== 'darwin' ||
    !['hi-IN', 'en-IN'].includes(locale) ||
    typeof text !== 'string' ||
    !text.trim() ||
    text.length > 1000 ||
    /[\x00-\x08\x0b-\x1f]|\[\[|\]\]/u.test(text)
  )
    throw Error('Unsupported speech');
  const folder = await mkdtemp(join(tmpdir(), 'saathi-play-'));
  const file = join(folder, 'clip.m4a');
  try {
    await new Promise((resolve, reject) => {
      const child = execFile(
        '/usr/bin/say',
        [
          '-v',
          locale === 'hi-IN'
            ? 'Lekha (Hindi (India))'
            : 'Tara (English (India))',
          '--file-format=m4af',
          '--data-format=aac@22050',
          '--bit-rate=48000',
          '-o',
          file,
        ],
        { signal, timeout: 7000, maxBuffer: 4096 },
        (err) => (err ? reject(err) : resolve()),
      );
      child.stdin.on('error', reject);
      child.stdin.end(text.replace(/\s+/g, ' '));
    });
    const { size } = await stat(file);
    if (size < 64 || size > 964096) throw Error('Invalid audio');
    return { audio: (await readFile(file)).toString('base64') };
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}
