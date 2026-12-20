import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'language.dart';

typedef ForecastAlertRequest =
    Future<String> Function(String action, Language language);

Future<String> requestForecastAlerts(String action, Language language) async {
  try {
    return await const MethodChannel(
          'saathi/forecast-alerts',
        ).invokeMethod<String>(action, {
          'language': switch (language) {
            Language.english => 'en',
            Language.hindi => 'hi',
            Language.hinglish => 'hinglish',
          },
        }) ??
        'unavailable';
  } on Exception {
    return 'unavailable';
  }
}

class WeatherAlertSettings extends StatefulWidget {
  const WeatherAlertSettings({
    super.key,
    required this.language,
    required this.isCurrent,
    this.request = requestForecastAlerts,
  });

  final Language language;
  final bool Function() isCurrent;
  final ForecastAlertRequest request;

  @override
  State<WeatherAlertSettings> createState() => _WeatherAlertSettingsState();
}

class _WeatherAlertSettingsState extends State<WeatherAlertSettings> {
  String _status = 'off';
  bool _busy = false;
  bool _ready = false;

  String _label(String en, String hi, String mixed) =>
      widget.language.pick(en, hi, mixed);

  @override
  void initState() {
    super.initState();
    _change('status');
  }

  Future<void> _change(String action) async {
    if (_busy || !widget.isCurrent()) return;
    setState(() => _busy = true);
    final status = await widget.request(action, widget.language);
    if (!mounted) return;
    setState(() {
      _status = widget.isCurrent() ? status : 'unavailable';
      _ready = true;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = switch (_status) {
      'scheduled' => _label(
        'Checks scheduled',
        'जाँच तय है',
        'Checks scheduled hain',
      ),
      'blocked' => _label(
        'Notifications are blocked',
        'नोटिफ़िकेशन बंद हैं',
        'Notifications blocked hain',
      ),
      'unsupported' || 'unavailable' => _label(
        'Alerts unavailable',
        'सूचनाएँ उपलब्ध नहीं',
        'Alerts unavailable hain',
      ),
      _ => _label('Off', 'बंद', 'Band'),
    };
    return AlertDialog(
      scrollable: true,
      title: Text(
        _label(
          'Local weather alerts',
          'स्थानीय मौसम सूचनाएँ',
          'Local weather alerts',
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _label(
              'Get Open-Meteo forecast alerts for cold, snow, heavy rain, storms, and strong winds for the last local area resolved on this phone. Android may delay checks.',
              'आपके शहर में ठंड, बर्फ़बारी, तेज़ बारिश, तूफ़ान और तेज़ हवा के Open-Meteo पूर्वानुमान पाएँ। Android जाँच में देरी कर सकता है।',
              'Aapke shehar mein thand, snow, heavy rain, storm aur strong winds ke Open-Meteo alerts paayein. Android checks delay kar sakta hai.',
            ),
          ),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          if (_ready) Text(state, key: const Key('weather-alert-state')),
          TextButton(
            onPressed: () {
              if (widget.isCurrent()) {
                launchUrl(
                  Uri.parse(
                    'https://mausam.imd.gov.in/imd_latest/contents/districtwise-warning-try.php',
                  ),
                  mode: LaunchMode.externalApplication,
                );
              }
            },
            child: Text(
              _label(
                'Open official IMD warnings',
                'IMD की आधिकारिक चेतावनियाँ',
                'Official IMD warnings kholein',
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_label('Close', 'बंद करें', 'Band karein')),
        ),
        if (_status == 'blocked' ||
            _status == 'scheduled' ||
            _status == 'unavailable')
          OutlinedButton(
            onPressed: _busy || !_ready ? null : () => _change('disable'),
            child: Text(
              _label('Turn off', 'सूचनाएँ बंद करें', 'Alerts band karein'),
            ),
          ),
        if (_status != 'scheduled' && _status != 'unsupported')
          FilledButton(
            onPressed: _busy || !_ready ? null : () => _change('enable'),
            child: Text(
              _label('Turn on', 'सूचनाएँ चालू करें', 'Alerts chalu karein'),
            ),
          ),
      ],
    );
  }
}
