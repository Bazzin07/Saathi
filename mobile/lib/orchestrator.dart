import 'dart:convert';

// Fixture-only Dart foundation. No live credentials, requests or patients.
enum Role {
  companion,
  voice,
  context,
  directory,
  booking,
  winter,
  reminder,
  planner,
  family,
}

const grants = <Role, Set<String>>{
  Role.companion: {'conversation.propose'},
  Role.voice: {'speech.transcribe', 'speech.speak'},
  Role.context: {'memory.read', 'memory.append', 'profile.resolve'},
  Role.directory: {'directory.search', 'slots.list'},
  Role.booking: {
    'provider.session',
    'provider.handoff',
    'booking.quote',
    'booking.commit',
    'booking.status',
  },
  Role.winter: {
    'weather.evaluate',
    'weather.current',
    'winter.local_notices',
    'weather.alerts.settings',
  },
  Role.reminder: {'reminder.reconcile', 'reminder.status'},
  Role.planner: {'plan.read', 'plan.essentials', 'plan.propose', 'plan.commit'},
  Role.family: {'family.draft'},
};

void guard(Role role, String tool) {
  if (grants[role]?.contains(tool) != true) throw StateError('tool denied');
}

enum Outcome { confirmed, declined, pending }

enum Action { book, replace }

typedef Slot = ({String doctor, String site, String startIst, int feePaise});
typedef Quote = ({
  String id,
  String owner,
  String provider,
  String locality,
  Slot slot,
  Action action,
  int priorRevision,
  DateTime expires,
  int session,
});
typedef Receipt = ({Quote quote, int revision, String reference});

enum Response { accepted, declined, lostReply }

/// Single demo owner, one active visit, fictional provider.
/// Invoke confirmFromUi only from a trusted, separate confirmation control.
/// The model, a weather event, or a saved transcript cannot mint an approval.
final class DemoOrchestrator {
  DemoOrchestrator({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const first = (
    doctor: 'Demo A',
    site: 'Demo Srinagar',
    startIst: '2026-12-21T10:00:00+05:30',
    feePaise: 0,
  );
  static const later = (
    doctor: 'Demo A',
    site: 'Demo Srinagar',
    startIst: '2026-12-22T11:30:00+05:30',
    feePaise: 0,
  );
  static const owner = 'demo-owner';
  static const _provider = 'demo-provider';
  static const localities = {'Lal Chowk', 'Rajbagh'};
  final DateTime Function() _clock;
  DateTime get now => _clock();
  bool _loggedIn = false;
  int _session = 0, _sequence = 0;
  int feePaise = 0;
  bool slotAvailable = true;
  int providerWrites = 0;
  final _operations = <String, ({Quote quote, Outcome result})>{};
  Quote? _review, _approval;
  Receipt? _active, _awaiting;
  int? _reminder;
  Receipt? get active => _active;
  int? get reminderRevision => _reminder;
  String? get pendingOperation => _awaiting?.quote.id;

  void fixtureSession(bool loggedIn) {
    _loggedIn = loggedIn;
    _session++;
    _approval = _review = null;
  }

  Quote quote(Role role, Slot slot, {required String locality}) {
    guard(role, 'booking.quote');
    if (!_loggedIn ||
        _awaiting != null ||
        !slotAvailable ||
        (slot != first && slot != later) ||
        !localities.contains(locality) ||
        (_active != null && _active?.quote.locality != locality) ||
        slot.feePaise != feePaise ||
        _active?.quote.slot == slot) {
      throw StateError('no eligible slot or session');
    }
    _approval = null;
    return _review = (
      id: 'demo-${++_sequence}',
      owner: owner,
      provider: _provider,
      locality: locality,
      slot: slot,
      action: _active == null ? Action.book : Action.replace,
      priorRevision: _active?.revision ?? 0,
      expires: now.add(const Duration(minutes: 5)),
      session: _session,
    );
  }

  void confirmFromUi(Quote displayed, {required bool accepted}) {
    _approval = null;
    if (!_loggedIn ||
        displayed != _review ||
        !now.isBefore(displayed.expires)) {
      throw StateError('review again');
    }
    if (accepted) _approval = displayed;
    _review = null;
  }

  void dismissReview() {
    _review = _approval = null;
  }

  Outcome commit(Role role, Quote q, {Response response = Response.accepted}) {
    guard(role, 'booking.commit');
    if (!_loggedIn || q.session != _session)
      throw StateError('sign in and review');
    final prior = _operations[q.id];
    if (prior != null) {
      if (prior.quote != q) throw StateError('operation mismatch');
      return prior.result;
    }
    if (q != _approval) throw StateError('explicit confirmation required');
    _approval = null;
    if (!now.isBefore(q.expires) ||
        q.priorRevision != (_active?.revision ?? 0) ||
        !slotAvailable ||
        feePaise != q.slot.feePaise ||
        _awaiting != null) {
      throw StateError('availability or quote changed');
    }
    _operations[q.id] = (quote: q, result: Outcome.pending);
    if (response == Response.declined) {
      _operations[q.id] = (quote: q, result: Outcome.declined);
      return Outcome.declined;
    }
    providerWrites++;
    _awaiting = (
      quote: q,
      revision: q.priorRevision + 1,
      reference: 'TEST-${q.id}',
    );
    if (response == Response.lostReply) return Outcome.pending;
    return status(role, q.id);
  }

  Outcome status(Role role, String id) {
    guard(role, 'booking.status');
    final op = _operations[id];
    if (!_loggedIn || op == null || op.quote.session != _session) {
      throw StateError('unknown operation for this session');
    }
    if (op.result != Outcome.pending) return op.result;
    final receipt = _awaiting;
    if (receipt == null ||
        receipt.quote != op.quote ||
        receipt.revision != (_active?.revision ?? 0) + 1 ||
        receipt.reference != 'TEST-$id')
      return Outcome.pending;
    _active = receipt;
    _awaiting = null;
    _reminder = null;
    _operations[id] = (quote: op.quote, result: Outcome.confirmed);
    return Outcome.confirmed;
  }

  bool reconcileReminder(Role role, int revision) {
    guard(role, 'reminder.reconcile');
    if (!_loggedIn || revision != _active?.revision || _reminder == revision)
      return false;
    _reminder = revision; // intent only, not an installed phone alarm
    return true;
  }

  String? get savedState {
    if (_active == null && _awaiting == null) return null;
    return jsonEncode({
      'version': 1,
      'owner': owner,
      'provider': _provider,
      'confirmed': _encodeReceipt(_active),
      'pending': _encodeReceipt(_awaiting),
      'reminderRevision': _reminder,
    });
  }

  static Map<String, Object>? _encodeReceipt(Receipt? receipt) {
    if (receipt == null) return null;
    return {
      'operation': receipt.quote.id,
      'locality': receipt.quote.locality,
      'slot': receipt.quote.slot == first ? 'monday' : 'tuesday',
      'revision': receipt.revision,
      'reference': receipt.reference,
    };
  }

  Receipt? _decodeReceipt(Object? data) {
    if (data == null) return null;
    if (data is! Map<String, dynamic> || data.length != 5) {
      throw const FormatException('Invalid demo receipt');
    }
    final id = data['operation'];
    final locality = data['locality'];
    final revision = data['revision'];
    final reference = data['reference'];
    final slot = switch (data['slot']) {
      'monday' => first,
      'tuesday' => later,
      _ => null,
    };
    if (id is! String ||
        locality is! String ||
        !localities.contains(locality) ||
        revision is! int ||
        revision < 1 ||
        reference != 'TEST-$id' ||
        slot == null ||
        _sequenceOf(id) == null ||
        _sequenceOf(id)! < revision) {
      throw const FormatException('Invalid demo receipt fields');
    }
    return (
      quote: (
        id: id,
        owner: owner,
        provider: _provider,
        locality: locality,
        slot: slot,
        action: revision == 1 ? Action.book : Action.replace,
        priorRevision: revision - 1,
        expires: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        session: _session,
      ),
      revision: revision,
      reference: reference as String,
    );
  }

  static final _operation = RegExp(r'^demo-([1-9]\d{0,8})$');
  static int? _sequenceOf(String id) {
    final sequence = _operation.firstMatch(id)?.group(1);
    return sequence == null ? null : int.parse(sequence);
  }

  /// Loads demo outcomes only. Quotes, reviews and approval never survive reload.
  void restoreSavedState(String? raw) {
    if (!_loggedIn) throw StateError('demo session unavailable');
    Receipt? confirmed;
    Receipt? pending;
    int? reminder;
    if (raw != null) {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic> ||
          data.length != 6 ||
          data['version'] != 1 ||
          data['owner'] != owner ||
          data['provider'] != _provider ||
          !data.containsKey('confirmed') ||
          !data.containsKey('pending') ||
          !data.containsKey('reminderRevision')) {
        throw const FormatException('Invalid demo ledger');
      }
      confirmed = _decodeReceipt(data['confirmed']);
      pending = _decodeReceipt(data['pending']);
      final savedReminder = data['reminderRevision'];
      if ((confirmed == null && pending == null) ||
          (savedReminder != null &&
              (savedReminder is! int ||
                  savedReminder != confirmed?.revision))) {
        throw const FormatException('Invalid demo revision');
      }
      if (pending != null &&
          (pending.revision != (confirmed?.revision ?? 0) + 1 ||
              (confirmed != null &&
                  (pending.quote.locality != confirmed.quote.locality ||
                      pending.quote.slot == confirmed.quote.slot ||
                      _sequenceOf(pending.quote.id)! <=
                          _sequenceOf(confirmed.quote.id)!)))) {
        throw const FormatException('Invalid pending demo change');
      }
      reminder = savedReminder as int?;
    }
    dismissReview();
    _active = confirmed;
    _awaiting = pending;
    _reminder = reminder;
    _operations.clear();
    for (final receipt in [confirmed, pending].nonNulls) {
      _operations[receipt.quote.id] = (
        quote: receipt.quote,
        result: receipt == pending ? Outcome.pending : Outcome.confirmed,
      );
      final sequence = _sequenceOf(receipt.quote.id)!;
      if (sequence > _sequence) _sequence = sequence;
    }
  }
}
