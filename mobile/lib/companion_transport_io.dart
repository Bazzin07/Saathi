import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

/// The only trust anchor is the certificate installed by local USB pairing.
class CompanionTransport {
  HttpClient? _client;
  int _generation = 0;
  void cancel() {
    _generation++;
    _client?.close(force: true);
    _client = null;
  }

  Future<Map<String, dynamic>> post(
    String route,
    Map<String, dynamic> data,
  ) async {
    cancel();
    final epoch = _generation;
    final raw = await const MethodChannel(
      'saathi/context',
    ).invokeMethod<String>('pair');
    if (raw == null || epoch != _generation) throw StateError('Not paired');
    final pair = jsonDecode(raw) as Map<String, dynamic>;
    final trust = SecurityContext(withTrustedRoots: false);
    // Explicit leaf pinning for a self-signed pairing certificate. No public
    // CA, wildcard host, alternate port or expired pairing is accepted.
    final pin = (pair['cert'] as String)
        .split('\n')
        .where((line) => !line.startsWith('-----'))
        .join()
        .trim();
    final client = _client = HttpClient(context: trust)
      ..connectionTimeout = const Duration(seconds: 4)
      ..badCertificateCallback = (cert, host, port) {
        final now = DateTime.now();
        return host == pair['host'] &&
            port == pair['port'] &&
            !now.isBefore(cert.startValidity) &&
            now.isBefore(cert.endValidity) &&
            base64Encode(cert.der) == pin;
      };
    Future<Map<String, dynamic>> send() async {
      final request = await client.postUrl(
        Uri(
          scheme: 'https',
          host: pair['host'] as String,
          port: pair['port'] as int,
          path: route,
        ),
      );
      final bytes = utf8.encode(jsonEncode(data));
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${pair["token"]}',
      );
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Service unavailable');
      }
      final result = <int>[];
      await for (final chunk in response) {
        if (result.length + chunk.length >
            (route == '/speech' ? 1300000 : 32768)) {
          throw const FormatException();
        }
        result.addAll(chunk);
      }
      if (epoch != _generation) throw StateError('Stopped');
      return jsonDecode(utf8.decode(result)) as Map<String, dynamic>;
    }

    try {
      return await send().timeout(Duration(seconds: route == '/turn' ? 28 : 9));
    } finally {
      client.close(force: true);
      if (epoch == _generation) _client = null;
    }
  }
}
