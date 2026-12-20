import 'language.dart';

const winterDemoDate = '2026-12-21';

enum WinterNoticeKind { electricity, disruption, both }

enum WinterArea {
  lalChowk('Lal Chowk', 'लाल चौक'),
  rajbagh('Rajbagh', 'राजबाग');

  const WinterArea(this.english, this.hindi);
  final String english;
  final String hindi;

  String label(Language language) => language.pick(english, hindi, english);
}

final _morning = RegExp(
  r'\bmorning (?:brief(?:ing)?|companion|update|plan)\b|\bsubah (?:ka|ki) (?:brief|update|plan)\b|'
  r'सुबह की (?:जानकारी|योजना|रिपोर्ट)|सुबह का हाल',
);
final _essentials = RegExp(
  r'\bwinter (?:essentials|checklist|supplies|shopping list)\b|\b(?:essentials|packing) checklist\b|'
  r'सर्दियों का सामान|सर्दी का सामान|सर्दियों की सूची|\bsardi(?:yon)? ka samaan\b',
);
final _electricity = RegExp(
  r'\b(?:electricity|blackout|power (?:cut|outage|status|supply)|bijli|light gayi)\b|बिजली|बत्ती गुल',
);
final _disruption = RegExp(
  r'\b(?:disruptions?|road (?:closure|closed|blocked|status)|closed roads?|blocked roads?|'
  r'snow clearance|bus (?:delay|status)|sadak band|rasta band)\b|सड़क बंद|रास्ता बंद|बर्फ़? हटाना|बस में देरी|रुकावट|बाधा',
);
final _lalChowk = RegExp(r'\bla+l ?cho?wk\b|\blal ?chauk\b|लाल ?चौक');
final _rajbagh = RegExp(r'\braj ?bagh?\b|राज ?बाग़?');
final _otherDay = RegExp(
  r'\d|\b(?:today|tomorrow|yesterday|tonight|aaj|kal|parson|next|last|'
  r'tuesday|wednesday|thursday|friday|saturday|sunday|mangal(?:vaar|war)|'
  r'budh(?:vaar|war)|guru(?:vaar|war)|shukr(?:avaar|awar)|shani(?:vaar|war)|ravi(?:vaar|var))\b|'
  r'आज|कल|परसों|अगल[ेीा]|पिछल[ेीा]|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवार|रविवार',
);
final _monday = RegExp(
  r'\b2026-12-21\b|\b(?:dec(?:ember)? 21(?:st)?|21(?:st)? dec(?:ember)?)(?: 2026)?\b|'
  r'\b21 दिसंबर(?: 2026)?|\b21 दिसम्बर(?: 2026)?',
);
final _otherMonth = RegExp(
  r'\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|'
  r'aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?)\b|'
  r'जनवरी|फ़रवरी|फरवरी|मार्च|अप्रैल|मई|जून|जुलाई|अगस्त|सितंबर|अक्टूबर|नवंबर',
);

bool isWinterMorningRequest(String text) => _morning.hasMatch(text);
bool isWinterEssentialsRequest(String text) => _essentials.hasMatch(text);

WinterNoticeKind? winterNoticeRequest(String text) {
  final power = _electricity.hasMatch(text);
  final disruptions = _disruption.hasMatch(text);
  if (power && disruptions) return WinterNoticeKind.both;
  if (power) return WinterNoticeKind.electricity;
  if (disruptions) return WinterNoticeKind.disruption;
  return null;
}

WinterArea? winterArea(String text) {
  final lal = _lalChowk.hasMatch(text);
  final raj = _rajbagh.hasMatch(text);
  if (lal == raj) return null;
  return lal ? WinterArea.lalChowk : WinterArea.rajbagh;
}

bool isWinterAreaAnswer(String text) =>
    (_lalChowk.hasMatch(text) || _rajbagh.hasMatch(text)) &&
    text
        .replaceAll(_lalChowk, '')
        .replaceAll(_rajbagh, '')
        .replaceAll(
          RegExp(
            r'\b(?:in|for|please|mein|me|what about|how about|and|aur|ka kya)\b|में|कृपया|और|का क्या',
          ),
          '',
        )
        .trim()
        .isEmpty;

bool isWinterDateAnswer(String text) => RegExp(
  r'^(?:(?:what about|how about|and|on|for|aur|और) )*'
  r'(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|'
  r'aaj|kal|somvaar|mangalvaar|सोमवार|मंगलवार|आज|कल|\d{4}-\d{2}-\d{2}|'
  r'\d{1,2} (?:dec(?:ember)?|दिसंबर)(?: 2026)?)$',
).hasMatch(text);

bool coversWinterDemoDate(String text) =>
    !_otherMonth.hasMatch(text.replaceFirst(RegExp(r'^may i\b'), '')) &&
    !_otherDay.hasMatch(text.replaceAll(_monday, ''));

final _otherCity = RegExp(
  r'\b(?:jammu|delhi|mumbai|gulmarg|pahalgam|anantnag|baramulla)\b|'
  r'जम्मू|दिल्ली|मुंबई|गुलमर्ग|पहलगाम|अनंतनाग|बारामूला',
);
final _locationAfterPreposition = RegExp(
  r'\b(?:in|near) (.+?)(?= (?:on|for|please|this|morning)\b|$)',
);
final _demoDistrictName = RegExp(r'\bsrinagar\b|श्रीनगर');

bool namesOtherWinterPlace(String text) {
  if (_otherCity.hasMatch(text)) return true;
  final place = _locationAfterPreposition.firstMatch(text)?[1];
  if (place == null || isWinterDateAnswer(place)) return false;
  final locality = place.replaceAll(_demoDistrictName, '').trim();
  return locality.isNotEmpty && !isWinterAreaAnswer(locality);
}

String winterEssentials(Language language) => language.pick(
  'Winter checklist. Keep warm layers and a blanket, a torch and spare batteries, '
      'a charged phone and power bank, and drinking water. Milk and vegetables are on the demo shopping list.',
  'सर्दियों की सूची। गर्म कपड़े और कंबल, टॉर्च और अतिरिक्त बैटरियाँ, चार्ज किया हुआ फ़ोन और पावर बैंक, '
      'और पीने का पानी रखें। डेमो खरीदारी की सूची में दूध और सब्ज़ियाँ हैं।',
  'Winter checklist. Garam kapde aur kambal, torch aur extra batteries, charged phone aur power bank, '
      'aur peene ka paani rakhiye. Demo shopping list mein doodh aur sabzi hain.',
);

// Fictional Saathi fixture. Issued 2026-12-18T12:00:00+05:30.
// Covers the two listed localities on 2026-12-21 IST only.
String winterNotice(Language language, WinterArea area, WinterNoticeKind kind) {
  final header = language.pick(
    'Fictional demo notice for ${area.english}, Srinagar, for 21 December 2026 IST. Issued 18 December at noon IST.',
    'श्रीनगर के ${area.hindi} की 21 दिसंबर 2026 की काल्पनिक डेमो सूचना। 18 दिसंबर को दोपहर 12 बजे जारी। समय भारतीय मानक समय में है।',
    'Srinagar ke ${area.english} ki 21 December 2026 ki kalpanik demo notice. 18 December ko dopahar 12 baje jaari. Samay IST mein hai.',
  );
  final power = switch (area) {
    WinterArea.lalChowk => language.pick(
      'The demo lists a planned electricity outage from 8 to 10 AM IST. The fixture has no restoration update.',
      'डेमो में सुबह 8 से 10 बजे तक बिजली कटौती दर्ज है। बिजली लौटने की कोई नई सूचना उपलब्ध नहीं है।',
      'Demo mein subah 8 se 10 baje tak bijli katauti listed hai. Bijli wapas aane ka update uplabdh nahi hai.',
    ),
    WinterArea.rajbagh => language.pick(
      'The demo lists no electricity outage for this area.',
      'इस इलाके के लिए डेमो में कोई बिजली कटौती दर्ज नहीं है।',
      'Is area ke liye demo mein koi bijli katauti listed nahi hai.',
    ),
  };
  final disruptions = switch (area) {
    WinterArea.lalChowk => language.pick(
      'The demo lists a 30-minute bus delay near the market due to snow clearance.',
      'डेमो में बर्फ़ हटाने के कारण बाज़ार के पास बस में 30 मिनट की देरी दर्ज है।',
      'Demo mein baraf hatane ki wajah se bazaar ke paas bus 30 minute late hai.',
    ),
    WinterArea.rajbagh => language.pick(
      'The demo lists a market bus stop detour due to snow clearance.',
      'डेमो में बर्फ़ हटाने के कारण बाज़ार के बस स्टॉप का रास्ता बदला गया है।',
      'Demo mein baraf hatane ki wajah se bazaar ke bus stop ka route badla hai.',
    ),
  };
  return [
    header,
    if (kind != WinterNoticeKind.disruption) power,
    if (kind != WinterNoticeKind.electricity) disruptions,
  ].join(' ');
}
