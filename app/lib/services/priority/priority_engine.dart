import '../../domain/models/personal_task.dart';

/// Local priority and reminder scheduling calculator (N1).
class PriorityEngine {
  const PriorityEngine();

  /// Sorts tasks for the Priority Dashboard:
  /// 1. Incomplete tasks before completed tasks.
  /// 2. Among incomplete tasks:
  ///    - Tasks with `manualOrder != null` are respected relative to each other,
  ///      or placed ahead of unordered tasks when manually pinned.
  ///    - Otherwise ordered by urgency bucket then earliest `dueAt`.
  /// 3. "Tidak kumpul" (closed on Moodle, never submitted): nothing can be
  ///    done, so below everything still open, most recent deadline first.
  /// 4. Completed tasks sorted by most recently completed first.
  List<PersonalTask> sortTasks(
    List<PersonalTask> tasks, {
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final copy = List<PersonalTask>.from(tasks);
    int tier(PersonalTask t) => t.isCompleted ? 2 : (t.isUnsubmittedClosed(ref) ? 1 : 0);

    copy.sort((a, b) {
      final ta = tier(a);
      final tb = tier(b);
      if (ta != tb) return ta.compareTo(tb);
      if (ta == 1) {
        final aDue = a.dueAt ?? a.submissionClosesAt ?? a.createdAt;
        final bDue = b.dueAt ?? b.submissionClosesAt ?? b.createdAt;
        final due = bDue.compareTo(aDue);
        return due != 0 ? due : a.createdAt.compareTo(b.createdAt);
      }

      if (a.isCompleted && b.isCompleted) {
        final aDone = a.completedAt ?? a.updatedAt;
        final bDone = b.completedAt ?? b.updatedAt;
        return bDone.compareTo(aDone);
      }

      if (a.manualOrder != null && b.manualOrder != null) {
        return a.manualOrder!.compareTo(b.manualOrder!);
      }
      if (a.manualOrder != null) return -1;
      if (b.manualOrder != null) return 1;

      final bucketA = _urgencyBucket(a.dueAt, ref);
      final bucketB = _urgencyBucket(b.dueAt, ref);
      if (bucketA != bucketB) {
        return bucketA.compareTo(bucketB);
      }

      if (a.dueAt != null && b.dueAt != null) {
        final dueCmp = a.dueAt!.compareTo(b.dueAt!);
        if (dueCmp != 0) return dueCmp;
      }

      return a.createdAt.compareTo(b.createdAt);
    });

    return copy;
  }

  int _urgencyBucket(DateTime? dueAt, DateTime now) {
    if (dueAt == null) return 4;
    final diff = dueAt.difference(now);
    if (diff.isNegative) return 0; // Overdue
    if (diff <= const Duration(hours: 24)) return 1; // H-1 / Today
    if (diff <= const Duration(hours: 72)) return 2; // H-3
    return 3; // Later
  }

  /// Human-readable Indonesian urgency badge for UI cards.
  String urgencyLabel(PersonalTask task, {DateTime? now}) {
    if (task.isCompleted) return 'Selesai';
    if (task.isUnsubmittedClosed(now)) return 'Tidak kumpul';
    final dueAt = task.dueAt;
    if (dueAt == null) return 'Tanpa tenggat';

    final ref = now ?? DateTime.now();
    final diff = dueAt.difference(ref);
    if (diff.isNegative) return 'Terlambat';
    if (diff <= const Duration(hours: 24)) return 'H-1';
    if (diff <= const Duration(hours: 72)) return 'H-3';
    return 'Terjadwal';
  }

  /// Computes the future H-3 and H-1 reminders for [dueAt], each tagged with
  /// its own [ReminderSlot] so a lone H-1 reminder is never labelled "H-3".
  List<ScheduledReminder> computeReminders(
    DateTime dueAt, {
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    return [
      for (final slot in ReminderSlot.values)
        if (dueAt.subtract(slot.offset).isAfter(ref))
          ScheduledReminder(slot, dueAt.subtract(slot.offset)),
    ];
  }

  /// Computes future H-3 and H-1 local notification timestamps for [dueAt].
  List<DateTime> computeReminderTimes(
    DateTime dueAt, {
    DateTime? now,
  }) {
    return computeReminders(dueAt, now: now).map((r) => r.at).toList();
  }

  /// Returns the incomplete tasks in manual order with [task] inserted by
  /// deadline: before the first task that is due later (or has no deadline).
  /// Used when the user has a manual order, so a new urgent task is not
  /// buried at the bottom of the list.
  List<PersonalTask> insertIntoManualOrder(
    List<PersonalTask> sortedIncomplete,
    PersonalTask task,
  ) {
    final result = List<PersonalTask>.from(sortedIncomplete);
    final due = task.dueAt;
    var index = result.length;
    if (due != null) {
      final firstLater = result.indexWhere(
        (t) => t.dueAt == null || t.dueAt!.isAfter(due),
      );
      if (firstLater != -1) index = firstLater;
    }
    result.insert(index, task);
    return result;
  }
}

enum ReminderSlot {
  h3('H-3', Duration(days: 3)),
  h1('H-1', Duration(days: 1));

  const ReminderSlot(this.label, this.offset);

  final String label;
  final Duration offset;
}

class ScheduledReminder {
  const ScheduledReminder(this.slot, this.at);

  final ReminderSlot slot;
  final DateTime at;
}
