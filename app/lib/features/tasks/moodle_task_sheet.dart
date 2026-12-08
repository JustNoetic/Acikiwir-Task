import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/format/html_text.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/moodle_html.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../account/account_paywall_sheet.dart';
import '../moodle/moodle_files.dart';
import '../moodle/moodle_web_screen.dart';
import '../moodle/submission_screen.dart';
import '../moodle/submission_tracker.dart';

/// Details of a task imported from Moodle. Moodle owns the title, deadline
/// and description; the user owns the checkbox (assignments only) and
/// visibility. Quizzes complete themselves from Moodle data.
class MoodleTaskSheet extends ConsumerWidget {
  const MoodleTaskSheet({
    super.key,
    required this.task,
    required this.messenger,
    this.scrollController,
  });

  final PersonalTask task;
  final ScaffoldMessengerState messenger;
  final ScrollController? scrollController;

  static Future<void> show(BuildContext context, PersonalTask task) {
    final messenger = ScaffoldMessenger.of(context);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        // Own messenger so download progress and errors show on top of
        // the sheet instead of on the screen behind it.
        builder: (context, controller) => ScaffoldMessenger(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: MoodleTaskSheet(
              task: task,
              messenger: messenger,
              scrollController: controller,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final current = ref
            .watch(personalTasksProvider)
            .valueOrNull
            ?.where((t) => t.id == task.id)
            .firstOrNull ??
        task;
    final now = DateTime.now();
    final closed = current.isUnsubmittedClosed(now);
    final u = closed ? Urgency.none : DueFormat.urgencyOf(current.dueAt, done: current.isCompleted);
    final tone = urgency.of(u);
    final notifier = ref.read(personalTasksProvider.notifier);
    final quiz = current.isQuiz ? QuizInfo.of(current) : null;
    final pending = ref.watch(submissionTrackerProvider)[current.id];
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);

    Pill statusPill((String, IconData, Urgency) s) => Pill(
          icon: s.$2,
          label: s.$1,
          background: urgency.of(s.$3).background,
          foreground: urgency.of(s.$3).foreground,
        );

    // One or two words each; "not started yet" is left to the main button.
    final (String, IconData, Urgency)? status = current.isQuiz
        ? switch (current.submissionStatus) {
            'finished' => ('Dikerjakan', Icons.task_alt_rounded, Urgency.later),
            'inprogress' when !current.isCompleted =>
              ('Berlangsung', Icons.timelapse_rounded, Urgency.soon),
            _ when current.isMissedQuiz => ('Terlewat', Icons.event_busy_rounded, Urgency.overdue),
            _ => null,
          }
        : switch (current.submissionStatus) {
            'submitted' => ('Terkumpul', Icons.task_alt_rounded, Urgency.later),
            _ when current.meta['graded'] == true => ('Dinilai', Icons.grading_rounded, Urgency.later),
            _ when closed => ('Tidak kumpul', Icons.event_busy_rounded, Urgency.none),
            'draft' => ('Draf', Icons.edit_note_rounded, Urgency.soon),
            _ => null,
          };

    // The tracker confirms with Moodle in the background and reports back
    // (banner below while this sheet is open, snackbar otherwise).
    Future<void> openSubmission() async {
      final isReadOnlyView =
          current.submissionStatus == 'submitted' || closed;
      if (!isReadOnlyView &&
          !requireWriteAccess(
            context,
            ref,
            reason: 'Aktifkan akun untuk mengumpulkan tugas ke Moodle.',
          )) {
        return;
      }
      await SubmissionScreen.open(context, current);
    }

    void openMoodle() => MoodleWebScreen.open(context, current.externalUrl, title: current.title);

    Future<void> toggleDone() async {
      if (!requireWriteAccess(
        context,
        ref,
        reason: 'Aktifkan akun untuk mengubah status tugas.',
      )) {
        return;
      }
      Navigator.pop(context);
      final updated = await notifier.toggleComplete(current);
      if (!updated.isCompleted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('Selesai: ${current.title}'),
          action: SnackBarAction(label: 'Urungkan', onPressed: () => notifier.toggleComplete(updated)),
        ));
    }

    Future<void> hide() async {
      if (!requireWriteAccess(
        context,
        ref,
        reason: 'Aktifkan akun untuk menyembunyikan tugas.',
      )) {
        return;
      }
      Navigator.pop(context);
      await notifier.deleteTask(current);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(current.isQuiz ? 'Kuis disembunyikan' : 'Tugas disembunyikan'),
          action: SnackBarAction(label: 'Urungkan', onPressed: () => notifier.restoreTask(current)),
        ));
    }

    // Descriptions are Moodle HTML; an empty "<p></p>" counts as nothing.
    final hasDescription = htmlToText(current.description).isNotEmpty;
    final hasInstructions = htmlToText(current.instructions).isNotEmpty;
    void link(String url, String label) => openMoodleLink(context, ref, url, label: label);

    final quizOpensLater = quiz?.opensAt != null && quiz!.opensAt!.isAfter(now);
    final submits = current.isAssignment && current.acceptsSubmissions;

    final primary = current.isQuiz
        ? FilledButton.icon(
            onPressed: openMoodle,
            icon: Icon(current.isCompleted ? Icons.visibility_outlined : Icons.play_arrow_rounded),
            label: Text(current.isCompleted
                ? 'Lihat kuis'
                : current.submissionStatus == 'inprogress'
                    ? 'Lanjutkan kuis'
                    : 'Kerjakan kuis'),
          )
        : submits
            ? FilledButton.icon(
                onPressed: pending?.busy == true ? null : openSubmission,
                icon: Icon(switch (current.submissionStatus) {
                  'submitted' => Icons.inventory_2_outlined,
                  _ when closed => Icons.visibility_outlined,
                  _ => Icons.upload_rounded,
                }),
                label: Text(switch (current.submissionStatus) {
                  'submitted' => 'Lihat kiriman',
                  _ when closed => 'Lihat tugas',
                  'draft' => 'Lanjutkan draf',
                  _ => 'Kumpulkan',
                }),
              )
            : FilledButton.icon(
                onPressed: openMoodle,
                icon: const Icon(Icons.language_rounded),
                label: const Text('Buka di Moodle'),
              );

    final squareButton = IconButton.styleFrom(
      minimumSize: const Size(52, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );

    return ListView(
      controller: scrollController,
      padding: EdgeInsets.fromLTRB(20, 0, 12, MediaQuery.viewPaddingOf(context).bottom + 24),
      children: [
        // Course on the left; secondary actions as icons on the right.
        Row(
          children: [
            SourceBadge.moodle(compact: true, isQuiz: current.isQuiz),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                current.course,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (submits)
              IconButton(
                tooltip: 'Buka di Moodle',
                onPressed: openMoodle,
                icon: const Icon(Icons.language_rounded),
              ),
            PopupMenuButton<void>(
              tooltip: 'Lainnya',
              icon: const Icon(Icons.more_vert_rounded),
              itemBuilder: (_) => [
                PopupMenuItem(
                  onTap: hide,
                  child: const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.visibility_off_outlined),
                    title: Text('Sembunyikan'),
                  ),
                ),
              ],
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 4),
              Text(current.title, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Pill(
                    icon: Icons.schedule_rounded,
                    label: current.dueAt == null
                        ? 'Tanpa tenggat'
                        : '${current.isQuiz ? 'Tutup ' : ''}${DueFormat.dateTime(current.dueAt!)}'
                            '${current.isCompleted || closed ? '' : ' · ${DueFormat.countdown(current.dueAt, long: true)}'}',
                    background: tone.background,
                    foreground: tone.foreground,
                  ),
                  if (status != null) statusPill(status),
                  if (quizOpensLater)
                    statusPill(('Buka ${DueFormat.dueText(quiz.opensAt!)}', Icons.lock_clock_outlined, Urgency.none)),
                ],
              ),
              if (quiz != null) ...[
                const SizedBox(height: 16),
                _QuizSummary(task: current, info: quiz),
              ],
              if (pending != null) ...[
                const SizedBox(height: 16),
                _PendingBanner(
                  pending: pending,
                  onRetry: openSubmission,
                  onRecheck: () => ref.read(submissionTrackerProvider.notifier).recheck(current),
                  onDismiss: () => ref.read(submissionTrackerProvider.notifier).dismiss(current.id),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(child: primary),
                  if (current.completionIsManual) ...[
                    const SizedBox(width: 8),
                    current.isCompleted
                        ? IconButton.filled(
                            tooltip: 'Tandai belum selesai',
                            style: squareButton,
                            onPressed: toggleDone,
                            icon: const Icon(Icons.check_rounded),
                          )
                        : IconButton.outlined(
                            tooltip: 'Tandai selesai',
                            style: squareButton,
                            onPressed: toggleDone,
                            icon: const Icon(Icons.check_rounded),
                          ),
                  ],
                ],
              ),
              const SizedBox(height: 20),
              _PersonalNotesCard(task: current),
              const SizedBox(height: 20),
              if (hasDescription) ...[
                Text('Deskripsi', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SelectionArea(child: MoodleHtml(current.description, onLink: link)),
              ] else if (!hasInstructions && !current.isQuiz)
                Text('Belum ada deskripsi.', style: muted),
              if (hasInstructions) ...[
                const SizedBox(height: 24),
                Text('Instruksi', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                SelectionArea(child: MoodleHtml(current.instructions, onLink: link)),
              ],
              if (current.attachments.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Lampiran', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                for (final file in current.attachments)
                  MoodleFileTile(
                    url: file.url,
                    name: file.name,
                    mimeType: file.mimeType,
                    size: file.size,
                    onNoUrl: openMoodle,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// What happened to a submission sent from the app: one line, plus an
/// action only when there is something to do.
class _PendingBanner extends StatelessWidget {
  const _PendingBanner({
    required this.pending,
    required this.onRetry,
    required this.onRecheck,
    required this.onDismiss,
  });

  final PendingSubmission pending;
  final VoidCallback onRetry;
  final VoidCallback onRecheck;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final draft = pending.expectStatus == 'draft';
    final (Color bg, Color fg, Widget lead, String title, Widget? action) = switch (pending.phase) {
      PendingPhase.sending || PendingPhase.checking => (
          scheme.surfaceContainerHigh,
          scheme.onSurface,
          SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
          ),
          pending.phase == PendingPhase.checking ? 'Memeriksa…' : 'Mengirim…',
          null,
        ),
      PendingPhase.confirmed => (
          urgency.of(Urgency.later).background,
          urgency.of(Urgency.later).foreground,
          Icon(Icons.task_alt_rounded, color: urgency.of(Urgency.later).foreground),
          draft ? 'Draf tersimpan' : 'Terkumpul',
          null,
        ),
      PendingPhase.failed => (
          scheme.errorContainer,
          scheme.onErrorContainer,
          Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
          pending.message ?? 'Gagal dikirim',
          TextButton(onPressed: onRetry, child: const Text('Coba lagi')),
        ),
      PendingPhase.unconfirmed => (
          urgency.of(Urgency.soon).background,
          urgency.of(Urgency.soon).foreground,
          Icon(Icons.hourglass_bottom_rounded, color: urgency.of(Urgency.soon).foreground),
          'Belum terlihat di Moodle',
          TextButton(onPressed: onRecheck, child: const Text('Periksa')),
        ),
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 12),
          Expanded(
            child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: fg)),
          ),
          if (action != null) action,
          if (!pending.busy)
            IconButton(
              tooltip: 'Tutup',
              onPressed: onDismiss,
              icon: Icon(Icons.close_rounded, size: 20, color: fg),
            ),
        ],
      ),
    );
  }
}

/// Grade, time limit and attempts of a quiz.
class _QuizSummary extends StatelessWidget {
  const _QuizSummary({required this.task, required this.info});

  final PersonalTask task;
  final QuizInfo info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    String num(double v) {
      final fixed = v.toStringAsFixed(info.decimals.clamp(0, 2));
      final trimmed = fixed.contains('.') ? fixed.replaceFirst(RegExp(r'\.?0+$'), '') : fixed;
      return trimmed.replaceAll('.', ',');
    }

    final finished = task.submissionStatus == 'finished';
    final gradeText = info.grade != null
        ? num(info.grade!)
        : finished
            ? '—'
            : null;

    Widget fact(IconData icon, String label, String value) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(value, style: theme.textTheme.titleSmall),
            ],
          ),
        );

    final attempts = info.attemptsAllowed > 0
        ? '${info.attemptsUsed} dari ${info.attemptsAllowed}'
        : '${info.attemptsUsed} · tanpa batas';
    final limit = info.timeLimit == null
        ? 'Tanpa batas'
        : info.timeLimit!.inMinutes >= 60 && info.timeLimit!.inMinutes % 60 == 0
            ? '${info.timeLimit!.inHours} jam'
            : '${info.timeLimit!.inMinutes} menit';

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (gradeText != null) ...[
              Text('Nilai terbaik', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(gradeText,
                      style: theme.textTheme.displaySmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      )),
                  if (info.maxGrade != null && info.grade != null)
                    Text(' / ${num(info.maxGrade!)}',
                        style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
              if (info.grade == null)
                Text('Nilai belum tersedia',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              const Divider(height: 24),
            ],
            Row(
              children: [
                fact(Icons.timer_outlined, 'Batas waktu', limit),
                fact(Icons.replay_rounded, 'Percobaan', attempts),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Editable personal note attached locally to any Moodle task or quiz.
class _PersonalNotesCard extends ConsumerStatefulWidget {
  const _PersonalNotesCard({required this.task});

  final PersonalTask task;

  @override
  ConsumerState<_PersonalNotesCard> createState() => _PersonalNotesCardState();
}

class _PersonalNotesCardState extends ConsumerState<_PersonalNotesCard> {
  bool _editing = false;
  bool _saving = false;
  late final TextEditingController _controller =
      TextEditingController(text: widget.task.notes);

  @override
  void didUpdateWidget(covariant _PersonalNotesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.task.notes != widget.task.notes) {
      _controller.text = widget.task.notes;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(personalTasksProvider.notifier)
          .updateTaskNotes(widget.task, _controller.text);
      if (mounted) {
        setState(() {
          _editing = false;
          _saving = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showAppSnack(context, 'Gagal menyimpan catatan.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canEdit = ref.watch(canEditProvider);
    final hasNotes = widget.task.notes.trim().isNotEmpty;

    if (!_editing && !hasNotes) {
      if (!canEdit) return const SizedBox.shrink();
      return OutlinedButton.icon(
        onPressed: () => setState(() => _editing = true),
        icon: const Icon(Icons.sticky_note_2_outlined, size: 18),
        label: const Text('Tambah catatan pribadi'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 44),
          alignment: Alignment.centerLeft,
        ),
      );
    }

    return Card(
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.sticky_note_2_outlined, size: 17, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Catatan pribadi',
                    style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary),
                  ),
                ),
                if (!_editing && canEdit)
                  TextButton(
                    onPressed: () {
                      _controller.text = widget.task.notes;
                      setState(() => _editing = true);
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Ubah'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (_editing) ...[
              TextField(
                controller: _controller,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Tulis pengingat atau catatan belajar…',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () {
                            _controller.text = widget.task.notes;
                            setState(() => _editing = false);
                          },
                    child: const Text('Batal'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: const Size(88, 40)),
                    child: Text(_saving ? 'Menyimpan…' : 'Simpan'),
                  ),
                ],
              ),
            ] else
              Text(
                widget.task.notes,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
              ),
          ],
        ),
      ),
    );
  }
}
