import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/course.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../../services/moodle/moodle_account_store.dart';
import '../../services/moodle/moodle_client.dart';
import 'course_detail_screen.dart';
import 'moodle_login_sheet.dart';

/// Runs a Moodle sync and reports the outcome in a snackbar.
Future<void> syncMoodleWithFeedback(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    final r = await ref.read(moodleAccountProvider.notifier).sync();
    final parts = [
      if (r.newTasks > 0) '${r.newTasks} tugas baru',
      if (r.updatedTasks > 0) '${r.updatedTasks} diperbarui',
    ];
    say(parts.isEmpty ? 'Sudah terbaru.' : 'Sinkron selesai: ${parts.join(', ')}.');
  } on MoodleException catch (e) {
    say(e.friendly);
  } catch (e) {
    say(friendlyError(e));
  }
}

/// Per-course numbers shown on cards and the detail header.
///
/// "Tidak kumpul" tasks count toward the total but never toward the
/// next-due pill: nothing can be done about them any more.
class CourseStats {
  CourseStats(this.open, this.missed, this.done);

  final List<PersonalTask> open;
  final List<PersonalTask> missed;
  final List<PersonalTask> done;

  int get total => open.length + missed.length + done.length;

  /// Earliest deadline among open tasks (late ones included).
  DateTime? get nextDue {
    DateTime? best;
    for (final t in open) {
      final d = t.dueAt;
      if (d != null && (best == null || d.isBefore(best))) best = d;
    }
    return best;
  }

  static Map<String, CourseStats> of(List<PersonalTask> tasks, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final map = <String, CourseStats>{};
    for (final t in tasks) {
      final id = t.courseId;
      if (id == null) continue;
      final s = map.putIfAbsent(id, () => CourseStats([], [], []));
      switch (t.statusAt(at)) {
        case TaskStatus.open:
          s.open.add(t);
        case TaskStatus.missed:
          s.missed.add(t);
        case TaskStatus.done:
          s.done.add(t);
      }
    }
    return map;
  }
}

class CoursesScreen extends ConsumerWidget {
  const CoursesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coursesAsync = ref.watch(coursesProvider);
    final courses = coursesAsync.valueOrNull;
    final tasks = ref.watch(personalTasksProvider).valueOrNull ?? const [];
    final account = ref.watch(moodleAccountProvider).valueOrNull;
    final stats = CourseStats.of(tasks);

    final active = [...?courses?.where((c) => c.isActive)]
      ..sort((a, b) {
        // Courses with something due soonest first, then by name.
        final da = stats[a.id]?.nextDue;
        final db = stats[b.id]?.nextDue;
        if (da != null && db != null) return da.compareTo(db);
        if (da != null) return -1;
        if (db != null) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final inactive = [...?courses?.where((c) => !c.isActive)];

    Widget body;
    if (courses == null) {
      body = coursesAsync.hasError
          ? ErrorState(
              title: 'Matkul gagal dimuat',
              error: coursesAsync.error!,
              onRetry: () => ref.invalidate(coursesProvider),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      body = RefreshIndicator(
        onRefresh: () async {
          if (account != null) await syncMoodleWithFeedback(context, ref);
        },
        notificationPredicate: (_) => account != null,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(child: _Header()),
            SliverToBoxAdapter(child: _MoodleStrip(account: account)),
            if (courses.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.school_outlined,
                  title: 'Belum ada matkul',
                  message: account == null
                      ? 'Hubungkan Moodle untuk mengambil matkul semester ini, '
                          'atau tambahkan sendiri.'
                      : 'Moodle belum menampilkan matkul yang sedang berjalan. '
                          'Kamu tetap bisa menambahkannya sendiri.',
                  actions: [
                    OutlinedButton.icon(
                      onPressed: () => showCourseNameSheet(context, ref),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Tambah manual'),
                    ),
                  ],
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: SectionLabel('Semester ini', count: active.length),
              ),
              SliverList.builder(
                itemCount: active.length,
                itemBuilder: (context, i) =>
                    _CourseCard(course: active[i], stats: stats[active[i].id]),
              ),
              if (inactive.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: SectionLabel('Sudah tidak aktif', count: inactive.length),
                ),
                SliverList.builder(
                  itemCount: inactive.length,
                  itemBuilder: (context, i) =>
                      _CourseCard(course: inactive[i], stats: stats[inactive[i].id]),
                ),
              ],
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 104)),
          ],
        ),
      );
    }

    return Scaffold(
      body: SafeArea(bottom: false, child: body),
      floatingActionButton: courses == null || courses.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showCourseNameSheet(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Matkul'),
            ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mata kuliah',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text('Matkul', style: theme.textTheme.headlineMedium),
        ],
      ),
    );
  }
}

/// Connect prompt, or the connected account with last-sync time and a
/// sync button.
class _MoodleStrip extends ConsumerWidget {
  const _MoodleStrip({required this.account});

  final MoodleAccount? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final syncing = ref.watch(moodleSyncingProvider);
    final acc = account;

    if (acc == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.cloud_download_outlined, color: scheme.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Ambil dari Moodle UNAI', style: theme.textTheme.titleMedium),
                          Text(
                            'Matkul, tugas, dan tenggat masuk otomatis.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    onPressed: () => showMoodleLoginSheet(context),
                    child: const Text('Hubungkan Moodle'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final last = acc.lastSyncAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: Row(
        children: [
          Icon(Icons.cloud_done_outlined, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              syncing
                  ? 'Menyinkronkan dengan Moodle…'
                  : 'Moodle · ${last == null ? 'belum sinkron' : 'sinkron ${DueFormat.ago(last)}'}',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          syncing
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton(
                  tooltip: 'Sinkronkan sekarang',
                  icon: const Icon(Icons.sync_rounded),
                  onPressed: () => syncMoodleWithFeedback(context, ref),
                ),
        ],
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course, required this.stats});

  final Course course;
  final CourseStats? stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final open = stats?.open.length ?? 0;
    final done = stats?.done.length ?? 0;
    final total = stats?.total ?? 0;
    final next = stats?.nextDue;
    final urgency = DueFormat.urgencyOf(next);
    final tone = UrgencyColors.on(context).of(urgency);

    final summary = total == 0
        ? 'Belum ada tugas'
        : done == total
            ? 'Semua selesai'
            : [if (open > 0) '$open aktif', '$done/$total selesai'].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Card(
        child: InkWell(
          onTap: () => Navigator.of(context).push(CourseDetailScreen.route(course.id)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: course.isActive ? null : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          course.isMoodle
                              ? const SourceBadge.moodle(compact: true)
                              : const SourceBadge.manual(compact: true),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (next != null) ...[
                  const SizedBox(width: 12),
                  Pill(
                    label: DueFormat.countdown(next),
                    background: tone.background,
                    foreground: tone.foreground,
                  ),
                ] else
                  Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Create (or rename, when [course] is given) a manual course.
Future<void> showCourseNameSheet(BuildContext context, WidgetRef ref, {Course? course}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CourseNameSheet(course: course),
  );
}

class _CourseNameSheet extends ConsumerStatefulWidget {
  const _CourseNameSheet({this.course});

  final Course? course;

  @override
  ConsumerState<_CourseNameSheet> createState() => _CourseNameSheetState();
}

class _CourseNameSheetState extends ConsumerState<_CourseNameSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.course?.name ?? '')..addListener(() => setState(() {}));
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    final courses = ref.read(coursesProvider).valueOrNull ?? const [];
    final clash = courses.any((c) =>
        c.id != widget.course?.id && c.name.toLowerCase() == name.toLowerCase());
    if (clash) {
      setState(() => _error = 'Matkul dengan nama ini sudah ada.');
      return;
    }
    setState(() => _saving = true);
    final notifier = ref.read(coursesProvider.notifier);
    if (widget.course == null) {
      await notifier.addCourse(name);
    } else {
      await notifier.renameCourse(widget.course!, name);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.course != null;
    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            title: editing ? 'Ubah nama matkul' : 'Matkul baru',
            subtitle: editing
                ? null
                : 'Untuk matkul yang tidak ada di Moodle, atau kalau kamu belum '
                    'menghubungkan Moodle.',
          ),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              hintText: 'Mis. "Pemrograman Mobile"',
              prefixIcon: const Icon(Icons.school_outlined),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _name.text.trim().isEmpty || _saving ? null : _save,
            child: Text(editing ? 'Simpan' : 'Tambah matkul'),
          ),
        ],
      ),
    );
  }
}
