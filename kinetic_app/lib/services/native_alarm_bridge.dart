import 'package:flutter/services.dart';


/// Bridges to three native Android MethodChannels:
///   1. com.kinetic.app/alarm_service   — exact-alarm scheduling
///   2. com.kinetic.app/void_control    — overlay permissions + Void lock state
///   3. com.kinetic.app/prefs           — SharedPreferences Void session persistence
class NativeAlarmBridge {
  static const _alarmChannel =
      MethodChannel('com.kinetic.app/alarm_service');
  static const _voidChannel =
      MethodChannel('com.kinetic.app/void_control');
  static const _prefsChannel =
      MethodChannel('com.kinetic.app/prefs');

  // ── Alarm Scheduling ─────────────────────────────────────────────────────

  static Future<bool> scheduleAlarm({
    required String id,
    required String title,
    required int triggerTimeMs,
    required String type,
    bool sendToVoid = false,
    List<String> blockedPackages = const [],
  }) async {
    try {
      final result =
          await _alarmChannel.invokeMethod<bool>('scheduleAlarm', {
        'id': id,
        'title': title,
        'triggerTimeMs': triggerTimeMs,
        'type': type,
        'sendToVoid': sendToVoid,
        'blockedPackages': blockedPackages.join(','),
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> cancelAlarm(String id) async {
    try {
      final result =
          await _alarmChannel.invokeMethod<bool>('cancelAlarm', {'id': id});
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  // ── Void Control ─────────────────────────────────────────────────────────

  /// Open Android overlay permission settings page.
  static Future<void> requestOverlayPermission() async {
    try {
      await _voidChannel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  /// Open Android accessibility service settings.
  static Future<void> requestAccessibilityPermission() async {
    try {
      await _voidChannel.invokeMethod('requestAccessibilityPermission');
    } catch (_) {}
  }

  /// Open Android notification settings to enable lockscreen notifications.
  static Future<void> openNotificationSettings() async {
    try {
      await _voidChannel.invokeMethod('openNotificationSettings');
    } catch (_) {}
  }

  /// Open notification channel settings so users can enable "Show on lock screen".
  /// On Android 8+ this opens the specific notification channel page for the focus channel.
  static Future<void> openLockScreenNotificationSettings() async {
    try {
      await _voidChannel.invokeMethod('openLockScreenNotificationSettings');
    } catch (_) {
      // Fallback to generic notification settings
      await openNotificationSettings();
    }
  }


  /// Check if SYSTEM_ALERT_WINDOW is granted.
  static Future<bool> isOverlayPermissionGranted() async {
    try {
      return await _voidChannel
              .invokeMethod<bool>('isOverlayPermissionGranted') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Check if the accessibility service is enabled.
  static Future<bool> isAccessibilityPermissionGranted() async {
    try {
      return await _voidChannel
              .invokeMethod<bool>('isAccessibilityPermissionGranted') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isBatteryOptimizationIgnoring() async {
    try {
      return await _voidChannel.invokeMethod<bool>('isBatteryOptimizationIgnoring') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestIgnoreBatteryOptimization() async {
    try {
      await _voidChannel.invokeMethod('requestIgnoreBatteryOptimization');
    } catch (_) {}
  }

  /// Tell the native VoidOverlayService which packages to intercept.
  static Future<void> setActiveVoidLock({
    required List<String> packages,
    required int lockUntilMs,
    required String taskId,
    String lockType = 'task',
    String lockReason = 'incomplete',
    String taskName = '',
  }) async {
    try {
      await _voidChannel.invokeMethod('setActiveVoidLock', {
        'packages': packages,
        'lockUntilMs': lockUntilMs,
        'taskId': taskId,
        'lockType': lockType,
        'lockReason': lockReason,
        'taskName': taskName,
      });
    } catch (_) {}
  }

  /// Clear the native Void lock (session completed or bypassed).
  static Future<void> clearVoidLock() async {
    try {
      await _voidChannel.invokeMethod('clearVoidLock');
    } catch (_) {}
  }

  // ── SharedPreferences Persistence ────────────────────────────────────────

  /// Persist Void session state so it survives process death.
  static Future<void> saveVoidState({
    required String taskId,
    required String taskName,
    required String intensity,
    required int lockStartMs,
    required int lockDurationMinutes,
    required List<String> blockedPackages,
  }) async {
    try {
      await _prefsChannel.invokeMethod('saveVoidState', {
        'taskId': taskId,
        'taskName': taskName,
        'intensity': intensity,
        'lockStartMs': lockStartMs,
        'lockDurationMinutes': lockDurationMinutes,
        'blockedPackages': blockedPackages,
      });
    } catch (_) {}
  }

  /// Load Void session state on cold start. Returns null if no active session.
  static Future<Map<String, dynamic>?> loadVoidState() async {
    try {
      final result = await _prefsChannel
          .invokeMethod<Map<Object?, Object?>>('loadVoidState');
      if (result == null) return null;
      return result.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return null;
    }
  }

  /// Clear persisted Void state.
  static Future<void> clearVoidState() async {
    try {
      await _prefsChannel.invokeMethod('clearVoidState');
    } catch (_) {}
  }

  /// Get the list of all installed launchable applications on the device.
  static Future<List<Map<String, dynamic>>> getInstalledApps() async {
    try {
      final List<dynamic>? result = await _prefsChannel.invokeListMethod<dynamic>('getInstalledApps');
      if (result == null) return [];
      return result.map((item) {
        final Map<Object?, Object?> map = item as Map<Object?, Object?>;
        return {
          'packageName': map['packageName']?.toString() ?? '',
          'name': map['name']?.toString() ?? '',
          'isSystem': map['isSystem'] as bool? ?? false,
        };
      }).toList();
    } catch (e) {
      return [];
    }
  }

  /// Get the app icon as a byte array for a package.
  static Future<Uint8List?> getAppIcon(String packageName) async {
    try {
      final Uint8List? result = await _prefsChannel.invokeMethod<Uint8List>('getAppIcon', {
        'packageName': packageName,
      });
      return result;
    } catch (_) {
      return null;
    }
  }

  /// Get live notification, Live Update, exact alarm, and Void service health.
  static Future<Map<String, dynamic>> getNotificationHealth() async {
    try {
      final Map<dynamic, dynamic>? res =
          await _prefsChannel.invokeMethod<Map<dynamic, dynamic>>('getNotificationHealth');
      if (res == null) return {};
      return res.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return {};
    }
  }

  /// Open Android's Live Updates / Promoted Notifications settings page.
  static Future<bool> openPromotedNotificationSettings() async {
    try {
      return await _prefsChannel.invokeMethod<bool>('openPromotedNotificationSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Primary CPU ABI for matching split APKs (e.g. arm64-v8a).
  static Future<String> getDeviceAbi() async {
    try {
      return await _prefsChannel.invokeMethod<String>('getDeviceAbi') ?? 'arm64-v8a';
    } catch (_) {
      return 'arm64-v8a';
    }
  }

  /// Local cache directory for downloaded OTA APKs.
  static Future<String?> getUpdateCacheDir() async {
    try {
      return await _prefsChannel.invokeMethod<String>('getUpdateCacheDir');
    } catch (_) {
      return null;
    }
  }

  /// Launch Android's package installer for a downloaded APK via FileProvider.
  static Future<bool> installApk(String filePath) async {
    try {
      return await _prefsChannel.invokeMethod<bool>('installApk', {'path': filePath}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Vibrate hardware vibration engine
  static Future<void> vibrate(int durationMs, int amplitude) async {
    try {
      await _voidChannel.invokeMethod('vibrate', {
        'duration': durationMs,
        'amplitude': amplitude,
      });
    } catch (_) {}
  }

  static Future<String?> getLaunchTool() async {
    try {
      return await _prefsChannel.invokeMethod<String>('getLaunchTool');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> pinAppWidget(String type) async {
    try {
      return await _prefsChannel.invokeMethod<bool>('pinAppWidget', {'type': type}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> checkCalendarPermissions() async {
    try {
      return await _prefsChannel.invokeMethod<bool>('checkCalendarPermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestCalendarPermissions() async {
    try {
      return await _prefsChannel.invokeMethod<bool>('requestCalendarPermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<int?> syncToNativeCalendar(Map<String, dynamic> eventData) async {
    try {
      return await _prefsChannel.invokeMethod<int>('syncToNativeCalendar', eventData);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> deleteFromNativeCalendar(int nativeEventId) async {
    try {
      return await _prefsChannel.invokeMethod<bool>('deleteFromNativeCalendar', {'eventId': nativeEventId}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
