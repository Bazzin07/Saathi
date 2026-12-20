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
  r'(?:mausam|weather|temperature)(?: (?:batao|bataiye|dikhao|kaisa hai|kya hai))?$',
);

final class CurrentConditions {
  CurrentConditions.fromJson(
    Map<String, dynamic> json, {
    this.city = 'Srinagar',
  }) : id = json['id'] as String,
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

  final String id, english, hindi, city;
  String get hindiCity => city == 'Srinagar' ? 'श्रीनगर' : city;
  bool freshAt(DateTime now) =>
      !checkedAt.isBefore(now.subtract(const Duration(minutes: 45))) &&
      !checkedAt.isAfter(now.add(const Duration(minutes: 5))) &&
      !validAt.isBefore(now.subtract(const Duration(minutes: 45))) &&
      !validAt.isAfter(now.add(const Duration(minutes: 5)));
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

  static const _fogCodes = {45, 48};
  static const _freezingCodes = {56, 57, 66, 67};
  static const _heavyRainCodes = {65, 82};
  static const _snowCodes = {71, 73, 75, 77, 85, 86};
  static const _stormCodes = {95, 96, 99};

  bool get hasAdvisory =>
      temperature <= 5 ||
      feelsLike <= 5 ||
      feelsLike <= temperature - 2 ||
      wind >= 25 ||
      _fogCodes.contains(code) ||
      _freezingCodes.contains(code) ||
      _heavyRainCodes.contains(code) ||
      _snowCodes.contains(code) ||
      _stormCodes.contains(code);

  /// Model-estimate advisory only; never a cancellation or medical directive.
  String? advisory(Language language) {
    final notes = <String>[];
    if (temperature <= 0 || feelsLike <= 0) {
      notes.add(
        language.pick(
          'Freezing cold estimated — wear warm layers.',
          'जमाने वाली ठंड का अनुमान है — गर्म कपड़े पहनें।',
          'Freezing cold का अनुमान है — warm कपड़े पहनें।',
        ),
      );
    } else if (temperature <= 5 || feelsLike <= 5) {
      notes.add(
        language.pick(
          'Very cold estimated — keep warm layers handy.',
          'काफ़ी ठंड का अनुमान है — गर्म कपड़े साथ रखें।',
          'काफ़ी ठंड का अनुमान है — warm कपड़े साथ रखें।',
        ),
      );
    } else if (feelsLike <= temperature - 2) {
      notes.add(
        language.pick(
          'Feels colder than the air temperature.',
          'हवा के तापमान से ज़्यादा ठंड महसूस हो रही है।',
          'Air temperature से ज़्यादा ठंड महसूस हो रही है।',
        ),
      );
    }
    if (_stormCodes.contains(code)) {
      notes.add(
        language.pick(
          'Thunderstorm estimated — check official IMD warnings.',
          'गरज के साथ तूफ़ान का अनुमान है — मौसम विभाग की चेतावनी देखें।',
          'Thunderstorm का अनुमान है — official IMD warnings देखें।',
        ),
      );
    } else if (_freezingCodes.contains(code)) {
      notes.add(
        language.pick(
          'Freezing rain estimated — watch for slippery paths.',
          'जमने वाली बारिश का अनुमान है — फिसलन से बचें।',
          'Freezing rain का अनुमान है — slippery paths से बचें।',
        ),
      );
    } else if (_snowCodes.contains(code)) {
      notes.add(
        language.pick(
          'Snow estimated — check official IMD warnings before heading out.',
          'बर्फ़बारी का अनुमान है — निकलने से पहले मौसम विभाग की चेतावनी देखें।',
          'Snow का अनुमान है — निकलने से पहले IMD warnings देखें।',
        ),
      );
    } else if (_heavyRainCodes.contains(code)) {
      notes.add(
        language.pick(
          'Heavy rain estimated — check official IMD warnings.',
          'तेज़ बारिश का अनुमान है — मौसम विभाग की चेतावनी देखें।',
          'Heavy rain का अनुमान है — IMD warnings देखें।',
        ),
      );
    } else if (_fogCodes.contains(code)) {
      notes.add(
        language.pick(
          'Fog estimated — visibility may be low.',
          'कोहरे का अनुमान है — दिखने में दिक़्क़त हो सकती है।',
          'Fog का अनुमान है — visibility कम हो सकती है।',
        ),
      );
    }
    if (wind >= 25) {
      notes.add(
        language.pick(
          'Strong wind estimated.',
          'तेज़ हवा का अनुमान है।',
          'Strong wind का अनुमान है।',
        ),
      );
    }
    return notes.isEmpty ? null : notes.join(' ');
  }

  String condition(Language language) => language.pick(english, hindi, hindi);

  String summary(Language language) {
    final base = language.pick(
      'Open-Meteo estimates ${degrees(temperature)} in $city. ${condition(language)}. It feels like ${degrees(feelsLike)}.',
      'Open-Meteo के अनुमान में $hindiCity में तापमान ${degrees(temperature)} है। ${condition(language)}। महसूस होने वाला तापमान ${degrees(feelsLike)} है।',
      'Open-Meteo का $city estimate ${degrees(temperature)} है। ${condition(language)}। Feels like ${degrees(feelsLike)}।',
    );
    final note = advisory(language);
    return note == null ? base : '$base $note';
  }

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
      !{
        'localhost',
        '127.0.0.1',
        if (!kIsWeb) '10.0.2.2',
      }.contains(origin.host)) {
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
  final sample = CurrentConditions.fromJson(
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
  return sample.freshAt(DateTime.now()) ? sample : null;
}

/// The first typed attachment for a turn. Values and provenance travel together.
class WeatherCard extends StatelessWidget {
  const WeatherCard(this.data, this.language, {super.key});
  final CurrentConditions data;
  final Language language;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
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
                  '${data.city} weather',
                  '${data.hindiCity} का मौसम',
                  '${data.city} का मौसम',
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
                      fontWeight: data.hasAdvisory ? FontWeight.bold : null,
                    ),
                  ),
                  Text(
                    '${language.pick('Wind', 'हवा', 'Wind')} ${CurrentConditions._print(data.wind)} ${language == Language.hindi ? 'किमी/घंटा' : 'km/h'}',
                    style: text.bodyLarge?.copyWith(color: snow),
                  ),
                ],
              ),
              if (data.advisory(language) case final note?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: DecoratedBox(
                    key: const Key('weatherAdvisory'),
                    decoration: BoxDecoration(
                      color: const Color(0x3370c7ff),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0x8899e4ff)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        note,
                        style: text.bodyMedium?.copyWith(
                          color: snow,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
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
