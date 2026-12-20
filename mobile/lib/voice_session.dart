import 'dart:async';

enum VoicePhase {
  off,
  waitingForPhrase,
  listening,
  speaking,
  editing,
  checking,
}

/// A standby detector may include the first finalized command with the wake.
final class WakeDetection {
  const WakeDetection({this.firstCommand = ''});

  final String firstCommand;

  static final _phrase = RegExp(
    r'^(?:hey|suno|सुनो|हे)[\s,.:!?।]+(?:saathi|sathi|साथी)(?=$|[\s,.:!?।])',
    caseSensitive: false,
  );
  static final _separator = RegExp(r'^[\s,.:!?।]+');

  static WakeDetection? fromTranscript(String? text) {
    final heard = text?.trim() ?? '';
    final match = _phrase.firstMatch(heard);
    if (match == null) return null;
    return WakeDetection(
      firstCommand: heard.substring(match.end).replaceFirst(_separator, ''),
    );
  }
}

/// Uses the standby detector until activation, then listens for ordinary turns.
final class VoiceSession {
  VoiceSession({
    required this.detectWake,
    required this.listen,
    required this.speak,
    required this.stop,
    required this.locale,
    required this.idlePrompt,
    required this.greeting,
    required this.onTurn,
    required this.onChanged,
    this.onUnfinishedCorrection,
    this.captureLocale,
    this.waitingAcknowledgement,
    this.errorCode,
    this.retryPlaybackOnNewTurn = false,
    this.joinFragments = false,
  });

  final Future<WakeDetection?> Function(String locale) detectWake;
  final Future<String?> Function(
    String locale, {
    void Function()? onSpeechStart,
  })
  listen;
  final Future<void> Function(String text, String locale) speak;
  final Future<void> Function() stop;
  final String Function() locale, idlePrompt, greeting;
  final String Function()? captureLocale;
  final FutureOr<String> Function(String text) onTurn;
  final void Function() onChanged;
  final void Function()? onUnfinishedCorrection;
  final String? Function()? waitingAcknowledgement;
  final String Function(Object error)? errorCode;
  final bool retryPlaybackOnNewTurn;
  final bool joinFragments;
  String? _fragment;
  static final _unfinished = RegExp(
    r"^(?:mujhe|mujhe batao|mere|i want|can you|tell me about|मुझे|मुझे बताओ|मेरे|क्या मैं|आज खाने में|खाने में)$",
    caseSensitive: false,
  );
  static final _interrupt = RegExp(
    r'^(?:रुको|ruko|stop speaking)[.!?।]?$',
    caseSensitive: false,
  );

  static final _end = RegExp(
    r'^(?:bas (?:sa?athi|saath hi)|बस (?:साथी|साथ ही)|end conversation|बात खत्म)[.!?।]?$',
    caseSensitive: false,
  );
  static final _slotMention = RegExp(
    r'\b(?:monday|tuesday|somvaar|somwar|mangalvaar|mangalwar|10|11|21|22)\b|सोमवार|मंगलवार|[०-९]',
    caseSensitive: false,
  );
  static final _unfinishedCorrection = RegExp(
    r'\s(?:no|nahi|nahin|नहीं|i mean|mera matlab|मेरा मतलब)[\s,.:!?।…]*$',
    caseSensitive: false,
  );

  VoicePhase phase = VoicePhase.off;
  int? conversationId;
  int turnCount = 0;
  String? failure;
  String? _failedPlaybackLocale;
  bool get playbackUnavailable => _failedPlaybackLocale == locale();
  bool get active => conversationId != null;
  bool get running => phase != VoicePhase.off;
  bool get recovering => phase == VoicePhase.editing && failure != null;

  static const _recoverableCaptureErrors = {
    'busy',
    'failed',
    'language_pending',
    'language_unavailable',
    'language_unsupported',
    'unavailable',
  };
  int _nextId = 0, _generation = 0;
  Timer? _idle, _retry, _acknowledgementTimer;
  bool _prompted = false;
  Future<void> _stopping = Future.value();

  void start({bool waitForPhrase = false}) =>
      _start(waitForPhrase: waitForPhrase);

  /// The caller has verified foreground access and reloaded private state.
  void resumeFromPublic(int id) {
    if (id >= 0) throw ArgumentError.value(id, 'id');
    _start(publicId: id);
  }

  void _start({bool waitForPhrase = false, int? publicId}) {
    if (running) return;
    failure = null;
    _failedPlaybackLocale = null;
    _prompted = false;
    if (!waitForPhrase) _activate(publicId);
    _setPhase(
      waitForPhrase ? VoicePhase.waitingForPhrase : VoicePhase.listening,
    );
    unawaited(_capture(_generation, first: true));
  }

  void _activate([int? publicId]) {
    conversationId = publicId ?? ++_nextId;
    turnCount = 0;
  }

  void _setPhase(VoicePhase value) {
    phase = value;
    onChanged();
  }

  void _invalidate() {
    _fragment = null;
    _generation++;
    _idle?.cancel();
    _retry?.cancel();
    _acknowledgementTimer?.cancel();
    if (!running) return;
    _stopping = _stopping.then((_) async {
      try {
        await stop();
      } on Object {
        // The platform can already have stopped capture or playback.
      }
    });
  }

  void end([String? reason]) {
    _invalidate();
    conversationId = null;
    failure = reason;
    _setPhase(VoicePhase.off);
  }

  void resumeListening() {
    if (!running) return;
    _invalidate();
    failure = null;
    _prompted = false;
    _setPhase(active ? VoicePhase.listening : VoicePhase.waitingForPhrase);
    unawaited(_capture(_generation, first: true));
  }

  void pauseForInput() {
    if (!active || phase == VoicePhase.editing) return;
    _invalidate();
    _setPhase(VoicePhase.editing);
  }

  /// A touch choice or replay can replace current audio within the same session.
  void reply(String text) {
    if (!active) return;
    _invalidate();
    _prompted = false;
    _failedPlaybackLocale = null;
    unawaited(_play(_generation, text));
  }

  Future<void> _capture(int generation, {bool first = false}) async {
    await _stopping;
    if (generation != _generation) return;
    if (first) {
      _idle = Timer(Duration(seconds: active ? (_prompted ? 10 : 20) : 30), () {
        if (generation != _generation) return;
        if (!active || _prompted) {
          end();
        } else {
          _prompted = true;
          _invalidate();
          unawaited(_play(_generation, idlePrompt()));
        }
      });
    }

    final waitingForWake = !active;
    final inputLocale = captureLocale?.call() ?? locale();
    String? command;
    var captureOpen = true;
    var heardSpeech = false;
    try {
      if (waitingForWake) {
        final wake = await detectWake(inputLocale);
        command = wake?.firstCommand.trim();
      } else {
        final heard = (await listen(
          inputLocale,
          onSpeechStart: () {
            if (!captureOpen || generation != _generation) return;
            heardSpeech = true;
            _prompted = false;
            _idle?.cancel();
          },
        ))?.trim();
        if (heard != null && heard.isNotEmpty) {
          command = WakeDetection.fromTranscript(heard)?.firstCommand ?? heard;
        }
      }
    } on Object catch (error) {
      if (generation != _generation) return;
      final code = errorCode?.call(error) ?? 'unavailable';
      if (code != 'no_match') {
        if ((active && _recoverableCaptureErrors.contains(code)) ||
            ((conversationId ?? 0) < 0 && code == 'permission')) {
          _invalidate();
          failure = code;
          _setPhase(VoicePhase.editing);
        } else {
          end(code);
        }
        return;
      }
    } finally {
      captureOpen = false;
    }
    if (generation != _generation) return;
    if (command == null) {
      _retry = Timer(
        const Duration(milliseconds: 300),
        () => unawaited(_capture(generation, first: heardSpeech)),
      );
      return;
    }

    _idle?.cancel();
    _prompted = false;
    if (waitingForWake) _activate();
    if (_end.hasMatch(command)) {
      end();
      return;
    }
    if (_interrupt.hasMatch(command)) {
      _fragment = null;
      unawaited(_capture(generation, first: true));
      return;
    }
    if (joinFragments && _fragment == null && _unfinished.hasMatch(command)) {
      _fragment = command;
      unawaited(_capture(generation, first: true));
      return;
    }
    if (_fragment != null) {
      command = '$_fragment $command';
      _fragment = null;
    }
    if (command.isEmpty) {
      await _play(generation, greeting());
      return;
    }
    if (_slotMention.hasMatch(command) &&
        _unfinishedCorrection.hasMatch(command)) {
      onUnfinishedCorrection?.call();
      await _capture(generation, first: true);
      return;
    }
    turnCount++;
    if (retryPlaybackOnNewTurn) _failedPlaybackLocale = null;
    _setPhase(VoicePhase.checking);
    Future<void>? acknowledgement;
    final timer = waitingAcknowledgement == null
        ? null
        : Timer(const Duration(milliseconds: 1400), () {
            if (generation != _generation || playbackUnavailable) return;
            final phrase = waitingAcknowledgement?.call();
            if (phrase != null && phrase.isNotEmpty) {
              acknowledgement = _speak(generation, phrase);
            }
          });
    _acknowledgementTimer = timer;
    late final String reply;
    try {
      reply = await onTurn(command);
    } finally {
      timer?.cancel();
      if (identical(_acknowledgementTimer, timer)) _acknowledgementTimer = null;
    }
    await acknowledgement;
    await _play(generation, reply);
  }

  Future<void> _speak(int generation, String text) async {
    final replyLocale = locale();
    try {
      await speak(text, replyLocale);
      if (generation == _generation) _failedPlaybackLocale = null;
    } on Object {
      if (generation == _generation) _failedPlaybackLocale = replyLocale;
    }
  }

  Future<void> _play(int generation, String text) async {
    await _stopping;
    if (generation != _generation) return;
    if (text.isNotEmpty && !playbackUnavailable) {
      _setPhase(VoicePhase.speaking);
      await _speak(generation, text);
    }
    if (generation != _generation) return;
    if (failure != null) {
      _setPhase(VoicePhase.editing);
      return;
    }
    _setPhase(VoicePhase.listening);
    await _capture(generation, first: true);
  }
}
