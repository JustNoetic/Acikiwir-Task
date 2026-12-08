import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/course.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../account/account_paywall_sheet.dart';
import '../dashboard/task_editor_sheet.dart';
import '../moodle/moodle_web_screen.dart';
import '../tasks/task_tile.dart';
import 'courses_screen.dart';

enum _CourseTaskFilter { all, assign, quiz }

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
  _CourseTaskFilter _filter = _CourseTaskFilter.all;

  @override
  Widget build(BuildContext context) {
    final coursesAsync = ref.watch(coursesProvider);
    final courses = coursesAsync.valueOrNull;

    if (courses == null) {
      return Scaffold(
        appBar: AppBar(),
        body: coursesAsync.hasError
            ? ErrorState(
                title: 'Matkul gagal dimuat',
                error: coursesAsync.error!,
                onRetry: () => ref.invalidate(coursesProvider),
              )
            : const Center(child: CircularProgressIndicator()),
      );
    }

    final course = courses.where((c) => c.id == widget.courseId).firstOrNull;
    if (course == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.school_outlined,
          title: 'Matkul tidak ditemukan',
          message: 'Mata kuliah ini mungkin sudah dihapus.',
          actions: [
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Kembali'),
            ),
          ],
        ),
      );
    }

    final engine = ref.watch(priorityEngineProvider);
    final account = ref.watch(moodleAccountProvider).valueOrNull;
    final canEdit = ref.watch(canEditProvider);
    final all = ref.watch(personalTasksProvider).valueOrNull ?? const [];
    final mine = all.where((t) => t.courseId == course.id).toList();
    final hasQuizzes = mine.any((t) => t.isQuiz);

    final visible = mine.where((t) => switch (_filter) {
          _CourseTaskFilter.all => true,
          _CourseTaskFilter.assign => !t.isQuiz,
          _CourseTaskFilter.quiz => t.isQuiz,
        });
    final sorted = engine.sortTasks(visible.toList());
    final now = DateTime.now();
    final open = sorted.where((t) => t.statusAt(now) == TaskStatus.open).toList();
    final missed = sorted.where((t) => t.statusAt(now) == TaskStatus.missed).toList();
    final done = sorted.where((t) => t.statusAt(now) == TaskStatus.done).toList();

    final totalDone = mine.where((t) => t.statusAt(now) == TaskStatus.done).length;
    final totalOpen = mine.where((t) => t.statusAt(now) == TaskStatus.open).length;
    final totalMissed = mine.where((t) => t.statusAt(now) == TaskStatus.missed).length;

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
              onSelected: (v) {
                if (!requireWriteAccess(
                  context,
                  ref,
                  reason: 'Aktifkan akun untuk mengubah atau menghapus matkul.',
                )) {
                  return;
                }
                if (v == 'rename') {
                  showCourseNameSheet(context, ref, course: course);
                } else {
                  _confirmDelete(course, mine.length);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Ubah nama')),
                PopupMenuItem(value: 'delete', child: Text('Hapus matkul')),
              ],
            ),
        ],
      ),
      body: ResponsiveCenter(
        maxWidth: 920,
        child: RefreshIndicator(
          onRefresh: () async {
            if (course.isMoodle && account != null && canEdit) {
              await syncMoodleWithFeedback(context, ref);
            }
          },
          notificationPredicate: (_) => course.isMoodle && account != null && canEdit,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 104),
            children: [
              _Summary(
                course: course,
                total: mine.length,
                done: totalDone,
                open: totalOpen,
                missed: totalMissed,
              ),
              if (hasQuizzes) ...[
                const SizedBox(height: 12),
                FilterPillBar<_CourseTaskFilter>(
                  items: const [
                    (_CourseTaskFilter.all, 'Semua', null),
                    (_CourseTaskFilter.assign, 'Tugas', Icons.assignment_outlined),
                    (_CourseTaskFilter.quiz, 'Kuis', Icons.quiz_outlined),
                  ],
                  selected: _filter,
                  onSelected: (f) => setState(() => _filter = f),
                ),
              ],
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
                        onPressed: () {
                          if (!requireWriteAccess(
                            context,
                            ref,
                            reason: 'Aktifkan akun untuk mencatat tugas baru.',
                          )) {
                            return;
                          }
                          TaskEditorSheet.show(context, initialCourse: course.name);
                        },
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
                AnimatedCollapsible(
                  expanded: _showMissed,
                  child: Column(
                    children: [
                      for (final t in missed)
                        TaskTile(key: ValueKey(t.id), task: t, now: now, showCourse: false),
                    ],
                  ),
                ),
              ],
              if (done.isNotEmpty) ...[
                SectionLabel(
                  'Selesai',
                  count: done.length,
                  expanded: _showDone,
                  onToggle: () => setState(() => _showDone = !_showDone),
                ),
                AnimatedCollapsible(
                  expanded: _showDone,
                  child: Column(
                    children: [
                      for (final t in done)
                        TaskTile(key: ValueKey(t.id), task: t, now: now, showCourse: false),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      floatingActionButton: mine.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                if (!requireWriteAccess(
                  context,
                  ref,
                  reason: 'Aktifkan akun untuk mencatat tugas baru.',
                )) {
                  return;
                }
                TaskEditorSheet.show(context, initialCourse: course.name);
              },
              icon: Icon(canEdit ? Icons.add_rounded : Icons.lock_outline_rounded),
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
  const _Summary({
    required this.course,
    required this.total,
    required this.done,
    required this.open,
    required this.missed,
  });

  final Course course;

  /// Every task in the course, "Tidak kumpul" included.
  final int total;
  final int done;
  final int open;
  final int missed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final progress = total == 0 ? 0.0 : done / total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ProgressRing(
                    value: progress,
                    size: 62,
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
              if (total > 0) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (open > 0)
                      Pill(
                        label: '$open aktif',
                        background: urgency.of(Urgency.soon).background,
                        foreground: urgency.of(Urgency.soon).foreground,
                      ),
                    if (done > 0)
                      Pill(
                        label: '$done selesai',
                        background: urgency.of(Urgency.later).background,
                        foreground: urgency.of(Urgency.later).foreground,
                      ),
                    if (missed > 0)
                      Pill(
                        label: '$missed tidak kumpul',
                        background: urgency.of(Urgency.none).background,
                        foreground: urgency.of(Urgency.none).foreground,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
