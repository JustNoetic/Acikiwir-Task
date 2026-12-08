import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../account/account_paywall_sheet.dart';
import '../dashboard/task_editor_sheet.dart';

/// Toggles done/undone; offers undo after completing. Quizzes follow Moodle.
Future<void> toggleTaskWithUndo(BuildContext context, WidgetRef ref, PersonalTask task) async {
  if (!requireWriteAccess(
    context,
    ref,
    reason: 'Aktifkan akun untuk mengubah status tugas.',
  )) {
    return;
  }
  final notifier = ref.read(personalTasksProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  if (!task.completionIsManual) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Status kuis mengikuti Moodle: selesai setelah dikerjakan atau saat ditutup.'),
      ));
    return;
  }
  final updated = await notifier.toggleComplete(task);
  if (!updated.isCompleted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text('Selesai: ${task.title}'),
      action: SnackBarAction(
        label: 'Urungkan',
        onPressed: () => notifier.toggleComplete(updated),
      ),
    ));
}

/// Deletes a manual task or hides a Moodle one; offers undo either way.
Future<void> removeTaskWithUndo(BuildContext context, WidgetRef ref, PersonalTask task) async {
  if (!requireWriteAccess(
    context,
    ref,
    reason: 'Aktifkan akun untuk menghapus atau menyembunyikan tugas.',
  )) {
    return;
  }
  final notifier = ref.read(personalTasksProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  await notifier.deleteTask(task);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(task.isQuiz
          ? 'Kuis disembunyikan'
          : task.isMoodle
              ? 'Tugas Moodle disembunyikan'
              : 'Tugas dihapus'),
      action: SnackBarAction(
        label: 'Urungkan',
        onPressed: () => notifier.restoreTask(task),
      ),
    ));
}

/// Task card: urgency stripe, round tick, course tag, countdown.
/// Swipe right to complete, left to delete (or hide, for Moodle tasks).
class TaskTile extends ConsumerWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.now,
    this.showCourse = true,
  });

  final PersonalTask task;
  final DateTime now;
  final bool showCourse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Closed on Moodle and never submitted: not "late", just missed.
    final closed = task.isUnsubmittedClosed(now);
    final u = closed
        ? Urgency.none
        : DueFormat.urgencyOf(task.dueAt, done: task.isCompleted, now: now);
    final style = UrgencyColors.on(context).of(u);
    final countdown =
        closed ? 'Tidak kumpul' : DueFormat.countdown(task.dueAt, done: task.isCompleted, now: now);
    final muted = task.isCompleted;
    final hasCourse = showCourse && task.course.isNotEmpty;

    final canEdit = ref.watch(canEditProvider);
    void onToggle() => toggleTaskWithUndo(context, ref, task);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Dismissible(
        key: ValueKey('swipe-${task.id}'),
        direction: !canEdit
            ? DismissDirection.none
            : task.completionIsManual
                ? DismissDirection.horizontal
                : DismissDirection.endToStart,
        background: _SwipeBackground(
          alignment: Alignment.centerLeft,
          color: scheme.primary,
          foreground: scheme.onPrimary,
          icon: task.isCompleted ? Icons.undo_rounded : Icons.check_rounded,
          label: task.isCompleted ? 'Belum selesai' : 'Selesai',
        ),
        secondaryBackground: _SwipeBackground(
          alignment: Alignment.centerRight,
          color: task.isMoodle ? scheme.secondary : scheme.error,
          foreground: task.isMoodle ? scheme.onSecondary : scheme.onError,
          icon: task.isMoodle ? Icons.visibility_off_outlined : Icons.delete_outline_rounded,
          label: task.isMoodle ? 'Sembunyikan' : 'Hapus',
        ),
        onDismissed: (direction) => direction == DismissDirection.startToEnd
            ? onToggle()
            : removeTaskWithUndo(context, ref, task),
        child: Card(
          child: InkWell(
            onTap: () => TaskEditorSheet.show(context, task: task),
            child: Container(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: style.stripe, width: 4)),
              ),
              padding: const EdgeInsets.fromLTRB(2, 6, 14, 6),
              child: Row(
                children: [
                  CircleCheck(
                    checked: task.isCompleted,
                    missed: task.isMissedQuiz,
                    onTap: onToggle,
                    semanticLabel: task.completionIsManual ? 'Tandai selesai' : 'Status kuis otomatis',
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                              color: muted ? scheme.onSurfaceVariant : null,
                              decoration: muted ? TextDecoration.lineThrough : null,
                              decorationColor: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (hasCourse || task.dueAt != null || task.isMoodle || task.notes.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Row(
                              children: [
                                if (task.isMoodle) ...[
                                  SourceBadge.moodle(compact: true, isQuiz: task.isQuiz),
                                  const SizedBox(width: 6),
                                ],
                                if (hasCourse) ...[
                                  Flexible(child: Tag(task.course)),
                                  const SizedBox(width: 8),
                                ],
                                if (task.dueAt != null)
                                  Flexible(
                                    child: Text(
                                      DueFormat.dueText(task.dueAt!, now: now),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                if (task.notes.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Ada catatan pribadi',
                                    child: Icon(
                                      Icons.sticky_note_2_outlined,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (countdown.isNotEmpty || task.isSubmitted || task.isQuiz) ...[
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (countdown.isNotEmpty && !(task.isQuiz && task.isCompleted))
                          Text(
                            countdown,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: closed ? scheme.onSurfaceVariant : style.foreground,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (task.isSubmitted && !task.isCompleted) ...[
                          const SizedBox(height: 4),
                          const SubmittedMark(),
                        ],
                        if (task.isQuiz) QuizMark(task: task),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small "Terkumpul" marker for Moodle tasks already submitted.
class SubmittedMark extends StatelessWidget {
  const SubmittedMark({super.key});

  @override
  Widget build(BuildContext context) {
    final color = UrgencyColors.on(context).of(Urgency.later).foreground;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.task_alt_rounded, size: 15, color: color),
        const SizedBox(width: 3),
        Text(
          'Terkumpul',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
        ),
      ],
    );
  }
}

/// Trailing quiz state on a card: grade, "Terlewat" or "Dikerjakan".
class QuizMark extends StatelessWidget {
  const QuizMark({super.key, required this.task});

  final PersonalTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = UrgencyColors.on(context);
    final info = QuizInfo.of(task);
    final String label;
    final Color color;
    if (task.submissionStatus == 'finished' && info.grade != null) {
      final g = info.grade!;
      final text = (g == g.roundToDouble() ? g.toStringAsFixed(0) : g.toStringAsFixed(1))
          .replaceAll('.', ',');
      final max = info.maxGrade;
      label = max == null
          ? 'Nilai $text'
          : '$text/${max == max.roundToDouble() ? max.toStringAsFixed(0) : max}';
      color = theme.colorScheme.primary;
    } else if (task.submissionStatus == 'finished') {
      label = 'Dikerjakan';
      color = colors.of(Urgency.later).foreground;
    } else if (task.isMissedQuiz) {
      label = 'Terlewat';
      color = colors.of(Urgency.overdue).foreground;
    } else if (task.submissionStatus == 'inprogress') {
      label = 'Berlangsung';
      color = colors.of(Urgency.soon).foreground;
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final Color foreground;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final children = [
      Icon(icon, color: foreground),
      const SizedBox(width: 8),
      Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: foreground),
      ),
    ];
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: alignment == Alignment.centerLeft
            ? children
            : children.reversed.toList(),
      ),
    );
  }
}
