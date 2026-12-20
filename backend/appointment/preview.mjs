import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { AppointmentOrchestrator, localModel } from './orchestrator.mjs';
import { browserBooking } from './browser.mjs';
import { openLedger } from './ledger.mjs';

const files = {
  '/': ['./preview.html', 'text/html'],
  '/preview.js': ['./preview.js', 'text/javascript'],
  '/speech.js': ['../../mobile/web/saathi_offline_speech.js', 'text/javascript']
};

export async function startPreview(orchestrator, {port = 0, owner = randomUUID()} = {}) {
  const server = createServer(async (req, res) => {
    const origin = `http://127.0.0.1:${server.address().port}`;
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'self'; connect-src 'self'; style-src 'unsafe-inline'; form-action 'none'; frame-ancestors 'none'");
    if (req.headers.host !== new URL(origin).host) return res.writeHead(403).end();
    if (req.method === 'GET' && Object.hasOwn(files, req.url)) {
      const [file, mime] = files[req.url];
      return res.writeHead(200, {'Content-Type': `${mime}; charset=utf-8`})
        .end(await readFile(new URL(file, import.meta.url)));
    }
    if (req.method !== 'POST' || req.headers.origin !== origin ||
        req.headers['content-type'] !== 'application/json' || req.url !== '/appointment') {
      return res.writeHead(404).end();
    }
    try {
      const length = Number(req.headers['content-length']);
      if (!Number.isSafeInteger(length) || length < 2 || length > 4096) {
        return res.writeHead(400).end();
      }
      let input = '';
      req.setEncoding('utf8');
      for await (const chunk of req) input += chunk;
      const {action, session, text, review} = JSON.parse(input);
      let result;
      switch (action) {
        case 'open': result = {session: orchestrator.open(owner)}; break;
        case 'turn': result = await orchestrator.turn(session, text); break;
        case 'approve': result = await orchestrator.approve(session, review); break;
        case 'status': result = await orchestrator.status(session); break;
        case 'end': orchestrator.end(session); result = {state: 'ended'}; break;
        default: return res.writeHead(400).end();
      }
      res.writeHead(200, {'Content-Type': 'application/json'}).end(JSON.stringify(result));
    } catch {
      res.writeHead(503, {'Content-Type': 'application/json'})
        .end(JSON.stringify({state: 'unavailable', message: 'The appointment service is unavailable.'}));
    }
  });
  await new Promise((ready, reject) => {
    server.once('error', reject);
    server.listen(port, '127.0.0.1', ready);
  });
  return server;
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  const adapter = process.env.SAATHI_APPOINTMENT_ADAPTER;
  const ledgerPath = process.env.SAATHI_APPOINTMENT_LEDGER;
  if (!adapter || !ledgerPath) {
    throw new Error('Set SAATHI_APPOINTMENT_ADAPTER and SAATHI_APPOINTMENT_LEDGER to approved local paths.');
  }
  const configuration = (await import(pathToFileURL(resolve(adapter)))).default;
  if (typeof configuration.owner !== 'string' || !configuration.owner.trim()) {
    throw new Error('The local adapter must define a stable owner ID for recovery.');
  }
  const ledger = openLedger(ledgerPath);
  const orchestrator = new AppointmentOrchestrator({
    model: localModel(), booking: browserBooking(configuration), ledger
  });
  const server = await startPreview(orchestrator, {port: 8792, owner: configuration.owner});
  console.log(`Appointment preview at http://127.0.0.1:${server.address().port}`);
}
