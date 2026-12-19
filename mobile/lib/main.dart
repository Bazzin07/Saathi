import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'current_weather.dart';
import 'everyday.dart';
import 'hosted_speech.dart';
import 'language.dart';
import 'speech_platform.dart';
import 'voice_orb.dart';
import 'voice_session.dart';
import 'winter_glass.dart';

void main() => runApp(const SaathiApp());

class SaathiApp extends StatelessWidget {
  const SaathiApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Saathi',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      visualDensity: VisualDensity.standard,
      fontFamily: 'Manrope',
      fontFamilyFallback: const ['SaathiDevanagari'],
      colorScheme: const ColorScheme.dark(
        primary: glacier,
        onPrimary: midnight,
        surface: deepBlue,
        onSurface: snow,
        onSurfaceVariant: mist,
        outline: iceEdge,
      ),
      scaffoldBackgroundColor: midnight,
      popupMenuTheme: const PopupMenuThemeData(
        color: deepBlue,
        surfaceTintColor: Colors.transparent,
      ),
      useMaterial3: true,
    ),
    home: const _Chat(),
  );
}

enum _Audio { idle, listening, speaking }

typedef _Message = ({
  bool user,
  String text,
  ({CurrentConditions data, Language language})? conditions,
});

class _Chat extends StatefulWidget {
  const _Chat();

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> with WidgetsBindingObserver {
  static const _speech = SaathiSpeech();
  final _hosted = HostedSpeech.forPreview();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _latest = GlobalKey();
  final _history = <_Message>[];
  ({CurrentConditions data, Language language})? _conditions;
  bool _checkingCurrent = false;
  int _conditionsRequest = 0;
  int _snowfallCount = 0;
  bool _hadVoiceRunning = false;
  late String _visible = _greeting();
  ReplyLine? _visibleLine;
  String get _spokenReply => _visibleLine?.name ?? '';
  Language _preferredLanguage = Language.english;
  Language? _conversationLanguage;
  Language get _replyLanguage => _conversationLanguage ?? _preferredLanguage;
  List<PublicService> _serviceLinks = const [];
  _Audio _audio = _Audio.idle;
  int _generation = 0;
  String? _status;
  bool _hasDraft = false;
  bool _hearing = false;
  bool _playing = false;
  int _audioEvent = 0;
  bool _autoSpeak = false;
  bool _foreground = true;
  int _visibilityEpoch = 0;
  bool _tearingDown = false;
  bool _hadLiveConversation = false;
  bool _installingRecognition = false;
  bool get _androidCapture =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Language get _captureLanguage =>
      _androidCapture ? _preferredLanguage : _replyLanguage;
  bool get _canSetUpRecognition =>
      _foreground &&
      !_installingRecognition &&
      _audio == _Audio.idle &&
      (!_voice.running || _voice.recovering);
  late final _voice = VoiceSession(
    detectWake: (locale) async =>
        WakeDetection.fromTranscript(await _listen(locale)),
    listen: _listen,
    speak: _speakReply,
    stop: _stopAudio,
    retryPlaybackOnNewTurn: true,
    locale: () => _replyLanguage.speechLocale,
    captureLocale: () => _captureLanguage.speechLocale,
    idlePrompt: () => ReplyLine.idle.name,
    greeting: () => ReplyLine.listening.name,
    onTurn: (text) async {
      if (!_foreground || _tearingDown) return '';
      final destination = PublicService.spokenDestination(text);
      if (destination != null && _serviceLinks.contains(destination)) {
        if (!kIsWeb) {
          await _openService(destination);
          return '';
        }
        setState(() {
          _addEverydayMessage(text);
          _invalidateConditions();
          _serviceLinks = [destination];
          _visibleLine = ReplyLine.handoff;
          _visible = _replyLanguage.pick(
            'Use the link below to continue in your browser.',
            'ब्राउज़र में आगे बढ़ने के लिए नीचे का लिंक खोलें।',
            'Browser में आगे बढ़ने के लिए नीचे का link खोलें।',
          );
        });
        _showLatest();
        return _spokenReply;
      }
      return await _routeEveryday(text) ? _spokenReply : '';
    },
    onChanged: _syncVoice,
    errorCode: (error) =>
        error is PlatformException ? error.code : 'unavailable',
  );

  Future<String?> _listen(
    String locale, {
    void Function()? onSpeechStart,
  }) async {
    final event = ++_audioEvent;
    try {
      return await _speech.listen(
        locale,
        multilingual: onSpeechStart != null,
        onSpeechStart: () {
          if (!mounted ||
              _tearingDown ||
              !_foreground ||
              event != _audioEvent) {
            return;
          }
          onSpeechStart?.call();
          setState(() => _hearing = true);
        },
      );
    } finally {
      if (event == _audioEvent && mounted && !_tearingDown && _hearing) {
        setState(() => _hearing = false);
      }
    }
  }

  Future<void> _speakReply(String reply, String locale) async {
    if (!_foreground || _tearingDown || reply.isEmpty) return;
    final line = ReplyLine.values.byName(reply);
    final conditions = line == ReplyLine.currentWeather ? _conditions : null;
    if (line == ReplyLine.currentWeather && conditions == null) return;
    final event = ++_audioEvent;
    try {
      await _hosted.speak(
        line,
        conditions?.language ?? _replyLanguage,
        snapshot: conditions?.data.id,
        onPlaybackStart: () {
          if (!mounted ||
              _tearingDown ||
              !_foreground ||
              event != _audioEvent) {
            return;
          }
          setState(() => _playing = true);
        },
      );
    } finally {
      if (event == _audioEvent && mounted && !_tearingDown && _playing) {
        setState(() => _playing = false);
      }
    }
  }

  Future<void> _stopAudio({bool clear = false}) {
    _audioEvent++;
    _hearing = _playing = false;
    return _hosted.stop(clear: clear);
  }

  String _label(String en, String hi, String mixed) =>
      _replyLanguage.pick(en, hi, mixed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  bool _visibleIn(int epoch) =>
      mounted && _foreground && epoch == _visibilityEpoch;

  String _greeting() =>
      _label('How can I help?', 'मैं क्या मदद करूँ?', 'मैं कैसे help करूँ?');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_foreground) {
        setState(() {
          _foreground = true;
          _visible = _greeting();
        });
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (!_foreground) return;
      setState(() {
        _foreground = false;
        _visibilityEpoch++;
        _stop();
        _input.clear();
        _history.clear();
        _invalidateConditions();
        _serviceLinks = const [];
        _visibleLine = null;
        _conversationLanguage = null;
        _hasDraft = false;
        _visible = _greeting();
      });
      _voice.end();
      unawaited(_cancelNative(clearReply: true));
    }
  }

  @override
  void dispose() {
    _tearingDown = true;
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _voice.end();
    unawaited(_cancelNative(clearReply: true));
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final anchor = _latest.currentContext;
      if (_history.isEmpty && _orbMode == OrbMode.idle) {
        _scroll.jumpTo(0);
      } else if (anchor == null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      } else {
        // Read the full review before scrolling down to its approval button.
        Scrollable.ensureVisible(anchor);
      }
    });
  }

  void _switch(Language language) {
    if (language == _preferredLanguage && language == _replyLanguage) return;
    if (_voice.active && _voice.failure != null) {
      _voice.pauseForInput();
      setState(() {
        _preferredLanguage = language;
        _conversationLanguage = language;
        _status = _phaseStatus;
      });
      return;
    }
    final hadMessages = _history.isNotEmpty;
    setState(() {
      _stop();
      _preferredLanguage = language;
      _conversationLanguage = language;
      _serviceLinks = const [];
      if (hadMessages) {
        if (!_checkingCurrent) {
          _history.add((user: false, text: _visible, conditions: _conditions));
        }
        _visibleLine = ReplyLine.language;
        _visible = language.pick(
          'We can continue in English.',
          'जी, हम हिंदी में बात कर सकते हैं।',
          'जी, हम Hinglish में बात कर सकते हैं।',
        );
      } else {
        _visibleLine = null;
        _visible = _greeting();
      }
      _invalidateConditions();
    });
    if (_voice.running) {
      if (hadMessages && _voice.active) {
        _voice.reply(_spokenReply);
      } else {
        _voice.resumeListening();
      }
    }

    _showLatest();
  }

  Future<void> _send({String? choice}) async {
    if (!_foreground || _audio == _Audio.listening) return;
    final message = choice ?? _input.text.trim();
    if (message.isEmpty) return;
    if (_autoSpeak) _hosted.preparePlayback();
    FocusScope.of(context).unfocus();
    _voice.pauseForInput();
    setState(() {
      _stop();
      _input.clear();
      _hasDraft = false;
    });
    if (!await _routeEveryday(message) || !mounted || !_foreground) return;
    if (_voice.active) {
      _voice.reply(_spokenReply);
    } else if (_autoSpeak && !_voice.running) {
      unawaited(_toggle(_Audio.speaking));
    }
  }

  void _invalidateConditions() {
    _conditionsRequest++;
    _conditions = null;
    _checkingCurrent = false;
  }

  Future<bool> _routeEveryday(String message) async {
    final current = asksCurrentWeather(message);
    setState(() {
      _addEverydayMessage(message);
      _invalidateConditions();
      _checkingCurrent = current;
      if (current) {
        _visibleLine = null;
        _serviceLinks = const [];
        _visible = _label(
          'Checking current conditions in Srinagar…',
          'श्रीनगर का मौजूदा मौसम देख रही हूँ…',
          'Srinagar का मौजूदा मौसम देख रही हूँ…',
        );
      } else {
        final answer = answerEveryday(message, _replyLanguage);
        _visibleLine = answer.line;
        _serviceLinks = answer.links;
        _visible = answer.text;
      }
    });
    _showLatest();
    if (!current) return true;

    final request = _conditionsRequest;
    final language = _replyLanguage;
    final data = await loadCurrentConditions();
    if (!mounted || !_foreground || request != _conditionsRequest) return false;

    setState(() {
      _checkingCurrent = false;
      if (data == null) {
        _visibleLine = ReplyLine.weather;
        _visible = language.pick(
          'Current conditions are unavailable. You can still check official district warnings below.',
          'अभी के मौसम की जानकारी उपलब्ध नहीं है। नीचे ज़िले की आधिकारिक चेतावनियाँ देख सकते हैं।',
          'अभी के मौसम की जानकारी उपलब्ध नहीं है। नीचे district warnings देख सकते हैं।',
        );
        _serviceLinks = const [PublicService.weather];
      } else {
        _conditions = (data: data, language: language);
        _visibleLine = ReplyLine.currentWeather;
        _visible = data.summary(language);
      }
    });
    _showLatest();
    return true;
  }

  void _addEverydayMessage(String message) {
    if (_history.isNotEmpty && !_checkingCurrent) {
      _history.add((user: false, text: _visible, conditions: _conditions));
    }
    _history.add((user: true, text: message, conditions: null));
    if (_history.length > 32) _history.removeRange(0, _history.length - 32);
    _conversationLanguage = Language.forTurn(message, _replyLanguage);
  }

  void _syncVoice() {
    if (!mounted || _tearingDown) return;
    setState(() {
      if (_hadLiveConversation && !_voice.active) {
        unawaited(_cancelNative(clearReply: true));
        _conversationLanguage = null;
        _serviceLinks = const [];
        _visibleLine = null;
        _visible = _greeting();
        _input.clear();
        _history.clear();
        _invalidateConditions();
        _hasDraft = false;
      }
      if (_voice.running && !_hadVoiceRunning) _snowfallCount++;
      _hadVoiceRunning = _voice.running;
      _hadLiveConversation = _voice.active;
      _status = _phaseStatus;
    });
    _showLatest();
  }

  String? get _phaseStatus => switch (_voice.phase) {
    VoicePhase.off =>
      _voice.failure == null ? null : _speechError(_voice.failure!, true),
    VoicePhase.waitingForPhrase => _label(
      'Say “Suno Saathi” or “Hey Saathi”.',
      '“सुनो साथी” या “हे साथी” कहें।',
      '“Suno Saathi” ya “Hey Saathi” boliye.',
    ),
    VoicePhase.listening =>
      _voice.playbackUnavailable
          ? _label(
              'Listening. Replies are shown as text.',
              'सुन रही हूँ। जवाब लिखे दिखेंगे।',
              'Sun rahi hoon. Jawab screen par hain.',
            )
          : _label('Listening…', 'सुन रही हूँ…', 'Sun rahi hoon…'),
    VoicePhase.speaking => _label(
      'Speaking…',
      'बोल रही हूँ…',
      'Bol rahi hoon…',
    ),
    VoicePhase.checking => _label('Thinking…', 'देख रही हूँ…', 'थोड़ा रुकिए…'),
    VoicePhase.editing =>
      _voice.failure == null
          ? _label(
              'Type a correction and send.',
              'सुधार लिखकर भेजें।',
              'Correction type karke bhejein.',
            )
          : _speechError(_voice.failure!, true),
  };

  Future<void> _startVoice({bool waitForPhrase = false}) async {
    if (!_foreground) return;
    FocusScope.of(context).unfocus();
    if (_voice.running) {
      _voice.end();
      return;
    }
    if (_installingRecognition) return;
    _hosted.preparePlayback();
    if (_audio != _Audio.idle) {
      setState(() {
        _generation++;
        _audio = _Audio.idle;
      });
      final generation = _generation;
      await _cancelNative();
      if (!mounted || !_foreground || generation != _generation) {
        return;
      }
    }
    if (!_hasDraft) _voice.start(waitForPhrase: waitForPhrase);
  }

  void _replay() {
    if (_checkingCurrent) return;
    _hosted.preparePlayback();
    if (_voice.active) {
      if (_voice.phase == VoicePhase.speaking) {
        if (_voice.failure == null) {
          _voice.resumeListening();
        } else {
          _voice.pauseForInput();
        }
      } else {
        _voice.reply(_spokenReply);
      }
    } else if (!_voice.running) {
      unawaited(_toggle(_Audio.speaking));
    }
  }

  // Invalidate pending futures before requesting native cancellation.
  void _stop() {
    _generation++;
    _status = null;
    if (_audio != _Audio.idle) {
      _audio = _Audio.idle;
      unawaited(_cancelNative());
    }
  }

  Future<void> _cancelNative({bool clearReply = false}) async {
    try {
      await _stopAudio(clear: clearReply);
    } on Object {
      // The OS may have stopped audio already.
    }
  }

  Future<void> _toggle(_Audio mode) async {
    if (_voice.running || !_foreground) {
      return;
    }
    FocusScope.of(context).unfocus();
    final previous = _audio;
    setState(_stop);
    if (previous == mode) return;
    final generation = _generation;
    final listening = mode == _Audio.listening;
    final locale = (listening ? _captureLanguage : _replyLanguage).speechLocale;
    setState(() {
      _audio = mode;
      if (listening) {
        _status = _label('Listening…', 'सुन रही हूँ…', 'Sun rahi hoon…');
      }
    });
    _showLatest();

    String? transcript;
    String? failure;
    try {
      if (listening) {
        transcript = (await _listen(locale))?.trim();
        if (transcript == null || transcript.isEmpty) failure = 'no_match';
      } else {
        await _speakReply(_spokenReply, locale);
      }
    } on PlatformException catch (error) {
      failure = error.code;
    } on Object {
      // Missing plugins and rejected web speech promises both fall back to text.
      failure = 'unavailable';
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _audio = _Audio.idle;
      _status = null;
      if (failure != null) {
        _status = _speechError(failure, listening);
      } else if (transcript != null) {
        // Keep any draft; audio is never submitted without a deliberate send.
        final text = [
          _input.text.trim(),
          transcript,
        ].whereType<String>().where((part) => part.isNotEmpty).join(' ');
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _hasDraft = true;
        _status = _label(
          'Check the words, then send.',
          'पढ़कर जाँचें, फिर भेजें।',
          'Pehle padh lein, phir bhejein.',
        );
      }
    });
    _showLatest();
  }

  String? _speechError(String code, bool listening) => switch (code) {
    'cancelled' => null,
    'permission' => _label(
      'Microphone permission is off. You can type instead.',
      'माइक की अनुमति नहीं है। आप लिख सकते हैं।',
      'Mic ki permission nahi hai. Aap type kar sakte hain.',
    ),
    'language_unavailable' => _label(
      'This voice language needs setup. You can keep typing here.',
      'इस भाषा का माइक सेट करें। आप यहीं लिख सकते हैं।',
      'Is language ka mic set karein. Aap yahin type kar sakte hain.',
    ),
    'language_pending' => _label(
      'Voice setup is pending. Keep typing or check again in Voice settings.',
      'माइक अभी तैयार हो रहा है। लिखें या आवाज़ की सेटिंग में फिर जाँचें।',
      'Mic abhi tayyar ho raha hai. Type karein ya Voice settings mein check karein.',
    ),
    'language_unsupported' => _label(
      'Offline voice is unavailable for this language. Choose another language or type.',
      'इस भाषा में ऑफ़लाइन माइक उपलब्ध नहीं है। भाषा बदलें या लिखें।',
      'Is language mein offline mic nahi hai. Language badlein ya type karein.',
    ),
    'no_match' => _label(
      'I didn’t catch that. Try again or type.',
      'सुनाई नहीं दिया। दोबारा बोलें या लिखें।',
      'Sunai nahi diya. Dobara bolein ya type karein.',
    ),
    _ =>
      listening
          ? _label(
              kIsWeb
                  ? 'The microphone is unavailable. Type here, or set up voice in Settings.'
                  : 'Voice input is unavailable. You can type instead.',
              kIsWeb
                  ? 'माइक उपलब्ध नहीं है। लिखें या सेटिंग में आवाज़ चालू करें।'
                  : 'माइक उपलब्ध नहीं है। आप लिख सकते हैं।',
              kIsWeb
                  ? 'Mic उपलब्ध नहीं है। लिखें या Settings में voice सेट करें।'
                  : 'Mic उपलब्ध नहीं है। आप लिख सकते हैं।',
            )
          : _label(
              'Audio is unavailable. The reply is shown above.',
              'आवाज़ उपलब्ध नहीं है। जवाब ऊपर पढ़ें।',
              'Audio uplabdh nahi hai. Jawab upar padhein.',
            ),
  };

  @override
  Widget build(BuildContext context) {
    if (!_foreground) return const Scaffold();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: midnight,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: _winterHome(),
    );
  }

  OrbMode get _orbMode {
    if (_voice.phase == VoicePhase.speaking || _audio == _Audio.speaking) {
      return _playing ? OrbMode.speaking : OrbMode.preparing;
    }
    if (_voice.phase == VoicePhase.listening || _audio == _Audio.listening) {
      return _hearing ? OrbMode.hearing : OrbMode.listening;
    }
    return switch (_voice.phase) {
      VoicePhase.checking => OrbMode.preparing,
      VoicePhase.waitingForPhrase => OrbMode.waiting,
      _ => OrbMode.idle,
    };
  }

  String? get _winterStatus {
    if (_voice.phase == VoicePhase.speaking || _audio == _Audio.speaking) {
      return _playing
          ? _label('Speaking…', 'बोल रही हूँ…', 'Bol rahi hoon…')
          : _label(
              'Preparing audio…',
              'आवाज़ तैयार हो रही है…',
              'Audio तैयार हो रहा है…',
            );
    }
    if (_voice.recovering) return _status ?? _phaseStatus;
    if (_voice.phase == VoicePhase.editing && _status == null) {
      return _label(
        'Voice paused while you type.',
        'लिखते समय माइक रुका है।',
        'लिखते समय voice रुकी है।',
      );
    }
    return _status ?? (_voice.running ? _phaseStatus : null);
  }

  Widget _winterHome() {
    final welcome = _history.isEmpty;
    final active = _orbMode != OrbMode.idle;
    return Scaffold(
      backgroundColor: midnight,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const WinterGradient(),
          if (_voice.running && !MediaQuery.disableAnimationsOf(context))
            RepaintBoundary(child: SnowFlurry(key: ValueKey(_snowfallCount))),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: LayoutBuilder(
                  builder: (context, size) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(18) / 18;
                    final compact = size.maxHeight < 480 * scale;
                    final showStage = !welcome && active && !compact;
                    return Column(
                      children: [
                        if (!compact) _winterHeader(),
                        if (showStage) ...[
                          const SizedBox(height: 16),
                          _orb((size.maxHeight * .18 / scale).clamp(92, 164)),
                          const SizedBox(height: 18),
                          _voiceCaption(_winterStatus!),
                          const SizedBox(height: 14),
                        ],
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, viewport) {
                              return SingleChildScrollView(
                                controller: _scroll,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minHeight: viewport.maxHeight,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: welcome
                                        ? MainAxisAlignment.center
                                        : MainAxisAlignment.start,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (compact) _winterHeader(),
                                      if (welcome)
                                        _winterWelcome(size, compact, active)
                                      else
                                        _winterTranscript(
                                          showStage ? viewport.maxHeight : 0,
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: size.maxHeight * .67 + 24,
                          ),
                          child: _winterComposer(
                            _audio == _Audio.listening,
                            _audio == _Audio.listening || _voice.running,
                            showStatus: !active || !welcome && !showStage,
                            miniOrb: !welcome && active && !showStage,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _winterTranscript(double stageHeight) {
    // Leave earlier exchanges within reach above the current voice turn.
    final pair = stageHeight > 0 && _history.last.user;
    final previous = _history.take(_history.length - (pair ? 1 : 0));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (previous.isNotEmpty) const SizedBox(height: 16),
          for (final item in previous) ...[
            _bubble(item.text, user: item.user),
            if (item.conditions case final conditions?)
              _weatherAttachment(conditions),
          ],
          ConstrainedBox(
            key: pair ? _latest : null,
            constraints: BoxConstraints(minHeight: stageHeight),
            child: Padding(
              padding: EdgeInsets.only(
                top: previous.isEmpty || pair ? 16 : 0,
                bottom: 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pair) _bubble(_history.last.text, user: true),
                  KeyedSubtree(
                    key: pair ? null : _latest,
                    child: _bubble(_visible, latest: true),
                  ),
                  if (_conditions case final conditions?)
                    _weatherAttachment(conditions),
                  for (final service in _serviceLinks) _serviceButton(service),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _weatherAttachment(
    ({CurrentConditions data, Language language}) conditions,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(37, 0, 12, 12),
    child: WeatherCard(conditions.data, conditions.language),
  );

  Widget _orb(double diameter) => Center(
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: const Color(0x551893ff),
            blurRadius: diameter * .31,
            spreadRadius: diameter * .10,
          ),
          BoxShadow(color: const Color(0x6675deff), blurRadius: diameter * .09),
        ],
      ),
      child: VoiceOrb(mode: _orbMode, diameter: diameter),
    ),
  );

  Widget _voiceCaption(String status, {bool large = false}) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        status,
        textAlign: TextAlign.center,
        key: const Key('speechStatus'),
        style: TextStyle(
          color: snow,
          fontSize: large ? 30 : 18,
          height: 1.35,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget _winterWelcome(BoxConstraints size, bool compact, bool active) {
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0 && !active;
    final diameter = compact
        ? (size.maxHeight * .22).clamp(60.0, 150.0)
        : (size.maxWidth * .57).clamp(
            140.0,
            (size.maxHeight * .28).clamp(150.0, 270.0),
          );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        compact ? 14 : 24,
        14,
        compact ? 22 : 42,
      ),
      child: Column(
        children: [
          if (!typing || size.maxHeight > 330) ...[
            _orb(diameter),
            SizedBox(
              height: compact ? 18 : (size.maxHeight * .062).clamp(28.0, 60.0),
            ),
          ],
          if (active)
            _voiceCaption(_winterStatus!, large: true)
          else
            Semantics(
              header: true,
              child: Text(
                _visible,
                key: const Key('latestReply'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: snow,
                  fontSize: 34,
                  height: 1.22,
                  letterSpacing: -1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (!typing &&
              (!active ||
                  _orbMode == OrbMode.listening ||
                  _orbMode == OrbMode.hearing)) ...[
            const SizedBox(height: 12),
            Text(
              active
                  ? (_audio == _Audio.listening
                        ? _label(
                            'I’ll add your words to the draft.',
                            'आपके शब्द संदेश में जुड़ेंगे।',
                            'आपके शब्द draft में जुड़ेंगे।',
                          )
                        : _label(
                            'Take your time. I’m here.',
                            'आराम से बोलिए। मैं सुन रही हूँ।',
                            'Aaraam se boliye. Main sun rahi hoon.',
                          ))
                  : _label(
                      'Tap the mic to talk or type below.',
                      'बात करने के लिए माइक दबाएँ या नीचे लिखें।',
                      'बात करने के लिए mic दबाएँ या नीचे लिखें।',
                    ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: mist,
                fontSize: 18,
                height: 1.45,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if (!typing && !active && _status == null) ...[
            const SizedBox(height: 30),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 9,
              runSpacing: 10,
              children: [
                _winterPrompt(
                  _label('Morning brief', 'सुबह की जानकारी', 'Subah ka brief'),
                  Icons.wb_sunny_outlined,
                ),
                _winterPrompt(
                  _label(
                    'Winter essentials',
                    'सर्दियों का सामान',
                    'Sardi ka samaan',
                  ),
                  Icons.shopping_bag_outlined,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _winterPrompt(String message, IconData icon) => OutlinedButton.icon(
    onPressed: _hasDraft || _audio == _Audio.listening
        ? null
        : () => _send(choice: message),
    icon: Icon(icon, size: 19, color: glacier),
    label: Text(message, textAlign: TextAlign.center),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      textStyle: const TextStyle(
        fontFamily: 'Manrope',
        fontFamilyFallback: ['SaathiDevanagari'],
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      foregroundColor: snow,
      backgroundColor: const Color(0x88224168),
      disabledForegroundColor: mist,
      side: const BorderSide(color: Color(0x559ad6ff)),
      shape: const StadiumBorder(),
    ),
  );

  Widget _winterHeader() {
    final large = MediaQuery.textScalerOf(context).scale(18) > 24;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xd02e5276),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  child: Text(
                    'Saathi',
                    style: TextStyle(
                      color: snow,
                      fontSize: large ? 20 : 25,
                      height: 1.24,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.7,
                    ),
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<Language>(
            key: const Key('voiceLanguage'),
            tooltip: _label('Voice language', 'बोलने की भाषा', 'Voice की भाषा'),
            initialValue: _replyLanguage,
            onSelected: _switch,
            itemBuilder: (_) => [
              for (final language in Language.values)
                CheckedPopupMenuItem(
                  checked: language == _replyLanguage,
                  value: language,
                  child: Text(
                    language.displayName,
                    style: TextStyle(
                      fontFamily: language == Language.hindi
                          ? 'SaathiDevanagari'
                          : null,
                      fontSize: 17,
                    ),
                  ),
                ),
            ],
            child: SnowTrim(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                padding: EdgeInsets.symmetric(horizontal: large ? 10 : 14),
                decoration: BoxDecoration(
                  color: const Color(0x88213b5d),
                  border: Border.all(color: const Color(0x55acd7ff)),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: large
                    ? Icon(
                        Icons.language_rounded,
                        color: snow,
                        semanticLabel: _replyLanguage.displayName,
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _replyLanguage.displayName,
                            style: TextStyle(
                              color: snow,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              fontFamily: _replyLanguage == Language.hindi
                                  ? 'SaathiDevanagari'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: mist,
                            size: 20,
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(width: 9),
          PopupMenuButton<String>(
            key: const Key('preferencesMenu'),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(48),
              backgroundColor: const Color(0x88213b5d),
              side: const BorderSide(color: Color(0x55acd7ff)),
              foregroundColor: snow,
            ),
            icon: const Icon(Icons.tune_rounded),
            tooltip: _label(
              'Voice settings',
              'आवाज़ की सेटिंग',
              'Voice settings',
            ),
            onSelected: (value) {
              if (value == 'wake') {
                unawaited(_startVoice(waitForPhrase: true));
              } else if (value == 'setup') {
                unawaited(_installRecognition(_replyLanguage));
              } else if (value == 'setupHindi') {
                unawaited(_installRecognition(Language.hindi));
              } else if (value == 'setupEnglish') {
                unawaited(_installRecognition(Language.english));
              } else {
                setState(() => _autoSpeak = !_autoSpeak);
              }
            },
            itemBuilder: (_) => [
              if (kIsWeb && _canSetUpRecognition)
                PopupMenuItem(
                  value: 'setup',
                  child: Text(
                    _label(
                      'Set up the microphone',
                      'माइक तैयार करें',
                      'Mic तैयार करें',
                    ),
                  ),
                ),
              if (_androidCapture && _canSetUpRecognition) ...[
                PopupMenuItem(
                  value: 'setupHindi',
                  child: Text(
                    _label(
                      'Set up Hindi voice',
                      'हिंदी माइक सेट करें',
                      'Hindi mic set karein',
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: 'setupEnglish',
                  child: Text(
                    _label(
                      'Set up English voice',
                      'अंग्रेज़ी माइक सेट करें',
                      'English mic set karein',
                    ),
                  ),
                ),
              ],
              if (!_voice.running && !_hasDraft)
                PopupMenuItem(
                  value: 'wake',
                  child: Text(
                    _label(
                      'Wait for “Suno Saathi”',
                      '“सुनो साथी” के लिए सुनें',
                      '“Suno Saathi” के लिए सुनें',
                    ),
                  ),
                ),
              CheckedPopupMenuItem(
                value: 'read',
                checked: _autoSpeak,
                child: Text(
                  _label(
                    'Read typed replies aloud',
                    'लिखे हुए जवाब बोलकर सुनाएँ',
                    'Typed replies बोलकर सुनाएँ',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _installRecognition(Language language) async {
    if (!_canSetUpRecognition) return;
    final epoch = _visibilityEpoch;
    final conversationId = _voice.conversationId;
    setState(() {
      _installingRecognition = true;
      _status = _label(
        'Setting up voice input for ${language.displayName}…',
        '${language.displayName} की आवाज़ तैयार हो रही है…',
        '${language.displayName} की voice तैयार हो रही है…',
      );
    });
    var ready = false;
    String? setupError;
    try {
      ready = await _speech
          .installLocalRecognition(language.speechLocale)
          .timeout(const Duration(seconds: 75));
    } on PlatformException catch (error) {
      setupError = error.code;
    } on Object {
      // The recognizer can be unavailable or reach its setup deadline.
    }
    if (!mounted) return;
    setState(() {
      _installingRecognition = false;
      if (!_visibleIn(epoch) || _voice.conversationId != conversationId) return;
      _status = ready
          ? (conversationId == null
                ? _label(
                    'Voice is ready. Tap the microphone.',
                    'माइक तैयार है। माइक दबाएँ।',
                    'Mic tayyar hai. Mic dabayein.',
                  )
                : _label(
                    'Voice is ready. Choose Resume voice.',
                    'माइक तैयार है। फिर से बोलें चुनें।',
                    'Mic tayyar hai. Resume voice chunein.',
                  ))
          : setupError != null
          ? _speechError(setupError, true)
          : _label(
              'Offline voice setup didn’t finish. Try again or type here.',
              'ऑफ़लाइन माइक तैयार नहीं हुआ। फिर कोशिश करें या लिखें।',
              'Offline mic tayyar nahi hua. Phir try karein ya type karein.',
            );
    });
  }

  Widget _serviceButton(PublicService service) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: OutlinedButton(
      key: ValueKey('service-${service.name}'),
      onPressed: () => _openService(service),
      style: OutlinedButton.styleFrom(
        foregroundColor: snow,
        backgroundColor: icePanel,
        minimumSize: const Size(48, 54),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: const BorderSide(color: iceEdge),
      ),
      child: Row(
        children: [
          const Icon(Icons.open_in_new_rounded, size: 21, color: glacier),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              service.label(_replyLanguage),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _openService(PublicService service) async {
    if (!_foreground || !_serviceLinks.contains(service)) return;
    final epoch = _visibilityEpoch;
    try {
      final launched = await launchUrl(
        Uri.parse(service.url),
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
      if (launched) return;
    } on PlatformException {
      // Keep the source link on screen so the person can try again.
    }
    if (!_visibleIn(epoch)) return;
    setState(() {
      _status = _label(
        'I couldn’t open the browser. You can try the link again.',
        'ब्राउज़र नहीं खुला। लिंक फिर से खोल सकते हैं।',
        'Browser नहीं खुला। Link फिर से खोल सकते हैं।',
      );
    });
  }

  Widget _bubble(String text, {bool user = false, bool latest = false}) {
    final talking =
        _audio == _Audio.speaking || _voice.phase == VoicePhase.speaking;
    final bubble = Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          bottom: 12,
          left: user ? 30 : 0,
          right: user ? 0 : 12,
        ),
        padding: EdgeInsets.fromLTRB(18, 15, 18, latest ? 6 : 15),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: user
                ? const [Color(0xe1386194), Color(0xcb214f8b)]
                : const [Color(0xe825405f), Color(0xd8132a47)],
          ),
          border: Border.all(
            color: user ? const Color(0xa476baff) : const Color(0x627cafd5),
          ),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(user ? 22 : 4),
            topRight: Radius.circular(user ? 4 : 22),
            bottomLeft: const Radius.circular(22),
            bottomRight: const Radius.circular(22),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: latest,
              label: user ? _label('You', 'आप', 'Aap') : 'Saathi',
              child: Text(
                text,
                key: latest ? const Key('latestReply') : null,
                style: TextStyle(color: snow, fontSize: 18, height: 1.45),
              ),
            ),
            if (latest && !_checkingCurrent)
              TextButton.icon(
                key: const Key('replay'),
                onPressed:
                    _audio == _Audio.listening ||
                        _voice.phase == VoicePhase.waitingForPhrase
                    ? null
                    : _replay,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 50),
                  foregroundColor: glacier,
                  textStyle: TextStyle(
                    fontFamily: 'Manrope',
                    fontFamilyFallback: const ['SaathiDevanagari'],
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: Icon(
                  talking
                      ? Icons.stop_circle_outlined
                      : Icons.volume_up_rounded,
                ),
                label: Text(
                  talking
                      ? _label('Stop', 'रोकें', 'Rokein')
                      : _label('Hear reply', 'जवाब सुनें', 'Jawab sunein'),
                ),
              ),
          ],
        ),
      ),
    );
    if (user) return bubble;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ExcludeSemantics(
          child: Padding(
            padding: EdgeInsets.only(top: 7),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment.topLeft,
                  colors: [Color(0xff397be3), Color(0xff162d58)],
                ),
                border: Border.fromBorderSide(BorderSide(color: iceEdge)),
              ),
              child: SizedBox.square(
                dimension: 28,
                child: Icon(Icons.auto_awesome_rounded, color: snow, size: 16),
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(child: bubble),
      ],
    );
  }

  Widget _winterComposer(
    bool listening,
    bool recording, {
    required bool showStatus,
    required bool miniOrb,
  }) {
    final replaying = _audio == _Audio.speaking;
    final canStop = recording || replaying;
    final dictates = listening || (_hasDraft && !recording);
    final label = replaying
        ? _label('Stop audio', 'आवाज़ रोकें', 'Audio रोकें')
        : listening
        ? _label('Stop dictation', 'बोलकर लिखना रोकें', 'Dictation रोकें')
        : recording
        ? _label('End conversation', 'बात बंद करें', 'बात बंद करें')
        : dictates
        ? _label(
            'Dictate into your message',
            'बोलकर अपने संदेश में जोड़ें',
            'बोलकर message में जोड़ें',
          )
        : _label('Talk to Saathi', 'साथी से बात करें', 'साथी से बात करें');

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        6,
        16,
        MediaQuery.viewInsetsOf(context).bottom > 0 ? 6 : 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showStatus && _winterStatus != null)
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    if (miniOrb) _orb(42),
                    Expanded(child: _voiceCaption(_winterStatus!)),
                  ],
                ),
              ),
            ),
          if (_voice.recovering)
            TextButton(
              key: const Key('resumeVoice'),
              onPressed: _installingRecognition ? null : _voice.resumeListening,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: glacier,
              ),
              child: Text(
                _label('Resume voice', 'फिर से बोलें', 'Phir se bolein'),
              ),
            ),
          SnowTrim(
            wide: true,
            child: FrostedComposer(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Expanded(child: _messageInput(listening)),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      key: const Key('mic'),
                      tooltip: label,
                      onPressed: replaying
                          ? _replay
                          : _installingRecognition && !recording
                          ? null
                          : dictates
                          ? () => _toggle(_Audio.listening)
                          : _startVoice,
                      onLongPress: canStop
                          ? null
                          : () => _toggle(_Audio.listening),
                      iconSize: 26,
                      icon: Icon(
                        canStop ? Icons.stop_rounded : Icons.mic_rounded,
                      ),
                      style: IconButton.styleFrom(
                        fixedSize: const Size.square(52),
                        side: const BorderSide(color: Color(0xffff8c9c)),
                        shape: const CircleBorder(),
                        foregroundColor: Colors.white,
                        backgroundColor: canStop ? stopRed : micRed,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageInput(bool listening) => TextField(
    key: const Key('messageInput'),
    controller: _input,
    minLines: 1,
    maxLines: MediaQuery.textScalerOf(context).scale(18) > 25 ? 1 : 2,
    enabled: !listening,
    style: TextStyle(color: snow, fontSize: 18),
    textInputAction: TextInputAction.send,
    onSubmitted: (_) => _send(),
    onTap: _voice.pauseForInput,
    onChanged: (text) {
      if (text.trim().isNotEmpty) _voice.pauseForInput();
      setState(() {
        _hasDraft = text.trim().isNotEmpty;
        _status = null;
      });
    },
    onTapOutside: (_) => FocusScope.of(context).unfocus(),
    decoration: InputDecoration(
      hintText: _label('Ask Saathi', 'साथी से पूछें', 'Saathi se poochhein'),
      hintStyle: const TextStyle(color: mist, fontSize: 18),
      hintMaxLines: 1,
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(26)),
        borderSide: BorderSide.none,
      ),
      filled: true,
      fillColor: Colors.transparent,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(26)),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(26)),
        borderSide: BorderSide(color: glacier, width: 1.6),
      ),
      suffixIcon: _hasDraft
          ? Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: _sendButton(listening),
            )
          : null,
    ),
  );

  Widget _sendButton(bool listening) => IconButton.filled(
    key: const Key('send'),
    tooltip: _label('Send', 'भेजें', 'Bhejein'),
    onPressed: _hasDraft && !listening ? () => _send() : null,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      backgroundColor: glacier,
      foregroundColor: midnight,
    ),
    icon: const Icon(Icons.send_rounded, size: 23),
  );
}
