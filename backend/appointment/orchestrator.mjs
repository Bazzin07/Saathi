import { randomUUID } from 'node:crypto';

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
);
const matches = (a, b) => isQuote(a) && isQuote(b) &&
  ['slot', 'site', 'department', 'start', 'fee'].every(key => a[key] === b[key]);

export class AppointmentOrchestrator {
  constructor({model, booking, ledger, now = Date.now}) {
    Object.assign(this, {model, booking, ledger, now});
    this.sessions = new Map();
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
    this.sessions.delete(id);
  }

  async turn(id, text) {
    const session = this.session(id);
    if (typeof text !== 'string' || !text.trim() || text.length > 500) {
      throw new Error('Enter a request of up to 500 characters.');
    }
    const version = ++session.version;
    session.review = undefined;
    const current = () => this.sessions.has(id) && version === session.version;
    const input = replacement(text);
    if (!input) {
      session.criteria = {};
      return clarification();
    }
    if (/^check (?:my (?:booking|appointment) status|the status of my (?:booking|appointment))$/.test(words(input))) {
      return this.status(id);
    }
    const proposal = await this.model.propose([input]);
    if (!current()) return {state: 'ended'};
    if (!proposal || Object.keys(proposal).sort().join(',') !== 'department,kind,site,when' ||
        !['search', 'clarify', 'status'].includes(proposal.kind) ||
        !criteriaFields.every(key => typeof proposal[key] === 'string' && proposal[key].length <= 120)) {
      session.criteria = {};
      return clarification();
    }
    const explicit = explicitCriteria(input);
    if (proposal.kind === 'status' && !Object.keys(explicit).length) return this.status(id);
    if (proposal.kind === 'clarify' && !Object.keys(explicit).length) {
      const missing = clarification(session.criteria);
      if (missing.field === 'change') session.criteria = {};
      return missing;
    }
    const criteria = {...session.criteria};
    const normalizedInput = ` ${words(input)} `;
    let supplied = false;
    for (const key of criteriaFields) {
      const literal = (explicit[key] ?? proposal[key]).trim();
      if (!literal) continue;
      const normalized = words(literal);
      if (!normalized || !normalizedInput.includes(` ${normalized} `)) {
        session.criteria = {};
        return clarification();
      }
      supplied = true;
      criteria[key] = literal;
    }
    session.criteria = criteria;
    if (!supplied || !criteria.site || !criteria.when) return clarification(criteria);
    const quote = await this.booking.find({kind: 'search', department: '', ...criteria}, current);
    if (!current()) return {state: 'ended'};
    if (!isQuote(quote)) {
      return {state: 'unavailable', message: 'I couldn’t verify an available appointment for that request.'};
    }
    const review = {id: randomUUID(), quote, expires: this.now() + 120000};
    session.review = review;
    return {state: 'review', ...review};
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
    const op = {id: review.id, owner: session.owner, quote: review.quote};
    let dispatched = false;
    try {
      const result = await this.booking.submit(op, fresh => {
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
      return current() ? {state: 'pending'} : {state: 'ended'};
    }
  }

  verify(op, receipt) {
    if (receipt?.operation !== op.id || typeof receipt.reference !== 'string' ||
        !receipt.reference.trim() || receipt.reference.length > 160 ||
        !matches(receipt.quote, op.quote)) return {state: 'pending'};
    this.ledger.confirm(op.id, receipt);
    return {state: 'confirmed', receipt};
  }

  async status(id) {
    const session = this.session(id);
    const version = ++session.version;
    session.review = undefined;
    const current = () => this.sessions.has(id) && session.version === version;
    const entry = this.ledger.latest(session.owner);
    if (!entry) return {state: 'empty'};
    if (entry.receipt) return {state: 'confirmed', receipt: entry.receipt};
    try {
      const receipt = await this.booking.status(entry.id, current);
      return current() ? this.verify(entry, receipt) : {state: 'ended'};
    } catch {
      return current() ? {state: 'pending'} : {state: 'ended'};
    }
  }
}

export function localModel() {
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
            kind: {enum: ['search', 'clarify', 'status']},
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
          ...turns.map(content => ({role: 'user', content}))
        ],
        options: {temperature: 0, num_predict: 160}
      })
    });
    if (!response.ok) throw new Error('Local conversation model unavailable.');
    return JSON.parse((await response.json()).message.content);
  }};
}
