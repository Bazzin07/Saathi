import 'package:flutter/services.dart';

class SaathiSpeech {
  const SaathiSpeech();
  static const channel = MethodChannel('saathi/speech');
  static int _activitySequence = 0;

  void _clearStart() {
    _activitySequence++;
    channel.setMethodCallHandler(null);
  }

  // The recognizer and player share one native audio lease and event channel.
  // A cancelled turn can finish after its successor has installed a handler.
  Future<T> _withStart<T>(
    String event,
    void Function()? onStart,
    Future<T> Function(int? activityId) run,
  ) async {
    final activityId = ++_activitySequence;
    if (onStart != null) {
      channel.setMethodCallHandler((call) async {
        if (activityId == _activitySequence &&
            call.method == event &&
            call.arguments == activityId) {
          channel.setMethodCallHandler(null);
          onStart();
        }
      });
    } else {
      channel.setMethodCallHandler(null);
    }
    try {
      return await run(onStart == null ? null : activityId);
    } finally {
      if (onStart != null && activityId == _activitySequence) {
        channel.setMethodCallHandler(null);
      }
    }
  }

  Future<String?> listen(
    String locale, {
    void Function()? onSpeechStart,
    bool multilingual = false,
  }) => _withStart('speechStarted', onSpeechStart, (activityId) {
    return channel.invokeMethod<String>('listen', {
      'locale': locale,
      'activityId': ?activityId,
      if (multilingual) 'multilingual': true,
    });
  });

  Future<void> speak(
    String text,
    String locale, {
    void Function()? onPlaybackStart,
  }) {
    return _withStart(
      'playbackStarted',
      onPlaybackStart,
      (id) => channel.invokeMethod<void>('speak', {
        'activityId': ?id,
        'text': text,
        'locale': locale,
      }),
    );
  }

  void prepareReplyPlayback() {}

  Future<void> playReplyAudio(
    Uint8List bytes, {
    void Function()? onPlaybackStart,
  }) => _withStart('playbackStarted', onPlaybackStart, (activityId) {
    return channel.invokeMethod<void>(
      'playReply',
      activityId == null ? bytes : {'bytes': bytes, 'activityId': activityId},
    );
  });

  Future<void> stop() {
    _clearStart();
    return channel.invokeMethod<void>('stop');
  }

  Future<bool> installLocalRecognition(String locale) async =>
      await channel.invokeMethod<bool>('installRecognition', locale) ?? false;
}
