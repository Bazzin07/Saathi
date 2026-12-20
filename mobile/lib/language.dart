enum Language {
  english,
  hindi,
  hinglish;

  String get speechLocale => this == english ? 'en-IN' : 'hi-IN';

  String get displayName => switch (this) {
    english => 'English',
    hindi => 'हिन्दी',
    hinglish => 'Hinglish',
  };

  String pick(String english, String hindi, String hinglish) => switch (this) {
    Language.english => english,
    Language.hindi => hindi,
    Language.hinglish => hinglish,
  };

  static Language? requestedBy(String text) {
    final words = text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[.!?।]+$'), '')
        .replaceFirst(RegExp(r'^(?:please|plz|zara|कृपया|जी)\s+'), '')
        .replaceFirst(RegExp(r'\s+(?:please|plz|zara|कृपया|जी)$'), '')
        .trim();
    return switch (words) {
      'speak hindi' ||
      'speak in hindi' ||
      'hindi' ||
      'hindi mein' ||
      'hindi mein bolo' ||
      'hindi mein baat karo' ||
      'hindi mein batao' ||
      'hindi me bolo' ||
      'हिंदी में बोलिए' ||
      'हिन्दी में बोलिए' ||
      'हिंदी में बात करें' ||
      'हिंदी में बात करो' ||
      'हिंदी में बताओ' ||
      'हिंदी में बताइए' => Language.hindi,
      'speak english' ||
      'speak in english' ||
      'english' ||
      'english mein' ||
      'english mein bolo' ||
      'english mein baat karo' ||
      'english mein batao' ||
      'english me bolo' ||
      'अंग्रेज़ी में बोलिए' ||
      'अंग्रेजी में बोलिए' ||
      'अंग्रेजी में बात करें' ||
      'अंग्रेजी में बताइए' => Language.english,
      'speak hinglish' ||
      'speak in hinglish' ||
      'hinglish' ||
      'hinglish mein' ||
      'hinglish mein bolo' ||
      'hinglish mein baat karo' ||
      'hinglish mein batao' ||
      'hinglish me bolo' ||
      'हिंग्लिश में बोलिए' ||
      'हिंग्लिश में बात करें' => Language.hinglish,
      _ => null,
    };
  }

  /// Short answers and names inherit the language of the current conversation.
  static Language forTurn(String text, Language current) {
    if (requestedBy(text) case final requested?) return requested;
    final words = text.toLowerCase();
    final hindi = _hindiScript.hasMatch(words);
    final romanHindi = _romanHindi.allMatches(words).length;
    final englishTask = _englishTask.hasMatch(words);
    if ((hindi || romanHindi > 0) && englishTask) {
      return Language.hinglish;
    }
    if (hindi) return Language.hindi;
    if (romanHindi >= 2 || _hindiTask.hasMatch(words)) {
      return current == Language.hinglish ? Language.hinglish : Language.hindi;
    }
    if (englishTask) return Language.english;
    return current;
  }

  static final _hindiScript = RegExp(r'[\u0904-\u0939]');
  static final _romanHindi = RegExp(
    r'\b(?:aaj|kal|kya|kaise|kaisa|kaisi|kab|mein|me|mera|meri|mujhe|chahiye|batao|bataiye|dikhao|karo|karna|hai|hain|ho|hun|hoon|sunao|suno|haal|bhai|yaar|namaste|namaskar|ji|haan|nahi|nahin|baat|bare|baare|kholo|khol|banao|banaye|banayein|khana|sardi|thand|thanda|thandi|barish|kohra|taapman|mausam|bijli|samaan|sabzi|kirana|samay|suvidha|dawai|dava|dawa|rasta|gaadi|gadi)\b',
  );
  static final _hindiTask = RegExp(
    r'\b(?:bijli|mausam|kirana|samaan|thand|barish|kohra|taapman|dawai|khana|khichdi|kahwa)\b',
  );
  static final _englishTask = RegExp(
    r'\b(?:morning brief|winter essentials|power outage|power outages|power cut|power schedule|book (?:an? )?visit|doctors?|hospitals?|clinics?|appointments?|groceries|grocery|orders?|forecast|weather|temperature|current conditions|shopping|status|cab|cabs|taxi|ride|uber|ola|recipes?|cook|cooking|soup|medicine|medicines|rain|fog|cold|open (?:the )?(?:page|link|browser))\b',
  );
}
