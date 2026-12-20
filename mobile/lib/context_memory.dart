import 'dart:convert';

import 'orchestrator.dart';

const demoContextOwner = 'demo-owner';
const demoContextThread = 'monday';
const contextByteLimit = 16 * 1024;

abstract interface class ContextFile {
  Future<String?> read();
  Future<bool> replace(String? expected, String contents);
}

enum MemoryKind {
  language({'english', 'hindi', 'hinglish'}),
  locality({'Lal Chowk', 'Rajbagh'}),
  discussedDoctor({'Demo A', 'Demo B', 'Demo C'});

  const MemoryKind(this.allowed);
  final Set<String> allowed;
}

typedef MemoryEvent = ({int id, MemoryKind kind, String value});

final class ContextSnapshot {
  ContextSnapshot(List<MemoryEvent> events)
    : recent = List.unmodifiable(
        events.skip(events.length > 6 ? events.length - 6 : 0),
      ),
      facts = Map.unmodifiable({for (final event in events) event.kind: event});

  final List<MemoryEvent> recent;
  final Map<MemoryKind, MemoryEvent> facts;
}

/// Single synthetic owner and thread. Domain records never pass this interface.
final class ContextMemory {
  ContextMemory(this._file);

  static const capacity = 64;
  final ContextFile _file;
  Future<void> _updates = Future.value();

  Future<ContextSnapshot> recall() async {
    guard(Role.context, 'memory.read');
    await _updates;
    return ContextSnapshot(_decode(await _file.read()));
  }

  Future<void> remember(MemoryKind kind, String value) {
    guard(Role.context, 'memory.append');
    if (!kind.allowed.contains(value)) {
      throw ArgumentError('Unsupported context fact');
    }
    return _update((events) {
      final last = ContextSnapshot(events).facts[kind];
      if (last?.value == value) return false;
      final nextId = events.isEmpty ? 1 : events.last.id + 1;
      if (events.length == capacity) {
        final latestIds = ContextSnapshot(
          events,
        ).facts.values.map((e) => e.id).toSet();
        events.removeAt(events.indexWhere((e) => !latestIds.contains(e.id)));
      }
      events.add((id: nextId, kind: kind, value: value));
      return true;
    });
  }

  Future<void> forget([MemoryKind? kind]) {
    guard(Role.context, 'memory.append');
    return _update((events) {
      final before = events.length;
      events.removeWhere((e) => kind == null || kind == e.kind);
      return before != events.length;
    });
  }

  Future<void> _update(bool Function(List<MemoryEvent>) edit) {
    final operation = _updates.then((_) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        final before = await _file.read();
        final events = _decode(before);
        if (!edit(events)) return;
        final updated = events
            .map((event) => '${jsonEncode(_row(event))}\n')
            .join();
        if (await _file.replace(before, updated)) return;
      }
      throw StateError('Context changed concurrently');
    });
    // A failed write is reported to its caller and must not poison the queue.
    _updates = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  static Map<String, Object> _row(MemoryEvent event) => {
    'v': 1,
    'owner': demoContextOwner,
    'thread': demoContextThread,
    'id': event.id,
    'kind': event.kind.name,
    'value': event.value,
  };

  static List<MemoryEvent> _decode(String? source) {
    if (source == null || source.isEmpty) return [];
    if (utf8.encode(source).length > contextByteLimit ||
        !source.endsWith('\n')) {
      throw const FormatException('Invalid context log');
    }
    final lines = const LineSplitter().convert(source);
    if (lines.length > capacity) {
      throw const FormatException('Too many context events');
    }
    final events = <MemoryEvent>[];
    var last = 0;
    for (final line in lines) {
      final row = jsonDecode(line);
      if (row is! Map<String, dynamic> ||
          row['id'] is! int ||
          row['value'] is! String) {
        throw const FormatException('Invalid context event');
      }
      final kind = MemoryKind.values
          .where((k) => k.name == row['kind'])
          .firstOrNull;
      final value = row['value'] as String;
      final id = row['id'] as int;
      if (kind == null || !kind.allowed.contains(value) || id <= last) {
        throw const FormatException('Invalid context event');
      }
      final event = (id: id, kind: kind, value: value);
      if (jsonEncode(_row(event)) != line) {
        throw const FormatException(
          'Invalid context owner, thread or event fields',
        );
      }
      events.add(event);
      last = id;
    }
    return events;
  }
}
