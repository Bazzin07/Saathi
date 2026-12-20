import 'package:flutter/services.dart';

typedef BookingOperation = ({String id, String scope});

abstract interface class BookingRecoveryStore {
  Future<BookingOperation?> read();
  Future<bool> reserve(BookingOperation operation);
  Future<void> clear(BookingOperation operation);
}

class AndroidBookingRecoveryStore implements BookingRecoveryStore {
  const AndroidBookingRecoveryStore();

  static const _channel = MethodChannel('saathi/context');

  @override
  Future<BookingOperation?> read() async {
    final data = await _channel.invokeMapMethod<String, String>(
      'bookingRecoveryRead',
    );
    if (data == null) return null;
    return (id: data['id']!, scope: data['scope']!);
  }

  @override
  Future<bool> reserve(BookingOperation operation) async =>
      await _channel.invokeMethod<bool>('bookingRecoveryReserve', {
        'id': operation.id,
        'scope': operation.scope,
      }) ??
      false;

  @override
  Future<void> clear(BookingOperation operation) => _channel.invokeMethod<void>(
    'bookingRecoveryClear',
    {'id': operation.id, 'scope': operation.scope},
  );
}
