import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'language.dart';

typedef HospitalSearch = Future<DirectoryResult> Function(String locality);
typedef LocalityLookup = Future<String?> Function();
typedef DirectorySource = ({String title, Uri url});

class DirectoryResult {
  const DirectoryResult(this.state, {this.sources = const [], this.checkedAt});
  final String state;
  final List<DirectorySource> sources;
  final DateTime? checkedAt;
}

Future<String?> deviceLocality() async {
  try {
    return await const MethodChannel(
      'saathi/locality',
    ).invokeMethod<String>('approximate').timeout(const Duration(seconds: 30));
  } on Exception {
    return null;
  }
}

Future<DirectoryResult> loadHospitalSources(String locality) async {
  const unavailable = DirectoryResult('directoryUnavailable');
  const configured = String.fromEnvironment(
    'SAATHI_DIRECTORY_ORIGIN',
    defaultValue: 'http://127.0.0.1:8792',
  );
  final origin = Uri.tryParse(configured);
  if (kIsWeb ||
      origin == null ||
      origin.scheme != 'http' ||
      !{'localhost', '127.0.0.1', '10.0.2.2'}.contains(origin.host) ||
      origin.userInfo.isNotEmpty ||
      origin.hasQuery ||
      origin.hasFragment) {
    return unavailable;
  }
  final client = http.Client();
  try {
    final request = http.Request('POST', origin.resolve('/directory'))
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'X-Saathi-Directory': 'locality-v1',
      })
      ..body = jsonEncode({'locality': locality});
    final response = await (() async {
      final stream = await client.send(request);
      return http.Response.fromStream(stream);
    })().timeout(const Duration(seconds: 7));
    if (response.statusCode != 200 || response.bodyBytes.length > 16000) {
      return unavailable;
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) return unavailable;
    final state = decoded['state'];
    if (state == 'directoryLocality' ||
        state == 'directoryEmpty' ||
        state == 'directoryDisabled') {
      return DirectoryResult(state as String);
    }
    if (state != 'directoryResults' ||
        decoded['sources'] is! List ||
        decoded['checkedAt'] is! String) {
      return unavailable;
    }
    final checked = DateTime.tryParse(decoded['checkedAt'] as String);
    if (checked == null) return unavailable;
    final sources = <DirectorySource>[];
    for (final row in (decoded['sources'] as List).take(5)) {
      if (row is! Map || row['url'] is! String || row['title'] is! String) {
        continue;
      }
      final uri = Uri.tryParse(row['url'] as String);
      final title = row['title'] as String;
      if (uri == null ||
          uri.scheme != 'https' ||
          !uri.host.contains('.') ||
          uri.userInfo.isNotEmpty ||
          title.isEmpty ||
          title.length > 160) {
        continue;
      }
      sources.add((title: title, url: uri));
    }
    return DirectoryResult(
      sources.isEmpty ? 'directoryEmpty' : 'directoryResults',
      sources: sources,
      checkedAt: checked,
    );
  } on Exception {
    return unavailable;
  } finally {
    client.close();
  }
}

class HospitalDirectoryDialog extends StatefulWidget {
  const HospitalDirectoryDialog({
    super.key,
    required this.language,
    required this.isCurrent,
    this.lookup,
    this.search = loadHospitalSources,
  });

  final Language language;
  final bool Function() isCurrent;
  final LocalityLookup? lookup;
  final HospitalSearch search;

  @override
  State<HospitalDirectoryDialog> createState() =>
      _HospitalDirectoryDialogState();
}

class _HospitalDirectoryDialogState extends State<HospitalDirectoryDialog>
    with WidgetsBindingObserver {
  final _location = TextEditingController();
  bool _busy = false;
  bool _locationUnavailable = false;
  DirectoryResult? _result;
  String _label(String en, String hi, String mixed) =>
      widget.language.pick(en, hi, mixed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached) {
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _location.dispose();
    super.dispose();
  }

  Future<void> _useLocation() async {
    if (!widget.isCurrent() || _busy) return;
    setState(() {
      _busy = true;
      _result = null;
      _locationUnavailable = false;
    });
    final value = await widget.lookup?.call();
    if (!mounted || !widget.isCurrent()) return;
    setState(() {
      _busy = false;
      _locationUnavailable = value == null || value.trim().isEmpty;
      if (!_locationUnavailable) _location.text = value!.trim();
    });
  }

  Future<void> _search() async {
    final locality = _location.text.trim();
    if (!widget.isCurrent() || _busy || locality.isEmpty) return;
    setState(() {
      _busy = true;
      _result = null;
      _locationUnavailable = false;
    });
    final result = await widget.search(locality);
    if (!mounted || !widget.isCurrent()) return;
    setState(() {
      _result = result;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final locality = _location.text.trim();
    final status = _locationUnavailable
        ? _label(
            'Location is unavailable. Enter a city or PIN.',
            'स्थान उपलब्ध नहीं है। शहर या पिन लिखें।',
            'Location unavailable hai. City ya PIN likhein.',
          )
        : switch (_result?.state) {
            'directoryLocality' => _label(
              'Enter only a city or six-digit PIN.',
              'केवल शहर या छह अंकों का पिन लिखें।',
              'Sirf city ya six-digit PIN likhein.',
            ),
            'directoryEmpty' => _label(
              'No source links found. Try a nearby city.',
              'कोई स्रोत नहीं मिला। पास का शहर लिखें।',
              'Source nahi mila. Paas ki city try karein.',
            ),
            'directoryDisabled' => _label(
              'Web search is disabled on the local server.',
              'लोकल सर्वर पर वेब खोज बंद है।',
              'Local server par web search band hai.',
            ),
            'directoryUnavailable' => _label(
              'Hospital search is unavailable.',
              'अस्पताल खोज उपलब्ध नहीं है।',
              'Hospital search unavailable hai.',
            ),
            _ => null,
          };
    return AlertDialog(
      title: Text(
        _label('Find hospitals', 'अस्पताल खोजें', 'Hospital khojein'),
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.lookup != null)
            OutlinedButton(
              onPressed: _busy ? null : _useLocation,
              child: Text(
                _label(
                  'Use my location',
                  'मेरा स्थान इस्तेमाल करें',
                  'Meri location use karein',
                ),
              ),
            ),
          TextField(
            key: const ValueKey('directory-locality'),
            controller: _location,
            enabled: !_busy,
            maxLength: 64,
            onChanged: (_) => setState(() {
              _result = null;
              _locationUnavailable = false;
            }),
            decoration: InputDecoration(
              labelText: _label('City or PIN', 'शहर या पिन', 'City ya PIN'),
            ),
          ),
          Text(
            _label(
              'Only this city or PIN is shared with SearXNG.',
              'SearXNG को केवल यह शहर या पिन भेजा जाएगा।',
              'SearXNG ko sirf yeh city ya PIN bheja jayega.',
            ),
          ),
          if (locality.isNotEmpty) Text('hospitals in $locality India'),
          if (_busy) const LinearProgressIndicator(),
          if (status != null) Text(status),
          if (_result case DirectoryResult(
            state: 'directoryResults',
            :final sources,
            :final checkedAt,
          )) ...[
            const SizedBox(height: 12),
            Text(
              _label(
                'Search matches. Check the source for the campus and services.',
                'खोज के नतीजे। परिसर और सेवाओं के लिए स्रोत देखें।',
                'Search matches. Campus aur services ke liye source dekhein.',
              ),
            ),
            if (checkedAt != null)
              Text(
                'UTC • ${checkedAt.toUtc().toIso8601String().split('T').first}',
              ),
            for (final source in sources)
              TextButton(
                onPressed: () {
                  if (widget.isCurrent()) {
                    launchUrl(source.url, mode: LaunchMode.externalApplication);
                  }
                },
                child: Text('${source.title} · ${source.url.host}'),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_label('Close', 'बंद करें', 'Band karein')),
        ),
        FilledButton(
          onPressed: _busy || locality.isEmpty ? null : _search,
          child: Text(_label('Search', 'खोजें', 'Search karein')),
        ),
      ],
    );
  }
}
