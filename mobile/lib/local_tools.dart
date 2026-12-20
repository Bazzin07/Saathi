import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'current_weather.dart';
import 'hospital_directory.dart';

const _local = MethodChannel('saathi/locality');
typedef Place = ({String city, double lat, double lon});

/// Only public city centroids are used for map and weather queries.
Future<Place?> resolvePlace(String name) async {
  if (!validCity(name)) return null;
  try {
    final row = await _local
        .invokeMapMethod<String, dynamic>('resolve', name)
        .timeout(const Duration(seconds: 6));
    if (row == null) return lookupCity(name);
    final lat = row['lat'] as double, lon = row['lon'] as double;
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
      return null;
    }
    return (city: row['city'] as String, lat: lat, lon: lon);
  } catch (_) {
    return lookupCity(name);
  }
}

/// A failed Android geocoder can still resolve a public city. Do not send free text.
Future<Place?> lookupCity(String name) async {
  if (!validCity(name)) return null;
  try {
    final response = await _read(
      Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
        'name': name,
        'countryCode': 'IN',
        'count': '5',
        'language': 'en',
      }),
    );
    final places = (response['results'] as List).where(
      (row) =>
          row['country_code'] == 'IN' &&
          (row['name'].toString().toLowerCase() == name.toLowerCase() ||
              (row['postcodes'] is List && row['postcodes'].contains(name))),
    );
    if (places.isEmpty) return null;
    final capitals = places.where(
      (row) => row['feature_code'] == 'PPLA' || row['feature_code'] == 'PPLC',
    );
    if (capitals.length != 1 &&
        places.map((row) => row['admin1']).toSet().length != 1) {
      return null;
    }
    final row = capitals.length == 1 ? capitals.single : places.first;
    final lat = (row['latitude'] as num).toDouble(),
        lon = (row['longitude'] as num).toDouble();
    if (lat.abs() > 90 || lon.abs() > 180) return null;
    return (
      city: row['name'] as String,
      lat: (lat * 100).round() / 100,
      lon: (lon * 100).round() / 100,
    );
  } catch (_) {
    return null;
  }
}

bool validCity(String s) =>
    s.length <= 60 &&
    RegExp(
      r'^(?:[1-9]\d{5}|[\p{L}\p{M}]+(?:[ -][\p{L}\p{M}]+){0,4})$',
      unicode: true,
    ).hasMatch(s) &&
    !RegExp(
      r'\b(?:my|me|nearby|near|here|hospital|hospitals|doctor|street|house|road|patient|block|flat|lane|sector|fever|pain|otp|password|location|city|unknown|none|null|local|india|current|around)\b|आसपास|नज़दीक|मेरा|मेरे|अस्पताल|गली|मकान|बुखार',
      caseSensitive: false,
    ).hasMatch(s);

Future<Map<String, dynamic>> _read(Uri uri, {int max = 32768}) async {
  final client = http.Client();
  Future<Map<String, dynamic>> read() async {
    final request = http.Request('GET', uri)..followRedirects = false;
    request.headers['User-Agent'] =
        'Saathi-Android/1.0 (public locality lookup)';
    final response = await client.send(request);
    if (response.statusCode != 200) throw const FormatException();
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > max) throw const FormatException();
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  try {
    return await read().timeout(const Duration(seconds: 7));
  } finally {
    client.close();
  }
}

Future<CurrentConditions> localWeather(Place p) async {
  final data = await _read(
    Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': p.lat.toString(),
      'longitude': p.lon.toString(),
      'timezone': 'Asia/Kolkata',
      'current':
          'temperature_2m,apparent_temperature,weather_code,wind_speed_10m',
    }),
  );
  return parseWeather(data, p.city, DateTime.now().toUtc());
}

CurrentConditions parseWeather(
  Map<String, dynamic> data,
  String city,
  DateTime now,
) {
  final u = data['current_units'] as Map, r = data['current'] as Map;
  if (data['utc_offset_seconds'] != 19800 ||
      r['interval'] != 900 ||
      u['temperature_2m'] != '°C' ||
      u['apparent_temperature'] != '°C' ||
      u['weather_code'] != 'wmo code' ||
      u['wind_speed_10m'] != 'km/h') {
    throw const FormatException();
  }
  final labels = switch (r['weather_code']) {
    0 => ('Clear', 'आसमान साफ़'),
    1 || 2 => ('Partly cloudy', 'हल्के बादल'),
    3 => ('Overcast', 'बादल छाए हैं'),
    45 || 48 => ('Fog', 'कोहरा'),
    51 || 53 || 55 => ('Drizzle', 'बूंदाबांदी'),
    56 || 57 || 66 || 67 => ('Freezing precipitation', 'जमने वाली बारिश'),
    61 || 63 || 65 || 80 || 81 || 82 => ('Rain', 'बारिश'),
    71 || 73 || 75 || 77 || 85 || 86 => ('Snow', 'बर्फ़बारी'),
    95 || 96 || 99 => ('Thunderstorm', 'गरज के साथ तूफ़ान'),
    _ => throw const FormatException(),
  };
  final ist = now
      .toUtc()
      .add(const Duration(minutes: 330))
      .toIso8601String()
      .substring(0, 19);
  final sample = CurrentConditions.fromJson({
    'id': now.millisecondsSinceEpoch.toString(),
    'valid_at': '${r["time"]}+05:30',
    'checked_at': '$ist+05:30',
    'temperature_c': r['temperature_2m'],
    'feels_like_c': r['apparent_temperature'],
    'wind_kmh': r['wind_speed_10m'],
    'code': r['weather_code'],
    'english': labels.$1,
    'hindi': labels.$2,
  }, city: city);
  if (!sample.freshAt(now)) throw const FormatException();
  return sample;
}

Future<List<DirectorySource>> mappedHospitals(Place p) async {
  final query =
      '[out:json][timeout:5];nwr["amenity"="hospital"]["name"](around:10000,${p.lat},${p.lon});out center 200;';
  final data = await _read(
    Uri.https('overpass.private.coffee', '/api/interpreter', {'data': query}),
    max: 512000,
  );
  return rankHospitals(data, p);
}

List<DirectorySource> rankHospitals(Map<String, dynamic> data, Place p) {
  final hits = <({double km, String name, Uri url})>[];
  for (final item in data['elements'] as List) {
    if (item is! Map ||
        item['tags'] is! Map ||
        item['tags']['amenity'] != 'hospital' ||
        !['node', 'way', 'relation'].contains(item['type']) ||
        item['id'] is! int) {
      continue;
    }
    final name = item['tags']['name'];
    if (name is! String ||
        name.trim().isEmpty ||
        name.length > 110 ||
        RegExp(r'[<>\n\r]|https?://').hasMatch(name)) {
      continue;
    }
    final c = item['center'] ?? item;
    if (c is! Map || c['lat'] is! num || c['lon'] is! num) continue;
    final x = (c['lon'] - p.lon) * cos(p.lat * pi / 180), y = c['lat'] - p.lat;
    final km = 111.2 * sqrt(x * x + y * y);
    if (!km.isFinite || km > 10) continue;
    hits.add((
      km: km,
      name: name,
      url: Uri.https('www.openstreetmap.org', '/${item["type"]}/${item["id"]}'),
    ));
  }
  hits.sort((a, b) => a.km.compareTo(b.km));
  final names = <String>{};
  return hits
      .where((h) => names.add(h.name.toLowerCase()))
      .take(5)
      .map(
        (h) => (title: '${h.name} · ${h.km.toStringAsFixed(1)} km', url: h.url),
      )
      .toList();
}
