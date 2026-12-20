import 'language.dart';

enum WinterDish { kahwa, khichdi, soup, chai }

/// Grounded, elderly-friendly winter ideas. Contains no medical or healing claims.
WinterDish? matchWinterDish(String input) {
  final text = input.toLowerCase();
  if (RegExp(
    r'\b(?:kahwa|kawa|qahwa|kahva)\b|कहवा|काहवा|कावा|खवा',
  ).hasMatch(text)) {
    return WinterDish.kahwa;
  }
  if (RegExp(r'\b(?:khichdi|khichri|kichdi)\b|खिचड़ी|खिचडी').hasMatch(text)) {
    return WinterDish.khichdi;
  }
  if (RegExp(r'\b(?:soup|shorba)\b|सूप|शोरबा').hasMatch(text)) {
    return WinterDish.soup;
  }
  if (RegExp(r'\b(?:chai|tea|adrak)\b|चाय|अदरक').hasMatch(text)) {
    return WinterDish.chai;
  }
  return null;
}

String winterRecipeReply(WinterDish? dish, Language language) => switch (dish) {
  WinterDish.kahwa => language.pick(
    'Kashmiri Kahwa: simmer 2 cups water with green cardamom, a small cinnamon piece, and a pinch of saffron for 5 minutes. Switch off the heat, steep green tea leaves for 2 minutes, strain, and top with crushed almonds.',
    'कश्मीरी कहवा: 2 कप पानी में हरी इलायची, दालचीनी का छोटा टुकड़ा और चुटकी भर केसर 5 मिनट उबालें। गैस बंद करके ग्रीन टी की पत्ती 2 मिनट ढकें, छान लें और कटे बादाम डालकर गरम पिएँ।',
    'Kashmiri Kahwa: 2 कप पानी में इलायची, दालचीनी का छोटा टुकड़ा और चुटकी भर केसर 5 मिनट उबालें। Heat बंद करके green tea पत्ती 2 मिनट steep करें, छान लें और crushed almonds डालें।',
  ),
  WinterDish.khichdi => language.pick(
    'Moong Dal Khichdi: rinse half a cup each of rice and yellow moong dal. Pressure-cook with 3.5 cups water, a pinch of turmeric, and salt for 3 whistles. Finish with a warm teaspoon of ghee and cumin.',
    'मूंग दाल खिचड़ी: आधा कप चावल और आधा कप पीली मूंग दाल धो लें। 3.5 कप पानी, थोड़ी हल्दी और नमक डालकर 3 सीटी तक पकाएँ। ऊपर से एक चम्मच घी और जीरे का हल्का तड़का डालें।',
    'Moong Dal Khichdi: आधा कप चावल और आधा कप yellow moong dal धो लें। 3.5 कप पानी, हल्दी और नमक के साथ 3 whistles पकाएँ। ऊपर से थोड़ा ghee और cumin तड़का डालें।',
  ),
  WinterDish.soup => language.pick(
    'Warm Vegetable Soup: simmer chopped carrot, beans, peas, and a little ginger in 3 cups water with salt and mild black pepper for 15 minutes until soft. Mash lightly or serve clear while warm.',
    'गरम सब्ज़ी सूप: गाजर, बीन्स, मटर और थोड़ा अदरक 3 कप पानी, नमक और हल्की काली मिर्च के साथ 15 मिनट तक नरम होने तक उबालें। हल्का मैश करके या छानकर गुनगुना परोसें।',
    'Warm Vegetable Soup: गाजर, beans, मटर और थोड़ा अदरक 3 कप पानी, नमक और हल्की काली मिर्च के साथ 15 मिनट simmer करें। नरम होने पर हल्का mash करके या clear गरम परोसें।',
  ),
  WinterDish.chai => language.pick(
    'Ginger-Tulsi Chai: simmer 1 cup water with crushed ginger, a cardamom pod, and a few washed tulsi leaves for 3 minutes. Add tea leaves and 1 cup milk, bring to a gentle boil, strain, and sweeten to taste.',
    'अदरक-तुलसी चाय: 1 कप पानी में कुटा अदरक, एक इलायची और कुछ धुली तुलसी की पत्तियाँ 3 मिनट उबालें। चाय पत्ती और 1 कप दूध डालकर हल्का उबाल आने दें, छानें और स्वादानुसार मीठा मिलाएँ।',
    'Ginger-Tulsi Chai: 1 कप पानी में crushed ginger, एक इलायची और तुलसी पत्तियाँ 3 मिनट उबालें। चाय पत्ती और 1 कप दूध मिलाकर gentle boil दें, छानें और स्वादानुसार मीठा डालें।',
  ),
  null => language.pick(
    'For winter, you can make Kashmiri Kahwa, Moong Dal Khichdi, Warm Vegetable Soup, or Ginger-Tulsi Chai. Ask me for any one of these to see simple steps.',
    'सर्दियों में आप कश्मीरी कहवा, मूंग दाल खिचड़ी, गरम सब्ज़ी सूप या अदरक-तुलसी चाय बना सकते हैं। किसी एक का नाम बताएँ तो मैं आसान विधि बता दूँगी।',
    'Winter में आप Kashmiri Kahwa, Moong Dal Khichdi, Warm Vegetable Soup या Ginger-Tulsi Chai बना सकते हैं। किसी एक का नाम बताएँ तो मैं simple steps बता दूँगी।',
  ),
};

WinterDish? contextualWinterDish(String input, WinterDish? active, bool menu) {
  final phrase = input.toLowerCase().replaceAll(RegExp(r'[?.!,।]'), '').trim();
  if (menu) {
    final position = switch (phrase) {
      'first' || 'first one' || 'the first one' || 'पहली' || 'pehla wala' => 0,
      'second' ||
      'second one' ||
      'the second one' ||
      'दूसरी' ||
      'dusra wala' => 1,
      'third' ||
      'third one' ||
      'the third one' ||
      'तीसरी' ||
      'teesra wala' => 2,
      'fourth' ||
      'fourth one' ||
      'the fourth one' ||
      'चौथी' ||
      'chautha wala' => 3,
      _ => null,
    };
    if (position != null) return WinterDish.values[position];
  }
  return switch (phrase) {
    'how do i make it' ||
    'how do i make that' ||
    'how long does it take' ||
    'ingredients' ||
    'what ingredients do i need' ||
    'repeat the recipe' ||
    'कैसे बनाऊँ' ||
    'इसके लिए क्या चाहिए' ||
    'कितना समय लगेगा' ||
    'kaise banaun' ||
    'isme kya chahiye' ||
    'kitna time lagega' => active,
    _ => null,
  };
}
