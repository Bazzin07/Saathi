import { request as httpRequest } from 'node:http';
import { spawn } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as pause } from 'node:timers/promises';

const chromePath = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

export async function withPage({chrome = chromePath, allow, forward}, work) {
  const profile = await mkdtemp(join(tmpdir(), 'saathi-appointment-'));
  const child = spawn(chrome, [
    '--headless=new', '--no-first-run', '--disable-background-networking',
    '--disable-component-update', '--disable-sync', '--disable-extensions',
    '--remote-debugging-port=0', '--remote-debugging-address=127.0.0.1',
    '--disable-quic', ...(forward
      ? ['--proxy-server=http://127.0.0.1:1', '--proxy-bypass-list=<-loopback>']
      : ['--no-proxy-server']), `--user-data-dir=${profile}`, 'about:blank'
  ], {stdio: 'ignore'});
  let stopped;
  child.once('error', error => { stopped = error; });
  const exited = new Promise(resolve => child.once('close', resolve));
  let socket;
  const pending = new Map();
  try {
    let port;
    for (let attempt = 0; attempt < 60 && !port; attempt++) {
      if (stopped || child.exitCode !== null) throw new Error('Browser failed to start.');
      try {
        port = Number((await readFile(join(profile, 'DevToolsActivePort'), 'utf8')).split('\n')[0]);
      } catch { await pause(100); }
    }
    if (!port) throw new Error('Browser startup timed out.');
    const [page] = await (await fetch(`http://127.0.0.1:${port}/json/list`, {
      signal: AbortSignal.timeout(3000)
    })).json();
    socket = new WebSocket(page.webSocketDebuggerUrl);
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Browser connection timed out.')), 3000);
      socket.onopen = () => { clearTimeout(timer); resolve(); };
      socket.onerror = () => { clearTimeout(timer); reject(new Error('Browser connection failed.')); };
    });
    let sequence = 0;
    function send(method, params = {}) {
      return new Promise((resolve, reject) => {
        const id = ++sequence;
        const timer = setTimeout(() => {
          pending.delete(id);
          reject(new Error('Browser command timed out.'));
        }, 3000);
        pending.set(id, (error, result) => {
          clearTimeout(timer);
          if (error) reject(new Error('Browser command failed.'));
          else resolve(result);
        });
        socket.send(JSON.stringify({id, method, params}));
      });
    }
    socket.onmessage = async ({data}) => {
      const event = JSON.parse(data);
      if (event.id) {
        const finish = pending.get(event.id);
        pending.delete(event.id);
        finish?.(event.error, event.result);
      } else if (event.method === 'Fetch.requestPaused') {
        const {requestId, request, resourceType} = event.params;
        let permitted = false;
        try { permitted = allow(request, resourceType); } catch {}
        try {
          if (permitted && forward) {
            const response = await forward(request);
            await send('Fetch.fulfillRequest', {requestId, ...response});
          } else if (permitted) {
            await send('Fetch.continueRequest', {requestId});
          } else {
            await send('Fetch.failRequest', {requestId, errorReason: 'BlockedByClient'});
          }
        } catch {
          try { await send('Fetch.failRequest', {requestId, errorReason: 'Failed'}); } catch {}
        }
      }
    };
    await send('Fetch.enable', {patterns: [{urlPattern: '*'}]});
    await send('Page.enable');
    async function evaluate(fn, payload) {
      const result = await send('Runtime.evaluate', {
        expression: `(${fn})(${JSON.stringify(payload) ?? 'undefined'})`,
        returnByValue: true
      });
      if (result.exceptionDetails) throw new Error('Portal layout unavailable.');
      return result.result.value;
    }
    async function until(fn, payload, attempts = 30) {
      for (let attempt = 0; attempt < attempts; attempt++) {
        try {
          const value = await evaluate(fn, payload);
          if (value) return value;
        } catch {}
        await pause(100);
      }
      throw new Error('Portal did not show the expected page.');
    }
    async function navigate(url) {
      const result = await send('Page.navigate', {url});
      if (result.errorText) throw new Error('Portal did not load.');
    }
    async function click(selector) {
      const point = await evaluate(target => {
        const control = document.querySelector(target);
        if (!control || control.disabled || control.hidden) return null;
        control.scrollIntoView({block: 'center'});
        const bounds = control.getBoundingClientRect();
        return {x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2};
      }, selector);
      if (!point) throw new Error('Browser control is unavailable.');
      for (const type of ['mousePressed', 'mouseReleased']) {
        await send('Input.dispatchMouseEvent', {type, ...point, button: 'left', clickCount: 1});
      }
    }
    return await work({evaluate, until, navigate, click});
  } finally {
    socket?.close();
    child.kill();
    if (await Promise.race([exited.then(() => false), pause(1500, true)])) {
      child.kill('SIGKILL');
      await exited;
    }
    await rm(profile, {recursive: true, force: true, maxRetries: 3, retryDelay: 100});
  }
}

// Chromium may retry a navigation POST after an empty response. Keep it
// paused and forward the approved form body using a single HTTP request.
function forwardPortalRequest({url, method, postData}) {
  return new Promise((resolve, reject) => {
    const target = new URL(url);
    const request = httpRequest(target, {
      method, agent: false, signal: AbortSignal.timeout(2500),
      headers: method === 'POST' ? {'Content-Type': 'application/x-www-form-urlencoded',
        'Content-Length': Buffer.byteLength(postData)} : {}
    }, response => {
      const chunks = [];
      let size = 0;
      response.on('data', chunk => {
        size += chunk.length;
        if (size > 262144) response.destroy(new Error('Portal response too large.'));
        else chunks.push(chunk);
      });
      response.on('error', reject);
      response.on('end', () => {
        if (response.statusCode !== 200) return reject(new Error('No portal confirmation page.'));
        resolve({responseCode: 200, body: Buffer.concat(chunks).toString('base64'),
          responseHeaders: [
            {name: 'Content-Type', value: 'text/html; charset=utf-8'},
            {name: 'Content-Security-Policy', value: "default-src 'none'"}
          ]});
      });
    });
    request.on('error', reject);
    request.end(method === 'POST' ? postData : undefined);
  });
}

// The operator supplies the reviewed portal mapping. The model receives neither
// browser commands nor endpoint addresses.
export function browserBooking({chrome, portal, resolveProfile}) {
  const origin = new URL(portal.origin);
  if (origin.username || origin.password || origin.protocol !== 'http:' ||
      origin.hostname !== '127.0.0.1') {
    throw new Error('The appointment preview requires a loopback HTTP portal.');
  }
  function endpoint(path) {
    const result = new URL(path, origin);
    if (result.origin !== origin.origin) throw new Error('Portal route crosses origins.');
    return result.href;
  }
  function allowedRead(url, current, work) {
    return withPage({chrome, forward: forwardPortalRequest, allow: (req, type) =>
      current() && type === 'Document' && req.method === 'GET' && req.url === url}, work);
  }
  return {
    async find(criteria, current) {
      const url = endpoint(portal.search(criteria));
      return allowedRead(url, current, async page => {
        await page.navigate(url);
        return page.until(portal.readQuote);
      });
    },
    async submit(op, authorize, canFill) {
      const url = endpoint(portal.form(op.quote));
      const action = endpoint(portal.action);
      let snapshot;
      return withPage({chrome, forward: forwardPortalRequest, allow(request, type) {
        if (type !== 'Document') return false;
        if (request.url === url && request.method === 'GET') return canFill();
        return request.url === action && request.method === 'POST' && snapshot &&
          typeof request.postData === 'string' && request.postData.length <= 8192 &&
          portal.matchesSubmission(request.postData, snapshot, op) && authorize(snapshot);
      }}, async page => {
        await page.navigate(url);
        snapshot = await page.until(portal.readQuote);
        if (!canFill(snapshot)) return null;
        const profile = await resolveProfile(op.owner);
        if (!profile || !canFill(snapshot)) return null;
        await page.evaluate(portal.submitForm, {profile, operation: op.id});
        return page.until(portal.readReceipt);
      });
    },
    async status(operation, current) {
      const url = endpoint(portal.status(operation));
      return allowedRead(url, current, async page => {
        await page.navigate(url);
        return page.until(portal.readReceipt);
      });
    }
  };
}
