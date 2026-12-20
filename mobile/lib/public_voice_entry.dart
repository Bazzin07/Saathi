import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'language.dart';
import 'public_weather_session.dart';
import 'winter_client.dart';

void runPublicVoice() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('saathi/public_voice');
  final session = PublicWeatherSession(WinterClient.forPreview().evaluate);
  channel.setMethodCallHandler((call) async {
    if (call.method != 'turn') throw MissingPluginException();
    final arguments = call.arguments;
    if (arguments is! Map<Object?, Object?>) return null;
    final text = arguments['text'];
    final locale = arguments['language'];
    if (text is! String || locale is! String) return null;
    final language = Language.values.asNameMap()[locale];
    if (language == null) return null;
    final reply = await session.turn(text, language);
    return {'reply': reply, 'active': session.isActive};
  });
  channel.invokeMethod<void>('ready');
}
