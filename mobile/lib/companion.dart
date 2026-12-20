import 'dart:convert';
import 'package:flutter/services.dart';
import 'speech_platform.dart';
import 'package:flutter/foundation.dart';
import 'companion_transport.dart';
import 'booking_recovery.dart';
import 'everyday.dart';
import 'hospital_directory.dart';
import 'current_weather.dart';
import 'language.dart';
import 'local_tools.dart';
import 'orchestrator.dart';

typedef BookingOffer = ({String id, String label});

class CompanionAnswer {
  const CompanionAnswer(
    this.text, {
    this.weather,
    this.sources = const [],
    this.offers = const [],
    this.links = const [],
    this.mapped = false,
    this.selectable = false,
    this.review,
  });
  final String text;
  final CurrentConditions? weather;
  final List<DirectorySource> sources;
  final List<BookingOffer> offers;
  final List<PublicService> links;
  final bool mapped, selectable;
  final String? review;
}

typedef CompanionPost =
    Future<Map<String, dynamic>> Function(String, Map<String, dynamic>);

class Companion {
  Companion({
    this.startAutomatically = true,
    this.recoveryStore,
    this.post,
    this.lookup = deviceLocality,
    this.resolve = resolvePlace,
    this.map = mappedHospitals,
    this.conditions = localWeather,
  });
  final bool startAutomatically;
  final BookingRecoveryStore? recoveryStore;
  final _transport = CompanionTransport();
  final _audioTransport = CompanionTransport();

  void stopSpeech() => _audioTransport.cancel();

  Future<void> speak(
    String text,
    String locale, {
    required VoidCallback onPlaybackStart,
    required bool Function() current,
  }) async {
    const speech = SaathiSpeech();
    bool started = false;
    try {
      await speech.speak(
        text,
        locale,
        onPlaybackStart: () {
          started = true;
          onPlaybackStart();
        },
      );
    } on PlatformException catch (e) {
      if (started ||
          !current() ||
          !{'unavailable', 'failed'}.contains(e.code) ||
          _memory.isEmpty ||
          _memory.last['role'] != 'assistant' ||
          _memory.last['content'] != text) {
        rethrow;
      }
      final data = await (post ?? _audioTransport.post)('/speech', {
        'text': text,
        'locale': locale,
      });
      if (!current()) return;
      final audio = base64Decode(data['audio'] as String);
      if (audio.length < 64 || audio.length > 964096) {
        throw const FormatException();
      }
      await speech.playReplyAudio(audio, onPlaybackStart: onPlaybackStart);
    }
  }

  final CompanionPost? post;
  final LocalityLookup lookup;
  final Future<Place?> Function(String) resolve;
  final Future<List<DirectorySource>> Function(Place) map;
  final Future<CurrentConditions> Function(Place) conditions;
  final _memory = <Map<String, String>>[];
  String? _city, _awaiting, _lastTool;
  String? _directoryGoal,
      _directoryCategory,
      _discoveryLocality,
      _requestedWhen;
  bool _governmentHandoff = false;
  bool _awaitingCategory = false;
  final _bookable = <Uri, String>{};
  final _guides = <Uri, String>{};
  List<DirectorySource> _facilities = [];
  String? _chosen;
  int _generation = 0;
  bool _offline = false;
  String? _portal, _review, _unsettledOperation, _recoveryScope;
  bool _clarifying = false, _hasAvailability = false;
  List<BookingOffer> _offered = const [];

  static List<String> _reviewTerms(Map quote) {
    final data = quote['terms'];
    if (data == null) return const [];
    if (data is! List || data.length > 8) throw const FormatException();
    final invalid = RegExp(
      r'[\p{Cc}\p{Cf}<>]|https?:',
      unicode: true,
      caseSensitive: false,
    );
    final used = <String>{};
    return data
        .map((row) {
          if (row is! Map || row.length != 2) throw const FormatException();
          final label = row['label'], value = row['value'];
          if (label is! String ||
              value is! String ||
              label.isEmpty ||
              label.length > 40 ||
              value.isEmpty ||
              value.length > 160 ||
              invalid.hasMatch(label) ||
              invalid.hasMatch(value) ||
              !used.add(label.trim().toLowerCase())) {
            throw const FormatException();
          }
          return '$label · $value';
        })
        .toList(growable: false);
  }

  Future<CompanionAnswer?> _appointment(
    Map<String, dynamic> request,
    Language lang, {
    BookingOperation? saved,
  }) async {
    final generation = _generation;
    final hi = lang != Language.english;
    final submit = request['action'] == 'approve';
    final recover = request['action'] == 'recover';
    guard(
      Role.booking,
      submit
          ? 'booking.commit'
          : recover
          ? 'booking.status'
          : 'booking.quote',
    );
    try {
      final data = await (post ?? _transport.post)('/appointment', request);
      if (generation != _generation) return null;
      if (data['state'] == 'wrongScope') {
        return CompanionAnswer(
          hi
              ? 'पुरानी बुकिंग की स्थिति के लिए मूल बुकिंग सेवा से फिर जुड़ें।'
              : 'Reconnect to the original booking service to check this request.',
        );
      }
      if (saved != null && data['recoveryScope'] != saved.scope) {
        throw const FormatException();
      }
      if (data['state'] == 'unsupported' ||
          data['state'] == 'bookingDisabled') {
        return CompanionAnswer(
          hi
              ? 'इस विकल्प के लिए बुकिंग पोर्टल जुड़ा नहीं है।'
              : 'This option does not have a connected booking portal.',
        );
      }
      final session = data['session'];
      if (!recover) {
        if (session is! String || session.isEmpty) {
          throw const FormatException();
        }
        _portal = session;
        _clarifying = data['state'] == 'clarify';
        _hasAvailability = data['state'] == 'availability';
      }
      switch (data['state']) {
        case 'clarify':
          if (data['field'] == 'when') {
            return CompanionAnswer(
              hi
                  ? 'किस दिन और कितने बजे?'
                  : 'What day and time would you like?',
            );
          }
          return CompanionAnswer(
            hi
                ? 'अस्पताल का पूरा नाम बताइए।'
                : 'Which hospital would you like to visit?',
          );
        case 'choices':
          final checked = DateTime.parse(data['checkedAt'] as String);
          final age = DateTime.now().difference(checked);
          final entries = data['offers'];
          if (age.inSeconds < -60 ||
              age.inMinutes >= 2 ||
              entries is! List ||
              entries.isEmpty ||
              entries.length > 12) {
            throw const FormatException();
          }
          final ids = <String>{};
          final choices = entries
              .map((entry) {
                if (entry is! Map ||
                    entry['id'] is! String ||
                    !RegExp(
                      r'^[a-f0-9-]{36}$',
                    ).hasMatch(entry['id'] as String) ||
                    !ids.add(entry['id'] as String)) {
                  throw const FormatException();
                }
                final labels = [
                  entry['clinician'] ?? entry['department'],
                  entry['start'],
                  entry['fee'],
                ];
                if (labels.any(
                  (v) => v is! String || v.trim().isEmpty || v.length > 160,
                )) {
                  throw const FormatException();
                }
                return (id: entry['id'] as String, label: labels.join(' · '));
              })
              .toList(growable: false);
          _offered = List.unmodifiable(choices);
          final summary = lang.pick(
            'Choose a listed time to review. No appointment is reserved.',
            'समीक्षा के लिए सूची से समय चुनें। कोई अपॉइंटमेंट आरक्षित नहीं है।',
            'Review ke liye listed time chunein. Appointment abhi reserve nahi hai.',
          );
          return CompanionAnswer(
            [
              summary,
              for (final (index, choice) in choices.indexed)
                '${index + 1}. ${choice.label}',
            ].join('\n'),
            offers: _offered,
          );
        case 'availability':
          final q = data['quote'] as Map;
          final checked = DateTime.parse(data['checkedAt'] as String).toUtc();
          final age = DateTime.now().toUtc().difference(checked);
          if (age.inSeconds < -60 || age.inMinutes >= 2) {
            throw const FormatException();
          }
          final source = Uri.tryParse(data['source'] as String? ?? '');
          final indiaTime = checked
              .add(const Duration(hours: 5, minutes: 30))
              .toIso8601String()
              .substring(11, 16);
          final details =
              [q['site'], q['department'], q['clinician'], q['start'], q['fee']]
                  .whereType<String>()
                  .where((field) => field.isNotEmpty && field.length <= 160);
          return CompanionAnswer(
            [
              hi
                  ? 'पोर्टल पर उपलब्ध समय'
                  : 'Available time from the connected portal',
              ...details,
              ..._reviewTerms(q),
              if (source != null && source.scheme == 'https')
                '${source.host} · $indiaTime IST',
              hi
                  ? 'यह समय आरक्षित नहीं है।'
                  : 'This time has yet to be reserved.',
            ].join('\n'),
          );
        case 'review':
          final q = data['quote'] as Map;
          final fields = [
            'site',
            'department',
            'slot',
            'start',
            'fee',
          ].map((key) => q[key] as String).toList();
          if (fields.any((v) => v.trim().isEmpty || v.length > 160) ||
              data['expires'] <= DateTime.now().millisecondsSinceEpoch) {
            throw const FormatException();
          }
          final scope = data['recoveryScope'];
          if (recoveryStore != null &&
              (scope is! String ||
                  !RegExp(r'^[a-f0-9]{64}$').hasMatch(scope))) {
            return CompanionAnswer(
              hi
                  ? 'बुकिंग मंज़ूरी के लिए जुड़ी सेवा को अपडेट करें।'
                  : 'Update the paired booking service before approving.',
            );
          }
          final terms = _reviewTerms(q);
          _recoveryScope = scope as String?;
          _review = data['id'] as String;
          final heading = hi
              ? 'स्थानीय परीक्षण। विवरण जाँचें।'
              : 'Local preview. Check these details before approving.';
          return CompanionAnswer(
            [
              heading,
              ...fields,
              if (q['clinician'] is String) q['clinician'] as String,
              ...terms,
            ].join('\n'),
            review: _review,
          );
        case 'confirmed':
          final receipt = data['receipt'] as Map;
          final quote = receipt['quote'] as Map;
          final ref = receipt['reference'] as String;
          if (ref.trim().isEmpty ||
              ref.length > 160 ||
              (saved != null && receipt['operation'] != saved.id) ||
              quote['site'] is! String ||
              quote['start'] is! String) {
            throw const FormatException();
          }
          if (submit || recover) {
            await _clearRecovery(saved);
            if (generation != _generation) return null;
          }
          return CompanionAnswer(
            [
              hi ? 'स्थानीय परीक्षण की रसीद' : 'Local preview receipt',
              quote['site'],
              quote['start'],
              ..._reviewTerms(quote),
              ref,
            ].join('\n'),
          );
        case 'noSlots':
          return CompanionAnswer(
            hi
                ? 'पोर्टल पर इस समय के लिए कोई स्लॉट नहीं मिला।'
                : 'The portal returned no slot for that time.',
          );
        case 'changed':
        case 'stale':
          if (submit && saved != null) {
            await _clearRecovery(saved);
            if (generation != _generation) return null;
          }
          return CompanionAnswer(
            hi
                ? 'समय बदल गया या पुष्टि की अवधि खत्म हुई। उपलब्धता फिर जाँचें।'
                : 'The slot changed or the review expired. Check availability again.',
          );
        case 'empty':
          if (recover && saved != null) {
            await _clearRecovery(saved);
            if (generation != _generation) return null;
          }
          return CompanionAnswer(
            hi
                ? 'इस अनुरोध की रसीद नहीं मिली।'
                : 'No receipt was found for this operation.',
          );
        case 'pending':
          return CompanionAnswer(
            hi
                ? 'स्थिति की पुष्टि बाकी है। दोबारा बुक करने से पहले स्थिति जाँचें।'
                : 'The outcome is pending. Check status before trying again.',
          );
        default:
          return CompanionAnswer(
            hi
                ? 'अभी कोई सत्यापित स्लॉट या रसीद नहीं मिली।'
                : 'I have no verified slot or receipt for this request.',
          );
      }
    } catch (_) {
      if (generation != _generation) return null;
      return CompanionAnswer(
        hi
            ? 'पोर्टल से पुष्टि नहीं हुई। पहले स्थिति जाँचें।'
            : 'The portal could not confirm the result. Check status before trying again.',
      );
    }
  }

  Future<void> _clearRecovery(BookingOperation? saved) async {
    _unsettledOperation = null;
    try {
      if (saved != null) await recoveryStore!.clear(saved);
    } on PlatformException {
      // A retained operation can be reconciled again without resubmitting.
    }
  }

  // Only the separate review button can reserve an operation and submit.
  Future<CompanionAnswer?> approve(String id, Language language) async {
    final portal = _portal;
    if (portal == null || id != _review) return null;
    final generation = _generation;
    _review = null;
    BookingOperation? saved;
    final scope = _recoveryScope;
    if (recoveryStore case final store?) {
      var reserved = false;
      try {
        if (scope != null) {
          saved = (id: id, scope: scope);
          reserved = await store.reserve(saved);
        }
      } on PlatformException {
        // A submission requires a durable handle so a lost reply can be recovered.
      }
      if (generation != _generation) return null;
      if (!reserved) {
        return CompanionAnswer(
          language.pick(
            'I couldn’t save this request. Say “check status” before trying again.',
            'यह अनुरोध सहेजा नहीं गया। फिर कोशिश करने से पहले “स्थिति जाँचें” कहें।',
            'Request save nahi hui. Dobara try karne se pehle “check status” boliye.',
          ),
        );
      }
    }
    _unsettledOperation = id;
    return _appointment(
      {'action': 'approve', 'id': portal, 'review': id},
      language,
      saved: saved,
    );
  }

  Future<bool> hasPendingBooking() async {
    try {
      return recoveryStore == null
          ? _unsettledOperation != null
          : await recoveryStore!.read() != null;
    } on PlatformException {
      return false;
    }
  }

  Future<CompanionAnswer?> _recoverBooking(Language language) async {
    final generation = _generation;
    BookingOperation? saved;
    if (recoveryStore case final store?) {
      try {
        saved = await store.read();
      } on PlatformException {
        return generation != _generation
            ? null
            : CompanionAnswer(
                language.pick(
                  'I couldn’t read the saved booking request.',
                  'सहेजा गया बुकिंग अनुरोध नहीं पढ़ सकी।',
                  'Saved booking request padh nahi saki.',
                ),
              );
      }
    }
    if (generation != _generation) return null;
    final operation = saved?.id ?? _unsettledOperation;
    if (operation == null) return null;
    return _appointment(
      {
        'action': 'recover',
        'operation': operation,
        if (saved != null) 'scope': saved.scope,
      },
      language,
      saved: saved,
    );
  }

  void cancel() {
    _generation++;
    _review = null;
    _recoveryScope = null;
    _transport.cancel();
    stopSpeech();
  }

  Future<CompanionAnswer?> chooseOffer(String offer, Language lang) async {
    final session = _portal;
    if (session == null || !_offered.any((value) => value.id == offer)) {
      return null;
    }
    _offered = const [];
    cancel();
    return _appointment({
      'action': 'prepareOffer',
      'id': session,
      'offer': offer,
    }, lang);
  }

  void clear() {
    cancel();
    _memory.clear();
    _offered = const [];
    _portal = null;
    _clarifying = false;
    _hasAvailability = false;
    _city = null;
    _awaiting = null;
    _lastTool = null;
    _facilities = [];
    _chosen = null;
    _resetDiscovery();
    _offline = false;
  }

  static const _officialPortals = {
    'ors': (title: 'ORS Patient Portal', url: 'https://ors.gov.in/orsportal/'),
    'national-museum-delhi': (
      title: 'National Museum, New Delhi',
      url: 'https://nationalmuseumindia.gov.in/en/online-ticket-booking',
    ),
  };

  Future<CompanionAnswer> _publicHandoff(
    String id,
    Language language, {
    List<DirectorySource> sources = const [],
  }) async {
    guard(Role.booking, 'provider.handoff');
    final portal = _officialPortals[id]!;
    var checked = false;
    try {
      final data = await (post ?? _transport.post)('/portal-info', {'id': id});
      final checkedAt = DateTime.tryParse(data['checkedAt'] as String? ?? '');
      final age = checkedAt == null
          ? null
          : DateTime.now().difference(checkedAt);
      checked =
          data['url'] == portal.url &&
          (data['state'] == 'officialEntry' || data['state'] == 'publicForm') &&
          age != null &&
          age.inSeconds >= -30 &&
          age.inSeconds < 120;
    } catch (_) {
      // The official link remains available when the check times out.
    }
    final verification = checked
        ? language.pick(
            'The official page responded to a public check.',
            'आधिकारिक पेज खुलने की पुष्टि हुई।',
            'Official page ka public check hua.',
          )
        : language.pick(
            'I couldn’t verify that the official page is reachable right now.',
            'अभी आधिकारिक पेज खुलने की पुष्टि नहीं हुई।',
            'Abhi official page reach hone ki pushti nahi hui.',
          );
    final guidance = id == 'ors'
        ? language.pick(
            'Sign in on the official ORS portal to see the departments and times it offers. I haven’t verified availability or made a booking.',
            'विभाग और उपलब्ध समय देखने के लिए आधिकारिक ORS पोर्टल पर साइन इन करें। उपलब्धता या बुकिंग की पुष्टि नहीं हुई है।',
            'Departments aur timings dekhne ke liye official ORS portal par sign in karein. Availability ya booking confirm nahi hui hai.',
          )
        : language.pick(
            'Continue on the museum’s official ticket page. I haven’t checked tickets for your date or made a reservation.',
            'संग्रहालय के आधिकारिक टिकट पेज पर आगे बढ़ें। आपकी तारीख के टिकट या आरक्षण की पुष्टि नहीं हुई है।',
            'Museum ke official ticket page par continue karein. Aapki date ke tickets ya reservation confirm nahi hue hain.',
          );
    return CompanionAnswer(
      '$verification $guidance',
      links: id == 'ors' ? const [PublicService.ors] : const [],
      sources: id == 'ors'
          ? sources
          : [
              (title: portal.title, url: Uri.parse(portal.url)),
              ...sources.where((s) => s.url.toString() != portal.url),
            ],
    );
  }

  void _resetDiscovery() {
    _directoryGoal = null;
    _directoryCategory = null;
    _discoveryLocality = null;
    _requestedWhen = null;
    _governmentHandoff = false;
    _awaitingCategory = false;
    _bookable.clear();
    _guides.clear();
    _facilities = [];
    _chosen = null;
  }

  static final _locate = RegExp(
    r'\b(?:find|look for|search|nearby|nearest|near me|paas|dhoondho)\b|आसपास|नज़दीक|नजदीक|ढूँढ|ढूंढ|खोज',
    caseSensitive: false,
  );
  static final _bookingAction = RegExp(
    r'\b(?:book|reserve)\b|बुक (?:कर|कीजिए|करो)|आरक्षित कर',
    caseSensitive: false,
  );
  static final _availability = RegExp(
    r'\b(?:available|availability|availab(?:le|ility)|open slots|which doctors)\b|उपलब्ध|अवेलेबल|कौन-कौन से डॉक्टर|खाली स्लॉट',
    caseSensitive: false,
  );
  static final _choose = RegExp(
    r'^(?:(?:select|choose|check|book|the|option)\s+)*(first|second|third|fourth|fifth|पहला|दूसरा|तीसरा|पहले|दूसरे|तीसरे|[1-5])(?:\b|[ ।]|$)',
    caseSensitive: false,
  );

  String? _publicCategory(Object? value, String request) {
    if (value is! String || value.length > 56) return null;
    final category = value.trim();
    if (!RegExp(
      r'^[\p{L}\p{M}]+(?:[ -][\p{L}\p{M}]+){0,4}$',
      unicode: true,
    ).hasMatch(category)) {
      return null;
    }
    final literal =
        ' ${request.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\d-]+', unicode: true), ' ')} ';
    return literal.contains(' ${category.toLowerCase()} ') ? category : null;
  }

  static final _facility = RegExp(
    r'\b(?:hospitals?|clinics?|aspataal|aspatal|opd)\b|अस्पताल|हॉस्पिटल|क्लिनिक',
    caseSensitive: false,
  );
  static final _book = RegExp(
    r'\b(?:book|booking|appointments?|reschedule|cancel|visit)\b|बुक|अपॉइंटमेंट|मुलाकात|रद्द',
    caseSensitive: false,
  );
  static final _weather = RegExp(
    r'\b(?:weather|temperature|mausam|mosam|forecast|raining|rain|snowing|cold outside|hot outside)\b|मौसम|तापमान|बारिश|बर्फबारी|ठंड है',
    caseSensitive: false,
  );
  static final _near = RegExp(
    r'\b(?:near me|nearby|nearest|around me|my location|here|aas ?paas|paas)\b|आसपास|मेरे पास|नजदीक|यहाँ',
    caseSensitive: false,
  );
  static final _change = RegExp(
    r'^(?:what about|how about|instead in|now in|and in|in|और|अब)\s+(.+?)(?: में)?[?.।!]*$',
    caseSensitive: false,
  );
  static final _no = RegExp(
    r"\b(?:do not|don.t|never|cancel|stop)\b|मत करो|नहीं चाहिए",
    caseSensitive: false,
  );
  static final _secrets = RegExp(
    r'\b(?:otp|password|passcode|cvv|aadhaar|aadhar)\b|पासवर्ड|ओटीपी|\d{10,}',
    caseSensitive: false,
  );
  static final _discussion = RegExp(
    r'\b(?:story|stories|joke|poem|recipe|cook|explain|translate|meaning|how does|why does|how do|what is a|what is the difference|kahani|kavita)\b|कहानी|कविता|चुटकुला|समझाओ|का मतलब|क्या बना|कैसे बन',
    caseSensitive: false,
  );

  String hint(String text) {
    if (_discussion.hasMatch(text)) return 'chat';
    if (RegExp(
      r'\b(?:taxi|cab|uber|ola|ride)\b|कैब|टैक्सी',
      caseSensitive: false,
    ).hasMatch(text)) {
      return 'ride';
    }
    if (RegExp(
      r'\b(?:remind me|set an alarm|reminder)\b|याद दिला',
      caseSensitive: false,
    ).hasMatch(text)) {
      return 'reminder';
    }
    if (RegExp(
      r'\b(?:send|message|whatsapp)\b|संदेश|मैसेज',
      caseSensitive: false,
    ).hasMatch(text)) {
      return 'message';
    }
    if (_book.hasMatch(text) &&
        (_facility.hasMatch(text) ||
            _facilities.isNotEmpty ||
            RegExp(
              r'appointment|अपॉइंटमेंट|doctor|डॉक्टर',
              caseSensitive: false,
            ).hasMatch(text))) {
      return 'appointment';
    }
    if (_directoryGoal != null && _choose.hasMatch(text)) return 'appointment';
    if (_facility.hasMatch(text)) return 'directory';
    if (_weather.hasMatch(text)) return 'weather';
    if (_awaiting != null &&
        validCity(text) &&
        text.split(' ').length <= 3 &&
        !RegExp(
          r'^(?:tell|why|what|who|can|hello|hi|how|मुझे|कहानी|क्या)\b',
          caseSensitive: false,
        ).hasMatch(text)) {
      return _awaiting!;
    }
    if (_lastTool != null && _change.hasMatch(text)) return _lastTool!;
    return 'chat';
  }

  Future<CompanionAnswer?> turn(String input, Language lang) async {
    cancel();
    final generation = _generation;
    bool current() => generation == _generation;
    String label(String en, String hi) => lang == Language.english ? en : hi;
    if (input.length > 1200 || _secrets.hasMatch(input)) {
      return CompanionAnswer(
        label(
          'Please keep passwords, IDs and private details out of chat. Send a short request.',
          'कृपया पासवर्ड और निजी जानकारी हटाकर छोटा सवाल लिखें।',
        ),
      );
    }
    if (RegExp(
      r'^(?:check status|check (?:my )?(?:booking|appointment) status|booking status|appointment status|स्थिति जाँचें|स्थिति जांचो|बुकिंग की स्थिति)[.!?।]?$',
      caseSensitive: false,
    ).hasMatch(input.trim())) {
      final recovered = await _recoverBooking(lang);
      if (!current() || recovered != null) return recovered;
    }
    if (_offered.isNotEmpty) {
      final match = RegExp(
        r'^(?:(?:review|choose|select|book)\s+)?(?:(?:slot|option|विकल्प)\s+)?([1-9]|1[0-2]|[१-९])[.!?।]?$',
        caseSensitive: false,
      ).firstMatch(input.trim());
      if (match != null) {
        final raw = match[1]!;
        final number =
            int.tryParse(raw) ?? raw.codeUnitAt(0) - '०'.codeUnitAt(0);
        if (number <= _offered.length) {
          return chooseOffer(_offered[number - 1].id, lang);
        }
        return CompanionAnswer(
          label(
            'Choose one of the listed times.',
            'सूची में से कोई एक समय चुनें।',
          ),
          offers: _offered,
        );
      }
      _offered = const [];
    }
    var scope = hint(input);
    final send = post ?? _transport.post;
    Map<String, dynamic>? proposal;
    guard(Role.companion, 'conversation.propose');
    try {
      proposal = await send('/turn', {
        'language': lang.name,
        'message': input,
        'history': List.of(_memory),
        'hint': scope,
      });
      if (kDebugMode) {
        debugPrint(
          'SaathiTurn id=$generation model=true history=${_memory.length}',
        );
      }
    } catch (_) {
      if (kDebugMode) debugPrint('SaathiTurn id=$generation model=false');
    }
    if (!current()) return null;
    final kind = proposal?['kind'];
    // A keyword in an ordinary question is not a request to use a service.
    if (kind == 'chat' &&
        scope != 'appointment' &&
        !_near.hasMatch(input) &&
        !_book.hasMatch(input) &&
        !_no.hasMatch(input) &&
        !_facility.hasMatch(input) &&
        !_weather.hasMatch(input)) {
      scope = 'chat';
    }
    if (kind == 'chat' &&
        proposal?['reply'] is String &&
        RegExp(
          r'https?://|\b(?:booked|paid|confirmed|sent|otp|password|cancelled|reserved|scheduled)\b|बुकिंग हो|भेज दिया|कन्फर्म|पासवर्ड',
          caseSensitive: false,
        ).hasMatch(proposal!['reply'] as String)) {
      return CompanionAnswer(
        label(
          'I can’t verify that result.',
          'इस परिणाम की पुष्टि नहीं हो सकी।',
        ),
      );
    }
    // Read-only tools may be proposed for phrasing outside the fallback rules.
    // Ambiguous requests need a locality before any device lookup.
    if (scope == 'chat' && (kind == 'weather' || kind == 'directory')) {
      if (kind == 'weather' &&
          _city == null &&
          !validCity(proposal?['place'] as String? ?? '') &&
          !_near.hasMatch(input)) {
        _awaiting = kind as String;
        return CompanionAnswer(
          label('Which city or PIN should I use?', 'किस शहर या पिन के लिए?'),
        );
      }
      scope = kind as String;
    }
    if (scope == 'chat' &&
        kind == 'appointment' &&
        (_book.hasMatch(input) || _clarifying)) {
      scope = 'appointment';
    }
    if (scope == 'chat' &&
        _clarifying &&
        RegExp(
          r'\b(?:tomorrow|today|am|pm|monday|tuesday|wednesday|thursday|friday|saturday|sunday|morning|evening)\b|कल|आज|सुबह|शाम|बजे',
          caseSensitive: false,
        ).hasMatch(input)) {
      scope = 'appointment';
    }
    if (_hasAvailability &&
        _portal != null &&
        RegExp(
          r'^(?:(?:please )?(?:book|reserve) (?:it|this(?: slot)?|that(?: slot)?)|इसे बुक करो|यह स्लॉट बुक करो)[.!?।]?$',
          caseSensitive: false,
        ).hasMatch(input.trim())) {
      return _appointment({'action': 'prepare', 'id': _portal}, lang);
    }
    final goal = proposal?['goal'];
    final when = proposal?['when'];
    final literalWhen =
        when is String &&
            when.isNotEmpty &&
            when.length <= 75 &&
            input.toLowerCase().contains(when.toLowerCase())
        ? when
        : null;
    final government = RegExp(
      r'\b(?:ors|government hospitals?|sarkari (?:hospital|aspatal|asptal))\b|सरकारी अस्पताल|सरकारी हॉस्पिटल',
      caseSensitive: false,
    ).hasMatch(input);
    final category = _publicCategory(proposal?['category'], input);
    final medical =
        _facility.hasMatch(input) ||
        RegExp(
          r'\b(?:doctor|medical|dentist|opd|ors)\b|डॉक्टर|चिकित्सक|ओपीडी',
          caseSensitive: false,
        ).hasMatch(input);
    if (!_discussion.hasMatch(input) &&
        !_no.hasMatch(input) &&
        (_bookingAction.hasMatch(input) || _availability.hasMatch(input)) &&
        RegExp(
          r'\bnational museum\b.*\b(?:new )?delhi\b|राष्ट्रीय संग्रहालय.*दिल्ली',
          caseSensitive: false,
        ).hasMatch(input)) {
      final handoff = await _publicHandoff('national-museum-delhi', lang);
      return current() ? handoff : null;
    }
    final selectedByOrdinal = _choose
        .firstMatch(input.trim())
        ?.group(1)
        ?.toLowerCase();
    final compound =
        !_discussion.hasMatch(input) &&
        _locate.hasMatch(input) &&
        _bookingAction.hasMatch(input) &&
        (scope == 'appointment' ||
            kind == 'appointment' ||
            kind == 'directory');
    final readingCategory =
        _awaitingCategory &&
        !_no.hasMatch(input) &&
        !_discussion.hasMatch(input);
    final availabilityOnly =
        selectedByOrdinal == null &&
        (_availability.hasMatch(input) &&
                (scope == 'appointment' ||
                    scope == 'directory' ||
                    kind == 'appointment' ||
                    kind == 'directory') ||
            (kind == 'appointment' && goal == 'availability' && !_clarifying));
    final directoryBooking =
        kind == 'directory' && goal == 'book' && _bookingAction.hasMatch(input);
    final continuingLocation =
        _awaiting == 'directory' &&
        (_directoryGoal != null || kind == 'directory') &&
        validCity(input.trim()) &&
        !RegExp(
          r'^(?:tell|why|what|who|can|hello|hi|how|मुझे|कहानी|क्या)\b',
          caseSensitive: false,
        ).hasMatch(input.trim());
    final bookUnmappedService =
        !_clarifying &&
        _portal == null &&
        kind == 'appointment' &&
        goal == 'book' &&
        !_discussion.hasMatch(input) &&
        _bookingAction.hasMatch(input) &&
        !medical &&
        selectedByOrdinal == null;
    if (readingCategory) {
      final supplied = _publicCategory(input.trim(), input);
      if (supplied == null) {
        return CompanionAnswer(
          label(
            'Tell me just the type of provider or service to search for.',
            'सिर्फ सेवा या विशेषज्ञ का प्रकार बताइए।',
          ),
        );
      }
      _directoryCategory = supplied;
      _awaitingCategory = false;
      scope = 'directory';
    } else if (compound ||
        availabilityOnly ||
        directoryBooking ||
        bookUnmappedService) {
      _resetDiscovery();
      _directoryGoal = compound || directoryBooking || bookUnmappedService
          ? 'book'
          : 'availability';
      _directoryCategory = category;
      _requestedWhen = literalWhen;
      _governmentHandoff = government;
      if (proposal?['place'] case final String place) {
        if (validCity(place) &&
            input.toLowerCase().contains(place.toLowerCase())) {
          _discoveryLocality = place;
        }
      }
      final explicitGenericHospital =
          _facility.hasMatch(input) &&
          !RegExp(
            r'\b(?:specialist|doctor|department)\b|विशेषज्ञ|डॉक्टर|विभाग',
            caseSensitive: false,
          ).hasMatch(input);
      if (category == null && !explicitGenericHospital && !availabilityOnly) {
        _awaitingCategory = true;
        return CompanionAnswer(
          label(
            'Which type of provider or service should I look for?',
            'मैं किस तरह की सेवा या विशेषज्ञ ढूँढूँ?',
          ),
        );
      }
      scope = 'directory';
    } else if (continuingLocation) {
      scope = 'directory';
    } else if (kind == 'directory' &&
        category != null &&
        selectedByOrdinal == null) {
      _resetDiscovery();
      _directoryGoal = 'discover';
      _directoryCategory = category;
      _requestedWhen = literalWhen;
      _governmentHandoff = government;
      scope = 'directory';
    }
    // Source selections are public identifiers. They never become model-provided
    // names, consent, or a direct booking action.
    final selectedByTitle = _facilities
        .where(
          (source) => source.title.toLowerCase() == input.trim().toLowerCase(),
        )
        .toList();
    final selecting =
        (selectedByOrdinal != null || selectedByTitle.length == 1) &&
        _facilities.isNotEmpty &&
        !_no.hasMatch(input);
    if (selecting && _directoryGoal != null) scope = 'appointment';
    if (_no.hasMatch(input) && _directoryGoal != null) scope = 'appointment';
    if (scope != 'appointment') {
      _clarifying = false;
      _hasAvailability = false;
      _portal = null;
    }
    final reply = proposal?['reply'];
    final wasOffline = _offline;
    _offline = proposal == null;
    final publicTask = scope == 'directory' || scope == 'weather';
    CompanionAnswer finish(CompanionAnswer answer, {bool remember = true}) {
      if (remember) {
        _memory.add({'role': 'user', 'content': input});
        if (answer.weather case final sample?) {
          _memory.add({
            'role': 'assistant',
            'content':
                'Earlier Open-Meteo estimate at ${sample.validAt.toUtc()}: '
                '${sample.english}, ${sample.temperature} C, felt like ${sample.feelsLike} C. '
                'Use only for follow-up discussion. Recheck for current conditions.',
          });
        } else if (answer.sources.isNotEmpty) {
          _memory.add({
            'role': 'assistant',
            'content': answer.mapped
                ? 'Displayed ${answer.sources.length} map results ranked from the city centre.'
                : 'Displayed ${answer.sources.length} public directory links. Distances unknown.',
          });
        } else if ((scope == 'chat' && proposal != null) || _awaiting != null) {
          _memory.add({'role': 'assistant', 'content': answer.text});
        }
        while (_memory.length > 12 ||
            _memory.fold<int>(0, (n, m) => n + m['content']!.length) > 4600) {
          _memory.removeAt(0);
        }
      }
      return answer;
    }

    if (_no.hasMatch(input) && scope != 'chat') {
      _awaiting = null;
      _lastTool = null;
      _resetDiscovery();
      return finish(
        CompanionAnswer(
          label('I haven’t made any changes.', 'मैंने कोई बदलाव नहीं किया है।'),
        ),
      );
    }
    if (publicTask) {
      final candidate = proposal?['place'];
      final pin = RegExp(r'\b[1-9]\d{5}\b').firstMatch(input)?.group(0);
      final change =
          _lastTool == scope && (kind == scope || _directoryGoal != null)
          ? _change.firstMatch(input)?.group(1)
          : null;
      final hindiCity = RegExp(
        r'^([\u0900-\u097F]+) (?:में|का|की|के) (?:मौसम|तापमान|अस्पताल|हॉस्पिटल|पास|आसपास)',
      ).firstMatch(input)?.group(1);
      final supplied = RegExp(
        r'\b(?:in|for) ([a-zA-Z -]{2,40}?)(?: now| today| please)?[?.!]*$',
        caseSensitive: false,
      ).firstMatch(input)?.group(1);
      String? city =
          pin ??
          (_awaiting == scope &&
                  (kind == scope || kind == null || continuingLocation) &&
                  validCity(input) &&
                  !_facility.hasMatch(input) &&
                  !_weather.hasMatch(input)
              ? input
              : null) ??
          change ??
          hindiCity ??
          (candidate is String &&
                  validCity(candidate) &&
                  input.toLowerCase().contains(candidate.toLowerCase())
              ? candidate
              : null) ??
          supplied ??
          (scope == 'directory' ? _discoveryLocality : null);
      if (city == null &&
          !_near.hasMatch(input) &&
          !(_lastTool != 'weather' && scope == 'weather')) {
        city = _city;
      }
      city ??= await lookup();
      if (!current()) return null;
      _lastTool = scope;
      if (city == null || !validCity(city)) {
        _awaiting = scope;
        return finish(
          CompanionAnswer(
            label(
              'Which city or six-digit PIN should I use?',
              'कौन सा शहर या छह अंकों का पिन इस्तेमाल करूँ?',
            ),
          ),
        );
      }
      final place = await resolve(city);
      if (!current()) return null;
      if (place == null && scope == 'weather') {
        _awaiting = scope;
        return finish(
          CompanionAnswer(
            label(
              'I couldn’t verify that place. Try a city or PIN.',
              'जगह की पुष्टि नहीं हुई। शहर या पिन बताइए।',
            ),
          ),
        );
      }
      if (scope == 'directory' &&
          _directoryGoal != null &&
          place == null &&
          !RegExp(r'^[1-9]\d{5}$').hasMatch(city)) {
        _awaiting = scope;
        return finish(
          CompanionAnswer(
            label(
              'I couldn’t verify that place. Which city or six-digit PIN should I use?',
              'जगह की पुष्टि नहीं हुई। कौन सा शहर या छह अंकों का पिन इस्तेमाल करूँ?',
            ),
          ),
        );
      }
      _awaiting = null;
      final area = place?.city ?? city;
      if (_city != area) {
        _chosen = null;
        _facilities = [];
      }
      _city = area;
      if (scope == 'weather') {
        guard(Role.winter, 'weather.current');
        try {
          final weather = await conditions(place!);
          if (!current()) return null;
          if (!weather.freshAt(DateTime.now())) throw const FormatException();
          return finish(
            CompanionAnswer(weather.summary(lang), weather: weather),
          );
        } catch (_) {
          if (!current()) return null;
          return finish(
            CompanionAnswer(
              label(
                'I can’t verify current conditions in $area right now.',
                'अभी $area का ताज़ा मौसम नहीं मिल रहा है।',
              ),
              links: [PublicService.weather],
            ),
          );
        }
      }
      guard(Role.directory, 'directory.search');
      _chosen = null;
      _facilities = [];
      _bookable.clear();
      _guides.clear();
      try {
        final rows = place == null || _directoryGoal != null
            ? <DirectorySource>[]
            : await map(place);
        if (!current()) return null;
        if (rows.isNotEmpty) {
          _facilities = rows;
          final names = rows.take(3).map((r) => r.title).join(', ');
          return finish(
            CompanionAnswer(
              label(
                'OpenStreetMap lists these hospitals near the centre of $area. Approximate distances from the centre — $names.',
                'OpenStreetMap के अनुसार $area के केंद्र से अनुमानित दूरी सहित अस्पताल हैं। $names।',
              ),
              sources: rows,
              mapped: true,
            ),
          );
        }
      } catch (_) {
        if (!current()) return null;
      }
      try {
        final result = await send('/directory', {
          'locality': area,
          'category': ?_directoryCategory,
        });
        if (!current()) return null;
        if (result['state'] == 'directoryEmpty') {
          if (_governmentHandoff) {
            final handoff = await _publicHandoff('ors', lang);
            return current() ? finish(handoff) : null;
          }
          return finish(
            CompanionAnswer(
              label(
                'No sources found for $area. Try another area.',
                '$area के लिए स्रोत नहीं मिले। दूसरा इलाका बताइए।',
              ),
            ),
          );
        }
        final rows = <DirectorySource>[];
        for (final row in (result['sources'] as List).take(5)) {
          final uri = Uri.tryParse(row['url'] as String);
          if (uri != null &&
              uri.scheme == 'https' &&
              uri.host.contains('.') &&
              uri.userInfo.isEmpty) {
            final title = row['title'] as String;
            rows.add((title: title, url: uri));
            if (row['candidate'] case final String id) {
              if (RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) _bookable[uri] = id;
            }
          }
        }
        if (rows.isNotEmpty) {
          _facilities = rows;
          final category = _directoryCategory ?? 'providers';
          final categoryHi = _directoryCategory ?? 'सेवा';
          final labelList = rows
              .asMap()
              .entries
              .map((e) => '${e.key + 1}. ${e.value.title}')
              .join('\n');
          return finish(
            CompanionAnswer(
              _directoryGoal == null
                  ? label(
                      'I found hospital directories for $area. I couldn’t verify distances.',
                      '$area में अस्पतालों के स्रोत मिले हैं। दूरी की पुष्टि नहीं हुई।',
                    )
                  : '${label('Sources for $category in $area. Select an option by its number or name. Availability has yet to be checked.', '$area में $categoryHi के स्रोत मिले हैं। विकल्प का नंबर या नाम बताइए। उपलब्धता की जाँच बाकी है।')}\n$labelList',
              sources: rows,
              links: _governmentHandoff ? const [PublicService.ors] : const [],
              selectable: _directoryGoal != null,
            ),
          );
        }
      } catch (_) {
        if (!current()) return null;
      }
      if (_governmentHandoff) {
        final handoff = await _publicHandoff('ors', lang);
        return current() ? finish(handoff) : null;
      }
      return finish(
        CompanionAnswer(
          label(
            'Hospital search for $area is offline. Check the network and paired search service.',
            '$area के अस्पताल अभी नहीं मिल रहे हैं। नेटवर्क और खोज सेवा जाँचें।',
          ),
        ),
      );
    }
    _lastTool = null;
    _awaiting = null;
    final position = selectedByOrdinal;
    DirectorySource? selected;
    if (position != null && _facilities.isNotEmpty) {
      final n = const <String, int>{
        'first': 0,
        'पहला': 0,
        'पहले': 0,
        'second': 1,
        'दूसरा': 1,
        'दूसरे': 1,
        'third': 2,
        'तीसरा': 2,
        'तीसरे': 2,
        'fourth': 3,
        'fifth': 4,
        '1': 0,
        '2': 1,
        '3': 2,
        '4': 3,
        '5': 4,
      }[position]!;
      if (n < _facilities.length) selected = _facilities[n];
    } else if (selectedByTitle.length == 1) {
      selected = selectedByTitle.single;
    }
    if (selected != null) {
      _chosen = selected.title.split(' · ').first;
      final candidate = _bookable[selected.url];
      if (candidate != null && proposal?['portal'] == true) {
        final wantBooking =
            _directoryGoal == 'book' ||
            (_book.hasMatch(input) && !_availability.hasMatch(input));
        return _appointment({
          'action': 'select',
          'candidate': candidate,
          'mode': wantBooking ? 'book' : 'availability',
          'when': ?(literalWhen ?? _requestedWhen),
        }, lang);
      }
      if (_directoryGoal != null) {
        final guide =
            _guides[selected.url] ?? (_governmentHandoff ? 'ors' : null);
        if (guide != null) {
          final handoff = await _publicHandoff(
            guide,
            lang,
            sources: [selected],
          );
          return current() ? finish(handoff) : null;
        }
        return finish(
          CompanionAnswer(
            label(
              'I found a public source for $_chosen. This option has no connected provider for availability or booking.',
              '$_chosen का सार्वजनिक स्रोत मिला। इस विकल्प की उपलब्धता या बुकिंग के लिए पोर्टल जुड़ा नहीं है।',
            ),
            sources: [selected],
          ),
        );
      }
    }
    if (_directoryGoal != null && position != null && selected == null) {
      return finish(
        CompanionAnswer(
          label(
            'Please choose one of the listed options.',
            'कृपया सूची में से कोई विकल्प चुनिए।',
          ),
          sources: _facilities,
        ),
      );
    }
    if (scope == 'appointment' || (position != null && _chosen != null)) {
      guard(Role.booking, 'provider.handoff');
      if (proposal?['portal'] == true &&
          (_portal != null || _chosen == null && medical) &&
          input.length <= 500) {
        return _appointment({
          'action': _portal == null ? 'begin' : 'turn',
          'id': _portal,
          'text': input,
        }, lang);
      }
      if (!medical && _chosen == null && _portal == null) {
        return finish(
          CompanionAnswer(
            label(
              'Which provider or type of service would you like me to book?',
              'आप किस सेवा या प्रदाता की बुकिंग चाहते हैं?',
            ),
          ),
        );
      }
      final where = _chosen ?? _city;
      final intro = where == null ? '' : 'For $where, ';
      final target = where == null ? '' : '$where के लिए ';
      return finish(
        CompanionAnswer(
          label(
            '${intro}I can open the government booking portal. I don’t have a verified slot or a booking receipt.',
            'अभी $targetस्लॉट या बुकिंग की पुष्टि नहीं हुई है। सरकारी बुकिंग पोर्टल खोल सकती हूँ।',
          ),
          links: [PublicService.ors],
        ),
      );
    }
    if (scope != 'chat' ||
        kind == 'blocked' ||
        (kind != null && kind != 'chat')) {
      return finish(
        CompanionAnswer(
          label(
            'I can help you plan, but I can’t verify or complete that action here.',
            'मैं योजना बनाने में मदद कर सकती हूँ। इस काम की पुष्टि या इसे पूरा करना अभी संभव नहीं है।',
          ),
        ),
        remember: false,
      );
    }
    if (kind == 'chat' &&
        reply is String &&
        reply.trim().isNotEmpty &&
        reply.length <= 1000) {
      return finish(CompanionAnswer(reply.trim()));
    }
    return finish(
      CompanionAnswer(
        label(
          wasOffline
              ? 'Still offline. I’ve kept this conversation open.'
              : 'I can’t reach the paired model. Your conversation will stay here while you reconnect.',
          'मॉडल से संपर्क नहीं हो रहा है। इस बातचीत को खुला रखा है।',
        ),
      ),
    );
  }
}
