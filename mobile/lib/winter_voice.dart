import 'language.dart';
import 'winter_client.dart';

String normalizeVoiceInput(String input) => input
    .toLowerCase()
    .replaceAllMapped(
      RegExp('[०-९]'),
      (match) => (match[0]!.codeUnitAt(0) - 0x966).toString(),
    )
    .replaceAll(RegExp(r"[?!.।,;’']"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

final _weather = RegExp(
  r'\b(?:weather|mausam|mosam|snow|rain|fog|cold|thand|baraf)\b|मौसम|बारिश|बर्फ|कोहरा|ठंड',
);
final _srinagar = RegExp(r'\bsrinagar\b|श्रीनगर');
final _jammu = RegExp(r'\bjammu\b|जम्मू');
final _conflictingScope = RegExp(
  r'\b(?:today|tomorrow|yesterday|delhi|not|no|nahi|nahin)\b|आज|कल|दिल्ली|नहीं',
);
final _outsideDecember = RegExp(
  r'\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?)\b|जनवरी|फ़रवरी|फरवरी|मार्च|अप्रैल|मई|जून|जुलाई|अगस्त|सितंबर|अक्टूबर|नवंबर',
);
final _weekdays = {
  20: RegExp(r'\b(?:sunday|ravivaar|ravivar)\b|रविवार'),
  21: RegExp(
    r'\b(?:monday|somvaar|somwar)\b|सोमवार|(?:^|\s)(?:मनडे|मंडे)(?=\s|$)',
  ),
  22: RegExp(r'\b(?:tuesday|mangalvaar|mangalwar)\b|मंगलवार'),
};
final _otherWeekdays = RegExp(
  r'\b(?:wednesday|thursday|friday|saturday)\b|बुधवार|गुरुवार|शुक्रवार|शनिवार',
);
final _isoDate = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');
final _numbers = RegExp(r'\b\d+\b');
final _visitWeather = RegExp(
  r'^(?:(?:check|show|tell me about|what is|what s|whats) )?'
  r'(?:the )?(?:weather|mausam|mosam|snow|rain|fog|cold)'
  r'(?: (?:for|before|on) (?:my|the) (?:visit|appointment))?(?: please)?$'
  r'|^(?:(?:मेरी|मेरे) (?:मुलाक़ात|मुलाकात|अपॉइंटमेंट) का )?'
  r'(?:मौसम|बर्फ|बारिश|कोहरा|ठंड)(?: देखें| बताएं| बताइए)?$'
  r'|^(?:mausam dekho|mausam phir dekhein|meri appointment ka mausam)$',
);

bool isWeatherUtterance(String normalizedText) =>
    _weather.hasMatch(normalizedText);

/// Resolve only the public fields supplied in this utterance. There is no
/// access to a saved locality, appointment, prior turn or private tool.
WinterQuery? publicWeatherQuery(String input) {
  final text = normalizeVoiceInput(input);
  if (!isWeatherUtterance(text) ||
      _conflictingScope.hasMatch(text) ||
      _outsideDecember.hasMatch(text) ||
      _otherWeekdays.hasMatch(text)) {
    return null;
  }
  final srinagar = _srinagar.hasMatch(text);
  final jammu = _jammu.hasMatch(text);
  if (srinagar == jammu) return null;

  final days = <int>{
    for (final entry in _weekdays.entries)
      if (entry.value.hasMatch(text)) entry.key,
  };
  for (final match in _isoDate.allMatches(text)) {
    if (match[1] != '2026' || match[2] != '12') return null;
    days.add(int.parse(match[3]!));
  }
  for (final match in _numbers.allMatches(text.replaceAll(_isoDate, ' '))) {
    final number = match[0]!;
    if (number == '2026') continue;
    if (number.length > 2) return null;
    days.add(int.parse(number));
  }
  final day = days.length == 1 ? days.single : null;
  if (day == null || day < 1 || day > 31) return null;
  return WinterQuery(
    jammu ? WinterDistrict.jammu : WinterDistrict.srinagar,
    '2026-12-${day.toString().padLeft(2, '0')}',
    _requestedHazards(text),
  );
}

/// The foreground dialogue supplies the visit date only for an explicit visit
/// reference or an unqualified weather command from the appointment flow.
WinterQuery? visitWeatherQuery(String normalizedText, String? visitDate) {
  if (visitDate == null || !_visitWeather.hasMatch(normalizedText)) {
    return null;
  }
  return WinterQuery(
    WinterDistrict.srinagar,
    visitDate,
    _requestedHazards(normalizedText),
  );
}

Set<WinterHazard> _requestedHazards(String text) {
  final hazards = {
    if (RegExp(r'\bfog\b|कोहरा').hasMatch(text)) WinterHazard.fog,
    if (RegExp(r'\b(?:cold|thand)\b|ठंड').hasMatch(text)) WinterHazard.cold,
    if (RegExp(r'\b(?:snow|rain|baraf)\b|बारिश|बर्फ').hasMatch(text))
      WinterHazard.snow,
  };
  return hazards.isEmpty ? {WinterHazard.snow} : hazards;
}

String archivedWeatherReply(
  Language language,
  WinterQuery query,
  WinterStatus status,
) {
  final day = int.parse(query.date.substring(8));
  final reply = switch (status) {
    WinterStatus.match => language.pick(
      'IMD replay issued 17 Dec 2026: isolated heavy rain or snow was listed in Srinagar district for $day Dec.',
      'IMD की 17 दिसंबर 2026 की पुरानी सूचना में $day दिसंबर को श्रीनगर ज़िले में कहीं-कहीं भारी बारिश या बर्फ़बारी की संभावना थी।',
      '17 Dec 2026 ke IMD replay mein $day Dec ko Srinagar district mein kuch jagah heavy rain ya snow ki sambhavna thi.',
    ),
    WinterStatus.noMatchingWarning => language.pick(
      'The 17 Dec IMD replay lists no matching heavy rain or snow warning for $day Dec. This bulletin covers selected hazards.',
      '17 दिसंबर की पुरानी IMD सूचना में $day दिसंबर के लिए भारी बारिश या बर्फ़बारी की चेतावनी नहीं मिली। इस सूचना का दायरा सीमित है।',
      '17 Dec ke IMD replay mein $day Dec ke liye heavy rain ya snow warning nahi mili. Bulletin ka scope limited hai.',
    ),
    WinterStatus.unknown => language.pick(
      'The archived bulletin can’t verify weather for that district, date or requested hazard.',
      'पुरानी मौसम सूचना से इस ज़िले, तारीख़ या पूछे गए ख़तरे की पुष्टि नहीं हुई।',
      'Archived bulletin se is district, date ya pooche gaye hazard ki pushti nahi hui.',
    ),
    WinterStatus.unavailable => language.pick(
      'The weather check is unavailable. Try checking again.',
      'मौसम की जाँच अभी उपलब्ध नहीं है। फिर कोशिश करें।',
      'Mausam check abhi unavailable hai. Phir koshish karein.',
    ),
  };
  final partialCoverage =
      status == WinterStatus.match &&
      query.hazards.any((hazard) => hazard != WinterHazard.snow);
  return partialCoverage
      ? '$reply ${language.pick('This replay has no fog or cold assessment.', 'इस पुरानी सूचना में कोहरे या ठंड का आकलन नहीं है।', 'Is replay mein fog ya cold ka assessment nahi hai.')}'
      : reply;
}
