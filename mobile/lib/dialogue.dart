import 'language.dart';
import 'orchestrator.dart';
import 'reminder_scheduler.dart';
import 'winter_client.dart';
import 'winter_companion.dart';
import 'winter_voice.dart';

export 'language.dart';

class Turn {
  Turn(this.reply, List<String> choices, {this.ephemeral = false})
    : choices = List.unmodifiable(choices);
  final String reply;
  final List<String> choices;
  final bool ephemeral;
}

enum _Step {
  welcome,
  area,
  slots,
  review,
  receipt,
  weather,
  weatherChecking,
  morning,
  morningChecking,
  essentials,
  noticeArea,
  notice,
  plan,
  groceryReview,
  draft,
  reminderReview,
  pending,
  emergency,
}

/// One synthetic session. Speech can propose, never authorize, a write.
class Dialogue {
  Dialogue({this.hasPhoneReminders = false});

  final bool hasPhoneReminders;
  final _demo = DemoOrchestrator()..fixtureSession(true);
  PhoneReminder? _phoneReminder;
  static const _first = DemoOrchestrator.first;
  static const _later = DemoOrchestrator.later;
  _Step _step = _Step.welcome;
  Language _language = Language.english;
  Turn? _visible;
  String? _area;
  Slot? _requested;
  Quote? _quote;
  String? get _pending => _demo.pendingOperation;
  String? get savedBooking => _demo.savedState;
  int? get reminderRevision => _pending == null ? _demo.reminderRevision : null;
  bool _publicWeather = false;
  WinterQuery? _weatherQuery;
  WinterStatus? _weatherStatus;
  WinterQuery? get pendingWeather => switch (_step) {
    _Step.weatherChecking || _Step.morningChecking => _weatherQuery,
    _ => null,
  };
  WinterArea? _noticeLocality;
  WinterNoticeKind _noticeKind = WinterNoticeKind.both;
  bool _pickupNeeded = false;
  String? get locality => _area;
  String? get discussedDoctor => _quote?.slot.doctor;
  String? _rememberedLocality;
  String? get rememberedLocality => _rememberedLocality;
  set rememberedLocality(String? value) {
    if (_rememberedLocality == value) return;
    _rememberedLocality = value;
    final visible = _visible;
    if (_step == _Step.area && visible != null) {
      _visible = Turn(
        visible.reply,
        _render().choices,
        ephemeral: visible.ephemeral,
      );
    }
  }

  String? rememberedDoctor;

  Language get language => _language;
  set language(Language value) {
    if (value == _language) return;
    _language = value;
    _visible = null;
  }

  Turn get current => _visible ??= _render();

  void restoreBooking(String? saved) {
    _demo.restoreSavedState(saved);
    _phoneReminder = null;
    _area = _demo.active?.quote.locality;
    clearTransient();
  }

  bool isReminderConfirmation(Turn? from, String label) =>
      _step == _Step.reminderReview &&
      identical(from, current) &&
      label == _confirmReminder;

  bool isReminderStatusRequest(String input) => RegExp(
    r'^(?:check reminder|check reminder status|reminder status|सूचना की स्थिति|reminder ki status)$',
  ).hasMatch(normalizeVoiceInput(input));

  void updatePhoneReminder(PhoneReminder result) {
    if (result.revision != reminderRevision) return;
    _phoneReminder = result;
    if (_step == _Step.receipt && hasPhoneReminders) _visible = null;
  }

  String get greeting => _t(
    'Hello, I’m Saathi. I can help with winter plans and demo appointments in Srinagar.',
    'नमस्ते, मैं साथी हूँ। श्रीनगर में सर्दियों की योजना और डेमो मुलाक़ात में मदद कर सकती हूँ।',
    'Namaste, main Saathi hoon. Srinagar mein winter plans aur demo appointment mein madad kar sakti hoon.',
  );

  String _t(String en, String hi, String mixed) => switch (language) {
    Language.english => en,
    Language.hindi => hi,
    Language.hinglish => mixed,
  };

  String get _find => _t('Find a doctor', 'डॉक्टर खोजें', 'Doctor dhundo');
  String get _weather => _t('Check weather', 'मौसम देखें', 'Mausam dekho');
  String get _retryWeather =>
      _t('Try weather again', 'मौसम फिर देखें', 'Mausam phir dekhein');
  String get _other => _t('See other times', 'दूसरा समय देखें', 'Doosra time');
  String get _keep => _t('Keep visit', 'यही रखें', 'Yahi rakho');
  String get _status => _t('Check status', 'स्थिति देखें', 'Check status');
  String get _confirm => _demo.active == null
      ? _t('Confirm booking', 'बुकिंग पक्की करें', 'Confirm booking')
      : _t('Confirm change', 'बदलाव पक्का करें', 'Confirm change');
  String get _cancel => _t('Not now', 'अभी नहीं', 'Abhi nahi');
  String get _plan => _t('Monday plan', 'सोमवार की योजना', 'Monday ka plan');
  String get _morning =>
      _t('Morning brief', 'सुबह की जानकारी', 'Subah ka brief');
  String get _essentials =>
      _t('Winter essentials', 'सर्दियों का सामान', 'Sardi ka samaan');
  String get _notices => _t(
    'Electricity and disruptions',
    'बिजली और रुकावटें',
    'Bijli aur disruptions',
  );
  String get _pickup =>
      _t('Plan grocery pickup', 'सामान मँगवाएँ', 'Samaan mangwayein');
  String get _confirmPickup => _t(
    'Confirm grocery change',
    'सामान की योजना पक्की करें',
    'Shopping badlav pakka karein',
  );
  String get _draft =>
      _t('Draft for Rahul', 'राहुल के लिए ड्राफ़्ट', 'Rahul ke liye draft');
  String get _confirmReminder => hasPhoneReminders
      ? _t(
          'Set phone reminder',
          'फ़ोन पर सूचना लगाएँ',
          'Phone reminder lagayein',
        )
      : _t(
          'Save reminder preference',
          'याद दिलाने की पसंद सहेजें',
          'Reminder pasand save karein',
        );
  String get _reminderMessage {
    final result = _phoneReminder;
    final current = result != null && result.revision == reminderRevision
        ? result.state
        : null;
    if (reminderRevision == null || !hasPhoneReminders) {
      return _t(
        'No phone alarm set.',
        'फ़ोन पर अलार्म नहीं लगा।',
        'Phone alarm set nahi hai.',
      );
    }
    return switch (current) {
      PhoneReminderState.scheduled => _t(
        'Android reminder requested for about an hour before the visit.',
        'मुलाक़ात से लगभग एक घंटा पहले की फ़ोन सूचना तय की गई है।',
        'Visit se lagbhag ek ghanta pehle ka phone reminder lagaya hai.',
      ),
      PhoneReminderState.blocked => _t(
        'Phone notifications are blocked.',
        'फ़ोन की सूचनाएँ बंद हैं।',
        'Phone notifications band hain.',
      ),
      PhoneReminderState.posted => _t(
        'The phone posted a reminder.',
        'फ़ोन ने सूचना दिखाई।',
        'Phone ne reminder dikhaya.',
      ),
      PhoneReminderState.missed => _t(
        'The reminder time has passed.',
        'सूचना का समय बीत गया है।',
        'Reminder ka waqt beet gaya hai.',
      ),
      _ => _t(
        'The phone reminder status is unavailable.',
        'फ़ोन सूचना की स्थिति उपलब्ध नहीं है।',
        'Phone reminder ka status uplabdh nahi hai.',
      ),
    };
  }

  String get _clinic => _t(
    'Dr Demo A, Demo Srinagar',
    'डॉ. डेमो ए, डेमो श्रीनगर',
    'Dr Demo A, Demo Srinagar',
  );
  String _time(Slot slot) => slot == _first
      ? _t(
          'Mon 21 Dec 2026, 10:00 AM IST',
          'सोमवार 21 दिसंबर 2026, सुबह 10:00 IST',
          'Somvaar 21 Dec 2026, subah 10:00 IST',
        )
      : _t(
          'Tue 22 Dec 2026, 11:30 AM IST',
          'मंगलवार 22 दिसंबर 2026, सुबह 11:30 IST',
          'Mangalvaar 22 Dec 2026, subah 11:30 IST',
        );

  Turn _render() {
    final active = _demo.active;
    switch (_step) {
      case _Step.welcome:
        return Turn(greeting, [_find, _morning, _essentials, _notices]);
      case _Step.area:
        return Turn(
          _t(
            'Which part of Srinagar? I can check two demo areas.',
            'श्रीनगर के किस इलाके में? डेमो में ये दो इलाके हैं।',
            'Srinagar mein kis area ke paas? Demo mein ye do areas hain.',
          ),
          [
            _t('Lal Chowk', 'लाल चौक', 'Lal Chowk'),
            _t('Rajbagh', 'राजबाग', 'Rajbagh'),
            if (rememberedLocality != null)
              _t('Use saved area', 'सहेजा इलाक़ा चुनें', 'Saved area chunein'),
          ],
        );
      case _Step.slots:
        return Turn(
          _t(
            '$_area • Fictional doctors: Demo A, B and C. Only Dr Demo A has openings. Monday at 10 or Tuesday at 11:30, both in the morning?',
            '$_area में डेमो डॉक्टर ए, बी और सी हैं। सिर्फ़ डॉ. डेमो ए का समय खाली है। सोमवार सुबह 10 या मंगलवार सुबह 11:30?',
            '$_area ke demo doctors A, B aur C hain. Sirf Dr Demo A available hain. Monday subah 10 ya Tuesday subah 11:30?',
          ),
          [
            _t('Monday 10 AM', 'सोमवार सुबह 10', 'Monday 10 AM'),
            _t('Tuesday 11:30 AM', 'मंगलवार सुबह 11:30', 'Tuesday 11:30 AM'),
            _cancel,
          ],
        );
      case _Step.review:
        final next = _time(_quote!.slot);
        final old = active == null ? null : _time(active.quote.slot);
        final area = _quote!.locality;
        return Turn(
          old == null
              ? _t(
                  'Demo only, no clinic contact. $_clinic, $area, on $next. Free. Tap “$_confirm” to book or tell me a different time.',
                  'सिर्फ़ डेमो, क्लिनिक से संपर्क नहीं होगा। $_clinic, $area, $next। कोई शुल्क नहीं। “$_confirm” दबाएँ या दूसरा समय बताएँ।',
                  'Sirf demo, clinic ko contact nahi karenge. $_clinic, $area, $next. Free hai. “$_confirm” dabayein ya doosra time batayein.',
                )
              : _t(
                  'Demo only • $_clinic, $area, free. Change $old to $next? Weather for the new time is unverified. Tap “$_confirm” to switch.',
                  'सिर्फ़ डेमो • $_clinic, $area, निःशुल्क। $old की जगह $next? नए समय के मौसम की पुष्टि नहीं है। बदलने के लिए “$_confirm” दबाएँ।',
                  'Sirf demo • $_clinic, $area, free. $old se $next karna hai? Naye time ka weather verified nahi hai. “$_confirm” dabayein.',
                ),
          [_confirm, old == null ? _other : _keep, _cancel],
        );
      case _Step.receipt:
        final when = _time(active!.quote.slot);
        final id = active.reference;
        final area = active.quote.locality;
        return Turn(
          _t(
            'Demo confirmed: $_clinic, $area, $when. Receipt $id. No clinic contacted. $_reminderMessage',
            'डेमो पक्का है: $_clinic, $area, $when। रसीद $id। क्लिनिक से संपर्क नहीं हुआ। $_reminderMessage',
            'Demo confirmed: $_clinic, $area, $when. Receipt $id. Clinic se contact nahi hua. $_reminderMessage',
          ),
          [
            _weather,
            _other,
            _t('Remind me', 'याद दिलाएँ', 'Yaad dilana'),
            if (hasPhoneReminders && reminderRevision != null)
              _t('Check reminder', 'सूचना की स्थिति', 'Reminder ki status'),
            _plan,
            _morning,
          ],
        );
      case _Step.weatherChecking:
      case _Step.morningChecking:
        return Turn(
          _t(
            'Checking the archived bulletin…',
            'पुरानी मौसम सूचना देख रही हूँ…',
            'Archived bulletin check kar rahi hoon…',
          ),
          [_plan],
          ephemeral: true,
        );
      case _Step.weather:
        final query = _weatherQuery!;
        return Turn(archivedWeatherReply(language, query, _weatherStatus!), [
          if (_weatherStatus == WinterStatus.unavailable) _retryWeather,
          if (!_publicWeather && active != null && _pending == null) ...[
            _keep,
            _other,
          ],
          _plan,
        ]);
      case _Step.morning:
        final weather = archivedWeatherReply(
          language,
          _weatherQuery!,
          _weatherStatus!,
        );
        final intro = _t(
          'Srinagar morning brief for Monday 21 December 2026.',
          'सोमवार 21 दिसंबर 2026 की श्रीनगर की सुबह की जानकारी।',
          'Monday 21 December 2026 ka Srinagar morning brief.',
        );
        final visit = _visitSummary(
          active?.quote.slot.startIst.startsWith(winterDemoDate) == true
              ? active
              : null,
          morning: true,
        );
        return Turn('$intro $visit $_grocerySummary $weather', [
          _essentials,
          _notices,
          _plan,
          if (_weatherStatus == WinterStatus.unavailable) _morning,
          if (active != null || _pending != null) _status else _find,
        ]);
      case _Step.essentials:
        return Turn('${winterEssentials(language)} $_grocerySummary', [
          if (_pickupNeeded) _draft else _pickup,
          _notices,
          _morning,
        ]);
      case _Step.noticeArea:
        return Turn(
          _t(
            'The fictional Srinagar notices cover Lal Chowk and Rajbagh on 21 December 2026 IST. Which area should I check?',
            'श्रीनगर की काल्पनिक सूचनाएँ 21 दिसंबर 2026 को लाल चौक और राजबाग के लिए हैं। कौन-सा इलाका देखें?',
            'Srinagar ki kalpanik notices 21 December 2026 IST ko Lal Chowk aur Rajbagh ke liye hain. Kaunsa area dekhein?',
          ),
          [for (final area in WinterArea.values) area.label(language)],
        );
      case _Step.notice:
        return Turn(winterNotice(language, _noticeLocality!, _noticeKind), [
          _essentials,
          _notices,
          _morning,
        ]);
      case _Step.plan:
        return Turn('${_visitSummary(active)} $_grocerySummary', [
          if (_pickupNeeded) _draft else _pickup,
          if (active != null) _status else _find,
        ]);
      case _Step.groceryReview:
        return Turn(
          _t(
            'Change Monday’s groceries from in person to pickup needed? Tap to confirm. This changes only groceries.',
            'सोमवार का सामान ख़ुद लेने की जगह मँगवाना है? पुष्टि के लिए दबाएँ।',
            'Monday ka samaan khud lene ki jagah mangwana hai? Confirm karne ke liye dabayein.',
          ),
          [_confirmPickup, _cancel],
        );
      case _Step.draft:
        return Turn(
          _t(
            'Draft · not sent. Rahul, could you pick up milk and vegetables on Monday?',
            'ड्राफ़्ट · भेजा नहीं। राहुल, क्या आप सोमवार को दूध और सब्ज़ी ला सकते हैं?',
            'Draft · bheja nahi. Rahul, kya aap Monday ko doodh aur sabzi la sakte hain?',
          ),
          [_plan],
          ephemeral: true,
        );
      case _Step.reminderReview:
        return Turn(
          hasPhoneReminders
              ? _t(
                  'Ask Android to remind you about an hour before this demo visit?',
                  'इस डेमो मुलाक़ात से लगभग एक घंटा पहले फ़ोन पर सूचना चाहेंगे?',
                  'Is demo visit se lagbhag ek ghanta pehle phone reminder lagayein?',
                )
              : _t(
                  'Save a reminder preference for this visit? Tap to confirm. No phone alarm will be set.',
                  'इस मुलाक़ात के लिए याद दिलाने की पसंद सहेजें? पुष्टि के लिए दबाएँ। फ़ोन पर अलार्म नहीं लगेगा।',
                  'Is visit ki reminder pasand save karein? Confirm karne ke liye dabayein. Phone alarm nahi lagega.',
                ),
          [_confirmReminder, _cancel],
        );
      case _Step.pending:
        return Turn(
          _t(
            'The demo clinic hasn’t replied yet. The change is not confirmed. Check its status instead of booking again.',
            'डेमो क्लिनिक का जवाब नहीं आया। बदलाव की पुष्टि नहीं हुई। फिर से बुक न करें, स्थिति देखें।',
            'Demo clinic ka reply nahi aaya. Change confirm nahi hai. Dobara book karne ke bajay status dekhein.',
          ),
          [_status],
        );
      case _Step.emergency:
        return Turn(
          _t(
            'I can’t provide medical advice or call for help. For an emergency in India, call 112 now.',
            'मैं इलाज की सलाह नहीं दे सकती और न ही कॉल कर सकती हूँ। भारत में आपात स्थिति में अभी 112 पर कॉल करें।',
            'Main medical advice ya call nahi kar sakti. India mein emergency ke liye abhi 112 dial karein.',
          ),
          [],
        );
    }
  }

  String _visitSummary(Receipt? visit, {bool morning = false}) {
    if (_pending != null) {
      return _t(
        'Demo visit change pending. Check status to verify it.',
        'डेमो मुलाक़ात का बदलाव लंबित है। स्थिति देखें।',
        'Demo visit ka change pending hai. Status check karein.',
      );
    }
    if (visit != null) {
      final time = _time(visit.quote.slot);
      return _t(
        'Demo visit is $time.',
        'डेमो मुलाक़ात $time है।',
        'Demo visit $time hai.',
      );
    }
    return morning
        ? _t(
            'No demo visit confirmed for Monday.',
            'सोमवार की डेमो मुलाक़ात तय नहीं है।',
            'Monday ki demo visit confirm nahi hai.',
          )
        : _t(
            'No demo visit confirmed.',
            'डेमो मुलाक़ात तय नहीं है।',
            'Demo visit abhi confirm nahi hai.',
          );
  }

  String get _grocerySummary => _pickupNeeded
      ? _t(
          'Milk and vegetables. Pickup needed.',
          'दूध और सब्ज़ी मँगवानी है।',
          'Doodh aur sabzi mangwani hai.',
        )
      : _t(
          'Monday groceries: milk and vegetables, in person.',
          'सोमवार: दूध और सब्ज़ी लेने जाना है।',
          'Monday: doodh aur sabzi lene jaana hai.',
        );

  Turn _show(_Step step, [String? note]) {
    if (step != _Step.weather &&
        step != _Step.weatherChecking &&
        step != _Step.morning &&
        step != _Step.morningChecking) {
      _weatherQuery = null;
      _weatherStatus = null;
    }
    if (step != _Step.notice && step != _Step.noticeArea) {
      _noticeLocality = null;
      _noticeKind = WinterNoticeKind.both;
    }
    _step = step;
    final view = _render();
    return _visible = note == null
        ? view
        : Turn('$note ${view.reply}', view.choices);
  }

  bool finishWeather(WinterQuery query, WinterStatus result) {
    if (!identical(query, pendingWeather)) return false;
    _weatherStatus = result;
    _show(_step == _Step.morningChecking ? _Step.morning : _Step.weather);
    return true;
  }

  void _dismiss() {
    if (_quote != null) {
      _demo.dismissReview();
      _quote = null;
    }
    _requested = null;
  }

  void clearTransient() {
    _dismiss();
    _show(
      _pending != null
          ? _Step.pending
          : _demo.active == null
          ? _Step.welcome
          : _Step.receipt,
    );
  }

  Turn _offer(Slot slot) {
    _dismiss();
    if (_pending != null) return _show(_Step.pending);
    if (_demo.active?.quote.slot == slot) return _show(_Step.receipt);
    final locality = _demo.active?.quote.locality ?? _area;
    if (locality == null) {
      _requested = slot;
      return _show(_Step.area);
    }
    guard(Role.directory, 'slots.list');
    _quote = _demo.quote(Role.booking, slot, locality: locality);
    return _show(_Step.review);
  }

  /// Only call for an actual choice tap. Pass the displayed turn to reject
  /// stale callbacks, even if the newer review has an identical label.
  Turn choose(String label, {required Turn from}) {
    if (!identical(from, current) || !current.choices.contains(label)) {
      return current;
    }
    if (_step == _Step.weather && label == _retryWeather) {
      guard(Role.winter, 'weather.evaluate');
      final query = _weatherQuery!;
      _weatherQuery = WinterQuery(query.district, query.date, query.hazards);
      return _show(_Step.weatherChecking);
    }
    if (_step == _Step.groceryReview && label == _confirmPickup) {
      guard(Role.planner, 'plan.commit');
      _pickupNeeded = true;
      return _show(_Step.plan);
    }
    if (_step == _Step.reminderReview && label == _confirmReminder) {
      final active = _demo.active;
      if (active == null || _pending != null) {
        return _show(_pending != null ? _Step.pending : _Step.welcome);
      }
      _demo.reconcileReminder(Role.reminder, active.revision);
      if (hasPhoneReminders) return _show(_Step.receipt);
      return _show(
        _Step.receipt,
        _t(
          'Demo reminder preference saved.',
          'डेमो की याद दिलाने की पसंद सहेजी गई।',
          'Demo reminder pasand save ho gayi.',
        ),
      );
    }
    if (label != _confirm || _step != _Step.review) return handle(label);
    final quote = _quote!;
    _quote = null;
    try {
      _demo.confirmFromUi(quote, accepted: true);
      // Simulate a lost response on replacement. Never repeat the write.
      final outcome = _demo.commit(
        Role.booking,
        quote,
        response: quote.action == Action.book
            ? Response.accepted
            : Response.lostReply,
      );
      if (outcome == Outcome.pending) return _show(_Step.pending);
      if (outcome == Outcome.confirmed) return _show(_Step.receipt);
    } on StateError {
      // Session or terms changed; require an entirely new review.
    }
    return _show(
      _demo.active == null ? _Step.slots : _Step.receipt,
      _t(
        'That request could not be confirmed.',
        'अनुरोध की पुष्टि नहीं हुई।',
        'Request confirm nahi hui.',
      ),
    );
  }

  /// Text, transcripts and replayed history all enter through this non-approving path.
  Turn handle(String input) {
    var text = normalizeVoiceInput(input);
    bool has(String pattern) => RegExp(pattern).hasMatch(text);
    final active = _demo.active;
    final home = _pending != null
        ? _Step.pending
        : active == null
        ? _Step.welcome
        : _Step.receipt;

    if (has(
      r'emergency|urgent|ambulance|112|breath|chest pain|heart attack|bleeding|medicine|diagnos|symptom|\bdose\b|treatment|dawai|dava|saans|dard|दर्द|इलाज|दवा|साँस|सांस|आपात|एम्बुलेंस|इमरजेंसी',
    )) {
      _dismiss();
      return _show(_Step.emergency);
    }
    if (isReminderStatusRequest(text)) {
      _dismiss();
      return _show(home);
    }
    if (text.isEmpty ||
        has(r'\brepeat\b|again please|दोहर|फिर से बोल|phir se bol')) {
      return current;
    }
    if ([
      _confirm,
      _confirmPickup,
      _confirmReminder,
    ].any((item) => item.toLowerCase() == text)) {
      return current;
    }

    final morning = isWinterMorningRequest(text);
    final notice = winterNoticeRequest(text);
    final noticeFollowup =
        (_step == _Step.noticeArea || _step == _Step.notice) &&
        (isWinterAreaAnswer(text) || isWinterDateAnswer(text));
    if (morning || notice != null || noticeFollowup) {
      _dismiss();
      if (!coversWinterDemoDate(text) || namesOtherWinterPlace(text)) {
        return _show(
          home,
          _t(
            'The demo has no information for that place or date. Try Srinagar on Monday 21 December 2026.',
            'उस जगह या तारीख़ की डेमो जानकारी उपलब्ध नहीं है। श्रीनगर में सोमवार 21 दिसंबर 2026 के बारे में पूछें।',
            'Us jagah ya tareekh ki demo jaankari uplabdh nahi hai. Srinagar mein Monday 21 December 2026 poochhiye.',
          ),
        );
      }
      if (morning) {
        guard(Role.planner, 'plan.read');
        guard(Role.winter, 'weather.evaluate');
        _weatherQuery = WinterQuery(WinterDistrict.srinagar, winterDemoDate, {
          WinterHazard.snow,
        });
        return _show(_Step.morningChecking);
      }
      guard(Role.winter, 'winter.local_notices');
      _noticeKind = notice ?? _noticeKind;
      _noticeLocality = isWinterDateAnswer(text)
          ? _noticeLocality
          : winterArea(text);
      return _show(_noticeLocality == null ? _Step.noticeArea : _Step.notice);
    }
    if (isWinterEssentialsRequest(text)) {
      _dismiss();
      guard(Role.planner, 'plan.essentials');
      return _show(_Step.essentials);
    }

    // Accept a spoken correction only as a new proposal, never an approval.
    text = text.replaceFirst(
      RegExp(
        r'^(?:not|no|nahi|nahin|नहीं) (?:10|ten|monday|सोमवार|दस)(?: am)? (?=tuesday|11:30|मंगलवार)',
      ),
      '',
    );
    text = text.replaceFirst(
      RegExp(
        r'^keep (?:(?:the|my) )?(?:visit|appointment) (?:and|but) (?=.*\b(?:grocer\w*|shopping)\b)',
      ),
      '',
    );
    if (has(
      r'\b(no|not|never|cancel|stop|keep|nahi|nahin|mat|dont|don t|yahi|wait)\b|नहीं|मत |रद्द|रहने|यही|रुको',
    )) {
      _dismiss();
      return _show(
        home,
        _t('Nothing changed.', 'कुछ नहीं बदला।', 'Kuch nahi badla.'),
      );
    }
    final status = has(
      r'^(?:status|check status|receipt|स्थिति देखें|स्थिति|रसीद|पर्ची)$|'
      r'\b(?:appointment|booking|visit) (?:status|receipt|kab hai)\b|'
      r'\bwhen is my (?:appointment|visit)\b|(?:बुकिंग|मुलाक़ात|अपॉइंटमेंट) (?:की स्थिति|कब है)',
    );
    if (status) {
      _dismiss();
      if (_pending != null) {
        return _show(
          _demo.status(Role.booking, _pending!) == Outcome.confirmed
              ? _Step.receipt
              : _Step.pending,
        );
      }
      return _show(
        home,
        active == null
            ? _t(
                'No confirmed visit yet.',
                'अभी कोई बुकिंग नहीं है।',
                'Abhi booking nahi hui.',
              )
            : null,
      );
    }
    if (has(
      r'same (?:area|locality)|last (?:area|locality)|saved area|wahi ila|वही इलाक|सहेजा इलाक',
    )) {
      final saved = rememberedLocality;
      if (saved == null) {
        _dismiss();
        _area = null;
        return _show(_Step.area);
      }
      guard(Role.directory, 'directory.search');
      _area = saved;
      final requested = _requested;
      if (requested != null) return _offer(requested);
      _dismiss();
      return _show(
        active == null ? _Step.slots : home,
        _t(
          'Using your saved area, $saved.',
          'आपका सहेजा इलाक़ा $saved।',
          'Aapka saved area $saved.',
        ),
      );
    }
    if (has(r'same doctor|last doctor|wahi doctor|वही डॉक्टर')) {
      _dismiss();
      final saved = rememberedDoctor;
      if (saved == null) return _show(_Step.area);
      guard(Role.directory, 'directory.search');
      return _show(
        _area == null ? _Step.area : _Step.slots,
        _t(
          'We discussed $saved. Let’s check current demo slots.',
          'हमने $saved की बात की थी। डेमो समय देखें।',
          '$saved ki baat hui thi. Demo time dekhte hain.',
        ),
      );
    }
    if (has(r'draft|ड्राफ़?्ट') && has(r'rahul|राहुल')) {
      _dismiss();
      guard(Role.family, 'family.draft');
      return _show(_Step.draft);
    }
    if (has(r'grocer|shopping|sabzi|samaan|doodh|सामान|सब्ज़|दूध') &&
        has(r'change|pickup|pick up|move|badl|mangwa|बदल|मँगवा')) {
      _dismiss();
      guard(Role.planner, _pickupNeeded ? 'plan.read' : 'plan.propose');
      return _show(_pickupNeeded ? _Step.plan : _Step.groceryReview);
    }
    if (has(r'\bplan\b|योजना|kya kaam|क्या काम')) {
      _dismiss();
      guard(Role.planner, 'plan.read');
      return _show(_Step.plan);
    }
    final request =
        active == null &&
        has(r'doctor|appointment|clinic|डॉक्टर|अपॉइंटमेंट|बुक कर');
    if (isWeatherUtterance(text)) {
      _dismiss();
      final publicQuery = publicWeatherQuery(text);
      final query =
          publicQuery ??
          visitWeatherQuery(
            text,
            _pending == null
                ? active?.quote.slot.startIst.substring(0, 10)
                : null,
          );
      if (query == null) {
        return _show(
          home,
          _t(
            'Try asking for the archived weather for Srinagar on Monday, 21 December.',
            'श्रीनगर के लिए सोमवार 21 दिसंबर की पुरानी मौसम सूचना पूछें।',
            'Srinagar mein Monday 21 December ka archived mausam poochhein.',
          ),
        );
      }
      guard(Role.winter, 'weather.evaluate');
      _publicWeather = publicQuery != null;
      _weatherQuery = query;
      return _show(_Step.weatherChecking);
    }
    if (!request && has(r'remind|alarm|याद|अलार्म|yaad|notification')) {
      if (_pending != null) return _show(_Step.pending);
      if (active == null) {
        return _show(
          _step,
          _t(
            'First we need a confirmed visit.',
            'पहले बुकिंग पक्की होनी चाहिए।',
            'Pehle booking confirm honi chahiye.',
          ),
        );
      }
      _dismiss();
      guard(Role.reminder, 'reminder.status');
      return _show(_Step.reminderReview);
    }

    final lal = has(r'la+l ?cho?wk|lal ?chauk|लाल ?चौक');
    final raj = has(r'raj ?bagh?|राज ?बाग');
    if (lal && raj) {
      _dismiss();
      _area = null;
      return _show(_Step.area);
    }
    if (lal || raj) {
      guard(Role.directory, 'directory.search');
      _area = lal ? 'Lal Chowk' : 'Rajbagh';
    }

    final invalidDigits = RegExp(r'\d+(?::\d+)?')
        .allMatches(text)
        .any(
          (m) => !const {
            '10',
            '10:00',
            '11:30',
            '21',
            '22',
            '2026',
          }.contains(m[0]),
        );
    final first = has(
      r'\b(mon(day)?|somvaar|somwar|ten|das|21(st)?)\b|\b10(:00)?(am)?\b|सोमवार|दस',
    );
    final later = has(
      r'\b(tue(s(day)?)?|mangalvaar|mangalwar|22(nd)?)\b|\b11[: ]30(am)?\b|eleven thirty|half past eleven|saadhe gyarah|मंगलवार|साढ़े ग्यारह',
    );
    final other = has(
      r'other time|different time|reschedule|change|switch|doosra|dusra|badlo|दूसरा|बदल',
    );
    final unsupported =
        invalidDigits ||
        has(
          r'\bdr (?!demo a\b|a\b)|\b(three|four|five|six|seven|eight|nine|twelve|afternoon)\b',
        ) ||
        has(
          r'\bpm\b|[0-9]pm|\bp m\b|evening|night|शाम|रात|tomorrow|today|आज|कल |wednesday|thursday|friday|saturday|sunday|demo [bc]\b|डेमो [बीसी]|delhi|दिल्ली',
        );
    if (unsupported || (first && later)) {
      _dismiss();
      return _show(
        active != null
            ? home
            : _area == null
            ? _Step.area
            : _Step.slots,
        _t(
          'I couldn’t match that to one demo slot.',
          'एक तय समय नहीं मिला।',
          'Ek matching demo time nahi mila.',
        ),
      );
    }
    if (first || later) return _offer(first ? _first : _later);
    if (lal || raj) {
      final saved = _requested;
      if (saved != null) return _offer(saved);
      _dismiss();
      return _show(active == null ? _Step.slots : home);
    }
    if (other && active != null) {
      return _offer(active.quote.slot == _first ? _later : _first);
    }
    if (other ||
        request ||
        has(
          r'doctor|appointment|clinic|nearby|srinagar|find|डॉक्टर|अपॉइंटमेंट|श्रीनगर|slot|book a|बुक कर',
        )) {
      _dismiss();
      return _show(
        active != null
            ? home
            : _area == null
            ? _Step.area
            : _Step.slots,
      );
    }
    if (_step == _Step.review) return _show(_Step.review);
    if (has(r'hello|saathi|साथी|नमस्ते|namaste|\bhi\b')) return _show(_step);
    return _show(
      _step,
      _t(
        'I didn’t catch that.',
        'मुझे समझ नहीं आया।',
        'Mujhe samajh nahi aaya.',
      ),
    );
  }
}
