import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/models/personal_task.dart';
import '../priority/priority_engine.dart';

/// Local notification scheduler for H-3 and H-1 task reminders.
/// Replaces server/WhatsApp gateways per DPS v1.1.
///
/// Every public method is best-effort: a notification failure (permission
/// denied, unsupported platform) must never stop a task from being saved.
class ReminderService {
  ReminderService({
    FlutterLocalNotificationsPlugin? plugin,
    PriorityEngine? priorityEngine,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _priorityEngine = priorityEngine ?? const PriorityEngine();

  final FlutterLocalNotificationsPlugin _plugin;
  final PriorityEngine _priorityEngine;
  Future<bool>? _initializing;

  static const _channelId = 'acikiwir_task_reminders';
  static const _channelName = 'Pengingat Tenggat Tugas';
  static const _channelDesc = 'Notifikasi lokal H-3 dan H-1 sebelum tenggat tugas.';

  /// Initializes the plugin once and asks for the Android 13+ notification
  /// permission. Returns false when notifications are unavailable.
  Future<bool> initialize() => _initializing ??= _initialize();

  Future<bool> _initialize() async {
    try {
      tz_data.initializeTimeZones();

      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);
      final ok = await _plugin.initialize(initSettings) ?? false;
      if (!ok) return false;

      // Android 13+ silently drops notifications until the user grants this.
      // Returns null on other platforms; a denial still lets us schedule
      // (the user can grant it later in system settings).
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      return true;
    } catch (err) {
      debugPrint('ReminderService: notifications unavailable: $err');
      return false;
    }
  }

  Future<void> scheduleTaskReminders(PersonalTask task) async {
    try {
      await cancelTaskReminders(task.id);
      if (task.isCompleted || task.dueAt == null) return;
      if (!await initialize()) return;

      final reminders = _priorityEngine.computeReminders(task.dueAt!);
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDesc,
          importance: Importance.high,
          priority: Priority.high,
        ),
      );

      for (final reminder in reminders) {
        await _plugin.zonedSchedule(
          notificationId(task.id, reminder.slot),
          'Pengingat ${reminder.slot.label}: ${task.title}',
          task.course.isNotEmpty
              ? 'Mata kuliah: ${task.course}'
              : 'Segera cek tenggat tugasmu di Acikiwir.',
          tz.TZDateTime.from(reminder.at, tz.local),
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
      }
    } catch (err) {
      debugPrint('ReminderService: failed to schedule ${task.id}: $err');
    }
  }

  Future<void> cancelTaskReminders(String taskId) async {
    try {
      if (!await initialize()) return;
      for (final slot in ReminderSlot.values) {
        await _plugin.cancel(notificationId(taskId, slot));
      }
    } catch (err) {
      debugPrint('ReminderService: failed to cancel $taskId: $err');
    }
  }

  Future<void> cancelAll() async {
    try {
      if (!await initialize()) return;
      await _plugin.cancelAll();
    } catch (err) {
      debugPrint('ReminderService: failed to cancel all: $err');
    }
  }

  /// Notification ID that is stable across app restarts (unlike
  /// `String.hashCode`, which Dart does not guarantee), so a reminder
  /// scheduled in one session can still be cancelled in the next.
  /// Each task owns two adjacent IDs, so tasks never collide with each
  /// other's H-3 / H-1 slots.
  @visibleForTesting
  static int notificationId(String taskId, ReminderSlot slot) {
    var hash = 0x811c9dc5; // FNV-1a 32-bit
    for (final unit in taskId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return (hash & 0x3FFFFFFF) * 2 + slot.index;
  }
}
