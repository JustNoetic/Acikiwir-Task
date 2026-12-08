import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../account/account_paywall_sheet.dart';
import '../courses/courses_screen.dart';
import '../tasks/task_tile.dart';
import 'academic_calendar_view.dart';
import 'task_editor_sheet.dart';

enum _DashboardMode { list, schedule }

enum _TaskFilter { all, urgent, moodle, quiz, manual }

/// N1: Offline Personal Task Tracker & Priority Dashboard (< 30s input).
class PriorityDashboardScreen extends ConsumerStatefulWidget {
  const PriorityDashboardScreen({super.key});

  @override
  ConsumerState<PriorityDashboardScreen> createState() =>
      _PriorityDashboardScreenState();
}

class _PriorityDashboardScreenState
    extends ConsumerState<PriorityDashboardScreen> {
  _DashboardMode _mode = _DashboardMode.list;
  _TaskFilter _filter = _TaskFilter.all;
  bool _showSearch = false;
  final _searchController = TextEditingController();
  String _query = '';
  bool _showDone = false;
  bool _showMissed = false;

  PersonalTasksNotifier get _notifier => ref.read(personalTasksProvider.notifier);

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final next = _searchController.text.trim().toLowerCase();
      if (next != _query) setState(() => _query = next);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<PersonalTask> _applyFilter(List<PersonalTask> tasks, DateTime now) {
    return tasks.where((t) {
      if (_query.isNotEmpty) {
        final matchTitle = t.title.toLowerCase().contains(_query);
        final matchCourse = t.course.toLowerCase().contains(_query);
        final matchNotes = t.notes.toLowerCase().contains(_query);
        if (!matchTitle && !matchCourse && !matchNotes) return false;
      }
      return switch (_filter) {
        _TaskFilter.all => true,
        _TaskFilter.urgent => t.statusAt(now) == TaskStatus.open &&
            const {Urgency.overdue, Urgency.today, Urgency.soon}
                .contains(DueFormat.urgencyOf(t.dueAt, now: now)),
        _TaskFilter.moodle => t.isMoodle,
        _TaskFilter.quiz => t.isQuiz,
        _TaskFilter.manual => !t.isMoodle,
      };
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(personalTasksProvider);
    final tasks = tasksAsync.valueOrNull;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 960,
          child: tasks == null
              ? (tasksAsync.hasError
                  ? ErrorState(
                      title: 'Tugas gagal dimuat',
                      error: tasksAsync.error!,
                      onRetry: () => ref.invalidate(personalTasksProvider),
                    )
                  : const Center(child: CircularProgressIndicator()))
              : _buildBody(context, tasks),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          if (!requireWriteAccess(
            context,
            ref,
            reason: 'Aktifkan akun untuk mencatat tugas baru.',
          )) {
            return;
          }
          TaskEditorSheet.show(context);
        },
        icon: Icon(ref.watch(canEditProvider) ? Icons.add_rounded : Icons.lock_outline_rounded),
        label: const Text('Tugas baru'),
      ),
    );
  }

  Widget _buildBody(BuildContext context, List<PersonalTask> allTasks) {
    final now = DateTime.now();
    final account = ref.watch(moodleAccountProvider).valueOrNull;
    final filtered = _applyFilter(allTasks, now);
    final hasActiveFilter = _filter != _TaskFilter.all || _query.isNotEmpty;

    // "Tidak kumpul" tasks can't be acted on, so they sit below every open
    // task (newest first, as sorted by the engine) and aren't reorderable.
    final incomplete = filtered.where((t) => t.statusAt(now) == TaskStatus.open).toList();
    final missed = filtered.where((t) => t.statusAt(now) == TaskStatus.missed).toList();
    final done = filtered.where((t) => t.statusAt(now) == TaskStatus.done).toList();
    final manual = incomplete.any((t) => t.manualOrder != null);
    final canEdit = ref.watch(canEditProvider);
    final canReorder = !hasActiveFilter && canEdit;

    // Sections in display order; each is reorderable on its own.
    final sections = <(String, Color?, List<PersonalTask>)>[];
    final urgency = UrgencyColors.on(context);
    if (manual) {
      sections.add(('Urutan kamu', null, incomplete));
    } else {
      for (final u in [
        Urgency.overdue,
        Urgency.today,
        Urgency.soon,
        Urgency.later,
        Urgency.none,
      ]) {
        final items = incomplete
            .where((t) => DueFormat.urgencyOf(t.dueAt, now: now) == u)
            .toList();
        if (items.isEmpty) continue;
        final color = u == Urgency.overdue ? urgency.of(u).foreground : null;
        sections.add((DueFormat.sectionTitle(u), color, items));
      }
    }

    // newIndex is already adjusted for the removed item (onReorderItem).
    void reorder(int section, int oldIndex, int newIndex) {
      final order = [for (final s in sections) ...s.$3];
      final offset =
          sections.take(section).fold<int>(0, (sum, s) => sum + s.$3.length);
      if (newIndex == oldIndex) return;
      final moved = order.removeAt(offset + oldIndex);
      order.insert(offset + newIndex, moved);
      _notifier.updateManualOrder([...order, ...missed, ...done]);
    }

    final hasMoodle = allTasks.any((t) => t.isMoodle);
    final hasQuizzes = allTasks.any((t) => t.isQuiz);

    return RefreshIndicator(
      onRefresh: () async {
        if (account != null && canEdit) await syncMoodleWithFeedback(context, ref);
      },
      notificationPredicate: (_) => account != null && canEdit,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: _Header(
              tasks: allTasks,
              now: now,
              searchOpen: _showSearch,
              onToggleSearch: () {
                setState(() {
                  _showSearch = !_showSearch;
                  if (!_showSearch) _searchController.clear();
                });
              },
            ),
          ),
          if (allTasks.isNotEmpty)
            SliverToBoxAdapter(
              child: _ControlsBar(
                mode: _mode,
                onModeChanged: (m) => setState(() => _mode = m),
                showSearch: _showSearch,
                searchController: _searchController,
                filter: _filter,
                onFilterChanged: (f) => setState(() => _filter = f),
                hasMoodle: hasMoodle,
                hasQuizzes: hasQuizzes,
              ),
            ),
          if (allTasks.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.edit_note_rounded,
                title: 'Belum ada tugas',
                message:
                    'Catat tugas pertamamu: cukup judul dan tenggat. '
                    'Pengingat H-3 dan H-1 dipasang otomatis.',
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
                      TaskEditorSheet.show(context);
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Catat tugas'),
                  ),
                ],
              ),
            )
          else if (_mode == _DashboardMode.schedule)
            SliverToBoxAdapter(
              child: AcademicCalendarView(tasks: filtered, now: now),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.filter_list_off_rounded,
                title: 'Tidak ada tugas yang cocok',
                message: 'Ubah kata kunci pencarian atau pilih filter lain.',
                actions: [
                  FilledButton.tonalIcon(
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _filter = _TaskFilter.all);
                    },
                    icon: const Icon(Icons.clear_all_rounded),
                    label: const Text('Reset filter'),
                  ),
                ],
              ),
            )
          else ...[
            if (manual && canReorder)
              SliverToBoxAdapter(
                child: _ManualOrderBanner(onReset: _resetOrder),
              ),
            if (incomplete.isEmpty && !hasActiveFilter)
              const SliverToBoxAdapter(child: _AllClear()),
            for (var s = 0; s < sections.length; s++) ...[
              SliverToBoxAdapter(
                child: SectionLabel(
                  sections[s].$1,
                  count: sections[s].$3.length,
                  color: sections[s].$2,
                ),
              ),
              if (canReorder)
                SliverReorderableList(
                  itemCount: sections[s].$3.length,
                  onReorderItem: (a, b) => reorder(s, a, b),
                  proxyDecorator: _liftWhileDragging,
                  itemBuilder: (context, i) {
                    final task = sections[s].$3[i];
                    return ReorderableDelayedDragStartListener(
                      key: ValueKey(task.id),
                      index: i,
                      child: TaskTile(task: task, now: now),
                    );
                  },
                )
              else
                SliverList.builder(
                  itemCount: sections[s].$3.length,
                  itemBuilder: (context, i) {
                    final task = sections[s].$3[i];
                    return TaskTile(key: ValueKey(task.id), task: task, now: now);
                  },
                ),
            ],
            if (missed.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionLabel(
                  'Tidak kumpul',
                  count: missed.length,
                  expanded: _showMissed,
                  onToggle: () => setState(() => _showMissed = !_showMissed),
                ),
              ),
              if (_showMissed)
                SliverList.builder(
                  itemCount: missed.length,
                  itemBuilder: (context, i) {
                    final task = missed[i];
                    return TaskTile(key: ValueKey(task.id), task: task, now: now);
                  },
                ),
            ],
            if (done.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionLabel(
                  'Selesai',
                  count: done.length,
                  expanded: _showDone,
                  onToggle: () => setState(() => _showDone = !_showDone),
                ),
              ),
              if (_showDone)
                SliverList.builder(
                  itemCount: done.length,
                  itemBuilder: (context, i) {
                    final task = done[i];
                    return TaskTile(key: ValueKey(task.id), task: task, now: now);
                  },
                ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 104)),
          ],
        ],
      ),
    );
  }

  Widget _liftWhileDragging(Widget child, int index, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeOut.transform(animation.value);
        return Transform.scale(
          scale: lerpDouble(1, 1.02, t),
          child: Material(
            color: Colors.transparent,
            elevation: lerpDouble(0, 8, t)!,
            shadowColor: Colors.black38,
            borderRadius: BorderRadius.circular(18),
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  Future<void> _resetOrder() async {
    await _notifier.resetToAutomaticOrder();
    if (!mounted) return;
    showAppSnack(context, 'Tugas kembali diurutkan berdasarkan tenggat.');
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.tasks,
    required this.now,
    required this.searchOpen,
    required this.onToggleSearch,
  });

  final List<PersonalTask> tasks;
  final DateTime now;
  final bool searchOpen;
  final VoidCallback onToggleSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final activeDays = ref.watch(activeDaysProvider).valueOrNull;
    final moodleAccount = ref.watch(moodleAccountProvider).valueOrNull;
    final syncing = ref.watch(moodleSyncingProvider);

    var overdue = 0;
    var soon = 0;
    var open = 0;
    var done = 0;
    for (final t in tasks) {
      final status = t.statusAt(now);
      if (status == TaskStatus.done) {
        done++;
        continue;
      }
      if (status != TaskStatus.open) continue;
      open++;
      final u = DueFormat.urgencyOf(t.dueAt, now: now);
      if (u == Urgency.overdue) overdue++;
      if (u == Urgency.today || u == Urgency.soon) soon++;
    }
    final total = tasks.length;
    final completionRatio = total == 0 ? 0.0 : done / total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DueFormat.longDate(now),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text('Manajemen Tugas', style: theme.textTheme.headlineMedium),
                  ],
                ),
              ),
              if (tasks.isNotEmpty)
                IconButton(
                  tooltip: searchOpen ? 'Tutup pencarian' : 'Cari tugas',
                  icon: Icon(searchOpen ? Icons.search_off_rounded : Icons.search_rounded),
                  onPressed: onToggleSearch,
                ),
              if (moodleAccount != null)
                syncing
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Sinkronkan Moodle',
                        icon: const Icon(Icons.sync_rounded),
                        onPressed: () => syncMoodleWithFeedback(context, ref),
                      ),
              IconButton(
                tooltip: 'Tentang penyimpanan',
                icon: const Icon(Icons.offline_pin_outlined),
                onPressed: () => showAppSnack(
                  context,
                  'Tugas pribadi tersimpan terenkripsi di HP ini dan bisa dipakai tanpa internet.',
                ),
              ),
            ],
          ),
          if (tasks.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (overdue > 0)
                  Pill(
                    icon: Icons.warning_amber_rounded,
                    label: '$overdue terlambat',
                    background: urgency.of(Urgency.overdue).background,
                    foreground: urgency.of(Urgency.overdue).foreground,
                  ),
                if (soon > 0)
                  Pill(
                    icon: Icons.schedule_rounded,
                    label: '$soon dalam 3 hari',
                    background: urgency.of(Urgency.soon).background,
                    foreground: urgency.of(Urgency.soon).foreground,
                  ),
                if (overdue == 0 && soon == 0)
                  Pill(
                    label: open == 0 ? 'Semua beres' : 'Belum ada yang mendesak',
                    icon: Icons.check_rounded,
                    background: urgency.of(Urgency.later).background,
                    foreground: urgency.of(Urgency.later).foreground,
                  ),
                if (activeDays != null && activeDays > 0)
                  Pill(
                    label: '$activeDays hari aktif',
                    icon: Icons.local_fire_department_outlined,
                    background: scheme.secondaryContainer,
                    foreground: scheme.onSecondaryContainer,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  open == 0
                                      ? 'Semua target selesai'
                                      : '$open tugas aktif · $done/$total selesai',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${(completionRatio * 100).round()}%',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: completionRatio,
                              minHeight: 6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ControlsBar extends StatelessWidget {
  const _ControlsBar({
    required this.mode,
    required this.onModeChanged,
    required this.showSearch,
    required this.searchController,
    required this.filter,
    required this.onFilterChanged,
    required this.hasMoodle,
    required this.hasQuizzes,
  });

  final _DashboardMode mode;
  final ValueChanged<_DashboardMode> onModeChanged;
  final bool showSearch;
  final TextEditingController searchController;
  final _TaskFilter filter;
  final ValueChanged<_TaskFilter> onFilterChanged;
  final bool hasMoodle;
  final bool hasQuizzes;

  @override
  Widget build(BuildContext context) {
    final filterItems = <(_TaskFilter, String, IconData?)>[
      (_TaskFilter.all, 'Semua', null),
      (_TaskFilter.urgent, 'Mendesak', Icons.bolt_rounded),
      if (hasMoodle) (_TaskFilter.moodle, 'Moodle', Icons.cloud_download_outlined),
      if (hasQuizzes) (_TaskFilter.quiz, 'Kuis', Icons.quiz_outlined),
      if (hasMoodle) (_TaskFilter.manual, 'Manual', Icons.edit_outlined),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SegmentedButton<_DashboardMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: _DashboardMode.list,
                icon: Icon(Icons.view_agenda_outlined, size: 18),
                label: Text('Daftar'),
              ),
              ButtonSegment(
                value: _DashboardMode.schedule,
                icon: Icon(Icons.calendar_month_outlined, size: 18),
                label: Text('Jadwal'),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => onModeChanged(s.first),
          ),
        ),
        AnimatedCollapsible(
          expanded: showSearch,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: searchController,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Cari judul, matkul, atau catatan…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Bersihkan',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: searchController.clear,
                      ),
              ),
            ),
          ),
        ),
        if (filterItems.length > 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: FilterPillBar<_TaskFilter>(
              items: filterItems,
              selected: filter,
              onSelected: onFilterChanged,
            ),
          ),
      ],
    );
  }
}

class _ManualOrderBanner extends StatelessWidget {
  const _ManualOrderBanner({required this.onReset});

  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(Icons.drag_indicator_rounded,
                size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Urutan diatur manual. Tugas baru diselipkan sesuai tenggat.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: onReset, child: const Text('Otomatis')),
          ],
        ),
      ),
    );
  }
}

class _AllClear extends StatelessWidget {
  const _AllClear();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(Icons.celebration_outlined, color: theme.colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Semua tugas beres. Waktunya istirahat sebentar.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
