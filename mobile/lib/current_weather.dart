import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'language.dart';
import 'winter_glass.dart';

typedef WeatherLookup = Future<CurrentConditions?> Function();

/// Match explicit local or unqualified current conditions. An unqualified
/// request uses the city named on the card. Other requests keep their source link.
bool asksCurrentWeather(String message) {
  final text = message.toLowerCase().replaceAll(RegExp(r'[?.!,।]'), '').trim();
  return _english.hasMatch(text) ||
      _hindi.hasMatch(text) ||
      _mixed.hasMatch(text);
}

final _english = RegExp(
  r"^(?:(?:what is|what's|whats|how is|how's|hows|tell me|show me|check|get|give me) )?"
  r'(?:the )?(?:(?:current|srinagar) )?(?:weather|temperature|conditions)(?: like)?'
  r'(?: (?:in|for) srinagar)?(?: (?:today|now|right now))?(?: please)?$',
);
final _hindi = RegExp(
  r'^(?:(?:श्रीनगर|श्री नगर)(?: में| का) )?(?:(?:अभी|आज)(?: का)? )?'
  r'(?:मौसम|तापमान)(?: (?:कैसा है|क्या है|बताइए|बताएं|बताएँ|बताए|बताये|बताओ|दिखाइए|दिखाओ))?$',
);
final _mixed = RegExp(
  r'^(?:srinagar (?:ka|mein) )?(?:aaj ka |abhi ka )?'
  r'(?:mausam|weather|temperature)(?: (?:batao|bataiye|dikhao|kaisa hai|kya hai))$',
);

final class CurrentConditions {
  CurrentConditions.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      validAt = DateTime.parse(json['valid_at'] as String),
      checkedAt = DateTime.parse(json['checked_at'] as String),
      temperature = _number(json['temperature_c'], -80, 65),
      feelsLike = _number(json['feels_like_c'], -110, 90),
      wind = _number(json['wind_kmh'], 0, 400),
      english = _label(json['english']),
      hindi = _label(json['hindi']),
      code = json['code'] as int {
    if (!RegExp(r'^\d{13}$').hasMatch(id) ||
        code < 0 ||
        code > 99 ||
        !(json['valid_at'] as String).endsWith('+05:30') ||
        !(json['checked_at'] as String).endsWith('+05:30') ||
        validAt.isBefore(checkedAt.subtract(const Duration(minutes: 45))) ||
        validAt.isAfter(checkedAt.add(const Duration(minutes: 5)))) {
      throw const FormatException('Invalid weather');
    }
  }

  final String id, english, hindi;
  final DateTime validAt, checkedAt;
  final double temperature, feelsLike, wind;
  final int code;

  static double _number(Object? value, int min, int max) {
    if (value is! num || !value.isFinite || value < min || value > max) {
      throw const FormatException('Invalid weather value');
    }
    return value.toDouble();
  }

  static String _label(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 48 ||
        value.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('Invalid weather condition');
    }
    return value;
  }

  String condition(Language language) => language.pick(english, hindi, hindi);

  String summary(Language language) => language.pick(
    'Open-Meteo estimates ${degrees(temperature)} in Srinagar. ${condition(language)}. It feels like ${degrees(feelsLike)}.',
    'Open-Meteo के अनुमान में श्रीनगर में तापमान ${degrees(temperature)} है। ${condition(language)}। महसूस होने वाला तापमान ${degrees(feelsLike)} है।',
    'Open-Meteo का Srinagar estimate ${degrees(temperature)} है। ${condition(language)}। Feels like ${degrees(feelsLike)}।',
  );

  static String degrees(double value) => '${_print(value)}°C';
  static String _print(double value) =>
      value.toStringAsFixed(value == value.round() ? 0 : 1);
}

Future<CurrentConditions?> loadCurrentConditions() async {
  const localOrigin = String.fromEnvironment(
    'SAATHI_VOICE_ORIGIN',
    defaultValue: 'http://127.0.0.1:8766',
  );
  final origin = kIsWeb ? Uri.base : Uri.tryParse(localOrigin);
  if (origin == null ||
      origin.scheme != 'http' ||
      origin.userInfo.isNotEmpty ||
      !const {'localhost', '127.0.0.1'}.contains(origin.host)) {
    return null;
  }
  final client = http.Client();
  try {
    return await _readCurrent(
      client,
      origin,
    ).timeout(const Duration(seconds: 6));
  } on Object {
    return null;
  } finally {
    client.close();
  }
}

Future<CurrentConditions?> _readCurrent(http.Client client, Uri origin) async {
  final request = http.Request('GET', origin.resolve('/v1/weather/current'))
    ..followRedirects = false
    ..headers['x-saathi-weather'] = 'current-v1';
  final response = await client.send(request);
  if (response.statusCode != 200 || (response.contentLength ?? 0) > 4096) {
    return null;
  }
  final bytes = <int>[];
  await for (final part in response.stream) {
    if (bytes.length + part.length > 4096) return null;
    bytes.addAll(part);
  }
  return CurrentConditions.fromJson(
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
}

/// The first typed attachment for a turn. Values and provenance travel together.
class WeatherCard extends StatelessWidget {
  const WeatherCard(this.data, this.language, {super.key});
  final CurrentConditions data;
  final Language language;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final high = data.feelsLike <= data.temperature - 2;
    final sampled = _ist(data.validAt);
    final checked = _ist(data.checkedAt);
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0x809ccff5)),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xff284866), Color(0xff132a48), Color(0xff0e233c)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                language.pick(
                  'Srinagar weather',
                  'श्रीनगर का मौसम',
                  'Srinagar का मौसम',
                ),
                style: text.titleMedium?.copyWith(
                  color: snow,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(_weatherIcon(data.code), color: glacier, size: 31),
                  Text(
                    CurrentConditions.degrees(data.temperature),
                    style: text.headlineMedium?.copyWith(
                      color: snow,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    data.condition(language),
                    style: text.titleMedium?.copyWith(color: mist),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 23,
                runSpacing: 8,
                children: [
                  Text(
                    '${language.pick('Feels like', 'महसूस होता है', 'Feels like')} ${CurrentConditions.degrees(data.feelsLike)}',
                    style: text.bodyLarge?.copyWith(
                      color: snow,
                      fontWeight: high ? FontWeight.bold : null,
                    ),
                  ),
                  Text(
                    '${language.pick('Wind', 'हवा', 'Wind')} ${CurrentConditions._print(data.wind)} ${language == Language.hindi ? 'किमी/घंटा' : 'km/h'}',
                    style: text.bodyLarge?.copyWith(color: snow),
                  ),
                ],
              ),
              if (high)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Text(
                    language.pick(
                      'Feels colder than the air temperature.',
                      'हवा के तापमान से ज़्यादा ठंड महसूस हो रही है।',
                      'Air temperature से ज़्यादा ठंड महसूस हो रही है।',
                    ),
                    style: text.bodyMedium?.copyWith(color: glacier),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                language.pick(
                  'Open-Meteo model estimate',
                  'Open-Meteo का मौसम अनुमान',
                  'Open-Meteo model का अनुमान',
                ),
                style: text.bodyMedium?.copyWith(color: mist),
              ),
              Text(
                language.pick(
                  'Valid $sampled IST\nChecked $checked IST',
                  'समय $sampled IST\nजाँचा $checked IST',
                  'समय $sampled IST\nChecked $checked IST',
                ),
                style: text.bodyMedium?.copyWith(color: mist),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _ist(DateTime value) {
    final iso = value
        .toUtc()
        .add(const Duration(hours: 5, minutes: 30))
        .toIso8601String();
    return '${iso.substring(0, 10)} · ${iso.substring(11, 16)}';
  }

  static IconData _weatherIcon(int code) => switch (code) {
    0 => Icons.wb_sunny_outlined,
    1 || 2 || 3 => Icons.cloud_outlined,
    71 || 73 || 75 || 77 || 85 || 86 => Icons.ac_unit,
    95 || 96 || 99 => Icons.thunderstorm_outlined,
    45 || 48 => Icons.blur_on,
    _ => Icons.water_drop_outlined,
  };
}
