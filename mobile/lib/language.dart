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
    final words = text.trim().toLowerCase().replaceAll(RegExp(r'[.!?।]+$'), '');
    return switch (words) {
      'speak hindi' ||
      'speak in hindi' ||
      'hindi mein bolo' ||
      'हिंदी में बोलिए' ||
      'हिन्दी में बोलिए' ||
      'हिंदी में बात करें' => Language.hindi,
      'speak english' ||
      'speak in english' ||
      'english mein bolo' ||
      'अंग्रेज़ी में बोलिए' ||
      'अंग्रेजी में बोलिए' => Language.english,
      'speak hinglish' ||
      'speak in hinglish' ||
      'hinglish mein bolo' ||
      'हिंग्लिश में बोलिए' => Language.hinglish,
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
    if (romanHindi >= 2 || _hindiTask.hasMatch(words)) return Language.hindi;
    if (englishTask) return Language.english;
    return current;
  }

  static final _hindiScript = RegExp(r'[\u0904-\u0939]');
  static final _romanHindi = RegExp(
    r'\b(?:aaj|kal|kya|kaise|kab|mein|mera|meri|mujhe|chahiye|batao|bataiye|dikhao|karo|karna|hai|hain|sardi|mausam|bijli|samaan|sabzi|kirana|samay|suvidha)\b',
  );
  static final _hindiTask = RegExp(r'\b(?:bijli|mausam|kirana|samaan)\b');
  static final _englishTask = RegExp(
    r'\b(?:morning brief|winter essentials|power outage|power cut|power schedule|book (?:an? )?visit|doctor|hospital|appointment|groceries|grocery|order|forecast|weather|temperature|current conditions|shopping|status|open (?:the )?(?:page|link|browser))\b',
  );
}
