import { literalWindow, validWindow } from './window.mjs';
import { randomUUID } from 'node:crypto';
import { publicLocality } from './hospital_search.mjs';
import { appointmentSystemContext } from './role_context.mjs';

const words = text => text.normalize('NFKC').toLowerCase()
  .replace(/[^\p{L}\p{M}\p{N}]+/gu, ' ').trim();

const criteriaFields = ['site', 'when', 'department'];

function clarification(criteria = {}) {
  return {state: 'clarify', field: !criteria.site ? 'site' : !criteria.when ? 'when' : 'change'};
}

// A leading "no," can introduce a replacement. A negation within the
// request or alternative values need clarification before a lookup.
function replacement(text) {
  const candidate = text.trim().replace(/^(?:no|nahi|nahin|nahiin|नहीं|नही)\s*[,।:—]\s*/iu, '');
  const tokens = words(candidate).split(' ');
  const ambiguous = tokens.some(token =>
    ['no', 'not', 'cancel', 'or', 'nahi', 'nahin', 'nahiin', 'mat', 'ya', 'नहीं', 'नही', 'मत', 'या', 'रद्द'].includes(token));
  return ambiguous ? '' : candidate;
}

// These short forms are complete as written. Keep the incoming script
// when the model would transliterate a name or classify a date as unclear.
function explicitCriteria(input) {
  const site = input.match(/^(?:मुझे\s+)?([\p{L}\p{M}\p{N}]+(?:\s+[\p{L}\p{M}\p{N}]+){0,7}\s+(?:अस्पताल|हॉस्पिटल))\s+में\s+(?:अपॉइंटमेंट|अपॉइंटमेन्ट|मुलाकात)/u);
  const when = input.match(/^(?:(?:सोमवार|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवार|रविवार|आज|कल)\s+(?:सुबह|दोपहर|शाम)|(?:somvaar|mangalvaar|budhvaar|guruvaar|shukravaar|shanivaar|ravivaar|aaj|kal)\s+(?:subah|dopahar|shaam))\s*[.।]?$/iu);
  if (site) return {site: site[1]};
  if (when) return {when: input.replace(/[.।]$/u, '').trim()};
  return {};
}

const isQuote = q => q && ['slot', 'site', 'department', 'start', 'fee'].every(
  key => typeof q[key] === 'string' && q[key].trim() && q[key].length <= 160
) && (q.clinician == null || (typeof q.clinician === 'string' && q.clinician.trim() && q.clinician.length <= 160));
// Extensions such as check-out or party size must survive the exact review.
export function bookingTerms(quote) {
  if (quote?.terms === undefined) return [];
  if (!Array.isArray(quote.terms) || quote.terms.length > 8) return null;
  const used = new Set();
  for (const entry of quote.terms) {
    if (!entry || Object.keys(entry).sort().join(',') !== 'label,value' ||
        ![entry.label,entry.value].every((line, i) =>
          typeof line === 'string' && line.trim() === line && line.length > 0 &&
          line.length <= (i === 0 ? 40 : 160) && !/[\p{Cc}\p{Cf}<>]|https?:/iu.test(line)) ||
        used.has(words(entry.label))) return null;
    used.add(words(entry.label));
  }
  return quote.terms.map(({label,value}) => ({label,value}))
    .sort((a,b) => a.label.localeCompare(b.label));
}

const matches = (a, b) => isQuote(a) && isQuote(b) && a.clinician === b.clinician &&
  bookingTerms(a) !== null && bookingTerms(b) !== null &&
  JSON.stringify(bookingTerms(a)) === JSON.stringify(bookingTerms(b)) &&
  ['slot', 'site', 'department', 'start', 'fee'].every(key => a[key] === b[key]);

function matchesSelection(quote, selection) {
  return isQuote(quote) && quote.route === undefined && bookingTerms(quote) !== null &&
    (!selection || words(quote.site) === words(selection.site) &&
      words(quote.department) === words(selection.department));
}

function publicOffer(quote, id) {
  return {
    id, site:quote.site, department:quote.department, clinician:quote.clinician,
    start:quote.start, fee:quote.fee, terms:bookingTerms(quote),
  };
}

export class AppointmentOrchestrator {
  constructor({model, booking, providers = new Map(), ledger, directory, now = Date.now}) {
    Object.assign(this, {model, booking, providers, ledger, directory, now});
    this.sessions = new Map();
  }

  bookingFor(provider) {
    return provider == null ? this.booking : this.providers.get(provider);
  }

  open(owner) {
    const id = randomUUID();
    this.sessions.set(id, {owner, active: true, version: 0, criteria: {}});
    return id;
  }

  session(id) {
    const session = this.sessions.get(id);
    if (!session?.active) throw new Error('Start a new appointment session.');
    return session;
  }

  end(id) {
    this.sessions.get(id)?.directoryRequest?.abort();
    this.sessions.delete(id);
  }

  async discover(id, locality) {
    const session = this.session(id);
    if (!session.directoryPending || !this.directory) return {state: 'directoryUnavailable'};
    if (!publicLocality(locality)) return {state: 'directoryLocality'};
    session.directoryRequest?.abort();
    const controller = new AbortController();
    session.directoryRequest = controller;
    const version = ++session.version;
    try {
      const outcome = await this.directory(locality, {signal: controller.signal});
      return this.sessions.has(id) && session.version === version ? outcome : {state: 'ended'};
    } finally {
      if (session.directoryRequest === controller) session.directoryRequest = undefined;
    }
  }

  select(id, choice, mode, when) {
    const session = this.session(id);
    if (!this.bookingFor(choice.provider)) return {state: 'unsupported'};
    session.version++;
    session.review = undefined;
    session.offers = undefined;
    session.selection = choice;
    session.mode = mode;
    session.criteria = {site:choice.site, department:choice.department};
    if (!validWindow(when)) return clarification(session.criteria);
    session.criteria.when = when;
    return this.lookup(id, session);
  }

  async turn(id, text) {
    const session = this.session(id);
    if (typeof text !== 'string' || !text.trim() || text.length > 500) {
      throw new Error('Enter a request of up to 500 characters.');
    }
    const version = ++session.version;
    session.review = undefined;
    session.availability = undefined;
    session.offers = undefined;
    session.directoryPending = false;
    session.directoryRequest?.abort();
    const current = () => this.sessions.has(id) && version === session.version;
    const input = replacement(text);
    if (!input) {
      session.criteria = session.selection ? {site:session.selection.site, department:session.selection.department} : {};
      return clarification();
    }
    if (/^check (?:my (?:booking|appointment) status|the status of my (?:booking|appointment))$/.test(words(input))) {
      return this.status(id);
    }
    const proposal = await this.model.propose([input]);
    if (!current()) return {state: 'ended'};
    if (!proposal || Object.keys(proposal).sort().join(',') !== 'department,kind,site,when' ||
        !['search', 'clarify', 'status', 'discover'].includes(proposal.kind) ||
        !criteriaFields.every(key => typeof proposal[key] === 'string' && proposal[key].length <= 120)) {
      session.criteria = session.selection ? {site:session.selection.site, department:session.selection.department} : {};
      return clarification();
    }
    if (proposal.kind === 'discover') {
      if (!this.directory) return {state: 'directoryDisabled'};
      session.directoryPending = true;
      return {state: 'directoryLocality'};
    }
    const explicit = explicitCriteria(input);
    const when = literalWindow(input);
    if (when) explicit.when = when;
    if (proposal.kind === 'status' && !Object.keys(explicit).length) return this.status(id);
    if (proposal.kind === 'clarify' && !Object.keys(explicit).length) {
      const missing = clarification(session.criteria);
      if (missing.field === 'change') session.criteria = session.selection ? {site:session.selection.site, department:session.selection.department} : {};
      return missing;
    }
    const criteria = {...session.criteria};
    const normalizedInput = ` ${words(input)} `;
    let supplied = false;
    for (const key of criteriaFields) {
      if (session.selection && key !== 'when') continue;
      const literal = (explicit[key] ?? proposal[key]).trim();
      if (!literal) continue;
      const normalized = words(literal);
      if (!normalized || !normalizedInput.includes(` ${normalized} `)) {
        session.criteria = session.selection ? {site:session.selection.site, department:session.selection.department} : {};
        return clarification();
      }
      supplied = true;
      criteria[key] = literal;
    }
    session.criteria = criteria;
    if (!supplied || !criteria.site || !criteria.when) return clarification(criteria);
    return this.lookup(id, session);
  }

  async lookup(id, session) {
    const criteria = session.criteria;
    const version = session.version;
    const current = () => this.sessions.has(id) && version === session.version;
    const booking = this.bookingFor(session.selection?.provider);
    if (!booking) return {state: 'bookingDisabled'};
    const quote = await booking.find({kind: 'search', department: '', ...criteria}, current);
    if (!current()) return {state: 'ended'};
    if ((quote == null || quote.state === 'noSlots') && session.selection) return {state: 'noSlots'};
    if (Array.isArray(quote?.offers)) {
      if (!session.selection || quote.offers.length > 12 ||
          !quote.offers.every(offer => matchesSelection(offer, session.selection)) ||
          new Set(quote.offers.map(offer => offer.slot)).size !== quote.offers.length) {
        return {state:'unavailable'};
      }
      if (!quote.offers.length) return {state:'noSlots'};
      const checkedAt = this.now();
      const options = quote.offers.map(offer => [randomUUID(), structuredClone(offer)]);
      session.offers = {version, expires:checkedAt + 120000, options:new Map(options)};
      return {
        state:'choices', source:session.selection.source, checkedAt:new Date(checkedAt).toISOString(),
        offers: options.map(([id, offer]) => publicOffer(offer, id)),
      };
    }
    if (!matchesSelection(quote, session.selection)) {
      return {state: 'unavailable', message: 'I couldn’t verify an available appointment for that request.'};
    }
    if (session.mode === 'availability') {
      const checkedAt = this.now();
      session.availability = {quote, expires:checkedAt + 120000};
      return {state: 'availability', quote, source: session.selection?.source, checkedAt: new Date(checkedAt).toISOString()};
    }
    const review = {id: randomUUID(), quote, expires: this.now() + 120000};
    session.review = review;
    return {state: 'review', ...review};
  }

  async prepareOffer(id, offeredId) {
    const session = this.session(id);
    const offers = session.offers;
    const selected = offers?.options.get(offeredId);
    if (!selected || offers.version !== session.version || offers.expires <= this.now()) {
      return {state:'stale'};
    }
    session.review = undefined;
    session.offers = undefined;
    const version = ++session.version;
    const current = () => this.sessions.has(id) && session.version === version;
    const booking = this.bookingFor(session.selection?.provider);
    if (!booking) return {state:'unsupported'};
    const listed = await booking.find({kind:'search', ...session.criteria}, current);
    if (!current()) return {state:'ended'};
    const matchesSlot = Array.isArray(listed?.offers) && listed.offers.length <= 12
      ? listed.offers.filter(offer => offer?.slot === selected.slot) : [];
    if (matchesSlot.length !== 1 || !matches(selected, matchesSlot[0])) return {state:'changed'};
    const review = {id:randomUUID(), quote:structuredClone(matchesSlot[0]), expires:this.now() + 120000};
    session.review = review;
    return {state:'review', ...review};
  }

  async prepareAvailable(id) {
    const session = this.session(id);
    const earlier = session.availability;
    session.availability = undefined;
    session.review = undefined;
    if (!earlier || earlier.expires <= this.now() || !session.selection) return {state:'stale'};
    const version = ++session.version;
    const current = () => this.sessions.has(id) && version === session.version;
    const booking = this.bookingFor(session.selection.provider);
    if (!booking) return {state:'unsupported'};
    const quote = await booking.find({kind:'search', ...session.criteria}, current);
    if (!current()) return {state:'ended'};
    if (!matches(earlier.quote, quote)) return {state:'changed'};
    const review = {id:randomUUID(), quote, expires:this.now() + 120000};
    session.review = review;
    return {state:'review', ...review};
  }

  async approve(id, reviewId) {
    const session = this.session(id);
    const review = session.review;
    if (!review || review.id !== reviewId || review.expires <= this.now()) {
      return {state: 'stale'};
    }
    session.review = undefined;
    const version = session.version;
    const current = () => this.sessions.has(id) && version === session.version;
    const approved = () => current() && review.expires > this.now();
    const provider = session.selection?.provider;
    const booking = this.bookingFor(provider);
    if (!booking) return {state:'unsupported'};
    const op = {id: review.id, owner: session.owner, quote: review.quote, provider};
    let dispatched = false;
    try {
      const result = await booking.submit(op, fresh => {
        if (dispatched || !approved() || !matches(fresh, op.quote)) return false;
        // Persist before the first approved outbound booking request.
        if (!this.ledger.begin(op)) return false;
        dispatched = true;
        return true;
      }, fresh => approved() && (!fresh || matches(fresh, op.quote)));
      if (!dispatched) return {state: 'stale'};
      const verified = this.verify(op, result);
      return current() ? verified : {state: 'ended'};
    } catch {
      if (!dispatched) return {state: 'unavailable'};
      return current() ? {state: 'pending', operation: op.id} : {state: 'ended'};
    }
  }

  verify(op, receipt) {
    if (receipt?.operation !== op.id || typeof receipt.reference !== 'string' ||
        !receipt.reference.trim() || receipt.reference.length > 160 ||
        !matches(receipt.quote, op.quote)) return {state: 'pending', operation: op.id};
    this.ledger.confirm(op.id, receipt);
    return {state: 'confirmed', receipt};
  }

  async status(id, operation) {
    const session = this.session(id);
    const version = ++session.version;
    session.review = undefined;
    session.offers = undefined;
    session.directoryPending = false;
    session.directoryRequest?.abort();
    const current = () => this.sessions.has(id) && session.version === version;
    const entry = operation == null
      ? this.ledger?.latest(session.owner)
      : this.ledger?.get(session.owner, operation);
    if (!entry) return {state: 'empty'};
    if (entry.receipt) return {state: 'confirmed', receipt: entry.receipt};
    const booking = this.bookingFor(entry.provider);
    if (!booking) return {state:'pending', operation:entry.id};
    try {
      const receipt = await booking.status(entry.id, current);
      return current() ? this.verify(entry, receipt) : {state: 'ended'};
    } catch {
      return current() ? {state: 'pending'} : {state: 'ended'};
    }
  }
}

export function localModel({discovery = false} = {}) {
  return {async propose(turns) {
    const response = await fetch('http://127.0.0.1:11434/api/chat', {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(30000),
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({
        model: process.env.SAATHI_OLLAMA_MODEL || 'llama3.2:latest',
        stream: false,
        format: {
          type: 'object', additionalProperties: false,
          required: ['kind', 'site', 'when', 'department'],
          properties: {
            kind: {enum: discovery ? ['search', 'clarify', 'status', 'discover'] : ['search', 'clarify', 'status']},
            site: {type: 'string'}, when: {type: 'string'}, department: {type: 'string'}
          }
        },
        messages: [
          {role: 'system', content: 'Extract appointment criteria from this one utterance. For an appointment request or a short answer or correction with a hospital, time, or department, use search. Copy only contiguous literal words supplied in this utterance, preserving the language and script. Never translate dates, transliterate hospital names, or infer a missing value. Leave omitted fields empty. Use status for a booking progress or receipt query. Use clarify for unrelated or ambiguous text. You cannot approve or submit.'},
          {role: 'user', content: 'Book a visit at Hill View Hospital next Tuesday.'},
          {role: 'assistant', content: JSON.stringify({kind: 'search', site: 'Hill View Hospital', when: 'next Tuesday', department: ''})},
          {role: 'user', content: 'शांति अस्पताल में अपॉइंटमेंट चाहिए।'},
          {role: 'assistant', content: JSON.stringify({kind: 'search', site: 'शांति अस्पताल', when: '', department: ''})},
          {role: 'user', content: 'शनिवार शाम।'},
          {role: 'assistant', content: JSON.stringify({kind: 'search', site: '', when: 'शनिवार शाम', department: ''})},
          {role: 'user', content: 'Shanivaar shaam.'},
          {role: 'assistant', content: JSON.stringify({kind: 'search', site: '', when: 'Shanivaar shaam', department: ''})},
          {role: 'user', content: 'What is the status of my appointment?'},
          {role: 'assistant', content: JSON.stringify({kind: 'status', site: '', when: '', department: ''})},
          ...(discovery ? [
            {role: 'system', content: 'For finding nearby hospitals or asking for a hospital list, use discover with all other fields empty. Never transfer a location or specialty from conversation to the external search. It uses a separate public locality form. Requests explicitly to make an appointment remain search.'},
            {role: 'user', content: 'मेरे आसपास के अस्पताल बताओ।'},
            {role: 'assistant', content: JSON.stringify({kind: 'discover', site: '', when: '', department: ''})},
            {role: 'user', content: 'Mere paas kaun se hospitals hain?'},
            {role: 'assistant', content: JSON.stringify({kind: 'discover', site: '', when: '', department: ''})},
          ] : []),
          {role: 'system', content: appointmentSystemContext(discovery)},
          ...turns.map(content => ({role: 'user', content}))
        ],
        options: {temperature: 0, num_predict: 160}
      })
    });
    if (!response.ok) throw new Error('Local conversation model unavailable.');
    return JSON.parse((await response.json()).message.content);
  }};
}
