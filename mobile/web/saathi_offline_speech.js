// Saathi local preview: absolutely no remote browser speech fallback.
(() => {
  let pendingListen;
  let pendingSpeech;
  let pendingReply;
  let resumeEpoch = 0;
  let playback;
  function stop() {
    resumeEpoch++;
    if (pendingListen) pendingListen.cancel();
    if (pendingSpeech) pendingSpeech.cancel();
    if (pendingReply) pendingReply();
  }
  function prepareReply() {
    const Context = globalThis.AudioContext || globalThis.webkitAudioContext;
    if (!Context) return;
    try {
      playback ||= new Context();
      if (playback.state === 'suspended') playback.resume().catch(() => {});
    } catch (_) {
      // The player reports unavailable if browser media policy blocks audio.
    }
  }

  async function playReply(bytes, onPlaybackStart) {
    stop();
    const epoch = resumeEpoch;
    if (playback?.state === 'suspended' && typeof playback.resume === 'function') {
      try {
        await Promise.race([
          playback.resume(),
          new Promise(resolve => setTimeout(resolve, 250)),
        ]);
      } catch (_) {}
      if (epoch !== resumeEpoch || document.hidden) return null;
    }
    if (playback?.state !== 'running' || document.hidden) {
      return Promise.reject(new Error('Reply audio unavailable.'));
    }
    return new Promise((resolve, reject) => {
      let source;
      const timer = setTimeout(() => finish(new Error('Reply playback timed out.')), 35000);
      function finish(error) {
        if (pendingReply !== cancel) return;
        pendingReply = undefined;
        clearTimeout(timer);
        if (source) {
          source.onended = null;
          try { source.stop(); } catch (_) {}
          source.disconnect();
        }
        if (error) reject(error); else resolve(null);
      }
      const cancel = () => finish();
      pendingReply = cancel;
      playback.decodeAudioData(bytes.slice().buffer).then(buffer => {
        if (pendingReply !== cancel) return;
        if (document.hidden || playback.state !== 'running') return cancel();
        source = playback.createBufferSource();
        source.buffer = buffer;
        source.connect(playback.destination);
        source.onended = cancel;
        source.start();
        if (pendingReply === cancel) onPlaybackStart?.();
      }).catch(() => finish(new Error('Could not play reply audio.')));
    });
  }
  async function install(locale) {
    const Ctor = globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
    if (!Ctor?.install || !Ctor.available) return false;
    const langs = [locale];
    const status = await Ctor.available({langs, processLocally: true});
    if (status === 'available') return true;
    if (status === 'unavailable') return false;
    return Ctor.install({langs, processLocally: true});
  }
  async function listen(locale, onSpeechStart) {
    stop();
    const Ctor = globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
    if (!Ctor || typeof Ctor.available !== 'function') {
      throw new Error('Local recognition is unavailable; please type.');
    }
    const engine = new Ctor();
    if (!('processLocally' in engine)) {
      throw new Error('Local recognition is unavailable; please type.');
    }
    engine.processLocally = true;
    engine.lang = locale;
    engine.interimResults = false;
    engine.continuous = false;
    // Allocate the cancel gate before the async availability check so a late
    // language check can never start the microphone after Stop.
    return new Promise((resolve, reject) => {
      let done = false;
      const timer = setTimeout(() => settle('', true), 30000);
      function settle(text, cancel, problem) {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (pendingListen?.cancel === cancelCall) pendingListen = undefined;
        if (cancel) { try { engine.abort(); } catch (_) {} }
        if (problem) reject(new Error(problem)); else resolve(text);
      }
      const cancelCall = () => settle('', true);
      pendingListen = { cancel: cancelCall };
      engine.onspeechstart = () => {
        if (!done && onSpeechStart) onSpeechStart();
      };
      engine.onresult = e => {
        const result = e.results[e.resultIndex ?? 0];
        if (result?.isFinal) settle(result[0].transcript, false);
      };
      engine.onerror = e => {
        if (e.error === 'no-speech' || e.error === 'aborted') settle('', false);
        else settle('', false, 'Local recognition failed; please type.');
      };
      engine.onend = () => settle('', false);
      Promise.resolve().then(() => Ctor.available({langs: [locale], processLocally: true}))
        .then(status => {
          if (done) return;
          if (status !== 'available') {
            settle('', false, 'Local language pack is unavailable; please type.');
            return;
          }
          engine.start();
        }).catch(() => settle('', false, 'Could not start local recognition; please type.'));
    });
  }
  async function speak(text, locale) {
    stop();
    if (!('speechSynthesis' in globalThis)) throw new Error('Local playback unavailable.');
    const base = locale.split('-')[0].toLowerCase();
    const local = speechSynthesis.getVoices().filter(
      v => v.localService === true && v.lang.split('-')[0].toLowerCase() === base);
    const exact = local.filter(v => v.lang.toLowerCase() === locale.toLowerCase());
    const candidates = exact.length ? exact : local;
    const voice = candidates.find(v => /premium|enhanced|natural/i.test(v.name)) ||
      candidates.find(v => v.default) || candidates[0];
    if (!voice) throw new Error('No installed offline voice for this language.');
    return new Promise((resolve, reject) => {
      const utterance = new SpeechSynthesisUtterance(text);
      utterance.voice = voice;
      utterance.lang = voice.lang;
      utterance.rate = 0.93;
      let done = false;
      const timer = setTimeout(() => settle(true, true), 45000);
      function settle(cancel, bad) {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (pendingSpeech?.cancel === cancelCall) pendingSpeech = undefined;
        if (cancel) speechSynthesis.cancel();
        if (bad) reject(new Error('Local playback unavailable.')); else resolve(null);
      }
      const cancelCall = () => settle(true, false);
      pendingSpeech = { cancel: cancelCall };
      utterance.onend = () => settle(false, false);
      utterance.onerror = () => settle(false, true);
      try { speechSynthesis.speak(utterance); } catch (_) { settle(false, true); }
    });
  }
  if ('speechSynthesis' in globalThis) speechSynthesis.getVoices();
  globalThis.saathiOfflineSpeech = {listen, speak, stop, install, prepareReply, playReply};
  globalThis.document?.addEventListener('visibilitychange', () => {
    if (document.hidden) stop();
  });
})();
