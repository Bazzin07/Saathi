import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'language.dart';

bool requestsFamilyAlert(String input) {
  final text = input.trim();
  return RegExp(
    r'^(?:please\s+)?(?:(?:draft|write|send)\s+(?:(?:a|an|the)\s+)?(?:(?:family|sms|text)\s+)?(?:alert|message|text|sms)\b|(?:open|prepare)\s+(?:a\s+)?family alert\b|(?:alert|notify|tell|text|message)\s+(?:my\s+)?(?:family|parents?|mom|mum|dad|mother|father|sister|brother|son|daughter|wife|husband)\b|family alert[.!?]?$|(?:मेरे|मेरी|मेरा)?\s*(?:परिवार|माँ|मां|पापा|पिता|बहन|भाई|माता-पिता)(?: को)?.*(?:संदेश|मैसेज|सूचना|बताओ|बताएँ)|(?:mere |meri |mera )?(?:family|mummy|papa|bhai|behen) ko .*(?:message|sms|batao|alert))',
    caseSensitive: false,
  ).hasMatch(text);
}

typedef FamilyMessage = ({String recipient, String message});
typedef OpenFamilyMessage = Future<bool> Function(FamilyMessage draft);

Future<bool> openFamilySms(FamilyMessage draft) async =>
    await const MethodChannel('saathi/context').invokeMethod<bool>(
      'openFamilySms',
      {'recipient': draft.recipient, 'message': draft.message},
    ) ??
    false;

class FamilyAlertEditor extends StatefulWidget {
  const FamilyAlertEditor({
    super.key,
    required this.isCurrent,
    required this.onCancel,
    required this.language,
    this.open = openFamilySms,
  });

  final bool Function() isCurrent;
  final VoidCallback onCancel;
  final Language language;
  final OpenFamilyMessage open;

  @override
  State<FamilyAlertEditor> createState() => _FamilyAlertEditorState();
}

class _FamilyAlertEditorState extends State<FamilyAlertEditor>
    with WidgetsBindingObserver {
  final _recipient = TextEditingController(),
      _message = TextEditingController();
  FamilyMessage? _review;
  bool _opening = false, _failed = false;

  String _text(String english, String hindi) =>
      widget.language == Language.hindi ? hindi : english;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _review = null;
      _recipient.clear();
      _message.clear();
      widget.onCancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recipient.dispose();
    _message.dispose();
    super.dispose();
  }

  void _presentReview() {
    if (!widget.isCurrent() || _opening) return;
    final number = _recipient.text.trim().replaceAll(RegExp(r'[ ()-]'), '');
    final body = _message.text.trim();
    final valid =
        RegExp(r'^\+?[0-9]{7,15}$').hasMatch(number) &&
        body.isNotEmpty &&
        body.length <= 480 &&
        !RegExp(
          r'[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]',
        ).hasMatch(body);
    if (valid) FocusScope.of(context).unfocus();
    setState(() {
      _failed = !valid;
      _review = valid ? (recipient: number, message: body) : null;
    });
  }

  Future<void> _openComposer(FamilyMessage draft) async {
    if (_opening || _review != draft || !widget.isCurrent()) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    var opened = false;
    try {
      opened = await widget.open(draft);
    } catch (_) {
      // Keep the reviewed draft if no messaging app could handle the request.
    }
    if (!mounted || !widget.isCurrent()) return;
    if (opened) {
      widget.onCancel();
    } else {
      setState(() {
        _opening = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (review == null) ...[
          TextField(
            key: const Key('familyRecipient'),
            controller: _recipient,
            keyboardType: TextInputType.phone,
            maxLength: 24,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: _text(
                'Recipient phone number',
                'पाने वाले का फ़ोन नंबर',
              ),
            ),
          ),
          TextField(
            key: const Key('familyMessage'),
            controller: _message,
            keyboardType: TextInputType.multiline,
            minLines: 2,
            maxLines: 5,
            maxLength: 480,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: _text('Message', 'संदेश')),
          ),
          if (_failed)
            Text(
              _text(
                'Enter one valid phone number and a message.',
                'एक सही फ़ोन नंबर और संदेश लिखें।',
              ),
            ),
          FilledButton(
            key: const Key('reviewFamilyAlert'),
            onPressed: _presentReview,
            child: Text(
              _text('Review family alert', 'परिवार के संदेश की समीक्षा करें'),
            ),
          ),
        ] else ...[
          Text(_text('Recipient', 'पाने वाला')),
          SelectableText(
            review.recipient,
            key: const Key('reviewedFamilyRecipient'),
          ),
          Text(_text('Message', 'संदेश')),
          SelectableText(
            review.message,
            key: const Key('reviewedFamilyMessage'),
          ),
          Text(
            _text(
              'Opens your SMS app. Tap Send there when you’re ready.',
              'SMS ऐप खुलेगा। तैयार होने पर वहीं भेजें।',
            ),
          ),
          if (_failed)
            Text(_text('Couldn’t open the SMS app.', 'SMS ऐप नहीं खुला।')),
          FilledButton(
            key: const Key('openFamilyComposer'),
            onPressed: _opening ? null : () => _openComposer(review),
            child: Text(_text('Open SMS composer', 'SMS ऐप खोलें')),
          ),
          TextButton(
            key: const Key('editFamilyAlert'),
            onPressed: _opening
                ? null
                : () => setState(() {
                    _review = null;
                    _failed = false;
                  }),
            child: Text(_text('Edit', 'बदलें')),
          ),
        ],
        TextButton(
          onPressed: _opening ? null : widget.onCancel,
          child: Text(_text('Discard draft', 'ड्राफ़्ट हटाएँ')),
        ),
      ],
    );
  }
}
