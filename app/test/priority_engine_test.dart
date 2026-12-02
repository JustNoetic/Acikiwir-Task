import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/services/notifications/reminder_service.dart';
import 'package:acikiwir_tasks/services/priority/priority_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const engine = PriorityEngine();
  final now = DateTime(2026, 11, 26, 12, 0);

  PersonalTask makeTask(
    String id, {
    DateTime? dueAt,
    int? manualOrder,
    bool isCompleted = false,
    DateTime? completedAt,
  }) {
    return PersonalTask(
      id: id,
      title: 'Tugas $id',
      dueAt: dueAt,
      manualOrder: manualOrder,
      isCompleted: isCompleted,
      completedAt: completedAt,
      createdAt: now.subtract(const Duration(hours: 1)),
      updatedAt: now,
    );
  }

  group('PriorityEngine', () {
    test('sorts incomplete tasks by deadline urgency and completed last', () {
      final tasks = [
        makeTask('done', isCompleted: true, completedAt: now),
        makeTask('later', dueAt: now.add(const Duration(days: 5))),
        makeTask('h3', dueAt: now.add(const Duration(days: 2))),
        makeTask('h1', dueAt: now.add(const Duration(hours: 6))),
        makeTask('overdue', dueAt: now.subtract(const Duration(hours: 2))),
        makeTask('nodue'),
      ];

      final sorted = engine.sortTasks(tasks, now: now);
      expect(
        sorted.map((t) => t.id).toList(),
        ['overdue', 'h1', 'h3', 'later', 'nodue', 'done'],
      );
    });

    test('respects manualOrder ahead of automatic deadline order', () {
      final tasks = [
        makeTask('auto_urgent', dueAt: now.add(const Duration(hours: 2))),
        makeTask('pinned_second', dueAt: now.add(const Duration(days: 4)), manualOrder: 1),
        makeTask('pinned_first', dueAt: now.add(const Duration(days: 7)), manualOrder: 0),
      ];

      final sorted = engine.sortTasks(tasks, now: now);
      expect(
        sorted.map((t) => t.id).toList(),
        ['pinned_first', 'pinned_second', 'auto_urgent'],
      );
    });

    test('computeReminderTimes schedules only future H-3 and H-1 reminders', () {
      final dueFar = now.add(const Duration(days: 5));
      final remindersFar = engine.computeReminderTimes(dueFar, now: now);
      expect(remindersFar.length, 2);
      expect(remindersFar[0], dueFar.subtract(const Duration(days: 3)));
      expect(remindersFar[1], dueFar.subtract(const Duration(days: 1)));

      final dueSoon = now.add(const Duration(days: 2));
      final remindersSoon = engine.computeReminderTimes(dueSoon, now: now);
      expect(remindersSoon.length, 1);
      expect(remindersSoon[0], dueSoon.subtract(const Duration(days: 1)));
    });

    test('a lone remaining reminder is labelled H-1, not H-3', () {
      final dueSoon = now.add(const Duration(days: 2));
      final reminders = engine.computeReminders(dueSoon, now: now);
      expect(reminders.map((r) => r.slot.label).toList(), ['H-1']);

      final dueFar = now.add(const Duration(days: 5));
      expect(
        engine.computeReminders(dueFar, now: now).map((r) => r.slot.label).toList(),
        ['H-3', 'H-1'],
      );
    });

    test('notification IDs are stable and never shared between tasks', () {
      const a = 'b6f1c7a2-0d1e-4c55-9a0e-1f2b3c4d5e6f';
      const b = 'c0ffee00-1234-4abc-8def-001122334455';
      final ids = {
        for (final id in [a, b])
          for (final slot in ReminderSlot.values) ReminderService.notificationId(id, slot),
      };
      expect(ids.length, 4);
      expect(ReminderService.notificationId(a, ReminderSlot.h3),
          ReminderService.notificationId(a, ReminderSlot.h3));
      expect(ids.every((id) => id >= 0 && id <= 0x7FFFFFFF), isTrue);
    });

    test('new task joins a manual order by deadline instead of at the bottom', () {
      final manual = [
        makeTask('m0', dueAt: now.add(const Duration(days: 6)), manualOrder: 0),
        makeTask('m1', dueAt: now.add(const Duration(days: 1)), manualOrder: 1),
        makeTask('m2', dueAt: now.add(const Duration(days: 9)), manualOrder: 2),
      ];

      final urgent = makeTask('new_urgent', dueAt: now.add(const Duration(hours: 3)));
      expect(
        engine.insertIntoManualOrder(manual, urgent).map((t) => t.id).toList(),
        ['new_urgent', 'm0', 'm1', 'm2'],
      );

      final mid = makeTask('new_mid', dueAt: now.add(const Duration(days: 7)));
      expect(
        engine.insertIntoManualOrder(manual, mid).map((t) => t.id).toList(),
        ['m0', 'm1', 'new_mid', 'm2'],
      );

      final noDue = makeTask('new_nodue');
      expect(
        engine.insertIntoManualOrder(manual, noDue).last.id,
        'new_nodue',
      );
    });

    test('sortTasks handles unsubmitted closed assignments with null dueAt', () {
      final closedNoDue = PersonalTask(
        id: 'closed_nodue',
        title: 'Tugas tanpa tenggat tapi tutup',
        source: ItemSource.moodle,
        kind: TaskKind.assign,
        meta: {
          'cutoffAt': now.subtract(const Duration(days: 1)).toUtc().toIso8601String(),
        },
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now,
      );
      final open = makeTask('open', dueAt: now.add(const Duration(days: 2)));
      final sorted = engine.sortTasks([closedNoDue, open], now: now);
      expect(sorted.map((t) => t.id).toList(), ['open', 'closed_nodue']);
    });
  });
}
