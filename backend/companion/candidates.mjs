import { randomUUID } from 'node:crypto';
import {
  publicCategory,
  publicLocality,
} from '../appointment/hospital_search.mjs';

function sourceUrl(value) {
  try {
    const url = new URL(value);
    if (url.protocol !== 'https:' || url.username || url.password || url.port)
      return null;
    url.hash = '';
    return url.href;
  } catch {
    return null;
  }
}

const key = (value) =>
  value.normalize('NFKC').toLocaleLowerCase('en-IN').trim();
const label = (value) =>
  typeof value === 'string' &&
  value.trim() &&
  value.length <= 120 &&
  !/[\p{Cc}\p{Cf}<>]/u.test(value);

// The operator maps exact source URLs at startup. Copy only verified facility
// criteria into the browser adapter. A public search never grants write access.
export function candidateRegistry(entries = [], now = Date.now) {
  if (!Array.isArray(entries) || entries.length > 200)
    throw Error('Invalid candidate registry');
  const rules = entries.map((entry) => {
    const url = sourceUrl(entry.source),
      locality = publicLocality(entry.locality);
    const categories = entry.categories ?? [];
    if (
      !url ||
      !locality ||
      !label(entry.site) ||
      !label(entry.department) ||
      !Array.isArray(categories) ||
      !categories.every((value) => publicCategory(value))
    ) {
      throw Error('Invalid candidate mapping');
    }
    return {
      url,
      locality,
      site: entry.site,
      department: entry.department,
      categories,
      provider: entry.provider,
    };
  });
  let offered = new Map(),
    revision = 0;
  return {
    begin() {
      offered = new Map();
      return ++revision;
    },
    associate(result, locality, category, current) {
      if (
        current !== revision ||
        result?.state !== 'directoryResults' ||
        !Array.isArray(result.sources)
      )
        return result;
      return {
        ...result,
        sources: result.sources.slice(0, 5).map((row) => {
          const { candidate: ignored, ...source } = row;
          const hits = rules.filter(
            (rule) =>
              rule.url === sourceUrl(source.url) &&
              key(rule.locality) === key(locality) &&
              (!category ||
                rule.categories.some((value) => key(value) === key(category))),
          );
          if (hits.length !== 1) return source;
          const id = randomUUID(),
            rule = hits[0];
          offered.set(id, {
            site: rule.site,
            department: rule.department,
            source: rule.url,
            provider: rule.provider,
            expires: now() + 120000,
          });
          return { ...source, candidate: id };
        }),
      };
    },
    select(id) {
      const value = offered.get(id);
      if (!value || value.expires <= now()) return null;
      const { site, department, source, provider } = value;
      return { site, department, source, provider };
    },
  };
}
