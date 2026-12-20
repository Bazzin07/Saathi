import 'dart:io';

import 'package:flutter/services.dart';

import 'context_memory.dart';

ContextFile platformContextFile() => PrivateContextFile(() async {
  final path = await const MethodChannel(
    'saathi/context',
  ).invokeMethod<String>('privateRoot');
  if (path == null) throw StateError('Private storage unavailable');
  return Directory(path);
});

class PrivateContextFile implements ContextFile {
  PrivateContextFile(this.privateRoot);
  final Future<Directory> Function() privateRoot;

  Future<File> _file() async {
    var parent = await privateRoot();
    for (final segment in [
      'saathi-context',
      demoContextOwner,
      demoContextThread,
    ]) {
      parent = Directory('${parent.path}/$segment');
      final type = await FileSystemEntity.type(parent.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) await parent.create();
      if (await FileSystemEntity.type(parent.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw StateError('Invalid context directory');
      }
    }
    return File('${parent.path}/messages.jsonl');
  }

  Future<String?> _read(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file ||
        await file.length() > contextByteLimit) {
      throw const FormatException('Invalid context file');
    }
    return file.readAsString();
  }

  @override
  Future<String?> read() async => _read(await _file());

  @override
  Future<bool> replace(String? expected, String contents) async {
    final file = await _file();
    final pending = await file.parent.createTemp('.write-');
    try {
      final staged = File('${pending.path}/messages.jsonl');
      await staged.writeAsString(contents, flush: true);
      if (await _read(file) != expected) return false;
      await staged.rename(file.path);
      return true;
    } finally {
      await pending.delete(recursive: true);
    }
  }
}
