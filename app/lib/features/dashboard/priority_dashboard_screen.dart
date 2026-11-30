import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../tasks/task_tile.dart';
import 'task_editor_sheet.dart';

/// N1: Offline Personal Task Tracker & Priority Dashboard (< 30s input).
class PriorityDashboardScreen extends ConsumerStatefulWidget {
  const PriorityDashboardScreen({super.key});

  @override
  ConsumerState<PriorityDashboardScreen> createState() =>
      _PriorityDashboardScreenState();
}

class _PriorityDashboardScreenState
    extends ConsumerState<PriorityDashboardScreen> {
  bool _showDone = false;
  bool _showMissed = false;

  PersonalTasksNotifier get _notifier => ref.read(personalTasksProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(personalTasksProvider);
    final tasks = tasksAsync.valueOrNull;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: tasks == null
            ? (tasksAsync.hasError
                ? ErrorState(
                    title: 'Tugas gagal dimuat',
                    error: tasksAsync.error!,
                    onRetry: () => ref.invalidate(personalTasksProvider),
                  )
                : const Center(child: CircularProgressIndicator()))
            : _buildList(context, tasks),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => TaskEditorSheet.show(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Tugas baru'),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<PersonalTask> tasks) {
    final now = DateTime.now();
    // "Tidak kumpul" tasks can't be acted on, so they sit below every open
    // task (newest first, as sorted by the engine) and aren't reorderable.
    final incomplete = tasks.where((t) => t.statusAt(now) == TaskStatus.open).toList();
    final missed = tasks.where((t) => t.statusAt(now) == TaskStatus.missed).toList();
    final done = tasks.where((t) => t.statusAt(now) == TaskStatus.done).toList();
    final manual = incomplete.any((t) => t.manualOrder != null);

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

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _Header(tasks: tasks, now: now)),
        if (tasks.isEmpty)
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
                  onPressed: () => TaskEditorSheet.show(context),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Catat tugas'),
                ),
              ],
            ),
          )
        else ...[
          if (manual)
            SliverToBoxAdapter(
              child: _ManualOrderBanner(onReset: _resetOrder),
            ),
          if (incomplete.isEmpty)
            const SliverToBoxAdapter(child: _AllClear()),
          for (var s = 0; s < sections.length; s++) ...[
            SliverToBoxAdapter(
              child: SectionLabel(
                sections[s].$1,
                count: sections[s].$3.length,
                color: sections[s].$2,
              ),
            ),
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
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 104)),
      ],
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
            borderRadius: BorderRadius.circular(14),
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
  const _Header({required this.tasks, required this.now});

  final List<PersonalTask> tasks;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final activeDays = ref.watch(activeDaysProvider).valueOrNull;

    var overdue = 0;
    var soon = 0;
    var open = 0;
    for (final t in tasks) {
      if (t.statusAt(now) != TaskStatus.open) continue;
      open++;
      final u = DueFormat.urgencyOf(t.dueAt, now: now);
      if (u == Urgency.overdue) overdue++;
      if (u == Urgency.today || u == Urgency.soon) soon++;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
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
                    Text('Tugasmu', style: theme.textTheme.headlineMedium),
                  ],
                ),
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
                    label: '$overdue terlambat',
                    background: urgency.of(Urgency.overdue).background,
                    foreground: urgency.of(Urgency.overdue).foreground,
                  ),
                if (soon > 0)
                  Pill(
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
          ],
        ],
      ),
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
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
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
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
