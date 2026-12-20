import { withPage } from './browser.mjs';

// Reviewed public entry pages. Identifiers and destinations are code-owned.
// Extract only page identity and whether its public form is visible.
const portals = new Map([
  [
    'ors',
    {
      label: 'ORS Patient Portal',
      url: 'https://ors.gov.in/orsportal/',
      sources: ['https://ors.gov.in/orsportal/', 'https://ors.gov.in/'],
      read: () => {
        const heading = document.querySelector('h1')?.textContent?.trim();
        return heading === 'ORS Patient Portal' ||
          document.title.trim() === 'ORS Patient Portal'
          ? 'officialEntry'
          : null;
      },
    },
  ],
  [
    'national-museum-delhi',
    {
      label: 'National Museum, New Delhi',
      url: 'https://nationalmuseumindia.gov.in/en/online-ticket-booking',
      sources: [
        'https://nationalmuseumindia.gov.in/en/online-ticket-booking',
        'https://nationalmuseumindia.gov.in/en/plan-your-visit',
        'https://nationalmuseumindia.gov.in/en/visiting',
      ],
      read: () => {
        const booking = [...document.querySelectorAll('h1,h2,h3,h4')].some(
          (heading) => heading.textContent.trim() === 'Online Ticket Booking',
        );
        const inputs = document.querySelectorAll('input');
        if (!booking) return null;
        return inputs.length > 1 ? 'publicForm' : 'officialEntry';
      },
    },
  ],
]);

export function guideForSource(source) {
  for (const [id, portal] of portals) {
    if (portal.sources.includes(source)) return id;
  }
  return undefined;
}

async function readDocument(response) {
  if (
    !response.ok ||
    response.redirected ||
    !response.body ||
    !/^text\/html(?:\s*;|$)/i.test(response.headers.get('content-type') ?? '')
  ) {
    throw Error('Public portal did not provide a direct HTML page.');
  }
  const reader = response.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) return Buffer.concat(chunks).toString('base64');
      size += value.byteLength;
      if (size > 512 * 1024)
        throw Error('Public portal response is too large.');
      chunks.push(value);
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
}

// Chromium receives inert HTML. Node makes the sole external request. No
// credentials, redirects, form writes, third-party scripts or external URLs
// from the model, handset or document can continue from this worker.
export async function inspectPublicPortal(
  id,
  { signal, request = fetch, page = withPage } = {},
) {
  const portal = portals.get(id);
  if (!portal) return { state: 'unsupported' };
  const { label, url } = portal;
  const deadline = AbortSignal.timeout(6500);
  const active = signal ? AbortSignal.any([signal, deadline]) : deadline;
  try {
    const response = await request(url, {
      method: 'GET',
      redirect: 'error',
      credentials: 'omit',
      signal: active,
      headers: { Accept: 'text/html' },
    });
    const body = await readDocument(response);
    active.throwIfAborted();
    const state = await page(
      {
        allow: (req, type) =>
          !active.aborted &&
          type === 'Document' &&
          req.method === 'GET' &&
          req.url === url,
        forward: async () => ({
          responseCode: 200,
          body,
          responseHeaders: [
            { name: 'Content-Type', value: 'text/html; charset=utf-8' },
            {
              name: 'Content-Security-Policy',
              value:
                "default-src 'none'; form-action 'none'; base-uri 'none'; sandbox",
            },
          ],
        }),
      },
      async (session) => {
        await session.navigate(url);
        return session.until(portal.read, undefined, 6);
      },
    );
    active.throwIfAborted();
    if (!['publicForm', 'officialEntry'].includes(state))
      throw Error('Unrecognized portal.');
    return { state, label, url, checkedAt: new Date().toISOString() };
  } catch {
    return { state: 'unverified', label, url };
  }
}
