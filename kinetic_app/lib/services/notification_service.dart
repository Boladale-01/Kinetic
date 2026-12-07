import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/material.dart';

/// Wraps flutter_local_notifications with IMPORTANCE_HIGH channel.
/// Call [initialize] once from main() before runApp.
class NotificationService {
  static final NotificationService _instance = NotificationService._();
  factory NotificationService() => _instance;
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String _channelId = 'KineticAlertsChannel';
  static const String _channelName = 'KINETIC Alerts';
  static const String _channelDesc =
      'High-priority task reminders and Void session alerts';

  Future<void> initialize() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);

    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse resp) {
        debugPrint('Notification tapped: ${resp.payload}');
      },
    );

    // Create the high-priority channel (Android 8+)
    const channel = AndroidNotificationChannel(
      _channelId,
      _channelName,
      description: _channelDesc,
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  /// Push an immediate high-priority heads-up notification to the system tray.
  Future<void> showTaskReminder({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
        ticker: 'KINETIC',
        icon: '@mipmap/ic_launcher',
        styleInformation: BigTextStyleInformation(body),
        enableVibration: true,
        playSound: true,
        autoCancel: true,
        ongoing: false,
      ),
    );
    await _plugin.show(id, title, body, details, payload: payload);
  }

  /// Push a persistent Void-active notification (low priority, ongoing).
  Future<void> showVoidActive({
    required String taskName,
    required int remainingSeconds,
  }) async {
    final m = remainingSeconds ~/ 60;
    final s = remainingSeconds % 60;
    final timeStr =
        '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')} REMAINING';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'KineticVoidChannel',
        'KINETIC Void Session',
        channelDescription: 'Active Void lockout session status',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        icon: '@mipmap/ic_launcher',
        ticker: 'VOID ACTIVE',
      ),
    );
    await _plugin.show(9999, '🔒 VOID LOCKOUT ACTIVE', '$taskName // $timeStr',
        details);
  }

  /// Cancel a notification by id.
  Future<void> cancel(int id) => _plugin.cancel(id);

  /// Cancel all notifications.
  Future<void> cancelAll() => _plugin.cancelAll();
}
