import 'package:flutter/services.dart';

abstract interface class BookingStore {
  Future<String?> read();
  Future<bool> replace(String? expected, String updated);
}

/// The web preview leaves its demo ledger in memory.
final class AndroidBookingStore implements BookingStore {
  const AndroidBookingStore();

  static const _channel = MethodChannel('saathi/booking');

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read');

  @override
  Future<bool> replace(String? expected, String updated) async =>
      await _channel.invokeMethod<bool>('replace', {
        'expected': expected,
        'updated': updated,
      }) ??
      false;
}
