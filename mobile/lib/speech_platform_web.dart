import 'dart:js_interop';
import 'dart:typed_data';

@JS('saathiOfflineSpeech.listen')
external JSPromise<JSString?> _listen(
  JSString locale,
  JSFunction? onSpeechStart,
);
@JS('saathiOfflineSpeech.speak')
external JSPromise<JSAny?> _speak(JSString text, JSString locale);
@JS('saathiOfflineSpeech.stop')
external void _stop();
@JS('saathiOfflineSpeech.prepareReply')
external void _prepareReply();
@JS('saathiOfflineSpeech.playReply')
external JSPromise<JSAny?> _playReply(
  JSUint8Array bytes,
  JSFunction? onPlaybackStart,
);
@JS('saathiOfflineSpeech.install')
external JSPromise<JSBoolean> _install(JSString locale);

class SaathiSpeech {
  const SaathiSpeech();

  Future<String?> listen(
    String locale, {
    void Function()? onSpeechStart,
    bool multilingual = false,
  }) async => (await _listen(locale.toJS, onSpeechStart?.toJS).toDart)?.toDart;
  Future<void> speak(
    String text,
    String locale, {
    void Function()? onPlaybackStart,
  }) async {
    await _speak(text.toJS, locale.toJS).toDart;
  }

  Future<void> stop() async => _stop();
  void prepareReplyPlayback() => _prepareReply();
  Future<void> playReplyAudio(
    Uint8List bytes, {
    void Function()? onPlaybackStart,
  }) async {
    await _playReply(bytes.toJS, onPlaybackStart?.toJS).toDart;
  }

  Future<bool> installLocalRecognition(String locale) async =>
      (await _install(locale.toJS).toDart).toDart;
}
