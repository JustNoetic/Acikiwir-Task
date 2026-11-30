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
class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({super.key, required this.groupId});

  final String groupId;

  static Route<void> route(String groupId) => MaterialPageRoute(
        builder: (_) => GroupDetailScreen(groupId: groupId),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref
        .watch(groupsProvider)
        .valueOrNull
        ?.where((g) => g.id == groupId)
        .firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final tasksAsync = ref.watch(groupTasksProvider(groupId));
    final members = ref.watch(groupMembersProvider(groupId)).valueOrNull ?? const [];
    final names = {for (final m in members) m.memberId: m.displayName};
    final tasks = tasksAsync.valueOrNull;

    final open = [...?tasks?.where((t) => !t.isCompleted)]
      ..sort((a, b) {
        if (a.dueAt == null && b.dueAt == null) return a.title.compareTo(b.title);
        if (a.dueAt == null) return 1;
        if (b.dueAt == null) return -1;
        return a.dueAt!.compareTo(b.dueAt!);
      });
    final done = [...?tasks?.where((t) => t.isCompleted)]
      ..sort((a, b) => (b.completedAt ?? DateTime(0)).compareTo(a.completedAt ?? DateTime(0)));

    void toggle(GroupTask t) =>
        ref.read(groupsProvider.notifier).toggleGroupTask(group, t);

    return Scaffold(
      appBar: AppBar(
        title: Text(group.name),
        actions: [
          IconButton(
            tooltip: 'Undang anggota',
            icon: const Icon(Icons.person_add_alt_rounded),
            onPressed: () => _showInvite(context, group),
          ),
        ],
      ),
      body: tasks == null
          ? (tasksAsync.hasError
              ? ErrorState(
                  title: 'Tugas kelompok gagal dimuat',
                  error: tasksAsync.error!,
                  onRetry: () => ref.invalidate(groupTasksProvider(groupId)),
                )
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.only(bottom: 104),
              children: [
                _SummaryCard(
                  total: tasks.length,
                  done: done.length,
                  members: members,
                  onInvite: () => _showInvite(context, group),
                ),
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
                          onPressed: () => _addTask(context, group),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Tambah tugas'),
                        ),
                      ],
                    ),
                  ),
                if (open.isNotEmpty) ...[
                  SectionLabel('Belum selesai', count: open.length),
                  for (final t in open)
                    _GroupTaskTile(
                      task: t,
                      assigneeName: _assigneeName(t, names),
                      onToggle: () => toggle(t),
                    ),
                ],
                if (done.isNotEmpty) ...[
                  SectionLabel('Selesai', count: done.length),
                  for (final t in done)
                    _GroupTaskTile(
                      task: t,
                      assigneeName: _assigneeName(t, names),
                      onToggle: () => toggle(t),
                    ),
                ],
              ],
            ),
      floatingActionButton: tasks == null || tasks.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _addTask(context, group),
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

  void _addTask(BuildContext context, TaskGroup group) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddGroupTaskSheet(group: group),
    );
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
    required this.task,
    required this.assigneeName,
    required this.onToggle,
  });

  final GroupTask task;
  final String? assigneeName;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final u = DueFormat.urgencyOf(task.dueAt, done: task.isCompleted);
    final style = UrgencyColors.on(context).of(u);
    final countdown = DueFormat.countdown(task.dueAt, done: task.isCompleted);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Card(
        child: InkWell(
          onTap: onToggle,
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
                        Row(
                          children: [
                            if (assigneeName != null) ...[
                              Avatar(assigneeName!, size: 20),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  assigneeName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ] else
                              Text(
                                'Belum ada PJ',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            if (task.dueAt != null) ...[
                              Text(
                                '  ·  ',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  DueFormat.dueText(task.dueAt!),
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
    );
  }
}

class _AddGroupTaskSheet extends ConsumerStatefulWidget {
  const _AddGroupTaskSheet({required this.group});

  final TaskGroup group;

  @override
  ConsumerState<_AddGroupTaskSheet> createState() => _AddGroupTaskSheetState();
}

class _AddGroupTaskSheetState extends ConsumerState<_AddGroupTaskSheet> {
  final _title = TextEditingController();
  String _assignee = '';
  DateTime? _due = DeadlinePicker.defaultDue();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(groupsProvider.notifier).addGroupTask(
            group: widget.group,
            title: _title.text,
            assigneeId: _assignee,
            dueAt: _due,
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, 'Gagal menyimpan. ${friendlyError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final members =
        ref.watch(groupMembersProvider(widget.group.id)).valueOrNull ?? const [];

    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(title: 'Tugas kelompok'),
          TextField(
            controller: _title,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
            decoration: const InputDecoration(hintText: 'Mis. "Buat slide bab 2"'),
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
            child: Text(_saving ? 'Menyimpan…' : 'Tambah & bagikan'),
          ),
        ],
      ),
    );
  }
}
