import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../../models/alarm_model.dart';
import '../../models/task_model.dart';
import '../../models/event_model.dart';
import '../database/db_helper.dart';
import '../../services/native_alarm_bridge.dart';

class SchedulingEngine {
  static final DbHelper _db = DbHelper();

  /// Registers/Updates alarms for a Task.
  static Future<void> syncTaskAlarm(TaskModel task) async {
    // 1. Remove any existing alarm for this task
    await cancelAlarmByReference(task.id);

    // 2. Resolve trigger time: reminderTime if set, else dueDateTime
    final triggerTime = task.reminderTime ?? task.dueDateTime;
    if (triggerTime != null && !task.isCompleted) {
      final nowUtc = DateTime.now().toUtc();
      if (triggerTime.isAfter(nowUtc)) {
        final alarmId = '${task.id}_alarm';
        final alarmType = task.alertStyle == 'strong' ? 'full_screen' : 'push';
        final alarm = AlarmModel(
          id: alarmId,
          referenceId: task.id,
          triggerTime: triggerTime,
          type: alarmType,
        );

        // Save alarm to database
        await _db.insertAlarm(alarm);

        // Schedule with native OS
        final triggerMs = triggerTime.millisecondsSinceEpoch;
        final success = await NativeAlarmBridge.scheduleAlarm(
          id: alarmId,
          title: task.title,
          triggerTimeMs: triggerMs,
          type: alarmType,
          sendToVoid: task.sendToVoid,
          blockedPackages: task.blockedPackages,
        );

        debugPrint("SchedulingEngine: Scheduled task alarm $alarmId. OS Success: $success");
      }
    }
  }

  /// Registers/Updates alarms for an Event.
  static Future<void> syncEventAlarm(EventModel event) async {
    // 1. Remove existing alarms for this event
    await cancelAlarmByReference(event.id);

    // 2. Schedule alarms. Typically events trigger a push notification 15 mins before start,
    // but we can schedule it directly at startTime for simplicity or 15 mins early if desired.
    // Let's schedule a push notification at startTime for now.
    final nowUtc = DateTime.now().toUtc();
    if (event.startTime.isAfter(nowUtc)) {
      final alarmId = '${event.id}_alarm';
      final alarm = AlarmModel(
        id: alarmId,
        referenceId: event.id,
        triggerTime: event.startTime,
        type: 'push', // Events default to push notifications
      );

      await _db.insertAlarm(alarm);

      final triggerMs = event.startTime.millisecondsSinceEpoch;
      final success = await NativeAlarmBridge.scheduleAlarm(
        id: alarmId,
        title: event.title,
        triggerTimeMs: triggerMs,
        type: 'push',
      );

      debugPrint("SchedulingEngine: Scheduled event alarm $alarmId. OS Success: $success");
    }
  }

  /// Cancels an alarm by its reference ID (task or event ID).
  static Future<void> cancelAlarmByReference(String referenceId) async {
    final alarms = await _db.getAlarms();
    for (var alarm in alarms) {
      if (alarm.referenceId == referenceId) {
        // Cancel native alarm
        await NativeAlarmBridge.cancelAlarm(alarm.id);
        // Delete from database
        await _db.deleteAlarm(alarm.id);
        debugPrint("SchedulingEngine: Cancelled alarm ${alarm.id} for reference $referenceId");
      }
    }
  }

  /// Snoozes an active alarm for 9 minutes.
  static Future<void> snoozeAlarm(String alarmId, String title, String referenceId) async {
    // 1. Cancel the current triggering alarm
    await NativeAlarmBridge.cancelAlarm(alarmId);
    await _db.deleteAlarm(alarmId);

    // 2. Schedule new alarm for 9 minutes in the future
    final snoozeTime = DateTime.now().toUtc().add(const Duration(minutes: 9));
    final newAlarmId = '${referenceId}_snooze_${math.Random().nextInt(100000)}';
    
    final alarm = AlarmModel(
      id: newAlarmId,
      referenceId: referenceId,
      triggerTime: snoozeTime,
      type: 'full_screen',
    );

    await _db.insertAlarm(alarm);

    final success = await NativeAlarmBridge.scheduleAlarm(
      id: newAlarmId,
      title: '$title (Snoozed)',
      triggerTimeMs: snoozeTime.millisecondsSinceEpoch,
      type: 'full_screen',
    );

    debugPrint("SchedulingEngine: Snoozed alarm scheduled for $snoozeTime. OS Success: $success");
  }
}
