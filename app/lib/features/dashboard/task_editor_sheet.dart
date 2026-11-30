import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/deadline_picker.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../tasks/moodle_task_sheet.dart';

/// Quick-add (and edit) sheet. Built for the < 30 s capture goal: title is
/// focused immediately, course and deadline are one tap each.
class TaskEditorSheet extends ConsumerStatefulWidget {
  const TaskEditorSheet({
    super.key,
    this.task,
    this.initialCourse = '',
    required this.messenger,
  });

  final PersonalTask? task;
  final String initialCourse;
  final ScaffoldMessengerState messenger;

  /// Opens the editor for a new or manual task, or the read-only detail
  /// sheet for a task imported from Moodle.
  static Future<void> show(
    BuildContext context, {
    PersonalTask? task,
    String initialCourse = '',
  }) {
    if (task != null && task.isMoodle) return MoodleTaskSheet.show(context, task);
    final messenger = ScaffoldMessenger.of(context);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => TaskEditorSheet(
        task: task,
        initialCourse: initialCourse,
        messenger: messenger,
      ),
    );
  }

  @override
  ConsumerState<TaskEditorSheet> createState() => _TaskEditorSheetState();
}

class _TaskEditorSheetState extends ConsumerState<TaskEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _course;
  DateTime? _due;
  bool _saving = false;

  bool get _editing => widget.task != null;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _title = TextEditingController(text: task?.title ?? '')
      ..addListener(() => setState(() {}));
    _course = TextEditingController(text: task?.course ?? widget.initialCourse)
      ..addListener(() => setState(() {}));
    _due = task != null ? task.dueAt : DeadlinePicker.defaultDue();
  }

  @override
  void dispose() {
    _title.dispose();
    _course.dispose();
    super.dispose();
  }

  /// Active courses, the ones used most recently first.
  List<String> _courseChoices() {
    final courses = ref.watch(coursesProvider).valueOrNull ?? const [];
    final tasks = ref.read(personalTasksProvider).valueOrNull ?? const [];
    final lastUsed = <String, DateTime>{};
    for (final t in tasks) {
      final id = t.courseId;
      if (id == null) continue;
      final prev = lastUsed[id];
      if (prev == null || t.updatedAt.isAfter(prev)) lastUsed[id] = t.updatedAt;
    }
    final active = courses.where((c) => c.isActive).toList()
      ..sort((a, b) {
        final ua = lastUsed[a.id];
        final ub = lastUsed[b.id];
        if (ua != null && ub != null) return ub.compareTo(ua);
        if (ua != null) return -1;
        if (ub != null) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return [for (final c in active.take(10)) c.name];
  }

  String _reminderHint() {
    final due = _due;
    if (due == null) return 'Tanpa tenggat, tidak ada pengingat.';
    final reminders = ref.read(priorityEngineProvider).computeReminders(due);
    if (reminders.isEmpty) return 'Tenggat terlalu dekat untuk pengingat.';
    return 'Pengingat ${reminders.map((r) => r.slot.label).join(' dan ')} akan muncul.';
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty || _saving) return;
    setState(() => _saving = true);
    final notifier = ref.read(personalTasksProvider.notifier);
    try {
      if (_editing) {
        await notifier.updateTask(
          widget.task!,
          title: title,
          course: _course.text,
          dueAt: _due,
        );
      } else {
        await notifier.addTask(title: title, course: _course.text, dueAt: _due);
      }
      if (!mounted) return;
      Navigator.pop(context);
      widget.messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(_editing ? 'Perubahan disimpan' : 'Tugas dicatat'),
        ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      widget.messenger.showSnackBar(
        SnackBar(content: Text('Gagal menyimpan. ${friendlyError(e)}')),
      );
    }
  }

  Future<void> _delete() async {
    final task = widget.task!;
    final notifier = ref.read(personalTasksProvider.notifier);
    Navigator.pop(context);
    await notifier.deleteTask(task);
    widget.messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Tugas dihapus'),
        action: SnackBarAction(
          label: 'Urungkan',
          onPressed: () => notifier.restoreTask(task),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final courses = _courseChoices()
        .where((c) => c.toLowerCase() != _course.text.trim().toLowerCase())
        .toList();

    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            title: _editing ? 'Ubah tugas' : 'Tugas baru',
            trailing: _editing
                ? IconButton(
                    tooltip: 'Hapus tugas',
                    onPressed: _delete,
                    icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
                  )
                : null,
          ),
          TextField(
            controller: _title,
            autofocus: !_editing,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
            decoration: const InputDecoration(hintText: 'Mau ngerjain apa?'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _course,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: const InputDecoration(
              hintText: 'Mata kuliah (opsional)',
              prefixIcon: Icon(Icons.school_outlined),
            ),
          ),
          if (courses.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: courses.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) => ActionChip(
                  label: Text(courses[i]),
                  onPressed: () {
                    _course.text = courses[i];
                    _course.selection =
                        TextSelection.collapsed(offset: courses[i].length);
                  },
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text('Tenggat', style: theme.textTheme.labelLarge),
          const SizedBox(height: 10),
          DeadlinePicker(value: _due, onChanged: (v) => setState(() => _due = v)),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.notifications_none_rounded,
                  size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _reminderHint(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _title.text.trim().isEmpty || _saving ? null : _save,
            child: Text(_saving
                ? 'Menyimpan…'
                : _editing
                    ? 'Simpan perubahan'
                    : 'Simpan'),
          ),
        ],
      ),
    );
  }
}
