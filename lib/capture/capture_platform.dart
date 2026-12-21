import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'capture_banks.dart';
import 'capture_service.dart';

class CaptureAccess {
  const CaptureAccess({required this.canRead, required this.canNotify});

  /// The user has allowed reading notifications.
  final bool canRead;

  /// The app may show its own notifications (the reminder).
  final bool canNotify;
}

/// The Android side: see android_native/.
class CapturePlatform {
  const CapturePlatform();

  static const _channel = MethodChannel('cashelek/capture');

  static bool get isSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<CaptureAccess> access() async {
    final map = await _channel.invokeMapMethod<String, bool>('status');
    return CaptureAccess(
      canRead: map?['access'] ?? false,
      canNotify: map?['notifications'] ?? false,
    );
  }

  /// [banks]: which apps to read and from what moment. [reminderMinutes]
  /// counts from midnight; null turns the reminder off.
  Future<void> configure({
    required Map<CaptureBank, DateTime> banks,
    required int? reminderMinutes,
    required ({String channel, String title, String text}) reminder,
  }) =>
      _channel.invokeMethod<void>('configure', {
        'banks': [
          for (final e in banks.entries)
            {
              'package': e.key.packageName,
              'since': e.value.millisecondsSinceEpoch,
              'markers': e.key.markers,
            },
        ],
        if (reminderMinutes != null)
          'reminder': {
            'minutes': reminderMinutes,
            'channel': reminder.channel,
            'title': reminder.title,
            'text': reminder.text,
          },
      });

  Future<List<RawNotification>> read() async {
    final list = await _channel.invokeListMethod<Map<Object?, Object?>>('read');
    return [
      for (final m in list ?? const <Map<Object?, Object?>>[])
        RawNotification(
          id: m['id']! as int,
          packageName: m['package']! as String,
          title: m['title']! as String,
          text: m['text']! as String,
          postedAt: DateTime.fromMillisecondsSinceEpoch(m['postedAt']! as int),
        ),
    ];
  }

  Future<void> remove(List<int> ids) => _channel.invokeMethod<void>('remove', ids);

  /// How many operations wait for the user: the reminder needs it.
  Future<void> setToReview(int count) => _channel.invokeMethod<void>('setToReview', count);

  Future<void> askNotifications() => _channel.invokeMethod<void>('askNotifications');

  Future<void> openAccess() => _channel.invokeMethod<void>('openAccess');

  Future<void> openAppInfo() => _channel.invokeMethod<void>('openAppInfo');
}
