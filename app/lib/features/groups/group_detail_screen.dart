import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/deadline_picker.dart';
import '../../domain/models/group.dart';
import '../../providers.dart';

/// One group's board: progress, members and shared tasks.
class GroupDetailScreen extends ConsumerStatefulWidget {
  const GroupDetailScreen({super.key, required this.groupId});

  final String groupId;

  static Route<void> route(String groupId) => MaterialPageRoute(
        builder: (_) => GroupDetailScreen(groupId: groupId),
      );

  @override
  ConsumerState<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends ConsumerState<GroupDetailScreen> {
  bool _showDone = true;
  String _memberFilter = '__all__';

  @override
  Widget build(BuildContext context) {
    final groupsAsync = ref.watch(groupsProvider);
    final groups = groupsAsync.valueOrNull;

    if (groups == null) {
      return Scaffold(
        appBar: AppBar(),
        body: groupsAsync.hasError
            ? ErrorState(
                title: 'Kelompok gagal dimuat',
                error: groupsAsync.error!,
                onRetry: () => ref.invalidate(groupsProvider),
              )
            : const Center(child: CircularProgressIndicator()),
      );
    }

    final group = groups.where((g) => g.id == widget.groupId).firstOrNull;
    if (group == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.groups_outlined,
          title: 'Kelompok tidak ditemukan',
          message: 'Kamu sudah keluar dari kelompok ini atau kelompok telah dihapus.',
          actions: [
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Kembali'),
            ),
          ],
        ),
      );
    }

    final tasksAsync = ref.watch(groupTasksProvider(widget.groupId));
    final members = ref.watch(groupMembersProvider(widget.groupId)).valueOrNull ?? const [];
    final names = {for (final m in members) m.memberId: m.displayName};
    final tasks = tasksAsync.valueOrNull;

    final filtered = tasks?.where((t) {
      if (_memberFilter == '__all__') return true;
      if (_memberFilter == '__unassigned__') return t.assigneeId.isEmpty;
      return t.assigneeId == _memberFilter;
    }).toList();

    final open = [...?filtered?.where((t) => !t.isCompleted)]
      ..sort((a, b) {
        if (a.dueAt == null && b.dueAt == null) return a.title.compareTo(b.title);
        if (a.dueAt == null) return 1;
        if (b.dueAt == null) return -1;
        return a.dueAt!.compareTo(b.dueAt!);
      });
    final done = [...?filtered?.where((t) => t.isCompleted)]
      ..sort((a, b) => (b.completedAt ?? DateTime(0)).compareTo(a.completedAt ?? DateTime(0)));

    void toggle(GroupTask t) =>
        ref.read(groupsProvider.notifier).toggleGroupTask(group, t);

    final memberFilters = <(String, String, IconData?)>[
      ('__all__', 'Semua', null),
      if (tasks != null && tasks.any((t) => t.assigneeId.isEmpty))
        ('__unassigned__', 'Belum ada PJ', Icons.person_off_outlined),
      for (final m in members) (m.memberId, m.displayName, null),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(group.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Undang anggota',
            icon: const Icon(Icons.person_add_alt_rounded),
            onPressed: () => _showInvite(context, group),
          ),
          PopupMenuButton<String>(
            tooltip: 'Lainnya',
            onSelected: (value) {
              switch (value) {
                case 'rename':
                  _showRenameDialog(context, group);
                case 'leave':
                  _confirmLeave(context, group);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'rename',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Ubah nama kelompok'),
                ),
              ),
              PopupMenuItem(
                value: 'leave',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout_rounded, color: Theme.of(context).colorScheme.error),
                  title: Text(
                    'Keluar dari kelompok',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ResponsiveCenter(
        maxWidth: 920,
        child: tasks == null
            ? (tasksAsync.hasError
                ? ErrorState(
                    title: 'Tugas kelompok gagal dimuat',
                    error: tasksAsync.error!,
                    onRetry: () => ref.invalidate(groupTasksProvider(widget.groupId)),
                  )
                : const Center(child: CircularProgressIndicator()))
            : ListView(
                padding: const EdgeInsets.only(bottom: 104),
                children: [
                  _SummaryCard(
                    total: tasks.length,
                    done: tasks.where((t) => t.isCompleted).length,
                    members: members,
                    onInvite: () => _showInvite(context, group),
                  ),
                  if (tasks.isNotEmpty && memberFilters.length > 2) ...[
                    const SizedBox(height: 12),
                    FilterPillBar<String>(
                      items: memberFilters,
                      selected: _memberFilter,
                      onSelected: (v) => setState(() => _memberFilter = v),
                    ),
                  ],
                  if (tasks.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 32),
                      child: EmptyState(
                        icon: Icons.assignment_outlined,
                        title: 'Belum ada tugas kelompok',
                        message:
                            'Pecah tugas besar jadi bagian kecil dan tentukan PJ-nya. '
                            'Semua anggota melihat progres yang sama.',
                        actions: [
                          FilledButton.icon(
                            onPressed: () => _editTask(context, group),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Tambah tugas'),
                          ),
                        ],
                      ),
                    )
                  else if (open.isEmpty && done.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: EmptyState(
                        icon: Icons.filter_list_off_rounded,
                        title: 'Belum ada tugas untuk filter ini',
                        message: 'Pilih anggota lain atau tampilkan semua tugas kelompok.',
                        actions: [
                          FilledButton.tonal(
                            onPressed: () => setState(() => _memberFilter = '__all__'),
                            child: const Text('Tampilkan semua'),
                          ),
                        ],
                      ),
                    ),
                  if (open.isNotEmpty) ...[
                    SectionLabel('Belum selesai', count: open.length),
                    for (final t in open)
                      _GroupTaskTile(
                        key: ValueKey(t.id),
                        task: t,
                        assigneeName: _assigneeName(t, names),
                        onToggle: () => toggle(t),
                        onOpen: () => _editTask(context, group, task: t),
                        onDelete: () => _deleteTask(context, group, t),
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
                            _GroupTaskTile(
                              key: ValueKey(t.id),
                              task: t,
                              assigneeName: _assigneeName(t, names),
                              onToggle: () => toggle(t),
                              onOpen: () => _editTask(context, group, task: t),
                              onDelete: () => _deleteTask(context, group, t),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
      ),
      floatingActionButton: tasks == null || tasks.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _editTask(context, group),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Tugas kelompok'),
            ),
    );
  }

  /// PJ is stored as a member id; older tasks may hold a typed name.
  static String? _assigneeName(GroupTask t, Map<String, String> names) {
    if (t.assigneeId.isEmpty) return null;
    return names[t.assigneeId] ?? t.assigneeId;
  }

  void _editTask(BuildContext context, TaskGroup group, {GroupTask? task}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _GroupTaskEditorSheet(group: group, task: task),
    );
  }

  Future<bool> _confirmDeleteTask(BuildContext context, GroupTask task) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus tugas kelompok?'),
        content: Text('Tugas "${task.title}" akan dihapus untuk semua anggota kelompok.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteTask(BuildContext context, TaskGroup group, GroupTask task) async {
    await ref.read(groupsProvider.notifier).deleteGroupTask(group, task);
    if (context.mounted) showAppSnack(context, 'Tugas "${task.title}" dihapus.');
  }

  Future<void> _showRenameDialog(BuildContext context, TaskGroup group) async {
    final controller = TextEditingController(text: group.name);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ubah nama kelompok'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Nama kelompok'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (next == null || next.isEmpty) return;
    await ref.read(groupsProvider.notifier).renameGroup(group, next);
  }

  Future<void> _confirmLeave(BuildContext context, TaskGroup group) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Keluar dari ${group.name}?'),
        content: const Text(
          'Kelompok ini akan dihapus dari HP ini dan anggota lain akan diberi tahu '
          'saat sinkron berikutnya.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(this.context).pop();
    await ref.read(groupsProvider.notifier).leaveOrDeleteGroup(group);
  }

  void _showInvite(BuildContext context, TaskGroup group) {
    final payload = group.toInvitePayload();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SheetBody(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                title: 'Undang ke ${group.name}',
                subtitle: 'Kirim kode ini ke temanmu (mis. lewat WhatsApp). '
                    'Mereka buka Kelompok → Gabung, lalu tempel.',
              ),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: QrImageView(
                    data: payload,
                    size: 196,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF2C2C2A),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF2C2C2A),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.key_rounded, size: 16, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Kode ini berisi kunci kelompok. Bagikan hanya ke anggota; '
                      'kuncinya tidak pernah disimpan di server.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: payload));
                  Navigator.pop(ctx);
                  showAppSnack(context, 'Kode undangan disalin');
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Salin kode undangan'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.total,
    required this.done,
    required this.members,
    required this.onInvite,
  });

  final int total;
  final int done;
  final List<GroupMember> members;
  final VoidCallback onInvite;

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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ProgressRing(
                    value: progress,
                    size: 64,
                    stroke: 6,
                    child: Text(
                      '${(progress * 100).round()}%',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          total == 0
                              ? 'Belum ada tugas'
                              : '$done dari $total tugas selesai',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.sync_rounded, size: 14, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Tersinkron saat anggota online',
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
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Divider(),
              ),
              Text(
                'Anggota · ${members.length}',
                style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in members)
                    Chip(
                      avatar: Avatar(m.displayName, size: 24),
                      label: Text(
                        m.role == 'creator' ? '${m.displayName} · ketua' : m.displayName,
                      ),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Undang'),
                    onPressed: onInvite,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupTaskTile extends StatelessWidget {
  const _GroupTaskTile({
    super.key,
    required this.task,
    required this.assigneeName,
    required this.onToggle,
    required this.onOpen,
    required this.onDelete,
  });

  final GroupTask task;
  final String? assigneeName;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final u = DueFormat.urgencyOf(task.dueAt, done: task.isCompleted);
    final style = UrgencyColors.on(context).of(u);
    final countdown = DueFormat.countdown(task.dueAt, done: task.isCompleted);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Dismissible(
        key: ValueKey('group-swipe-${task.id}'),
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(task.isCompleted ? Icons.undo_rounded : Icons.check_rounded,
                  color: scheme.onPrimary),
              const SizedBox(width: 8),
              Text(
                task.isCompleted ? 'Belum selesai' : 'Selesai',
                style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimary),
              ),
            ],
          ),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: scheme.error,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Hapus', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onError)),
              const SizedBox(width: 8),
              Icon(Icons.delete_outline_rounded, color: scheme.onError),
            ],
          ),
        ),
        confirmDismiss: (dir) async {
          if (dir == DismissDirection.startToEnd) {
            onToggle();
            return false;
          }
          final state = context.findAncestorStateOfType<_GroupDetailScreenState>();
          if (state == null) return true;
          return state._confirmDeleteTask(context, task);
        },
        onDismissed: (dir) {
          if (dir == DismissDirection.endToStart) onDelete();
        },
        child: Card(
          child: InkWell(
            onTap: onOpen,
            child: Container(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: style.stripe, width: 4)),
              ),
              padding: const EdgeInsets.fromLTRB(2, 6, 14, 6),
              child: Row(
                children: [
                  CircleCheck(checked: task.isCompleted, onTap: onToggle),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                              color: task.isCompleted ? scheme.onSurfaceVariant : null,
                              decoration:
                                  task.isCompleted ? TextDecoration.lineThrough : null,
                              decorationColor: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (assigneeName != null)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Avatar(assigneeName!, size: 20),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 140),
                                      child: Text(
                                        assigneeName!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                  ],
                                )
                              else
                                Text(
                                  'Belum ada PJ',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              if (task.dueAt != null)
                                Text(
                                  '· ${DueFormat.dueText(task.dueAt!)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              if (task.description.isNotEmpty)
                                Icon(
                                  Icons.sticky_note_2_outlined,
                                  size: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (countdown.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Text(
                      countdown,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: style.foreground,
                        fontWeight: FontWeight.w600,
                      ),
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

class _GroupTaskEditorSheet extends ConsumerStatefulWidget {
  const _GroupTaskEditorSheet({required this.group, this.task});

  final TaskGroup group;
  final GroupTask? task;

  @override
  ConsumerState<_GroupTaskEditorSheet> createState() =>
      _GroupTaskEditorSheetState();
}

class _GroupTaskEditorSheetState extends ConsumerState<_GroupTaskEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _description;
  late String _assignee;
  DateTime? _due;
  bool _saving = false;

  bool get _editing => widget.task != null;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _title = TextEditingController(text: t?.title ?? '')
      ..addListener(() => setState(() {}));
    _description = TextEditingController(text: t?.description ?? '');
    _assignee = t?.assigneeId ?? '';
    _due = t != null ? t.dueAt : DeadlinePicker.defaultDue();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final notifier = ref.read(groupsProvider.notifier);
      if (_editing) {
        await notifier.updateGroupTask(
          group: widget.group,
          task: widget.task!,
          title: _title.text,
          description: _description.text,
          assigneeId: _assignee,
          dueAt: _due,
          clearDueAt: _due == null,
        );
      } else {
        await notifier.addGroupTask(
          group: widget.group,
          title: _title.text,
          description: _description.text,
          assigneeId: _assignee,
          dueAt: _due,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, 'Gagal menyimpan. ${friendlyError(e)}');
    }
  }

  Future<void> _delete() async {
    final t = widget.task!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus tugas kelompok?'),
        content: Text('Tugas "${t.title}" akan dihapus untuk semua anggota kelompok.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.pop(context);
    await ref.read(groupsProvider.notifier).deleteGroupTask(widget.group, t);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final members =
        ref.watch(groupMembersProvider(widget.group.id)).valueOrNull ?? const [];

    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            title: _editing ? 'Ubah tugas kelompok' : 'Tugas kelompok',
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
            textInputAction: TextInputAction.next,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
            decoration: const InputDecoration(hintText: 'Mis. "Buat slide bab 2"'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Catatan atau rincian tugas (opsional)',
              prefixIcon: Icon(Icons.sticky_note_2_outlined),
            ),
          ),
          const SizedBox(height: 20),
          Text('Penanggung jawab (PJ)', style: theme.textTheme.labelLarge),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Belum ditentukan'),
                selected: _assignee.isEmpty,
                onSelected: (_) => setState(() => _assignee = ''),
              ),
              for (final m in members)
                ChoiceChip(
                  avatar: Avatar(m.displayName, size: 22),
                  label: Text(m.displayName),
                  selected: _assignee == m.memberId,
                  onSelected: (_) => setState(() => _assignee = m.memberId),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Tenggat', style: theme.textTheme.labelLarge),
          const SizedBox(height: 10),
          DeadlinePicker(value: _due, onChanged: (v) => setState(() => _due = v)),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _title.text.trim().isEmpty || _saving ? null : _submit,
            child: Text(_saving
                ? 'Menyimpan…'
                : _editing
                    ? 'Simpan perubahan'
                    : 'Tambah & bagikan'),
          ),
        ],
      ),
    );
  }
}
