import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common.dart';
import '../../domain/models/course.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../dashboard/task_editor_sheet.dart';
import '../moodle/moodle_web_screen.dart';
import '../tasks/task_tile.dart';
import 'courses_screen.dart';

/// One course: its upcoming and completed tasks, Moodle or manual.
class CourseDetailScreen extends ConsumerStatefulWidget {
  const CourseDetailScreen({super.key, required this.courseId});

  final String courseId;

  static Route<void> route(String courseId) => MaterialPageRoute(
        builder: (_) => CourseDetailScreen(courseId: courseId),
      );

  @override
  ConsumerState<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen> {
  bool _showDone = true;
  bool _showMissed = true;

  @override
  Widget build(BuildContext context) {
    final course = ref
        .watch(coursesProvider)
        .valueOrNull
        ?.where((c) => c.id == widget.courseId)
        .firstOrNull;
    if (course == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }

    final engine = ref.watch(priorityEngineProvider);
    final all = ref.watch(personalTasksProvider).valueOrNull ?? const [];
    final mine = all.where((t) => t.courseId == course.id).toList();
    final sorted = engine.sortTasks(mine);
    final now = DateTime.now();
    final open = sorted.where((t) => t.statusAt(now) == TaskStatus.open).toList();
    final missed = sorted.where((t) => t.statusAt(now) == TaskStatus.missed).toList();
    final done = sorted.where((t) => t.statusAt(now) == TaskStatus.done).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(course.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (course.isMoodle && course.url != null)
            IconButton(
              tooltip: 'Buka di Moodle',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => MoodleWebScreen.open(context, course.url, title: course.name),
            ),
          if (!course.isMoodle)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'rename'
                  ? showCourseNameSheet(context, ref, course: course)
                  : _confirmDelete(course, mine.length),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Ubah nama')),
                PopupMenuItem(value: 'delete', child: Text('Hapus matkul')),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 104),
        children: [
          _Summary(course: course, total: mine.length, done: done.length),
          if (mine.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: EmptyState(
                icon: Icons.assignment_outlined,
                title: 'Belum ada tugas',
                message: course.isMoodle
                    ? 'Dosen belum membuat tugas di Moodle untuk matkul ini. '
                        'Kamu tetap bisa mencatat tugas sendiri.'
                    : 'Catat tugas untuk matkul ini dan tenggatnya.',
                actions: [
                  FilledButton.icon(
                    onPressed: () =>
                        TaskEditorSheet.show(context, initialCourse: course.name),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Catat tugas'),
                  ),
                ],
              ),
            ),
          if (open.isNotEmpty) ...[
            SectionLabel('Akan datang', count: open.length),
            for (final t in open)
              TaskTile(key: ValueKey(t.id), task: t, now: now, showCourse: false),
          ],
          if (missed.isNotEmpty) ...[
            SectionLabel(
              'Tidak kumpul',
              count: missed.length,
              expanded: _showMissed,
              onToggle: () => setState(() => _showMissed = !_showMissed),
            ),
            if (_showMissed)
              for (final t in missed)
                TaskTile(key: ValueKey(t.id), task: t, now: now, showCourse: false),
          ],
          if (done.isNotEmpty) ...[
            SectionLabel(
              'Selesai',
              count: done.length,
              expanded: _showDone,
              onToggle: () => setState(() => _showDone = !_showDone),
            ),
            if (_showDone)
              for (final t in done)
                TaskTile(key: ValueKey(t.id), task: t, now: now, showCourse: false),
          ],
        ],
      ),
      floatingActionButton: mine.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => TaskEditorSheet.show(context, initialCourse: course.name),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Tugas'),
            ),
    );
  }

  Future<void> _confirmDelete(Course course, int taskCount) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Hapus ${course.name}?'),
        content: Text(
          taskCount == 0
              ? 'Matkul ini belum punya tugas.'
              : '$taskCount tugas di matkul ini tidak ikut terhapus, hanya '
                  'dilepas dari matkul.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.pop(context);
    await ref.read(coursesProvider.notifier).deleteCourse(course);
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.course, required this.total, required this.done});

  final Course course;

  /// Every task in the course, "Tidak kumpul" included.
  final int total;
  final int done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = total == 0 ? 0.0 : done / total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ProgressRing(
                value: progress,
                size: 60,
                stroke: 6,
                child: Text('${(progress * 100).round()}%', style: theme.textTheme.titleSmall),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      total == 0 ? 'Belum ada tugas' : '$done dari $total tugas selesai',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        course.isMoodle
                            ? const SourceBadge.moodle()
                            : const SourceBadge.manual(),
                        if (course.shortName.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              course.shortName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!course.isActive) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Tidak lagi berjalan di Moodle.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
