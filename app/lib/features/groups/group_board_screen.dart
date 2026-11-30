import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/group.dart';
import '../../providers.dart';
import 'group_detail_screen.dart';

/// N2: P2P Group Task Board (WebRTC + LAN + CRDT).
/// Creating groups requires an active/grace Premium license; joining is free.
class GroupBoardScreen extends ConsumerWidget {
  const GroupBoardScreen({
    super.key,
    required this.onRequestActivateLicense,
  });

  final VoidCallback onRequestActivateLicense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupsAsync = ref.watch(groupsProvider);
    final groups = groupsAsync.valueOrNull;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: groups == null
            ? (groupsAsync.hasError
                ? ErrorState(
                    title: 'Kelompok gagal dimuat',
                    error: groupsAsync.error!,
                    onRetry: () => ref.invalidate(groupsProvider),
                  )
                : const Center(child: CircularProgressIndicator()))
            : CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: _Header(onJoin: () => showJoinGroupSheet(context)),
                  ),
                  if (groups.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.diversity_3_rounded,
                        title: 'Belum ada kelompok',
                        message:
                            'Bagi tugas kelompok dan pantau progresnya bareng. '
                            'Data tersinkron langsung antar HP anggota.',
                        actions: [
                          OutlinedButton.icon(
                            onPressed: () => showJoinGroupSheet(context),
                            icon: const Icon(Icons.login_rounded),
                            label: const Text('Gabung pakai kode'),
                          ),
                          FilledButton.icon(
                            onPressed: () => _create(context, ref),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Buat kelompok'),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    SliverList.builder(
                      itemCount: groups.length,
                      itemBuilder: (context, i) => _GroupCard(group: groups[i]),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 104)),
                  ],
                ],
              ),
      ),
      floatingActionButton: groups == null || groups.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _create(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Kelompok baru'),
            ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final canCreate = await ref
        .read(licenseStateProvider.future)
        .then((l) => l.canCreateGroup, onError: (_) => false);
    if (!context.mounted) return;
    if (!canCreate) {
      await _showPremiumSheet(context);
      return;
    }
    final group = await showModalBottomSheet<TaskGroup>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _CreateGroupSheet(),
    );
    if (group == null || !context.mounted) return;
    await Navigator.of(context).push(GroupDetailScreen.route(group.id));
  }

  Future<void> _showPremiumSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SheetBody(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.workspace_premium_outlined,
                  size: 40, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(
                'Membuat kelompok perlu Premium',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Cukup satu orang (biasanya ketua) yang punya serial key. '
                'Anggota yang diundang bergabung gratis.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  onRequestActivateLicense();
                },
                child: const Text('Masukkan serial key'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  showJoinGroupSheet(context);
                },
                child: const Text('Gabung ke kelompok teman'),
              ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> showJoinGroupSheet(BuildContext context) async {
  final group = await showModalBottomSheet<TaskGroup>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _JoinGroupSheet(),
  );
  if (group == null || !context.mounted) return;
  showAppSnack(context, 'Bergabung ke ${group.name}');
  await Navigator.of(context).push(GroupDetailScreen.route(group.id));
}

class _Header extends StatelessWidget {
  const _Header({required this.onJoin});

  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sinkron langsung antar HP',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text('Kelompok', style: theme.textTheme.headlineMedium),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onJoin,
            icon: const Icon(Icons.login_rounded),
            label: const Text('Gabung'),
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends ConsumerWidget {
  const _GroupCard({required this.group});

  final TaskGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tasks = ref.watch(groupTasksProvider(group.id)).valueOrNull ?? const [];
    final members =
        ref.watch(groupMembersProvider(group.id)).valueOrNull ?? const [];

    final done = tasks.where((t) => t.isCompleted).length;
    final progress = tasks.isEmpty ? 0.0 : done / tasks.length;
    final upcoming = tasks
        .where((t) => !t.isCompleted && t.dueAt != null)
        .toList()
      ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

    final String subtitle;
    if (tasks.isEmpty) {
      subtitle = 'Belum ada tugas';
    } else if (done == tasks.length) {
      subtitle = 'Semua tugas selesai';
    } else {
      subtitle = '$done dari ${tasks.length} tugas selesai';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Card(
        child: InkWell(
          onTap: () => Navigator.of(context).push(GroupDetailScreen.route(group.id)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                ProgressRing(
                  value: progress,
                  size: 54,
                  child: Text(
                    '${(progress * 100).round()}%',
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (upcoming.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Berikutnya: ${upcoming.first.title} · '
                          '${DueFormat.countdown(upcoming.first.dueAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AvatarStack(names: [for (final m in members) m.displayName], max: 3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateGroupSheet extends ConsumerStatefulWidget {
  const _CreateGroupSheet();

  @override
  ConsumerState<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends ConsumerState<_CreateGroupSheet> {
  final _name = TextEditingController();
  final _you = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _you.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final group = await ref.read(groupsProvider.notifier).createGroup(
            name: _name.text,
            creatorName: _you.text,
          );
      if (mounted) Navigator.pop(context, group);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(
            title: 'Kelompok baru',
            subtitle: 'Setelah dibuat, bagikan kode undangan ke anggota.',
          ),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Nama kelompok, mis. "Kelompok 3 PPL"',
              prefixIcon: Icon(Icons.groups_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _you,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: 'Nama kamu (terlihat oleh anggota)',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _name.text.trim().isEmpty || _saving ? null : _submit,
            child: Text(_saving ? 'Membuat…' : 'Buat kelompok'),
          ),
        ],
      ),
    );
  }
}

class _JoinGroupSheet extends ConsumerStatefulWidget {
  const _JoinGroupSheet();

  @override
  ConsumerState<_JoinGroupSheet> createState() => _JoinGroupSheetState();
}

class _JoinGroupSheetState extends ConsumerState<_JoinGroupSheet> {
  final _code = TextEditingController();
  final _you = TextEditingController();
  String? _codeError;
  String? _groupName;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _code.addListener(_validate);
  }

  @override
  void dispose() {
    _code.dispose();
    _you.dispose();
    super.dispose();
  }

  void _validate() {
    final raw = _code.text.trim();
    String? error;
    String? name;
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (decoded['id'] is! String ||
            decoded['name'] is! String ||
            decoded['key'] is! String) {
          throw const FormatException();
        }
        name = decoded['name'] as String;
      } catch (_) {
        error = 'Kode undangan tidak dikenali. Salin ulang dari pembuat kelompok.';
      }
    }
    setState(() {
      _codeError = error;
      _groupName = name;
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      if (mounted) showAppSnack(context, 'Papan klip kosong.');
      return;
    }
    _code.text = text.trim();
  }

  Future<void> _submit() async {
    if (_groupName == null || _saving) return;
    setState(() => _saving = true);
    try {
      final payload = _code.text.trim();
      await ref.read(groupsProvider.notifier).joinGroupFromInvite(
            invitePayload: payload,
            memberName: _you.text,
          );
      final id = (jsonDecode(payload) as Map<String, dynamic>)['id'] as String;
      final groups = await ref.read(groupsProvider.future);
      final group = groups.where((g) => g.id == id).firstOrNull;
      if (mounted) Navigator.pop(context, group);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, 'Gagal bergabung. ${friendlyError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(
            title: 'Gabung kelompok',
            subtitle: 'Gratis. Minta kode undangan dari pembuat kelompok.',
          ),
          TextField(
            controller: _code,
            minLines: 2,
            maxLines: 3,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            decoration: InputDecoration(
              hintText: 'Tempel kode undangan di sini',
              errorText: _codeError,
              errorMaxLines: 2,
              suffixIcon: IconButton(
                tooltip: 'Tempel',
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: _paste,
              ),
            ),
          ),
          if (_groupName != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.check_circle_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Kelompok: $_groupName',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _you,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: 'Nama kamu (terlihat oleh anggota)',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Namamu dan tugas yang kamu buat di kelompok ini dibagikan '
                    'ke anggota lain secara terenkripsi. Tugas pribadimu tidak ikut.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _groupName == null || _saving ? null : _submit,
            child: Text(_saving ? 'Bergabung…' : 'Gabung'),
          ),
        ],
      ),
    );
  }
}
