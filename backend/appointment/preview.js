const byId = id => document.getElementById(id);
const speech = globalThis.saathiOfflineSpeech;
const approval = byId('confirm');
const reply = byId('reply');
const voiceState = byId('voice-state');
const setup = byId('setup');
const language = byId('language');
const directory = byId('directory');
const locality = byId('locality');
const sources = byId('sources');
const directoryStates = new Set(['directoryLocality', 'directoryEmpty', 'directoryResults',
  'directoryUnavailable', 'directoryDisabled']);
const speechLocale = () => language.value === 'en' ? 'en-IN' : 'hi-IN';

const questions = {
  en: {site: 'Which hospital would you prefer?', when: 'What day and time would you prefer?',
    change: 'What would you like to change about the appointment?'},
  hi: {site: 'आप किस अस्पताल में अपॉइंटमेंट चाहते हैं?', when: 'आप किस दिन और किस समय जाना चाहेंगे?',
    change: 'आप अपॉइंटमेंट में क्या बदलना चाहते हैं?'},
  hinglish: {site: 'Aap kis hospital mein appointment chahenge?', when: 'Kaunsa din aur time theek rahega?',
    change: 'Aap appointment mein kya badalna chahenge?'}
};

function indicateVoice(message) {
  voiceState.textContent = message;
  voiceState.hidden = !message;
}
let session;
let opening;
let epoch = 0;
let review;
let voice = false;
let busy = false;

async function request(action, data = {}, keepalive = false) {
  const response = await fetch('/appointment', {
    method: 'POST', keepalive,
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({action, ...data})
  });
  return response.json();
}

async function open(version) {
  if (session) return session;
  opening ??= request('open').finally(() => { opening = undefined; });
  const result = await opening;
  if (version !== epoch || document.hidden) {
    if (result.session) void request('end', {session: result.session}, true).catch(() => {});
    return;
  }
  session = result.session;
  byId('end').disabled = !session;
  return session;
}

function show(result) {
  review = result.state === 'review' ? result : undefined;
  approval.hidden = !review;
  directory.hidden = !directoryStates.has(result.state);
  sources.replaceChildren();
  sources.hidden = true;
  if (result.state === 'directoryResults') {
    for (const entry of result.sources) {
      const item = document.createElement('li');
      const link = document.createElement('a');
      link.href = entry.url;
      link.target = '_blank';
      link.rel = 'noopener noreferrer';
      link.textContent = entry.title;
      item.append(link, ` (${entry.publisher})`);
      sources.append(item);
    }
    sources.hidden = false;
  }
  const quote = review?.quote ?? result.receipt?.quote;
  const details = quote && `${quote.site}\n${quote.department}\n${quote.start}\nFee: ${quote.fee}`;
  if (result.state === 'clarify') {
    reply.textContent = questions[language.value][result.field] || questions[language.value].change;
    return;
  }
  reply.textContent = result.message || ({
    directoryLocality: 'Enter a city, district, or six-digit PIN to find hospital sources.',
    directoryResults: `Hospital search matches for ${result.locality}. Checked ${result.checkedAt?.slice(0, 10)} UTC. Check each source for the campus and services.`,
    directoryEmpty: `I couldn’t find source links for ${result.locality}. Try the nearby city or a PIN.`,
    directoryUnavailable: 'Hospital search is temporarily unavailable.',
    directoryDisabled: 'Hospital web search needs to be enabled on the local server.',
    bookingDisabled: 'Appointments are unavailable in this discovery preview.',
    review: `Review this appointment before confirming.\n${details}`,
    confirmed: `Appointment confirmed.\n${details}\nBooking reference: ${result.receipt?.reference}`,
    pending: 'The booking outcome is pending. Check its status before trying again.',
    unavailable: 'The appointment service is unavailable.',
    stale: 'This appointment needs a fresh review.',
    empty: 'There is no appointment to check.',
    ended: 'Conversation ended.'
  })[result.state] || 'Please try again.';
}

async function perform(action, data = {}) {
  if (busy || document.hidden) return;
  const version = epoch;
  busy = true;
  approval.disabled = true;
  try {
    const id = await open(version);
    if (id) {
      const result = await request(action, {session: id, ...data});
      if (version !== epoch) return;
      show(result);
      // Booking data stays on the device's installed speech engine.
      if (voice) await speech.speak(reply.textContent, speechLocale()).catch(() => {});
    }
  } catch {
    if (version === epoch) show({state: 'unavailable'});
  } finally {
    if (version === epoch) {
      busy = false;
      approval.disabled = false;
    }
  }
}

function end() {
  epoch++;
  voice = busy = false;
  indicateVoice('');
  speech.stop();
  byId('mic').disabled = false;
  byId('end').disabled = true;
  byId('message').value = '';
  locality.value = '';
  byId('query').textContent = '';
  const id = session;
  session = undefined;
  if (id) void request('end', {session: id}, true).catch(() => {});
  show({state: 'ended'});
}

byId('chat').onsubmit = event => {
  event.preventDefault();
  const message = byId('message');
  if (busy) return;
  speech.stop();
  void perform('turn', {text: message.value});
  message.value = '';
};
locality.oninput = () => {
  const value = locality.value.trim().normalize('NFKC').replace(/ +/g, ' ');
  byId('query').textContent = value ? `hospitals in ${value} India` : '';
};
directory.onsubmit = event => {
  event.preventDefault();
  if (!directory.hidden) void perform('discover', {locality: locality.value});
};
approval.onclick = () => { if (review) void perform('approve', {review: review.id}); };
byId('status').onclick = () => void perform('status');
byId('end').onclick = end;
document.addEventListener('visibilitychange', () => { if (document.hidden) end(); });
window.addEventListener('pagehide', end);
setup.onclick = async () => {
  const version = epoch;
  const locale = speechLocale();
  setup.disabled = true;
  indicateVoice('Preparing the offline speech pack…');
  let installed = false;
  try {
    installed = await speech.install(locale);
  } catch {
    // Keep typing available on browsers without local recognition.
  } finally {
    setup.disabled = false;
  }
  if (epoch === version && locale === speechLocale()) {
    indicateVoice(installed ? 'Offline speech is ready.' :
      'Offline speech is unavailable for this language. You can type your request.');
  }
};
byId('mic').onclick = async () => {
  voice = true;
  const version = epoch;
  byId('mic').disabled = true;
  byId('end').disabled = false;
  try {
    // An explicit mic tap can replace the quote currently on screen.
    do {
      approval.disabled = true;
      indicateVoice('Listening…');
      const text = await speech.listen(speechLocale());
      if (version !== epoch) break;
      indicateVoice('');
      if (!text) break;
      await perform('turn', {text});
    } while (voice && version === epoch && !review && directory.hidden);
  } catch {
    if (version === epoch) indicateVoice('Local recognition is unavailable. Set up offline speech or type your request.');
  } finally {
    if (version === epoch) {
      byId('mic').disabled = false;
      approval.disabled = busy;
    }
  }
};
