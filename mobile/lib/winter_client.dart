import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const _source = 'imd-srinagar-2026-12-17-1000-ist';
const _mode = 'IMD_REPLAY';
const _limit = 8192;

enum WinterStatus { match, noMatchingWarning, unknown, unavailable }

enum WinterDistrict {
  srinagar('IN-JK-SRINAGAR'),
  jammu('IN-JK-JAMMU');

  const WinterDistrict(this.code);
  final String code;
}

enum WinterHazard { snow, fog, cold }

final class WinterQuery {
  WinterQuery(this.district, this.date, Set<WinterHazard> hazards)
    : hazards = Set.unmodifiable(hazards);

  final WinterDistrict district;
  final String date;
  final Set<WinterHazard> hazards;

  Map<String, Object> toJson() => {
    'district': district.code,
    'travel_date': date,
    'hazards': [for (final hazard in hazards) hazard.name],
    'source_id': _source,
    'mode': _mode,
  };
}

typedef WinterCheck = Future<WinterStatus> Function(WinterQuery);

/// Sends only district, date, hazards and the pinned archived source.
final class WinterClient {
  WinterClient(this._origin, {http.Client Function()? createClient})
    : _createClient = createClient ?? http.Client.new;

  factory WinterClient.forPreview() {
    const configured = String.fromEnvironment('SAATHI_WINTER_ORIGIN');
    return WinterClient(
      configured.isNotEmpty
          ? Uri.tryParse(configured)
          : kIsWeb
          ? Uri.base
          : null,
    );
  }

  final Uri? _origin;
  final http.Client Function() _createClient;

  Future<WinterStatus> evaluate(WinterQuery query) async {
    final origin = _origin;
    if (origin == null ||
        origin.scheme != 'http' ||
        origin.userInfo.isNotEmpty ||
        !{
          '127.0.0.1',
          'localhost',
          if (!kIsWeb) '10.0.2.2',
        }.contains(origin.host)) {
      return WinterStatus.unavailable;
    }

    final client = _createClient();
    try {
      return await _read(
        client,
        origin.resolve('/v1/winter/evaluate'),
        query,
      ).timeout(const Duration(seconds: 5));
    } on Exception {
      return WinterStatus.unavailable;
    } finally {
      client.close();
    }
  }

  Future<WinterStatus> _read(
    http.Client client,
    Uri uri,
    WinterQuery query,
  ) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['content-type'] = 'application/json'
      ..body = jsonEncode(query.toJson());
    final response = await client.send(request);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > _limit ||
        response.headers['content-type']?.split(';').first !=
            'application/json') {
      return WinterStatus.unavailable;
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _limit) return WinterStatus.unavailable;
      bytes.addAll(chunk);
    }

    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic> ||
        body['mode'] != _mode ||
        body['live'] != false) {
      return WinterStatus.unavailable;
    }
    final status = body['status'];
    if (status == 'unknown') return WinterStatus.unknown;
    if (status != 'match' && status != 'no_matching_warning') {
      return WinterStatus.unavailable;
    }

    final provenance = body['provenance'];
    if (provenance is! Map<String, dynamic> ||
        provenance['source_id'] != _source ||
        provenance['issued_at'] != '2026-12-17T10:00:00+05:30' ||
        provenance['checked_at'] != '2026-12-18T12:00:00+05:30' ||
        provenance['clock'] != 'fixed_demo') {
      return WinterStatus.unavailable;
    }
    final scope = provenance['scope'];
    final period = provenance['period'];
    if (scope is! Map<String, dynamic> ||
        scope['type'] != 'district' ||
        scope['key'] != query.district.code ||
        period is! Map<String, dynamic> ||
        period['start_date'] != '2026-12-17' ||
        period['end_date_inclusive'] != '2026-12-21' ||
        query.date.compareTo('2026-12-18') < 0 ||
        query.date.compareTo('2026-12-21') > 0 ||
        !query.hazards.contains(WinterHazard.snow)) {
      return WinterStatus.unavailable;
    }

    final hazards = body['hazards'];
    if (hazards is! List) return WinterStatus.unavailable;
    if (status == 'match' &&
        hazards.length == 1 &&
        hazards.single == 'isolated_heavy_rain_or_snow' &&
        body['alert_key'] == '$_source:${query.district.code}:${query.date}') {
      return WinterStatus.match;
    }
    if (status == 'no_matching_warning' &&
        hazards.isEmpty &&
        query.hazards.length == 1 &&
        body['alert_key'] == null) {
      return WinterStatus.noMatchingWarning;
    }
    return WinterStatus.unavailable;
  }
}
