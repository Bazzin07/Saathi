// Saathi local preview: absolutely no remote browser speech fallback.
(() => {
  let pendingListen;
  let pendingReply;
  let playback;
  function stop() {
    if (pendingListen) pendingListen.cancel();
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

  function playReply(bytes, onPlaybackStart) {
    stop();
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
  globalThis.saathiOfflineSpeech = {listen, stop, install, prepareReply, playReply};
  globalThis.document?.addEventListener('visibilitychange', () => {
    if (document.hidden) stop();
  });
})();
