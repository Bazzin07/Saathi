import 'package:flutter/services.dart';

enum PhoneReminderState { off, scheduled, blocked, posted, missed, unknown }

typedef PhoneReminder = ({int? revision, PhoneReminderState state});
typedef PhoneReminderSync =
    Future<PhoneReminder> Function({required bool askPermission});

Future<PhoneReminder> reconcileAndroidReminder({
  required bool askPermission,
}) async {
  const channel = MethodChannel('saathi/reminder');
  final reply = await channel.invokeMapMethod<String, Object?>('reconcile', {
    'askPermission': askPermission,
  });
  final revision = reply?['revision'];
  return (
    revision: revision is int ? revision : null,
    state: PhoneReminderState.values.firstWhere(
      (candidate) => candidate.name == reply?['state'],
      orElse: () => PhoneReminderState.unknown,
    ),
  );
}
