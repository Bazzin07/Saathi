import 'language.dart';

enum ReplyLine {
  language,
  appointment,
  shopping,
  outage,
  morning,
  essentials,
  weather,
  currentWeather,
  help,
  handoff,
  listening,
  idle,
}

typedef EverydayReply = ({
  ReplyLine line,
  String text,
  List<PublicService> links,
});

enum PublicService {
  ors(
    'https://ors.gov.in/orsportal/',
    'Open government hospital booking',
    'सरकारी अस्पताल की बुकिंग खोलें',
  ),
  skims(
    'https://appointments.skims.ac.in/',
    'View the SKIMS clinic schedule',
    'स्किम्स की ओपीडी समयसूची देखें',
  ),
  instamart(
    'https://www.swiggy.com/instamart',
    'Open Instamart groceries',
    'इंस्टामार्ट पर किराने का सामान देखें',
  ),
  ondc(
    'https://www.ondc.org/pages/how-to-shop.html',
    'Find shopping apps on ONDC',
    'ओएनडीसी पर खरीदारी ऐप देखें',
  ),
  weather(
    'https://mausam.imd.gov.in/imd_latest/contents/districtwise-warning-try.php',
    'Open IMD district warnings',
    'मौसम विभाग की जिला चेतावनियाँ देखें',
  ),
  power(
    'https://kpdcl.jk.gov.in/page/Ni8vV2ZFR0Z1eHJmc0lXdTNLYkVIQT09',
    'Open Kashmir Power’s schedule',
    'कश्मीर पावर की कटौती सूची देखें',
  );

  const PublicService(this.url, this.english, this.hindi);
  final String url, english, hindi;

  String label(Language language) => language.pick(english, hindi, english);

  static PublicService? spokenDestination(String input) {
    final command = input.toLowerCase().trim().replaceFirst(
      RegExp(r'[.!?।]+$'),
      '',
    );
    return switch (command) {
      'open hospital booking' ||
      'open government hospital booking' ||
      'सरकारी अस्पताल की बुकिंग खोलें' => ors,
      'open skims schedule' || 'स्किम्स की समयसूची खोलें' => skims,
      'open instamart' || 'इंस्टामार्ट खोलें' => instamart,
      'open ondc' || 'ओएनडीसी खोलें' => ondc,
      'open imd warnings' || 'मौसम की चेतावनी खोलें' => weather,
      'open the power schedule' || 'बिजली की सूची खोलें' => power,
      _ => null,
    };
  }
}

// Only these public destinations can leave the app. Spoken content is used
// for routing and is never serialized into an outbound URL.
EverydayReply answerEveryday(String message, Language language) {
  final input = message.toLowerCase();
  EverydayReply answer(
    ReplyLine line,
    String en,
    String hi,
    String mixed, [
    List<PublicService> links = const [],
  ]) => (line: line, text: language.pick(en, hi, mixed), links: links);

  if (Language.requestedBy(message) != null) {
    return answer(
      ReplyLine.language,
      'Of course. We can continue in English.',
      'जी, हम हिंदी में बात कर सकते हैं। बताइए, मैं क्या मदद करूँ?',
      'जी, हम Hinglish में बात कर सकते हैं। बताइए, मैं क्या मदद करूँ?',
    );
  }
  if (_appointment.hasMatch(input)) {
    return answer(
      ReplyLine.appointment,
      'The government booking portal lists participating hospitals and handles appointments. If you’re looking for SKIMS in Srinagar, you can also view its outpatient schedule.',
      'सरकारी बुकिंग पोर्टल पर भाग लेने वाले अस्पताल और बुकिंग की सुविधा मिलती है। श्रीनगर में स्किम्स के लिए वहाँ की ओपीडी समयसूची भी देख सकते हैं।',
      'Government booking portal पर भाग लेने वाले अस्पताल और booking मिलती है। श्रीनगर में SKIMS के लिए उसकी OPD schedule भी देख सकते हैं।',
      const [PublicService.ors, PublicService.skims],
    );
  }
  if (_order.hasMatch(input)) {
    return answer(
      ReplyLine.shopping,
      'Open Instamart or choose a shopping app on ONDC. Check what can be delivered to your address, review the total, and place the order there.',
      'इंस्टामार्ट खोलें या ओएनडीसी पर खरीदारी ऐप चुनें। अपने पते पर उपलब्ध सामान और कुल कीमत देखकर वहीं ऑर्डर दें।',
      'Instamart खोलें या ONDC पर shopping app चुनें। अपने पते पर delivery और कुल कीमत देखकर वहीं order दें।',
      const [PublicService.instamart, PublicService.ondc],
    );
  }
  if (_power.hasMatch(input)) {
    return answer(
      ReplyLine.outage,
      'I can open Kashmir Power’s published cut schedule. I don’t have a verified live outage or restoration time for your area.',
      'मैं कश्मीर पावर की कटौती सूची खोल सकती हूँ। आपके इलाके में अभी बिजली की स्थिति या लौटने का समय मेरे पास पक्का नहीं है।',
      'मैं Kashmir Power की cut schedule खोल सकती हूँ। आपके इलाके की live outage और बिजली लौटने का समय मेरे पास पक्का नहीं है।',
      const [PublicService.power],
    );
  }
  if (_morning.hasMatch(input)) {
    return answer(
      ReplyLine.morning,
      'For your morning, keep a warm layer and charged phone handy. You can review current district weather warnings and Kashmir Power’s published schedule below.',
      'सुबह के लिए गर्म कपड़े और चार्ज किया हुआ फ़ोन पास रखें। अपने ज़िले की मौसम चेतावनियाँ और कश्मीर पावर की कटौती सूची नीचे देख सकते हैं।',
      'सुबह के लिए warm कपड़े और charged फ़ोन पास रखें। अपने ज़िले की weather warnings और Kashmir Power की schedule नीचे देख सकते हैं।',
      const [PublicService.weather, PublicService.power],
    );
  }
  if (_essentials.hasMatch(input)) {
    return answer(
      ReplyLine.essentials,
      'Here’s a short checklist. Warm layers, a torch and spare batteries, a charged phone or power bank, and drinking water. You can ask me where to shop for supplies.',
      'ये चीज़ें पास रखें। गर्म कपड़े, टॉर्च और अतिरिक्त बैटरियाँ, चार्ज किया हुआ फ़ोन या पावर बैंक और पीने का पानी। सामान खरीदने में मदद चाहिए तो कहिए।',
      'ये चीज़ें पास रखें। Warm कपड़े, torch और extra batteries, charged फ़ोन या power bank और पीने का पानी। Shopping में मदद चाहिए तो कहिए।',
    );
  }
  if (_weather.hasMatch(input)) {
    return answer(
      ReplyLine.weather,
      'Open the India Meteorological Department’s district warnings. Look for your district and the date you need.',
      'भारत मौसम विज्ञान विभाग की जिला चेतावनियाँ खोलें। अपना ज़िला और तारीख देखें।',
      'India Meteorological Department की district warnings खोलें। अपना ज़िला और तारीख देखें।',
      const [PublicService.weather],
    );
  }
  return answer(
    ReplyLine.help,
    'I can help you find a hospital booking page, shop for groceries, or check winter information. What would you like to do?',
    'मैं अस्पताल की बुकिंग का पेज, किराने की खरीदारी या सर्दियों की जानकारी ढूँढ सकती हूँ। आपको किस काम में मदद चाहिए?',
    'मैं अस्पताल की booking, grocery shopping या winter की जानकारी ढूँढ सकती हूँ। आपको किस काम में मदद चाहिए?',
  );
}

final _appointment = RegExp(
  r'\b(?:doctor|appointment|hospital|clinic|skims|ors|aspataal|daktar|mulaqat|milna|(?:book|schedule|reschedule|move) (?:a |my |the )?visit)\b|डॉक्टर|अस्पताल|अपॉइंटमेंट|नियुक्ति|मुलाक़?ात|स्किम्स',
);
final _order = RegExp(
  r'\b(?:order|groceries|grocery|shopping|instamart|ondc|kirana|kharidna|mangwa(?:na|o|iye))\b|ऑर्डर|किरान|खरीद|मँगवा|मंगवा|इंस्टामार्ट',
);
final _power = RegExp(
  r'\b(?:power|electricity|outage|bijli|light cut)\b|बिजली|बत्ती|कटौती',
);
final _morning = RegExp(
  r'\b(?:morning brief|morning update|subah ka brief)\b|सुबह की जानकारी|सुबह का हाल',
);
final _essentials = RegExp(
  r'\b(?:winter essentials|winter supplies|sardi ka samaan|thand ka samaan)\b|सर्दियों का सामान|ठंड का सामान',
);
final _weather = RegExp(
  r'\b(?:weather|snow|forecast|mausam|baraf)\b|मौसम|बर्फ़?',
);
