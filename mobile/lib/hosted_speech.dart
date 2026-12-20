import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'everyday.dart';
import 'language.dart';
import 'speech_platform.dart';

const _maxWaveBytes = 964096;
const _maxCachedClips = 12;

/// Fetches approved reply audio from the local Saathi backend and plays it in memory.
final class HostedSpeech {
  HostedSpeech(Uri? origin, {http.Client Function()? createClient})
    : _endpoint = _loopback(origin)?.resolve('/v1/voice/reply'),
      _createClient = createClient ?? http.Client.new;

  factory HostedSpeech.forPreview() {
    const configured = String.fromEnvironment(
      'SAATHI_VOICE_ORIGIN',
      defaultValue: 'http://127.0.0.1:8766',
    );
    return HostedSpeech(kIsWeb ? Uri.base : Uri.tryParse(configured));
  }

  final Uri? _endpoint;
  final http.Client Function() _createClient;
  final _platform = const SaathiSpeech();
  Completer<void>? _abort;
  final _cache =
      <({ReplyLine line, Language language, String? snapshot}), Uint8List>{};

  static Uri? _loopback(Uri? origin) {
    if (origin == null ||
        origin.userInfo.isNotEmpty ||
        origin.scheme != 'http') {
      return null;
    }
    return {
          '127.0.0.1',
          'localhost',
          if (!kIsWeb) '10.0.2.2',
        }.contains(origin.host)
        ? origin
        : null;
  }

  void preparePlayback() => _platform.prepareReplyPlayback();

  /// Synchronously invalidates the pending fetch before requesting player stop.
  Future<void> stop({bool clear = false}) {
    final current = _abort;
    _abort = null;
    if (clear) _cache.clear();
    current?.complete();
    return _platform.stop();
  }

  /// [onPlaybackStart] runs once the player starts, including on cached replay.
  Future<void> speak(
    ReplyLine line,
    Language language, {
    void Function()? onPlaybackStart,
    String? snapshot,
  }) async {
    final endpoint = _endpoint;
    if (endpoint == null) throw StateError('Reply audio unavailable');
    if (_abort != null) throw StateError('Reply playback is already active');
    final current = Completer<void>();
    _abort = current;
    final key = (line: line, language: language, snapshot: snapshot);
    try {
      final saved = _cache.remove(key);
      final audio =
          saved ?? await _fetch(endpoint, line, language, snapshot, current);
      if (!identical(_abort, current)) return;
      _cache[key] = audio;
      while (_cache.length > _maxCachedClips) {
        _cache.remove(_cache.keys.first);
      }
      await _platform.playReplyAudio(
        audio,
        onPlaybackStart: onPlaybackStart == null
            ? null
            : () {
                if (identical(_abort, current)) onPlaybackStart();
              },
      );
    } finally {
      if (identical(_abort, current)) _abort = null;
    }
  }

  Future<Uint8List> _fetch(
    Uri endpoint,
    ReplyLine line,
    Language language,
    String? snapshot,
    Completer<void> current,
  ) async {
    final client = _createClient();
    try {
      final request =
          http.AbortableRequest('POST', endpoint, abortTrigger: current.future)
            ..followRedirects = false
            ..headers['content-type'] = 'application/json'
            ..headers['x-saathi-voice'] = 'reply-v1'
            ..body = jsonEncode({
              'reply': line.name,
              'language': language.name,
              'snapshot': ?snapshot,
            });
      return await _read(client, request).timeout(const Duration(seconds: 8));
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _read(http.Client client, http.BaseRequest request) async {
    final result = await client.send(request);
    if (result.statusCode != 200 ||
        result.headers['content-type'] != 'audio/wav' ||
        (result.contentLength ?? 0) > _maxWaveBytes) {
      throw StateError('Reply audio unavailable');
    }
    final audio = BytesBuilder(copy: false);
    await for (final chunk in result.stream) {
      if (audio.length + chunk.length > _maxWaveBytes) {
        throw StateError('Reply audio exceeds size limit');
      }
      audio.add(chunk);
    }
    final bytes = audio.takeBytes();
    if (bytes.length <= 44 ||
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) != 'WAVE') {
      throw StateError('Invalid reply audio');
    }
    return bytes;
  }
}
