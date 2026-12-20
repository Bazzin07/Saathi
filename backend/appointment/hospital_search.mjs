import { isIP } from 'node:net';

function searchEndpoint(origin) {
  try {
    const url = new URL(origin);
    if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1' ||
        url.username || url.password || url.search || url.hash || url.pathname !== '/') return null;
    return new URL('/search', url);
  } catch {
    return null;
  }
}
const maxResponseBytes = 256 * 1024;

export function publicLocality(value) {
  if (typeof value !== 'string' || value.length > 64) return '';
  const locality = value.normalize('NFKC').trim().replace(/ +/g, ' ');
  if (/^[1-9][0-9]{5}$/.test(locality)) return locality;
  if (!/^[\p{L}\p{M}]+(?:[ -][\p{L}\p{M}]+){0,5}$/u.test(locality)) return '';
  if (/(?:^| )(?:house|flat|street|road|lane|block|tower|sector|patient|doctor|pain|fever|गली|मकान|बुखार)(?: |$)/iu.test(locality)) return '';
  return locality;
}

// The field carries a short public service category, never a transcript,
// patient name, health history, address, or model-generated search query.
export function publicCategory(value) {
  if (typeof value !== 'string' || value.length > 56) return '';
  const category = value.normalize('NFKC').trim().replace(/ +/g, ' ');
  if (!/^[\p{L}\p{M}]+(?:[ -][\p{L}\p{M}]+){0,4}$/u.test(category)) return '';
  if (/\b(?:my|mine|his|her|our|patient|pain|fever|diagnosis|name|mr|mrs|address|street|road|phone|password|otp|near|nearby|book|find|search)\b|मेरे|मेरा|मुझे|दर्द|बुखार|पता|पासवर्ड|बुको|ढूँढो/iu.test(category)) return '';
  return category;
}

function sourceLink(raw) {
  if (typeof raw !== 'string' || raw.length > 2048) return null;
  try {
    const url = new URL(raw);
    const host = url.hostname;
    if (url.protocol !== 'https:' || url.username || url.password || url.port ||
        !host.includes('.') || isIP(host) || /\.(?:localhost|local|internal|test|invalid)\.?$/i.test(host)) return null;
    url.hash = '';
    return url;
  } catch {
    return null;
  }
}

async function boundedBody(response) {
  if (!response.body) throw new Error('Missing search response');
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let bytes = 0;
  let body = '';
  try {
    while (true) {
      const {done, value} = await reader.read();
      if (done) return body + decoder.decode();
      bytes += value.byteLength;
      if (bytes > maxResponseBytes) throw new Error('Search response too large');
      body += decoder.decode(value, {stream: true});
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export function publicHospitalSearch({
  origin = process.env.SAATHI_SEARXNG_ORIGIN ?? 'http://127.0.0.1:8888',
  request = fetch, clock = Date.now
} = {}) {
  const endpoint = searchEndpoint(origin);
  let previous = -Infinity;
  let remaining = 40;
  let windowStart = -Infinity;
  return async (value, {signal, category = ''} = {}) => {
    const locality = publicLocality(value);
    if (!locality) return {state: 'directoryLocality'};
    const filter = publicCategory(category);
    if (category !== '' && !filter) return {state: 'directoryInvalidCategory'};
    if (!endpoint) return {state: 'directoryDisabled'};
    const now = clock();
    if (now - windowStart >= 60000) { windowStart = now; remaining = 40; }
    if (signal?.aborted || !remaining || now - previous < 1500) return {state: 'directoryUnavailable'};
    previous = now;
    remaining--;
    const query = `${filter || 'hospitals'} in ${locality} India`;
    const url = new URL(endpoint);
    url.search = new URLSearchParams({q: query, language: 'en-IN', format: 'json', categories: 'general'}).toString();
    try {
      const response = await request(url, {
        headers: {Accept: 'application/json'},
        redirect: 'error',
        signal: signal ? AbortSignal.any([signal, AbortSignal.timeout(5000)]) : AbortSignal.timeout(5000)
      });
      if (!response.ok) return {state: 'directoryUnavailable'};
      const result = JSON.parse(await boundedBody(response));
      const rows = result?.results;
      if (!Array.isArray(rows) ||
          (!rows.length && Array.isArray(result.unresponsive_engines) && result.unresponsive_engines.length)) {
        return {state: 'directoryUnavailable'};
      }
      const seen = new Set();
      const sources = [];
      for (const row of rows.slice(0, 12)) {
        const link = sourceLink(row?.url);
        const title = typeof row?.title === 'string' && row.title.length <= 500 ?
          row.title.replace(/<[^>]*>/g, '').replace(/[\p{Cc}\p{Cf}]/gu, '').trim().slice(0, 160) : '';
        if (!link || !title || seen.has(link.href)) continue;
        seen.add(link.href);
        sources.push({title, publisher: link.hostname, url: link.href});
        if (sources.length === 5) break;
      }
      return sources.length ? {state: 'directoryResults', locality, sources, checkedAt: new Date(clock()).toISOString()} :
        {state: 'directoryEmpty', locality};
    } catch {
      return {state: 'directoryUnavailable'};
    }
  };
}
