import 'dart:js_interop';

import 'context_memory.dart';

@JS('saathiContext.read')
external JSPromise<JSString?> _read();

@JS('saathiContext.replace')
external JSPromise<JSBoolean> _replace(JSString? expected, JSString contents);

ContextFile platformContextFile() => _BrowserContextFile();

class _BrowserContextFile implements ContextFile {
  @override
  Future<String?> read() async => (await _read().toDart)?.toDart;

  @override
  Future<bool> replace(String? expected, String contents) async =>
      (await _replace(expected?.toJS, contents.toJS).toDart).toDart;
}
