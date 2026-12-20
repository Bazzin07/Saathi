import 'language.dart';
import 'voice_session.dart' show WakeDetection;
import 'winter_client.dart';
import 'winter_voice.dart';

/// Processes finalized turns from one active public-only conversation.
final class PublicWeatherSession {
  PublicWeatherSession(this._check);

  final WinterCheck _check;
  bool _active = true;
  bool _checking = false;
  bool _awaitingFirstTurn = true;

  static final _stopCommand = RegExp(
    r'^(?:bas (?:sa?athi|saath hi)|बस (?:साथी|साथ ही)|end conversation|बात खत्म)$',
  );
  static final _correction = RegExp(r' (?:i mean|mera matlab|मेरा मतलब) ');
  static final _srinagarSplit = RegExp(r'(^| )श्री नगर(?= |$)');
  static final _srinagarEnglish = RegExp(r'\bshri ?nagar\b');
  static final _jammuEnglish = RegExp(r'\bjamu\b');
  // Only accept words usable in a public weather question. A private or
  // mixed-scope instruction cannot inherit the weather tool's permission.
  static final _publicWords = RegExp(
    r'^(?:weather|mausam|mosam|snow|rain|fog|cold|thand|baraf|srinagar|jammu|'
    r'what|how|is|s|whats|was|will|be|the|check|show|me|tell|about|for|on|in|of|please|'
    r'archived|archive|bulletin|imd|replay|any|and|or|warning|warnings|'
    r'ka|ke|ki|mein|me|ko|batao|bataiye|batayein|dekho|kya|kaisa|kaisi|hai|hoga|'
    r'sunday|ravivaar|ravivar|monday|somvaar|somwar|tuesday|mangalvaar|mangalwar|'
    r'dec|december|मौसम|बारिश|बर्फ|बर्फ़|बर्फ़बारी|कोहरा|ठंड|श्रीनगर|जम्मू|ज़िले|'
    r'में|का|के|की|को|और|या|बताएं|बताएँ|बताइए|देखें|क्या|कैसा|कैसी|है|था|होगा|कीजिए|'
    r'रविवार|सोमवार|मंगलवार|मनडे|मंडे|दिसंबर|दिसम्बर|\d{1,2}|2026|2026-12-\d{2})$',
  );

  bool get isActive => _active;

  void close() => _active = false;

  Future<String?> turn(String input, Language language) async {
    if (!_active || input.length > 256) return null;
    final wake = _awaitingFirstTurn
        ? WakeDetection.fromTranscript(input)
        : null;
    final text = normalizeVoiceInput(wake?.firstCommand ?? input)
        .replaceAllMapped(_srinagarSplit, (match) => '${match[1]}श्रीनगर')
        .replaceAll(_srinagarEnglish, 'srinagar')
        .replaceAll(_jammuEnglish, 'jammu');
    if (text.isEmpty && wake == null) return null;
    _awaitingFirstTurn = false;
    if (text.isEmpty) {
      return language.pick(
        'I’m listening. Ask me about the weather.',
        'जी, बोलिए। मौसम के बारे में पूछिए।',
        'Ji, boliye. Mausam ke baare mein poochhiye.',
      );
    }
    if (_stopCommand.hasMatch(text)) {
      close();
      return null;
    }
    if (_checking) return null;
    final parts = text.split(_correction);
    if (!isWeatherUtterance(text) ||
        !parts.every((part) => part.split(' ').every(_publicWords.hasMatch))) {
      return language.pick(
        'Unlock your phone and open Saathi for personal requests.',
        'निजी कामों के लिए फ़ोन अनलॉक करें और साथी खोलें।',
        'Personal kaam ke liye phone unlock karke Saathi kholiye.',
      );
    }
    // A correction must restate its own public scope. A private phrase before
    // it still blocks the whole request.
    final query = parts.length <= 2 ? publicWeatherQuery(parts.last) : null;
    if (query == null) {
      return language.pick(
        'Say the district and date. Try Srinagar weather for 21 December.',
        'ज़िला और तारीख़ बोलें। जैसे, श्रीनगर में 21 दिसंबर का मौसम।',
        'District aur date boliye. Jaise, Srinagar ka mausam 21 December ko.',
      );
    }

    _checking = true;
    try {
      final status = await _check(query);
      return _active ? archivedWeatherReply(language, query, status) : null;
    } finally {
      _checking = false;
    }
  }
}
