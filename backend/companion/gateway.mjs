import {
  guideForSource,
  inspectPublicPortal,
} from '../appointment/public_portals.mjs';
import { localSpeech } from './speech.mjs';
import { appointmentBridge } from './appointments.mjs';
import { createServer } from 'node:https';
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { isIPv4 } from 'node:net';
import { pathToFileURL } from 'node:url';
import { converse, validTurn } from './model.mjs';
import {
  publicCategory,
  publicHospitalSearch,
  publicLocality,
} from '../appointment/hospital_search.mjs';

export function credentials(host) {
  if (
    !isIPv4(host) ||
    !/^(?:127\.0\.0\.1$|10\.|172\.(?:1[6-9]|2\d|3[01])\.|192\.168\.)/.test(host)
  )
    throw Error('Choose the private Wi-Fi address of this computer.');
  const pem = execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:prime256v1',
      '-noenc',
      '-days',
      '30',
      '-subj',
      '/CN=Saathi',
      '-addext',
      'subjectAltName=IP:' + host,
      '-keyout',
      '-',
    ],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
  );
  const split = pem.indexOf('-----BEGIN CERTIFICATE');
  if (split < 1) throw Error('Certificate unavailable');
  return {
    key: pem.slice(0, split),
    cert: pem.slice(split),
    token: randomBytes(32).toString('hex'),
  };
}

export function gateway(
  { key, cert, token },
  {
    model = converse,
    directory = publicHospitalSearch(),
    appointments = null,
    portal = inspectPublicPortal,
  } = {},
) {
  const auth = Buffer.from('Bearer ' + token);
  // Bind fallback audio to the most recent generated caption, never to a
  // user prompt, tool output, review or arbitrary client-provided text.
  let captionHash;
  const portalChecks = new Map();
  const digest = (text) => createHash('sha256').update(text).digest('hex');
  let busy = 0,
    sequence = 0;
  const server = createServer(
    { key, cert, minVersion: 'TLSv1.2', maxHeaderSize: 4096 },
    async (req, res) => {
      const reply = (code, data = {}) => {
        if (res.destroyed || res.writableEnded) return;
        res.writeHead(code, {
          'Content-Type': 'application/json',
          'Cache-Control': 'no-store',
        });
        res.end(JSON.stringify(data));
      };
      const actual = Buffer.from(req.headers.authorization ?? '');
      if (actual.length !== auth.length || !timingSafeEqual(actual, auth))
        return reply(401);
      if (
        req.method !== 'POST' ||
        ![
          '/turn',
          '/directory',
          '/appointment',
          '/speech',
          '/portal-info',
        ].includes(req.url) ||
        req.headers.origin ||
        req.headers['content-type']?.split(';')[0] !== 'application/json'
      )
        return reply(404);
      const size = Number(req.headers['content-length']);
      if (!Number.isInteger(size) || size < 2 || size > 56000)
        return reply(413);
      if (busy >= 3) return reply(429);
      busy++;
      const id = ++sequence,
        start = Date.now(),
        controller = new AbortController();
      res.on('close', () => controller.abort());
      try {
        const bytes = [];
        for await (const chunk of req) bytes.push(chunk);
        let input;
        try {
          input = JSON.parse(Buffer.concat(bytes).toString());
        } catch {
          return reply(400);
        }
        if (req.url === '/speech') {
          if (
            typeof input?.text !== 'string' ||
            digest(input.text) !== captionHash
          )
            return reply(403);
          return reply(200, await localSpeech(input, controller.signal));
        }
        captionHash = undefined;
        if (req.url === '/portal-info') {
          if (typeof input?.id !== 'string' || Object.keys(input).length !== 1)
            return reply(400);
          const prior = portalChecks.get(input.id);
          if (prior && Date.now() - prior.at < 60000)
            return reply(200, prior.info);
          const info = await portal(input.id, { signal: controller.signal });
          if (
            info.state !== 'unsupported' &&
            !controller.signal.aborted &&
            ['ors', 'national-museum-delhi'].includes(input.id)
          ) {
            portalChecks.set(input.id, { at: Date.now(), info });
          }
          return reply(info.state === 'unsupported' ? 404 : 200, info);
        }
        if (req.url === '/appointment') {
          if (!appointments) return reply(200, { state: 'bookingDisabled' });
          return reply(200, await appointments.run(input, controller.signal));
        }
        if (req.url === '/directory') {
          if (
            !publicLocality(input?.locality) ||
            Object.keys(input).some(
              (key) => !['locality', 'category'].includes(key),
            ) ||
            (input.category !== undefined && !publicCategory(input.category))
          )
            return reply(400);
          appointments?.invalidate();
          const registry = appointments?.candidates;
          const revision = registry?.begin();
          const result = await directory(input.locality, {
            signal: controller.signal,
            category: input.category,
          });
          console.log(
            'Directory',
            id,
            result.state,
            result.sources?.length ?? 0,
          );
          const mapped =
            registry?.associate(
              result,
              input.locality,
              input.category,
              revision,
            ) ?? result;
          if (
            mapped.state === 'directoryResults' &&
            Array.isArray(mapped.sources)
          ) {
            mapped.sources = mapped.sources.map(
              ({ guide: ignored, ...row }) => {
                const guide = guideForSource(row.url);
                return guide ? { ...row, guide } : row;
              },
            );
          }
          return reply(200, mapped);
        }
        if (!validTurn(input)) return reply(400);
        appointments?.invalidate();
        const result = await model(input, controller.signal);
        if (
          id === sequence &&
          result.kind === 'chat' &&
          result.reply &&
          !controller.signal.aborted
        ) {
          captionHash = digest(result.reply.trim());
        }
        if (appointments) result.portal = true;
        console.log(
          'Ollama',
          id,
          result.kind,
          'history',
          input.history.length,
          'ms',
          Date.now() - start,
        );
        reply(200, result);
      } catch {
        console.log('Unavailable', id, Date.now() - start);
        reply(503);
      } finally {
        busy--;
      }
    },
  );
  server.requestTimeout = 10000;
  server.headersTimeout = 8000;
  server.maxConnections = 10;
  return server;
}

// Pair one USB-authorized debug install. No secrets on the command line or in the APK.
if (
  process.argv[1] &&
  pathToFileURL(process.argv[1]).href === import.meta.url
) {
  const host = process.argv[2] || '127.0.0.1';
  const identity = credentials(host),
    port = 8794;
  const server = gateway(identity, { appointments: await appointmentBridge() });
  server.listen(port, host, () => {
    const input = JSON.stringify({
      host,
      port,
      cert: identity.cert,
      token: identity.token,
    });
    try {
      execFileSync(
        'adb',
        [
          'shell',
          '-T',
          "run-as com.saathi.winter.saathi_mobile sh -c 'umask 077 && mkdir -p no_backup && cat > no_backup/pair.new && mv no_backup/pair.new no_backup/companion.json'",
        ],
        { input, timeout: 8000 },
      );
      console.log('Paired private companion on port', port);
    } catch {
      server.close();
      process.exitCode = 1;
      console.error('Pairing failed. Connect one authorized debug phone.');
      return;
    }
    if (process.argv.includes('--open')) {
      try {
        execFileSync(
          'adb',
          [
            'shell',
            'am',
            'start',
            '-n',
            'com.saathi.winter.saathi_mobile/.MainActivity',
          ],
          { timeout: 8000 },
        );
      } catch {
        console.error('Pairing succeeded. Open Saathi on the phone.');
      }
    }
  });
}
