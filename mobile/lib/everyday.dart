import 'language.dart';
import 'winter_recipes.dart';

enum ReplyLine {
  language,
  greeting,
  ride,
  appointment,
  directory,
  recipe,
  recipeKahwa,
  recipeKhichdi,
  recipeSoup,
  recipeChai,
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
  WinterDish? dish,
});

enum PublicService {
  ors(
    'https://ors.gov.in/orsportal/',
    'Open government hospital booking',
    'सरकारी अस्पताल की बुकिंग खोलें',
    'Government अस्पताल booking खोलें',
  ),
  skims(
    'https://appointments.skims.ac.in/',
    'View the SKIMS clinic schedule',
    'स्किम्स की ओपीडी समयसूची देखें',
    'SKIMS की OPD schedule देखें',
  ),
  instamart(
    'https://www.swiggy.com/instamart',
    'Open Instamart groceries',
    'इंस्टामार्ट पर किराने का सामान देखें',
    'Instamart पर grocery देखें',
  ),
  ondc(
    'https://www.ondc.org/pages/how-to-shop.html',
    'Find shopping apps on ONDC',
    'ओएनडीसी पर खरीदारी ऐप देखें',
    'ONDC पर shopping apps देखें',
  ),
  weather(
    'https://mausam.imd.gov.in/imd_latest/contents/districtwise-warning-try.php',
    'Open IMD district warnings',
    'मौसम विभाग की जिला चेतावनियाँ देखें',
    'IMD की district warnings देखें',
  ),
  power(
    'https://kpdcl.jk.gov.in/page/Ni8vV2ZFR0Z1eHJmc0lXdTNLYkVIQT09',
    'Open Kashmir Power’s schedule',
    'कश्मीर पावर की कटौती सूची देखें',
    'Kashmir Power की cut schedule देखें',
  );

  const PublicService(this.url, this.english, this.hindi, this.hinglish);
  final String url, english, hindi, hinglish;

  String label(Language language) => language.pick(english, hindi, hinglish);

  static PublicService? spokenDestination(String input) {
    final command = input
        .toLowerCase()
        .trim()
        .replaceFirst(RegExp(r'[.!?।]+$'), '')
        .replaceFirst(RegExp(r'^(?:please|plz|zara|कृपया|जी)\s+'), '')
        .replaceFirst(RegExp(r'\s+(?:please|plz|zara|कृपया|जी)$'), '')
        .trim();
    return switch (command) {
      'open hospital booking' ||
      'open government hospital booking' ||
      'open ors' ||
      'hospital booking kholo' ||
      'booking kholo' ||
      'सरकारी अस्पताल की बुकिंग खोलें' ||
      'अस्पताल की बुकिंग खोलें' => ors,
      'open skims' ||
      'open skims schedule' ||
      'skims kholo' ||
      'स्किम्स की समयसूची खोलें' ||
      'स्किम्स खोलें' => skims,
      'open instamart' || 'instamart kholo' || 'इंस्टामार्ट खोलें' => instamart,
      'open ondc' || 'ondc kholo' || 'ओएनडीसी खोलें' => ondc,
      'open imd warnings' ||
      'open weather warnings' ||
      'weather warning kholo' ||
      'मौसम की चेतावनी खोलें' => weather,
      'open the power schedule' ||
      'open power schedule' ||
      'power schedule kholo' ||
      'बिजली की सूची खोलें' => power,
      _ => null,
    };
  }
}

// Only these public destinations can leave the app. Spoken content is used
// for routing and is never serialized into an outbound URL.
EverydayReply answerEveryday(
  String message,
  Language language, {
  WinterDish? activeDish,
  bool recipeMenu = false,
}) {
  final input = message.toLowerCase();
  EverydayReply answer(
    ReplyLine line,
    String en,
    String hi,
    String mixed, [
    List<PublicService> links = const [],
  ]) => (
    line: line,
    text: language.pick(en, hi, mixed),
    links: links,
    dish: null,
  );

  if (Language.requestedBy(message) != null) {
    return answer(
      ReplyLine.language,
      'Of course. We can continue in English.',
      'जी, हम हिंदी में बात कर सकते हैं। बताइए, मैं क्या मदद करूँ?',
      'जी, हम Hinglish में बात कर सकते हैं। बताइए, मैं क्या मदद करूँ?',
    );
  }
  if (_ride.hasMatch(input)) {
    final withHospital = _appointment.hasMatch(input);
    return answer(
      ReplyLine.ride,
      'I can’t book cabs or check live fares yet. For now, please use your preferred ride app, and I can check Srinagar weather before you leave${withHospital ? ' or open the hospital booking links below.' : '.'}',
      'मैं अभी कैब बुक नहीं कर सकती और न ही लाइव किराया देख सकती हूँ। अभी के लिए अपनी पसंद के कैब ऐप से बुक करें। निकलने से पहले मैं श्रीनगर का मौसम देख सकती हूँ${withHospital ? ' या नीचे अस्पताल बुकिंग के लिंक खोल सकती हूँ।' : '।'}',
      'मैं अभी cab book नहीं कर सकती और न live fare देख सकती हूँ। अभी अपनी पसंद के ride app से book करें। निकलने से पहले मैं Srinagar का weather देख सकती हूँ${withHospital ? ' या नीचे अस्पताल booking के links खोल सकती हूँ।' : '।'}',
      withHospital ? const [PublicService.ors, PublicService.skims] : const [],
    );
  }
  if (_facility.hasMatch(input) &&
      (_discovery.hasMatch(input) ||
          RegExp(
            r'\b(?:hospitals?|clinics?) (?:in|at) |में (?:अस्पताल|हॉस्पिटल)',
          ).hasMatch(input)) &&
      !_bookAction.hasMatch(input)) {
    return answer(
      ReplyLine.directory,
      'I can find hospital source links. Choose a city or PIN to search.',
      'मैं अस्पतालों के स्रोत खोज सकती हूँ। खोज के लिए शहर या पिन चुनें।',
      'Main hospital ke source links dhoondh sakti hoon. Search ke liye city ya PIN chunein.',
    );
  }
  if (_appointment.hasMatch(input)) {
    return answer(
      ReplyLine.appointment,
      'I can’t book appointments directly yet, but the government booking portal lists participating hospitals and handles bookings. For SKIMS in Srinagar, you can also view its outpatient schedule.',
      'मैं अभी सीधे अपॉइंटमेंट बुक नहीं कर सकती, लेकिन सरकारी बुकिंग पोर्टल पर भाग लेने वाले अस्पताल और बुकिंग की सुविधा मिलती है। श्रीनगर में स्किम्स के लिए वहाँ की ओपीडी समयसूची भी देख सकते हैं।',
      'मैं अभी सीधे appointment book नहीं कर सकती, पर government booking portal पर भाग लेने वाले अस्पताल और booking मिलती है। श्रीनगर में SKIMS के लिए उसकी OPD schedule भी देख सकते हैं।',
      const [PublicService.ors, PublicService.skims],
    );
  }
  final followup = contextualWinterDish(input, activeDish, recipeMenu);
  if (_recipe.hasMatch(input) || followup != null) {
    final dish = matchWinterDish(input) ?? followup;
    return (
      line: switch (dish) {
        WinterDish.kahwa => ReplyLine.recipeKahwa,
        WinterDish.khichdi => ReplyLine.recipeKhichdi,
        WinterDish.soup => ReplyLine.recipeSoup,
        WinterDish.chai => ReplyLine.recipeChai,
        null => ReplyLine.recipe,
      },
      text: winterRecipeReply(dish, language),
      links: const [],
      dish: dish,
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
  if (_greeting.hasMatch(input)) {
    return answer(
      ReplyLine.greeting,
      'Hello, I’m doing well! You can ask me for Srinagar weather, hospital booking links, winter recipes, groceries, or power cut schedules.',
      'नमस्ते, मैं ठीक हूँ! आप मुझसे श्रीनगर का मौसम, अस्पताल बुकिंग के लिंक, सर्दियों की रेसिपी, किराने की खरीदारी या बिजली कटौती की सूची पूछ सकते हैं।',
      'नमस्ते, मैं ठीक हूँ! आप मुझसे Srinagar का weather, अस्पताल booking links, winter recipes, grocery shopping या power schedule पूछ सकते हैं।',
    );
  }
  return answer(
    ReplyLine.help,
    'I can help you find a hospital booking page, shop for groceries, or check winter information. What would you like to do?',
    'मैं अस्पताल की बुकिंग का पेज, किराने की खरीदारी या सर्दियों की जानकारी ढूँढ सकती हूँ। आपको किस काम में मदद चाहिए?',
    'मैं अस्पताल की booking, grocery shopping या winter की जानकारी ढूँढ सकती हूँ। आपको किस काम में मदद चाहिए?',
  );
}

final _ride = RegExp(
  r'\b(?:cabs?|taxis?|autos?|rickshaws?|uber|ola|rapido|rides?|gaadi|gadi)\b|कैब|टैक्सी|ऑटो|रिक्शा|ओला|उबर|गाड़ी|गाडी',
);
final _facility = RegExp(
  r'\b(?:hospitals?|clinics?|aspataal|aspatal)\b|अस्पताल|हॉस्पिटल|क्लीनिक|क्लिनिक',
);
final _discovery = RegExp(
  r'\b(?:nearby|near me|nearest|find|search|list|around me|paas|nazdeek|aas\s*paas)\b|आसपास|नज़दीक|नजदीक|पास|खोज',
);
final _bookAction = RegExp(
  r'\b(?:book|booking|appointment|appointments|reschedule|cancel)\b|बुक|अपॉइंटमेंट|रद्द',
);
final _appointment = RegExp(
  r'\b(?:doctors?|appointments?|hospitals?|clinics?|skims|ors|opd|checkup|medicines?|dawai|dava|dawa|aspataal|aspatal|daktar|mulaqat|milna|(?:book|schedule|reschedule|move) (?:a |my |the )?visit)\b|डॉक्टर|अस्पताल(?:ों)?|हॉस्पिटल्स?|हॉस्पिटल|क्लीनिक|क्लिनिक|अपॉइंटमेंट|नियुक्ति|मुलाक़?ात|स्किम्स|ओपीडी|चेकअप|दवाइयों?|दवाइयाँ|दवाई|दवा|इलाज',
);
final _recipe = RegExp(
  r'\b(?:recipes?|cook(?:ing)?|kahwa|kawa|qahwa|kahva|khichdi|khichri|kichdi|soup|shorba|chai|tea|adrak|daliya|khana)\b|'
  r'(?:winter|sardi|thand)\b.*?\b(?:make|banao|banaye|banayein|pakayein|paka)\b|'
  r'रेसिपी|खवा|खाने में|खाना|सूप|शोरबा|कहवा|काहवा|कावा|खिचड़ी|खिचडी|चाय|अदरक|दलिया|(?:क्या|कुछ)\s*बना(?:ऊँ|एं|एँ|इए|ना| सकती| सकते)',
);
final _order = RegExp(
  r'\b(?:orders?|grocer(?:y|ies)|shopping|instamart|ondc|kirana|sabzi|ration|kharidna|mangwa(?:na|o|iye)|buy)\b|ऑर्डर|किरान|ग्रॉसरी|शॉपिंग|सब्ज़?ी|राशन|खरीद|मँगवा|मंगवा|इंस्टामार्ट',
);
final _power = RegExp(
  r'\b(?:power|electricity|outages?|bijli|light cut|light)\b|बिजली|बत्ती|कटौती|लाइट|पावर',
);
final _morning = RegExp(
  r'\b(?:morning brief|morning update|morning plan|subah ka brief|subah ka haal)\b|सुबह की जानकारी|सुबह का हाल',
);
final _essentials = RegExp(
  r'\b(?:winter (?:essentials|supplies|kit)|sardi(?:yon)? ka samaan|thand(?:iyon)? ka samaan|warm clothes)\b|सर्दियों का सामान|सर्दियों की चीजें|सर्दियों की चीज़ें|ठंड का सामान|गर्म कपड़े',
);
final _weather = RegExp(
  r'\b(?:weather|snow|rain|fog|cold|chilly|freezing|wind|storm|temperature|forecast|mausam|baraf|barish|kohra|thand|thanda|thandi|taapman|sardi|hawa)\b|मौसम|बर्फ़?|बारिश|कोहरा|ठंड|ठंडी|तापमान|सर्दी|हवा|आँधी',
);
final _greeting = RegExp(
  r'\b(?:hello|hi|hey|namaste|namaskar|salam|salaam|adaab|kaise ho|kaisi ho|kya haal|how are you|good (?:morning|afternoon|evening)|sunao)\b|नमस्ते|नमस्कार|सलाम|आदाब|कैसे हो|कैसी हो|क्या हाल|सुनाओ|हैलो|हेलो',
);
