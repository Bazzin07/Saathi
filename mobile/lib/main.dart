import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'booking_store.dart';
import 'context_file.dart';
import 'context_memory.dart';
import 'current_weather.dart';
import 'companion.dart';
import 'booking_recovery.dart';
import 'family_alert.dart';
import 'local_tools.dart';
import 'dialogue.dart';
import 'everyday.dart';
import 'hosted_speech.dart';
import 'hospital_directory.dart';
import 'orchestrator.dart';
import 'public_voice_entry.dart';
import 'reminder_scheduler.dart';
import 'speech_platform.dart';
import 'voice_orb.dart';
import 'voice_session.dart';
import 'weather_alert_settings.dart';
import 'winter_glass.dart';
import 'winter_client.dart';
import 'winter_recipes.dart';

@pragma('vm:entry-point')
void saathiPublicVoiceMain() => runPublicVoice();

void main() {
  runApp(
    SaathiApp(
      companion: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? Companion(recoveryStore: const AndroidBookingRecoveryStore())
          : null,
    ),
  );
}

const _pine = Color(0xff075b52);
const _ink = Color(0xff143944);
const _frost = Color(0xffeff5f6);

class SaathiApp extends StatelessWidget {
  const SaathiApp({
    super.key,
    this.companion,
    this.contextFile,
    this.winterCheck,
    this.weatherLookup,
    this.bookingStore,
    this.reminderSync,
    this.hostedSpeech,
    this.rehearsal = false,
  });
  final Companion? companion;
  final ContextFile? contextFile;
  final WinterCheck? winterCheck;
  final WeatherLookup? weatherLookup;
  final BookingStore? bookingStore;
  final PhoneReminderSync? reminderSync;
  final HostedSpeech? hostedSpeech;
  final bool rehearsal;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Saathi',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        visualDensity: rehearsal ? null : VisualDensity.standard,
        fontFamily: rehearsal ? null : 'Manrope',
        fontFamilyFallback: const ['SaathiDevanagari'],
        colorScheme: rehearsal
            ? ColorScheme.fromSeed(seedColor: _pine).copyWith(primary: _pine)
            : const ColorScheme.dark(
                primary: glacier,
                onPrimary: midnight,
                surface: deepBlue,
                onSurface: snow,
                onSurfaceVariant: mist,
                outline: iceEdge,
              ),
        scaffoldBackgroundColor: rehearsal ? _frost : midnight,
        popupMenuTheme: rehearsal
            ? null
            : const PopupMenuThemeData(
                color: deepBlue,
                surfaceTintColor: Colors.transparent,
              ),
        useMaterial3: true,
      ),
      home: _Chat(
        companion: companion,
        contextFile: contextFile,
        winterCheck: winterCheck,
        weatherLookup: weatherLookup,
        bookingStore: bookingStore,
        reminderSync: reminderSync,
        hostedSpeech: hostedSpeech,
        rehearsal: rehearsal,
      ),
    );
  }
}

enum _Audio { idle, listening, speaking }

typedef _Message = ({
  bool user,
  String text,
  ({CurrentConditions data, Language language})? conditions,
});

class _Chat extends StatefulWidget {
  const _Chat({
    this.companion,
    this.contextFile,
    this.winterCheck,
    this.weatherLookup,
    this.bookingStore,
    this.reminderSync,
    this.hostedSpeech,
    required this.rehearsal,
  });
  final Companion? companion;
  final ContextFile? contextFile;
  final WinterCheck? winterCheck;
  final WeatherLookup? weatherLookup;
  final BookingStore? bookingStore;
  final PhoneReminderSync? reminderSync;
  final HostedSpeech? hostedSpeech;
  final bool rehearsal;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> with WidgetsBindingObserver {
  static const _speech = SaathiSpeech();
  static const _device = MethodChannel('saathi/context');
  bool _standby = false, _starting = false;
  final _typingFocus = FocusNode();
  List<DirectorySource> _sources = [];
  bool _selectableSources = false;
  List<BookingOffer> _bookingOffers = const [];
  bool _familyDraft = false;
  bool _pendingBooking = false;
  String? _review;
  bool get _connectedMode => widget.companion != null && !_rehearsal;
  Future<void> _defaults() async {
    if (!_connectedMode || _starting || !widget.companion!.startAutomatically) {
      return;
    }
    _starting = true;
    final epoch = _visibilityEpoch;
    try {
      final settings = await _device.invokeMapMethod<String, dynamic>(
        'defaults',
      );
      if (settings == null || !_visibleIn(epoch)) return;
      _standby = settings['wake'] == true;
      if (_standby && settings['alerts'] != true) _arm();
      if (settings['location'] == true || settings['alerts'] == true) {
        final name = await deviceLocality();
        if (!_visibleIn(epoch)) return;
        final place = name == null ? null : await resolvePlace(name);
        if (!_visibleIn(epoch)) return;
        if (place != null) {
          await const MethodChannel(
            'saathi/forecast-alerts',
          ).invokeMethod<String>('region', {
            'city': place.city,
            'lat': place.lat,
            'lon': place.lon,
          });
          if (!_visibleIn(epoch)) return;
          if (settings['alerts'] == true && !_voice.running && !_hasDraft) {
            await _device.invokeMethod<void>('asked');
            if (_visibleIn(epoch)) {
              await requestForecastAlerts('enable', _replyLanguage);
            }
          }
        }
      }
    } on Exception {
      /* The app remains usable by typing. */
    } finally {
      _starting = false;
      if (_visibleIn(epoch)) _arm();
    }
  }

  void _arm() {
    if (!_standby ||
        !mounted ||
        !_foreground ||
        _tearingDown ||
        _typingFocus.hasFocus ||
        _familyDraft ||
        _voice.running ||
        _hasDraft ||
        _audio != _Audio.idle ||
        _checkingCurrent) {
      return;
    }
    _voice.start(waitForPhrase: true);
  }

  void _setStandby(bool enabled) {
    _standby = enabled;
    unawaited(
      _device.invokeMethod<void>('wake', enabled).catchError((Object _) {}),
    );
  }

  void _pauseTyping() {
    if (_connectedMode && _voice.running && !_voice.active) {
      _voice.end();
      return;
    }
    _voice.pauseForInput();
  }

  late final _hosted = widget.hostedSpeech ?? HostedSpeech.forPreview();
  static const _handoff = MethodChannel('saathi/handoff');
  final _canHandoff =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _rehearsal => widget.rehearsal;
  late final _dialogue = Dialogue(
    hasPhoneReminders: widget.reminderSync != null,
  );
  late final _winterCheck =
      widget.winterCheck ?? WinterClient.forPreview().evaluate;
  late final _memory = ContextMemory(
    widget.contextFile ?? platformContextFile(),
  );
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _latest = GlobalKey();
  final _history = <_Message>[];
  ({CurrentConditions data, Language language})? _conditions;
  bool _checkingCurrent = false;
  int _conditionsRequest = 0;
  int _snowfallCount = 0;
  bool _hadVoiceRunning = false;
  late Turn _visible = _bookingView();
  ReplyLine? _visibleLine;
  WinterDish? _activeDish;
  bool _recipeMenu = false;
  String get _spokenReply =>
      _rehearsal || _connectedMode ? _visible.reply : _visibleLine?.name ?? '';
  Language? _conversationLanguage;
  Language get _replyLanguage => _conversationLanguage ?? _dialogue.language;
  List<PublicService> _serviceLinks = const [];
  _Audio _audio = _Audio.idle;
  int _generation = 0;
  String? _status;
  bool _hasDraft = false;
  bool _hearing = false;
  bool _playing = false;
  int _audioEvent = 0;
  bool _autoSpeak = false;
  bool _briefAcknowledgements = false;
  bool _foreground = true;
  bool _claimingHandoff = false;
  int? _transferredConversation;
  int _visibilityEpoch = 0;
  bool _tearingDown = false;
  bool _hadLiveConversation = false;
  int _preferenceVersion = 0;
  String? _memoryFeedback;
  String? _storedBooking;
  bool _bookingBusy = false;
  bool _installingRecognition = false;
  bool get _androidCapture =>
      !_rehearsal && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Language get _captureLanguage =>
      _androidCapture ? _dialogue.language : _replyLanguage;
  bool get _canSetUpRecognition =>
      _foreground &&
      !_installingRecognition &&
      _audio == _Audio.idle &&
      (!_voice.running || _voice.recovering);
  late bool _bookingReady = widget.bookingStore == null;
  int _reminderSyncVersion = 0;
  static const _wakeDiagnostic = bool.fromEnvironment('SAATHI_WAKE_DIAGNOSTIC');
  VoicePhase? _lastWakeDiagnosticPhase;

  late final _voice = VoiceSession(
    detectWake: (locale) async {
      final transcript = await _listen(locale);
      final wake = WakeDetection.fromTranscript(transcript);
      if (_wakeDiagnostic) {
        debugPrint(
          'SaathiWake final=${transcript?.trim().isNotEmpty == true} '
          'matched=${wake != null} command=${wake?.firstCommand.trim().isNotEmpty == true}',
        );
      }
      return wake;
    },
    listen: _listen,
    speak: _speakReply,
    stop: _stopAudio,
    retryPlaybackOnNewTurn: !_rehearsal,
    joinFragments: _connectedMode,
    locale: () => _replyLanguage.speechLocale,
    captureLocale: () => _captureLanguage.speechLocale,
    idlePrompt: () => !_rehearsal && !_connectedMode
        ? ReplyLine.idle.name
        : _label(
            'Are you still there?',
            'क्या आप अभी भी हैं?',
            'Ji, aap abhi bhi hain?',
          ),
    greeting: () => !_rehearsal && !_connectedMode
        ? ReplyLine.listening.name
        : _label('I’m listening.', 'जी, बोलिए।', 'Ji, boliye.'),
    onTurn: (text) async {
      if (!_foreground || _tearingDown || !_bookingReady || _bookingBusy) {
        return '';
      }
      final destination = _rehearsal
          ? null
          : PublicService.spokenDestination(text);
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
          _visible = Turn(
            _replyLanguage.pick(
              'Use the link below to continue in your browser.',
              'ब्राउज़र में आगे बढ़ने के लिए नीचे का लिंक खोलें।',
              'Browser में आगे बढ़ने के लिए नीचे का link खोलें।',
            ),
            const [],
          );
        });
        _showLatest();
        return _spokenReply;
      }
      if (!_rehearsal) {
        return await _routeEveryday(text) ? _spokenReply : '';
      }
      setState(() => _route(text));
      if (!await _persistBooking(
            refreshReminder: _dialogue.isReminderStatusRequest(text),
          ) ||
          !mounted ||
          !_foreground) {
        return '';
      }
      _showLatest();
      return await _finishWeather() ? _visible.reply : '';
    },
    onChanged: _syncVoice,
    waitingAcknowledgement: () =>
        _briefAcknowledgements &&
            _foreground &&
            _dialogue.pendingWeather != null
        ? _label('Okay.', 'जी।', 'Achha.')
        : null,
    onUnfinishedCorrection: () {
      if (!mounted || !_foreground || _tearingDown) return;
      setState(() {
        _dialogue.clearTransient();
        _visibleLine = null;
        _visible = _bookingView();
        _status = _label(
          'Go on, I’m listening.',
          'जी, आगे बोलिए।',
          'Ji, aage boliye.',
        );
      });
      _showLatest();
    },
    errorCode: (error) =>
        error is PlatformException ? error.code : 'unavailable',
  );

  Future<String?> _listen(
    String locale, {
    void Function()? onSpeechStart,
  }) async {
    guard(Role.voice, 'speech.transcribe');
    if (_rehearsal) return _speech.listen(locale, onSpeechStart: onSpeechStart);
    final event = ++_audioEvent;
    try {
      return await _speech.listen(
        locale,
        multilingual: _connectedMode || onSpeechStart != null,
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
    guard(Role.voice, 'speech.speak');
    if (!_foreground || _tearingDown || reply.isEmpty) return;
    if (_rehearsal) return _speech.speak(reply, locale);
    if (_connectedMode) {
      final event = ++_audioEvent;
      try {
        await widget.companion!.speak(
          reply,
          locale,
          current: () => mounted && _foreground && event == _audioEvent,
          onPlaybackStart: () {
            if (mounted && _foreground && event == _audioEvent) {
              setState(() => _playing = true);
            }
          },
        );
        if (_wakeDiagnostic) debugPrint('SaathiTurn playback=completed');
      } finally {
        if (mounted && _foreground && event == _audioEvent) {
          setState(() => _playing = false);
        }
      }
      return;
    }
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
    if (_rehearsal) return _speech.stop();
    _audioEvent++;
    _hearing = _playing = false;
    widget.companion?.stopSpeech();
    return _hosted.stop(clear: clear);
  }

  String _label(String en, String hi, String mixed) =>
      _replyLanguage.pick(en, hi, mixed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_rehearsal && _canHandoff) {
      _handoff.setMethodCallHandler((call) async {
        if (call.method == 'foregroundReady') await _claimPublicConversation();
      });
    }
    unawaited(_reloadForeground());
  }

  Future<void> _reloadForeground() async {
    if (_connectedMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _foreground) {
          unawaited(_defaults());
          unawaited(_refreshPendingBooking());
        }
      });
      return;
    }
    if (!_rehearsal) return;
    await Future.wait([_restoreBooking(), _restorePreferences()]);
    await _claimPublicConversation();
  }

  Future<void> _refreshPendingBooking() async {
    if (!_connectedMode || !_foreground || !mounted) return;
    final epoch = _visibilityEpoch, request = _conditionsRequest;
    final pending = await widget.companion!.hasPendingBooking();
    if (_visibleIn(epoch) &&
        request == _conditionsRequest &&
        pending != _pendingBooking) {
      setState(() => _pendingBooking = pending);
    }
  }

  bool _visibleIn(int epoch) =>
      mounted && _foreground && epoch == _visibilityEpoch;

  Future<void> _claimPublicConversation() async {
    if (!_canHandoff ||
        !mounted ||
        !_foreground ||
        _bookingBusy ||
        _claimingHandoff ||
        _voice.running) {
      return;
    }
    final epoch = _visibilityEpoch;
    _claimingHandoff = true;
    int? claimedId;
    try {
      final id = await _handoff.invokeMethod<int>('claim');
      if (id == null || id >= 0) return;
      claimedId = id;
      if (!_visibleIn(epoch) || _voice.running) return;
      await _restoreBooking();
      if (!_visibleIn(epoch) || !_bookingReady) return;
      if (!await _restorePreferences() ||
          !_visibleIn(epoch) ||
          _voice.running) {
        return;
      }
      if (await _handoff.invokeMethod<bool>('confirm', id) != true ||
          !_visibleIn(epoch) ||
          _voice.running) {
        return;
      }
      _transferredConversation = id;
      _voice.resumeFromPublic(id);
      claimedId = null;
    } on PlatformException {
      // The regular Talk and touch controls are still available.
    } on MissingPluginException {
      // The app can be run without the Android bridge in tests.
    } finally {
      _claimingHandoff = false;
      if (claimedId != null) {
        unawaited(_finishTransferredConversation(claimedId));
      }
    }
  }

  String get _retryBooking =>
      _label('Retry saved visit', 'फिर से देखें', 'Saved visit dobara dekhein');

  Turn _bookingView() {
    if (!_rehearsal) {
      return Turn(
        _label('How can I help?', 'मैं क्या मदद करूँ?', 'मैं कैसे help करूँ?'),
        const [],
      );
    }
    if (!_foreground) {
      return Turn(
        _label('Open Saathi to continue.', 'साथी खोलें।', 'Saathi kholein.'),
        const [],
        ephemeral: true,
      );
    }
    if (_bookingBusy) {
      return Turn(
        _label(
          'Checking the saved visit…',
          'सहेजी गई मुलाक़ात देख रही हूँ…',
          'Saved visit dekh rahi hoon…',
        ),
        const [],
        ephemeral: true,
      );
    }
    if (!_bookingReady) {
      return Turn(
        _label(
          'Saved visit status is unavailable. Check it before booking again.',
          'सहेजी गई मुलाक़ात की स्थिति उपलब्ध नहीं है। फिर से बुक करने से पहले जाँचें।',
          'Saved visit ki status uplabdh nahi hai. Dobara book karne se pehle dekhein.',
        ),
        [_retryBooking],
        ephemeral: true,
      );
    }
    return _dialogue.current;
  }

  Future<void> _restoreBooking() async {
    final store = widget.bookingStore;
    if (store == null || _bookingBusy || !_foreground) return;
    final epoch = _visibilityEpoch;
    setState(() {
      _bookingBusy = true;
      _visible = _bookingView();
    });
    try {
      final saved = await store.read();
      if (!_visibleIn(epoch)) return;
      _dialogue.restoreBooking(saved);
      _storedBooking = saved;
      _bookingReady = true;
      await _syncPhoneReminder();
    } on Object {
      if (_visibleIn(epoch)) _bookingReady = false;
    } finally {
      if (mounted) {
        setState(() {
          _bookingBusy = false;
          _visible = _bookingView();
        });
        if (_foreground) {
          if (!_visibleIn(epoch)) unawaited(_reloadForeground());
          _showLatest();
        }
      }
    }
  }

  Future<void> _syncPhoneReminder({bool askPermission = false}) async {
    final sync = widget.reminderSync;
    if (sync == null || !mounted || !_foreground) return;
    final version = ++_reminderSyncVersion;
    final revision = _dialogue.reminderRevision;
    guard(Role.reminder, 'reminder.reconcile');
    PhoneReminder result;
    try {
      result = await sync(askPermission: askPermission);
    } on Object {
      result = (revision: revision, state: PhoneReminderState.unknown);
    }
    if (!mounted ||
        !_foreground ||
        version != _reminderSyncVersion ||
        revision != _dialogue.reminderRevision) {
      return;
    }
    setState(() {
      _dialogue.updatePhoneReminder(result);
      _visible = _bookingView();
    });
  }

  Future<bool> _persistBooking({
    bool askReminderPermission = false,
    bool refreshReminder = false,
  }) async {
    final store = widget.bookingStore;
    final saved = _dialogue.savedBooking;
    if (store == null || saved == null || saved == _storedBooking) {
      if (askReminderPermission || refreshReminder) {
        await _syncPhoneReminder(askPermission: askReminderPermission);
      }
      return true;
    }
    final epoch = _visibilityEpoch;
    setState(() {
      _bookingBusy = true;
      _visible = _bookingView();
    });
    try {
      if (!await store.replace(_storedBooking, saved)) {
        throw StateError('demo booking changed');
      }
      if (!_visibleIn(epoch)) return false;
      _storedBooking = saved;
      await _syncPhoneReminder(askPermission: askReminderPermission);
      return true;
    } on Object {
      if (_visibleIn(epoch)) {
        _dialogue.restoreBooking(null);
        _bookingReady = false;
        _voice.end();
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _bookingBusy = false;
          _visible = _bookingView();
        });
        if (_foreground) {
          if (!_visibleIn(epoch)) unawaited(_reloadForeground());
          _showLatest();
        }
      }
    }
  }

  Future<bool> _restorePreferences() async {
    if (!mounted || !_foreground) return false;
    final epoch = _visibilityEpoch;
    final version = _preferenceVersion;
    try {
      final restored = await _memory.recall();
      if (!_visibleIn(epoch) || version != _preferenceVersion) return false;
      setState(() {
        _dialogue.rememberedLocality =
            restored.facts[MemoryKind.locality]?.value;
        _dialogue.rememberedDoctor =
            restored.facts[MemoryKind.discussedDoctor]?.value;
        final language = restored.facts[MemoryKind.language]?.value;
        if (language != null && !_voice.running) {
          _dialogue.language = Language.values.byName(language);
        }
        _visible = _bookingView();
      });
      return true;
    } on Object {
      if (_visibleIn(epoch)) _showMemoryUnavailable();
      return false;
    }
  }

  void _showMemoryUnavailable() {
    setState(
      () => _memoryFeedback = _label(
        'Saved preferences are unavailable.',
        'सहेजी गई पसंद उपलब्ध नहीं है।',
        'Saved pasand uplabdh nahi hai.',
      ),
    );
  }

  Future<void> _savePreference(MemoryKind kind, String value) async {
    _preferenceVersion++;
    try {
      await _memory.remember(kind, value);
    } on Object {
      if (mounted && _foreground) _showMemoryUnavailable();
    }
  }

  Future<void> _forgetPreferences() async {
    if (!_foreground || _bookingBusy) return;
    _preferenceVersion++;
    setState(() {
      _dialogue.clearTransient();
      _visible = _bookingView();
      _dialogue.rememberedLocality = null;
      _dialogue.rememberedDoctor = null;
    });
    try {
      await _memory.forget();
      if (!mounted || !_foreground) return;
      setState(
        () => _memoryFeedback = _label(
          'Saved preferences cleared.',
          'सहेजी गई पसंद हटा दी गई।',
          'Saved pasand hata di gayi.',
        ),
      );
    } on Object {
      if (mounted && _foreground) _showMemoryUnavailable();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_foreground) {
        setState(() {
          _foreground = true;
          _visible = _bookingView();
        });
        unawaited(_reloadForeground());
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (!_foreground) return;
      setState(() {
        _foreground = false;
        _visibilityEpoch++;
        _reminderSyncVersion++;
        _stop();
        _input.clear();
        _history.clear();
        widget.companion?.clear();
        _sources = [];
        _selectableSources = false;
        _activeDish = null;
        _recipeMenu = false;
        _invalidateConditions();
        _serviceLinks = const [];
        _visibleLine = null;
        _conversationLanguage = null;
        _hasDraft = false;
        _dialogue.clearTransient();
        _dialogue.rememberedLocality = null;
        _dialogue.rememberedDoctor = null;
        _memoryFeedback = null;
        if (widget.bookingStore != null) _bookingReady = false;
        _visible = _bookingView();
      });
      _voice.end();
      if (!_rehearsal) unawaited(_cancelNative(clearReply: true));
    }
  }

  @override
  void dispose() {
    _tearingDown = true;
    widget.companion?.clear();
    if (_rehearsal && _canHandoff) _handoff.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _voice.end();
    if (!_rehearsal) unawaited(_cancelNative(clearReply: true));
    _typingFocus.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final anchor = _latest.currentContext;
      if (!_rehearsal && _history.isEmpty && _orbMode == OrbMode.idle) {
        _scroll.jumpTo(0);
      } else if (!_rehearsal || anchor == null || _status != null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      } else {
        // Read the full review before scrolling down to its approval button.
        Scrollable.ensureVisible(anchor);
      }
    });
  }

  void _switch(Language language) {
    if (_bookingBusy ||
        (language == _dialogue.language && language == _replyLanguage)) {
      return;
    }
    if (_voice.active && _voice.failure != null) {
      _voice.pauseForInput();
      setState(() {
        _dialogue.language = language;
        _conversationLanguage = language;
        _status = _phaseStatus;
      });
      return;
    }
    if (!_rehearsal) {
      final hadMessages = _history.isNotEmpty;
      setState(() {
        _stop();
        _dialogue.language = language;
        _conversationLanguage = language;
        if (hadMessages) {
          if (!_checkingCurrent) {
            _history.add((
              user: false,
              text: _visible.reply,
              conditions: _conditions,
            ));
          }
          _visibleLine = ReplyLine.language;
          _visible = Turn(
            language.pick(
              'We can continue in English.',
              'जी, हम हिंदी में बात कर सकते हैं।',
              'जी, हम Hinglish में बात कर सकते हैं।',
            ),
            const [],
          );
        } else {
          _serviceLinks = const [];
          _visibleLine = null;
          _visible = _bookingView();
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
      return;
    }
    setState(() {
      _stop();
      _dialogue.language = language;
      _visible = _bookingView();
    });
    unawaited(_savePreference(MemoryKind.language, language.name));
    if (_voice.running) _voice.resumeListening();
    _showLatest();
  }

  // Never turn spoken or typed text into a confirmation button press.
  Future<void> _send({Turn? from, String? choice}) async {
    if (!_foreground || _bookingBusy) return;
    if (from != null && !identical(from, _visible)) return;
    if (!_bookingReady) {
      if (choice == _retryBooking) await _restoreBooking();
      return;
    }
    if (_audio == _Audio.listening || (from != null && _hasDraft)) return;
    final message = choice ?? _input.text.trim();
    if (message.isEmpty) return;
    if (_connectedMode &&
        RegExp(
          r'^(?:bas saathi|बस साथी|end conversation|clear chat|बात खत्म)[.।!]?$',
          caseSensitive: false,
        ).hasMatch(message)) {
      _voice.end();
      widget.companion?.clear();
      setState(() {
        _stop();
        _invalidateConditions();
        _history.clear();
        _input.clear();
        _hasDraft = false;
        _visibleLine = null;
        _conversationLanguage = null;
        _serviceLinks = [];
        _visible = _bookingView();
      });
      FocusScope.of(context).unfocus();
      return;
    }
    if (!_rehearsal && !_connectedMode && _autoSpeak) _hosted.preparePlayback();
    final askReminderPermission = _dialogue.isReminderConfirmation(
      from,
      message,
    );
    FocusScope.of(context).unfocus();
    _pauseTyping();
    setState(() {
      _stop();
      if (_rehearsal) _route(message, from: from);
      _input.clear();
      _hasDraft = false;
    });
    if (!_rehearsal && !await _routeEveryday(message)) return;
    if (_rehearsal &&
            !await _persistBooking(
              askReminderPermission: askReminderPermission,
              refreshReminder: _dialogue.isReminderStatusRequest(message),
            ) ||
        !mounted ||
        !_foreground) {
      return;
    }
    _showLatest();
    if (!await _finishWeather() || !mounted || !_foreground) return;
    if (_voice.active) {
      _voice.reply(_spokenReply);
    } else if (_autoSpeak && !_voice.running) {
      unawaited(_toggle(_Audio.speaking).whenComplete(_arm));
    } else {
      _showLatest();
      _arm();
    }
  }

  Future<bool> _finishWeather() async {
    final query = _dialogue.pendingWeather;
    if (query == null) return true;
    final result = await _winterCheck(query);
    if (!mounted || !_foreground || !_dialogue.finishWeather(query, result)) {
      return false;
    }
    setState(() => _visible = _dialogue.current);
    _showLatest();
    return true;
  }

  void _route(String message, {Turn? from}) {
    final previousArea = _dialogue.locality;
    final previousDoctor = _dialogue.discussedDoctor;
    if (!_visible.ephemeral) {
      _history.add((user: false, text: _visible.reply, conditions: null));
    }
    _history.add((user: true, text: message, conditions: null));
    if (_history.length > 32) _history.removeRange(0, _history.length - 32);
    _visible = from == null
        ? _dialogue.handle(message)
        : _dialogue.choose(message, from: from);
    final area = _dialogue.locality;
    if (area != null && area != previousArea) {
      _dialogue.rememberedLocality = area;
      unawaited(_savePreference(MemoryKind.locality, area));
    }
    final doctor = _dialogue.discussedDoctor;
    if (doctor != null && previousDoctor != doctor) {
      _dialogue.rememberedDoctor = doctor;
      unawaited(_savePreference(MemoryKind.discussedDoctor, doctor));
    }
  }

  void _invalidateConditions() {
    widget.companion?.cancel();
    _review = null;
    _sources = [];
    _selectableSources = false;
    _bookingOffers = const [];
    _familyDraft = false;
    _conditionsRequest++;
    _conditions = null;
    _checkingCurrent = false;
  }

  Future<bool> _routeEveryday(String message) async {
    if (!_rehearsal && requestsFamilyAlert(message)) {
      if (_voice.running) _voice.end();
      if (_voice.running) _voice.end();
      setState(() {
        _addEverydayMessage(
          _label('Family alert', 'परिवार का संदेश', 'Family alert'),
        );
        _invalidateConditions();
        _serviceLinks = const [];
        _visibleLine = null;
        _familyDraft = true;
        _visible = Turn(
          _label(
            'Enter the recipient and message to review your family alert.',
            'परिवार का संदेश जाँचने के लिए फ़ोन नंबर और संदेश लिखें।',
            'Family alert review karne ke liye number aur message likhein.',
          ),
          const [],
        );
      });
      _showLatest();
      return true;
    }
    if (_connectedMode) {
      setState(() {
        _addEverydayMessage(message);
        _invalidateConditions();
        _checkingCurrent = true;
        _visibleLine = null;
        _serviceLinks = [];
        _visible = Turn(
          _label('Thinking…', 'सोच रही हूँ…', 'Soch rahi hoon…'),
          const [],
        );
      });
      _showLatest();
      final request = _conditionsRequest;
      final language = _replyLanguage;
      final answer = await widget.companion!.turn(message, language);
      if (!mounted ||
          !_foreground ||
          request != _conditionsRequest ||
          answer == null) {
        return false;
      }
      setState(() {
        _checkingCurrent = false;
        _visible = Turn(answer.text, const []);
        _serviceLinks = answer.links;
        _sources = answer.sources;
        _selectableSources = answer.selectable;
        _bookingOffers = answer.offers;
        _review = answer.review;
        if (answer.weather case final data?) {
          _conditions = (data: data, language: language);
        }
      });
      if (_pendingBooking) unawaited(_refreshPendingBooking());
      if (_wakeDiagnostic) {
        debugPrint(
          'SaathiTurn render sources=${answer.sources.length} weather=${answer.weather != null} mapped=${answer.mapped}',
        );
      }
      _showLatest();
      return true;
    }
    final current = asksCurrentWeather(message);
    setState(() {
      _addEverydayMessage(message);
      _invalidateConditions();
      _checkingCurrent = current;
      if (current) {
        _activeDish = null;
        _recipeMenu = false;
        _visibleLine = null;
        _serviceLinks = const [];
        _visible = Turn(
          _label(
            'Checking current conditions in Srinagar…',
            'श्रीनगर का मौजूदा मौसम देख रही हूँ…',
            'Srinagar का मौजूदा मौसम देख रही हूँ…',
          ),
          const [],
        );
      } else {
        final answer = answerEveryday(
          message,
          _replyLanguage,
          activeDish: _activeDish,
          recipeMenu: _recipeMenu,
        );
        if (answer.line != ReplyLine.language) {
          _activeDish = answer.dish;
          _recipeMenu = answer.line == ReplyLine.recipe;
        }
        _visibleLine = answer.line;
        _serviceLinks = answer.links;
        _visible = Turn(answer.text, const []);
      }
    });
    _showLatest();
    if (!current) return true;

    final request = _conditionsRequest;
    final language = _replyLanguage;
    guard(Role.winter, 'weather.current');
    final data = await (widget.weatherLookup ?? loadCurrentConditions)();
    if (!mounted || !_foreground || request != _conditionsRequest) return false;

    setState(() {
      _checkingCurrent = false;
      if (data == null) {
        _visibleLine = ReplyLine.weather;
        _visible = Turn(
          language.pick(
            'Current conditions are unavailable. You can still check official district warnings below.',
            'अभी के मौसम की जानकारी उपलब्ध नहीं है। नीचे ज़िले की आधिकारिक चेतावनियाँ देख सकते हैं।',
            'अभी के मौसम की जानकारी उपलब्ध नहीं है। नीचे district warnings देख सकते हैं।',
          ),
          const [],
        );
        _serviceLinks = const [PublicService.weather];
      } else {
        _conditions = (data: data, language: language);
        _visibleLine = ReplyLine.currentWeather;
        _visible = Turn(data.summary(language), const []);
      }
    });
    _showLatest();
    return true;
  }

  void _addEverydayMessage(String message) {
    if (_history.isNotEmpty && !_checkingCurrent) {
      _history.add((
        user: false,
        text: _visible.reply,
        conditions: _rehearsal ? null : _conditions,
      ));
    }
    _history.add((user: true, text: message, conditions: null));
    if (_history.length > 32) _history.removeRange(0, _history.length - 32);
    _conversationLanguage = Language.forTurn(message, _replyLanguage);
  }

  void _syncVoice() {
    if (!mounted || _tearingDown) return;
    if (_wakeDiagnostic && _lastWakeDiagnosticPhase != _voice.phase) {
      _lastWakeDiagnosticPhase = _voice.phase;
      debugPrint('SaathiWake phase=${_voice.phase.name}');
    }
    if (!_voice.active && _transferredConversation != null) {
      final id = _transferredConversation!;
      _transferredConversation = null;
      if (_foreground && _voice.failure != 'cancelled') {
        unawaited(_finishTransferredConversation(id));
      }
    }
    setState(() {
      if (_hadLiveConversation && !_voice.active) {
        if (!_rehearsal) unawaited(_cancelNative(clearReply: true));
        _dialogue.clearTransient();
        _conversationLanguage = null;
        _serviceLinks = const [];
        _visibleLine = null;
        _visible = _bookingView();
        _input.clear();
        _history.clear();
        widget.companion?.clear();
        _sources = [];
        _selectableSources = false;
        _activeDish = null;
        _recipeMenu = false;
        _invalidateConditions();
        _hasDraft = false;
      }
      if (_voice.running && !_hadVoiceRunning) _snowfallCount++;
      _hadVoiceRunning = _voice.running;
      if (_connectedMode &&
          _standby &&
          _hadVoiceRunning == false &&
          _voice.failure == null &&
          !_hasDraft &&
          !_checkingCurrent) {
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted && !_hasDraft && !_typingFocus.hasFocus) {
            _arm();
          }
        });
      }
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
    VoicePhase.checking =>
      _rehearsal ? null : _label('Thinking…', 'देख रही हूँ…', 'थोड़ा रुकिए…'),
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
      if (_connectedMode) _setStandby(false);
      _voice.end();
      return;
    }
    if (!_bookingReady || _bookingBusy || _installingRecognition) return;
    if (!_rehearsal) _hosted.preparePlayback();
    if (_audio != _Audio.idle) {
      setState(() {
        _generation++;
        _audio = _Audio.idle;
      });
      final generation = _generation;
      await _cancelNative();
      if (!mounted ||
          !_foreground ||
          _bookingBusy ||
          !_bookingReady ||
          generation != _generation) {
        return;
      }
    }
    if (_connectedMode && waitForPhrase) _setStandby(true);
    if (!_hasDraft) _voice.start(waitForPhrase: waitForPhrase);
  }

  Future<void> _finishTransferredConversation(int id) async {
    try {
      await _handoff.invokeMethod<void>('end', id);
    } on PlatformException {
      // The capture service can already have stopped.
    } on MissingPluginException {
      // Some test environments do not have the Android bridge.
    }
  }

  void _replay() {
    if (_bookingBusy || _checkingCurrent) return;
    if (!_rehearsal) _hosted.preparePlayback();
    if (_connectedMode && _voice.running && !_voice.active) {
      _voice.end();
      unawaited(_toggle(_Audio.speaking).whenComplete(_arm));
      return;
    }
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
    if (_voice.running ||
        !_foreground ||
        _bookingBusy ||
        (!_bookingReady && mode == _Audio.listening)) {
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
              kIsWeb && !_rehearsal
                  ? 'The microphone is unavailable. Type here, or set up voice in Settings.'
                  : 'Voice input is unavailable. You can type instead.',
              kIsWeb && !_rehearsal
                  ? 'माइक उपलब्ध नहीं है। लिखें या सेटिंग में आवाज़ चालू करें।'
                  : 'माइक उपलब्ध नहीं है। आप लिख सकते हैं।',
              kIsWeb && !_rehearsal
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
    if (_familyDraft) {
      void dismiss() {
        if (!mounted || !_familyDraft) return;
        setState(() => _familyDraft = false);
      }

      return PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) dismiss();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              _label('Family alert', 'परिवार का संदेश', 'Family alert'),
            ),
            leading: BackButton(onPressed: dismiss),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: FamilyAlertEditor(
                key: ValueKey('family-$_conditionsRequest'),
                language: _replyLanguage,
                isCurrent: () => mounted && _foreground && _familyDraft,
                onCancel: dismiss,
              ),
            ),
          ),
        ),
      );
    }

    if (!_rehearsal) {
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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: LayoutBuilder(
              builder: (context, size) {
                final scale = MediaQuery.textScalerOf(context).scale(18) / 18;
                final compact = size.maxHeight < 430 * scale;
                final turn = _visible;
                return Column(
                  children: [
                    if (!compact) _header(),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        child: Column(
                          children: [
                            if (compact) _header(),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                24,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final item in _history)
                                    _bubble(item.text, user: item.user),
                                  KeyedSubtree(
                                    key: _latest,
                                    child: _bubble(turn.reply, latest: true),
                                  ),
                                  for (int i = 0; i < turn.choices.length; i++)
                                    _choice(turn, i),
                                  if (_status != null)
                                    Semantics(
                                      liveRegion: true,
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 10),
                                        child: Text(
                                          _status!,
                                          key: const Key('speechStatus'),
                                          style: const TextStyle(
                                            color: _ink,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _composer(showLabel: size.maxWidth >= 365 * scale),
                  ],
                );
              },
            ),
          ),
        ),
      ),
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

  Future<void> _prepareBookingOffer(BookingOffer offer) async {
    if (!_foreground ||
        _hasDraft ||
        _checkingCurrent ||
        !_bookingOffers.contains(offer)) {
      return;
    }
    final epoch = _visibilityEpoch;
    final request = _conditionsRequest;
    _pauseTyping();
    setState(() {
      _review = null;
      _bookingOffers = const [];
      _checkingCurrent = true;
    });
    final result = await widget.companion!.chooseOffer(
      offer.id,
      _replyLanguage,
    );
    if (!_visibleIn(epoch) || request != _conditionsRequest) return;
    setState(() {
      _checkingCurrent = false;
      if (result != null) {
        _visible = Turn(result.text, const []);
        _review = result.review;
      }
    });
    _showLatest();
    if (_voice.active) _voice.reply(_spokenReply);
  }

  Future<void> _approveReview(String id) async {
    if (!_foreground || id != _review || _hasDraft || _checkingCurrent) return;
    final epoch = _visibilityEpoch;
    final request = _conditionsRequest;
    _pauseTyping();
    setState(() {
      _review = null;
      _checkingCurrent = true;
    });
    final result = await widget.companion!.approve(id, _replyLanguage);
    if (!_visibleIn(epoch) || _conditionsRequest != request) return;
    setState(() {
      _checkingCurrent = false;
      if (result != null) _visible = Turn(result.text, const []);
    });
    unawaited(_refreshPendingBooking());
    if (_voice.active) _voice.reply(_spokenReply);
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
                    child: _bubble(_visible.reply, latest: true),
                  ),
                  if (_conditions case final conditions?)
                    _weatherAttachment(conditions),
                  if (_visibleLine == ReplyLine.directory)
                    OutlinedButton(
                      key: const ValueKey('hospital-directory'),
                      onPressed: _presentDirectory,
                      child: Text(
                        _label(
                          'Find hospitals',
                          'अस्पताल खोजें',
                          'Hospital khojein',
                        ),
                      ),
                    ),
                  if (!_hasDraft)
                    for (final (index, offer) in _bookingOffers.indexed)
                      OutlinedButton(
                        key: ValueKey('reviewBookingOffer-$index'),
                        onPressed: _checkingCurrent
                            ? null
                            : () => _prepareBookingOffer(offer),
                        child: Text(
                          _label(
                            'Review ${offer.label}',
                            '${offer.label} की समीक्षा करें',
                            '${offer.label} review karein',
                          ),
                        ),
                      ),
                  if (_review case final review?)
                    FilledButton(
                      onPressed: _hasDraft || _checkingCurrent
                          ? null
                          : () => _approveReview(review),
                      child: Text(
                        _label(
                          'Approve local preview',
                          'स्थानीय परीक्षण की मंज़ूरी दें',
                          'Local preview approve karein',
                        ),
                      ),
                    ),
                  if (_selectableSources)
                    for (final (index, source) in _sources.indexed)
                      OutlinedButton(
                        onPressed: _hasDraft || _checkingCurrent
                            ? null
                            : () => _send(choice: 'Option ${index + 1}'),
                        child: Text(
                          _label(
                            'Select ${source.title}',
                            '${source.title} चुनें',
                            '${source.title} chunein',
                          ),
                        ),
                      ),
                  for (final source in _sources)
                    TextButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: Text('${source.title} · ${source.url.host}'),
                      onPressed: () async {
                        if (_foreground && _sources.contains(source)) {
                          await launchUrl(
                            source.url,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                    ),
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
                _visible.reply,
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
              if (value == 'weatherAlerts') {
                unawaited(_presentWeatherAlerts());
              } else if (value == 'wake') {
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
              if (_androidCapture)
                PopupMenuItem(
                  value: 'weatherAlerts',
                  child: Text(
                    _label('Weather alerts', 'मौसम सूचनाएँ', 'Weather alerts'),
                  ),
                ),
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
                      'Wait for “Suno Saathi” or “Hey Saathi”',
                      '“सुनो साथी” या “हे साथी” के लिए सुनें',
                      '“Suno Saathi” ya “Hey Saathi” ke liye sunein',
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

  Future<void> _presentWeatherAlerts() async {
    if (!_foreground || !_androidCapture) return;
    guard(Role.winter, 'weather.alerts.settings');
    final epoch = _visibilityEpoch;
    bool current() => _visibleIn(epoch);
    final resume = _voice.active;
    if (resume) _voice.pauseForInput();
    await showDialog<void>(
      context: context,
      builder: (_) =>
          WeatherAlertSettings(language: _replyLanguage, isCurrent: current),
    );
    if (resume && current() && _voice.active) _voice.resumeListening();
  }

  Future<void> _presentDirectory() async {
    if (!_foreground || _visibleLine != ReplyLine.directory) return;
    guard(Role.directory, 'directory.search');
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        await launchUrl(
          Uri.parse('http://127.0.0.1:8792/'),
          webOnlyWindowName: '_blank',
        );
      }
      return;
    }
    final epoch = _visibilityEpoch;
    bool current() => _visibleIn(epoch) && _visibleLine == ReplyLine.directory;
    final resume = _voice.active;
    if (resume) _voice.pauseForInput();
    await showDialog<void>(
      context: context,
      builder: (_) => HospitalDirectoryDialog(
        language: _replyLanguage,
        isCurrent: current,
        lookup: _androidCapture ? deviceLocality : null,
      ),
    );
    if (resume && current() && _voice.active) _voice.resumeListening();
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

  Widget _header() => ColoredBox(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: _pine,
                child: Icon(
                  Icons.landscape_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text(
                  'Saathi',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Text(
                  _label(
                    'Demo only · No real bookings',
                    'डेमो · असली बुकिंग नहीं',
                    'Demo · Asli booking nahi',
                  ),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Color(0xff844016),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                key: const Key('preferencesMenu'),
                tooltip: _label(
                  'Saved preferences',
                  'सहेजी गई पसंद',
                  'Saved pasand',
                ),
                onSelected: (value) {
                  if (value == 'forget') {
                    unawaited(_forgetPreferences());
                  } else if (value == 'acknowledgements') {
                    setState(
                      () => _briefAcknowledgements = !_briefAcknowledgements,
                    );
                  }
                },
                itemBuilder: (_) => [
                  CheckedPopupMenuItem(
                    value: 'acknowledgements',
                    checked: _briefAcknowledgements,
                    child: Text(
                      _label(
                        'Brief voice acknowledgments',
                        'छोटे बोलकर जवाब',
                        'Chhote voice jawaab',
                      ),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'forget',
                    child: Text(
                      _label(
                        'Forget saved preferences',
                        'सहेजी गई पसंद हटाएँ',
                        'Saved pasand hatayein',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_memoryFeedback != null)
            Semantics(liveRegion: true, child: Text(_memoryFeedback!)),
          DecoratedBox(
            decoration: BoxDecoration(
              color: _frost,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                for (final language in Language.values)
                  Expanded(child: _languageButton(language)),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _languageButton(Language language) {
    final selected = _dialogue.language == language;
    return Semantics(
      selected: selected,
      child: TextButton(
        key: ValueKey('lang-${language.name}'),
        onPressed: () => _switch(language),
        style: TextButton.styleFrom(
          backgroundColor: selected ? _pine : null,
          foregroundColor: selected ? Colors.white : _ink,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          minimumSize: const Size(48, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        child: Text(switch (language) {
          Language.english => 'English',
          Language.hindi => 'हिन्दी',
          Language.hinglish => 'Hinglish',
        }, textAlign: TextAlign.center),
      ),
    );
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
          color: _rehearsal ? (user ? _pine : Colors.white) : null,
          gradient: _rehearsal
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: user
                      ? const [Color(0xe1386194), Color(0xcb214f8b)]
                      : const [Color(0xe825405f), Color(0xd8132a47)],
                ),
          border: _rehearsal
              ? null
              : Border.all(
                  color: user
                      ? const Color(0xa476baff)
                      : const Color(0x627cafd5),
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
                style: TextStyle(
                  color: !_rehearsal ? snow : (user ? Colors.white : _ink),
                  fontSize: _rehearsal ? 20 : 18,
                  height: _rehearsal ? 1.4 : 1.45,
                ),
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
                  foregroundColor: _rehearsal ? null : glacier,
                  textStyle: TextStyle(
                    fontFamily: _rehearsal ? null : 'Manrope',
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
            if (_rehearsal && latest && !_voice.running)
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  key: const Key('autoSpeak'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _label(
                      'Read new replies aloud',
                      'नए जवाब बोलकर सुनाएँ',
                      'Naye jawab bolkar sunayein',
                    ),
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  value: _autoSpeak,
                  onChanged: (enabled) => setState(() {
                    _autoSpeak = enabled;
                    if (!enabled && _audio == _Audio.speaking) _stop();
                  }),
                ),
              ),
            if (_rehearsal && latest && !_voice.running)
              TextButton(
                key: const Key('waitForWake'),
                onPressed: _hasDraft
                    ? null
                    : () => _startVoice(waitForPhrase: true),
                child: Text(
                  _label(
                    'Wait for “Suno Saathi” or “Hey Saathi”',
                    '“सुनो साथी” या “हे साथी” के लिए सुनें',
                    '“Suno Saathi” ke liye sunein',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (user || _rehearsal) return bubble;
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

  Widget _choice(Turn turn, int index) {
    final label = turn.choices[index];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton(
        key: ValueKey('choice-$index'),
        onPressed: _hasDraft || _audio == _Audio.listening
            ? null
            : () => _send(from: turn, choice: label),
        style: OutlinedButton.styleFrom(
          backgroundColor: const Color(0xffe2f3ed),
          minimumSize: const Size(64, 54),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: const BorderSide(color: Color(0xff63978d)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  Widget _composer({required bool showLabel}) {
    final listening = _audio == _Audio.listening;
    final recording = listening || _voice.running;

    final talk = recording
        ? _label('End', 'बंद करें', 'Band karein')
        : _label('Talk', 'बात करें', 'Baat karein');
    return ColoredBox(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Tooltip(
              message: recording
                  ? talk
                  : _label(
                      'Talk · hold to dictate for editing',
                      'बात करें · लिखवाने के लिए दबाकर रखें',
                      'Baat karein · likhwane ke liye dabaye rakhein',
                    ),
              child: FilledButton(
                key: const Key('mic'),
                onPressed: listening
                    ? () => _toggle(_Audio.listening)
                    : _startVoice,
                onLongPress: _voice.running
                    ? null
                    : () => _toggle(_Audio.listening),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(56, 56),
                  padding: EdgeInsets.symmetric(
                    horizontal: showLabel ? 14 : 10,
                  ),
                  backgroundColor: recording ? const Color(0xffa02923) : _pine,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      recording ? Icons.stop_rounded : Icons.mic_rounded,
                      size: 28,
                    ),
                    if (showLabel) ...[
                      const SizedBox(width: 6),
                      Text(
                        talk,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: _messageInput(listening)),
            const SizedBox(width: 8),
            _sendButton(listening),
          ],
        ),
      ),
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
          if (_pendingBooking && !_hasDraft)
            TextButton.icon(
              key: const Key('checkPendingBooking'),
              onPressed: _checkingCurrent || listening
                  ? null
                  : () => _send(
                      choice: _replyLanguage == Language.english
                          ? 'Check booking status'
                          : 'बुकिंग की स्थिति',
                    ),
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(
                _label(
                  'Check booking status',
                  'बुकिंग की स्थिति जाँचें',
                  'Booking status dekhein',
                ),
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
    focusNode: _typingFocus,
    minLines: 1,
    maxLines: !_rehearsal && MediaQuery.textScalerOf(context).scale(18) > 25
        ? 1
        : 2,
    enabled: !listening && _bookingReady && !_bookingBusy,
    style: TextStyle(color: _rehearsal ? _ink : snow, fontSize: 18),
    textInputAction: TextInputAction.send,
    onSubmitted: (_) => _send(),
    onTap: _pauseTyping,
    onChanged: (text) {
      if (text.trim().isNotEmpty) _pauseTyping();
      setState(() {
        _hasDraft = text.trim().isNotEmpty;
        if (_hasDraft && _review != null) {
          _review = null;
          widget.companion?.cancel();
        }
        _status = null;
      });
    },
    onTapOutside: (_) => FocusScope.of(context).unfocus(),
    decoration: InputDecoration(
      hintText: _rehearsal
          ? _label('Type here', 'यहाँ लिखें', 'Yahan likhein')
          : _label('Ask Saathi', 'साथी से पूछें', 'Saathi se poochhein'),
      hintStyle: _rehearsal ? null : const TextStyle(color: mist, fontSize: 18),
      hintMaxLines: 1,
      enabledBorder: _rehearsal
          ? null
          : const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(26)),
              borderSide: BorderSide.none,
            ),
      filled: true,
      fillColor: _rehearsal ? _frost : Colors.transparent,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 14,
        vertical: _rehearsal ? 16 : 12,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_rehearsal ? 16 : 26),
      ),
      focusedBorder: _rehearsal
          ? null
          : const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(26)),
              borderSide: BorderSide(color: glacier, width: 1.6),
            ),
      suffixIcon: !_rehearsal && _hasDraft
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
      minimumSize: _rehearsal ? const Size.square(52) : const Size.square(48),
      backgroundColor: _rehearsal ? null : glacier,
      foregroundColor: _rehearsal ? null : midnight,
    ),
    icon: const Icon(Icons.send_rounded, size: 23),
  );
}
