import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/format/html_text.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/moodle_html.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../../services/moodle/moodle_client.dart';
import '../../services/moodle/moodle_file_types.dart';
import '../../services/moodle/moodle_session.dart';
import 'moodle_files.dart';
import 'moodle_web_screen.dart';
import 'submission_tracker.dart';

/// Submit a Moodle assignment from the app: files and/or online text,
/// following the assignment's own rules (file count, size, types, word
/// limit, "submit for grading" step, originality statement).
///
/// Pops with true once the submission was sent; [SubmissionTracker] then
/// confirms it with Moodle in the background.
class SubmissionScreen extends ConsumerStatefulWidget {
  const SubmissionScreen({super.key, required this.task});

  final PersonalTask task;

  static Future<bool?> open(BuildContext context, PersonalTask task) =>
      Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => SubmissionScreen(task: task)),
      );

  @override
  ConsumerState<SubmissionScreen> createState() => _SubmissionScreenState();
}

class _SubmissionScreenState extends ConsumerState<SubmissionScreen> {
  SubmissionContext? _ctx;
  MoodleException? _loadError;
  bool _loading = true;

  List<SubmissionFile> _files = [];
  bool _filesChanged = false;
  final _text = TextEditingController();
  String _originalText = '';
  bool _richOriginal = false;
  bool _statementAccepted = false;

  /// Non-null while saving: what is happening right now.
  String? _stage;

  /// A submitted assignment opens read-only; "Ubah kiriman" switches to
  /// editing (only offered when Moodle still allows changes).
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int? get _assignId => int.tryParse(widget.task.externalId ?? '');

  Future<int?> _courseId() async {
    final fromMeta = widget.task.moodleCourseId;
    if (fromMeta != null) return fromMeta;
    final courses = await ref.read(coursesProvider.future);
    final course = courses.where((c) => c.id == widget.task.courseId).firstOrNull;
    return int.tryParse(course?.externalId ?? '');
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final courseId = await _courseId();
      final assignId = _assignId;
      if (courseId == null || assignId == null) {
        throw const MoodleException('notfound', 'Missing ids');
      }
      final ctx = await ref
          .read(moodleSubmissionServiceProvider)
          .load(assignId: assignId, courseId: courseId);
      if (!mounted) return;
      _apply(ctx);
    } on MoodleException catch (e) {
      if (mounted) setState(() => _loadError = e);
    } catch (e) {
      if (mounted) setState(() => _loadError = MoodleException('unexpected', '$e'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _apply(SubmissionContext ctx) {
    final html = ctx.state.onlineTextHtml;
    setState(() {
      _ctx = ctx;
      _files = [
        for (final f in ctx.state.files)
          if (f.url != null) SubmissionFile.remote(f),
      ];
      _filesChanged = false;
      _originalText = htmlToText(html);
      _richOriginal = RegExp(r'<(?!/?(p|br|div|span)\b)[a-z]', caseSensitive: false).hasMatch(html);
      _text.text = _originalText;
      _editing = ctx.state.status != 'submitted';
    });
  }

  bool get _textChanged => _text.text.trim() != _originalText.trim();
  bool get _dirty => _filesChanged || _textChanged;

  MoodleSubmissionConfig get _config => _ctx!.assignment.config;
  MoodleSubmissionState get _state => _ctx!.state;
  bool get _busy => _stage != null;

  /// Moodle lets the user change (or remove) the submission right now.
  bool get _canChange => _lockedReason == null;

  /// Something is saved on Moodle that could be removed.
  bool get _hasSaved => _state.files.isNotEmpty || htmlToText(_state.onlineTextHtml).isNotEmpty;

  /// Why editing is not possible, or null when it is.
  String? get _lockedReason {
    final now = DateTime.now();
    if (_state.canEdit) return null;
    if (_state.locked) return 'Dikunci dosen';
    if (_config.allowFrom != null && _config.allowFrom!.isAfter(now)) {
      return 'Dibuka ${DueFormat.dueText(_config.allowFrom!)}';
    }
    if (_config.cutoffDate != null && _config.cutoffDate!.isBefore(now)) {
      return 'Pengumpulan sudah ditutup';
    }
    if (_state.status == 'submitted' && _config.requireSubmitButton) {
      return 'Sudah dikirim untuk dinilai';
    }
    if (_state.graded) return 'Sudah dinilai';
    return 'Tidak bisa diubah saat ini';
  }

  Future<void> _pickFiles() async {
    final remaining = _config.maxFiles - _files.length;
    if (remaining <= 0) return;
    final result = await FilePicker.pickFiles(allowMultiple: remaining > 1);
    if (result == null || !mounted) return;
    final types = AcceptedFileTypes.parse(_config.fileTypes);
    final rejected = <String>[];
    final next = [..._files];
    for (final f in result.files) {
      if (f.path == null) continue;
      if (types.allows(f.name) == false) {
        rejected.add('${f.name} (tipe tidak diterima)');
        continue;
      }
      if (_config.maxBytes > 0 && f.size > _config.maxBytes) {
        rejected.add('${f.name} (lebih dari ${formatBytes(_config.maxBytes)})');
        continue;
      }
      // Same name replaces the older file, as on Moodle.
      next.removeWhere((x) => x.displayName == f.name);
      if (next.length >= _config.maxFiles) {
        rejected.add('${f.name} (maks ${_config.maxFiles} file)');
        continue;
      }
      next.add(SubmissionFile.local(localPath: f.path!, name: f.name, size: f.size));
    }
    setState(() {
      _files = next;
      _filesChanged = true;
    });
    if (rejected.isNotEmpty) {
      showAppSnack(context, 'Tidak ditambahkan: ${rejected.join(', ')}');
    }
  }

  void _removeFile(SubmissionFile f) => setState(() {
        _files = [..._files]..remove(f);
        _filesChanged = true;
      });

  String? _validate({required bool submit}) {
    if (_config.fileEnabled && _files.length > _config.maxFiles) {
      return 'Maksimal ${_config.maxFiles} file.';
    }
    if (_config.textEnabled && _config.wordLimit > 0 && countWords(_text.text) > _config.wordLimit) {
      return 'Teks melebihi batas ${_config.wordLimit} kata.';
    }
    if (submit) {
      final hasContent = _files.isNotEmpty || _text.text.trim().isNotEmpty;
      if (!hasContent) return 'Tambahkan file atau teks dulu.';
      if (_needsStatement && !_statementAccepted) return 'Centang pernyataan keaslian dulu.';
    }
    return null;
  }

  bool get _needsStatement => _config.requireStatement && _config.statement.trim().isNotEmpty;

  Future<void> _save({required bool submit}) async {
    final problem = _validate(submit: submit);
    if (problem != null) {
      showAppSnack(context, problem);
      return;
    }
    if (submit && _config.requireSubmitButton) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Kirim untuk dinilai?'),
          content: const Text('Setelah dikirim, pengumpulan tidak bisa diubah lagi.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kirim')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final sendFiles = _config.fileEnabled && _filesChanged;
    final textHtml = _config.textEnabled && _textChanged ? plainTextToHtml(_text.text) : null;
    final forGrading = submit && _config.requireSubmitButton;
    final service = ref.read(moodleSubmissionServiceProvider);
    setState(() => _stage = sendFiles ? 'Mengunggah…' : 'Mengirim…');
    try {
      // Uploads finish here so a failed upload keeps the form as it is.
      final draftId = sendFiles
          ? await service.uploadFiles(_files, onProgress: (s) {
              if (mounted) setState(() => _stage = s);
            })
          : null;
      if (!mounted) return;
      setState(() => _stage = 'Mengirim…');
      // Moodle may sit on the save/submit request for minutes, so don't wait
      // for it: the tracker checks the status in the background.
      await ref.read(submissionTrackerProvider.notifier).start(
            task: widget.task,
            assignId: _assignId!,
            commit: () => service.commit(
              assignId: _assignId!,
              draftItemId: draftId,
              textHtml: textHtml,
              submitForGrading: forGrading,
              acceptStatement: _statementAccepted,
            ),
            expectStatus: forGrading || !_config.requireSubmitButton ? 'submitted' : 'draft',
            expectFiles: sendFiles ? {for (final f in _files) f.displayName} : null,
          );
      if (!mounted) return;
      _stage = null;
      Navigator.of(context).pop(true);
    } on MoodleException catch (e) {
      if (mounted) showAppSnack(context, e.friendly);
    } catch (_) {
      if (mounted) showAppSnack(context, 'Gagal menyimpan. Coba lagi.');
    } finally {
      if (mounted && _stage != null) setState(() => _stage = null);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus kiriman?'),
        content: const Text('File dan teks yang sudah ada di Moodle akan dihapus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _stage = 'Menghapus…');
    try {
      final st = await ref.read(moodleSubmissionServiceProvider).remove(_assignId!);
      if (!mounted) return;
      _apply(SubmissionContext(assignment: _ctx!.assignment, state: st));
      final tasks = ref.read(personalTasksProvider.notifier);
      final current = ref.read(personalTasksProvider).valueOrNull?.where((t) => t.id == widget.task.id).firstOrNull ??
          widget.task;
      await tasks.setSubmissionStatus(current, st.status ?? 'new');
      if (mounted) showAppSnack(context, 'Kiriman dihapus');
    } on MoodleException catch (e) {
      if (!mounted) return;
      // Function missing from the site (Moodle older than 4.0) or not in
      // the mobile service.
      final unsupported = const {'invalidrecord', 'accessexception', 'invalidparameter'}.contains(e.code);
      if (unsupported) {
        showAppSnack(
          context,
          'Moodle belum mengizinkan hapus dari aplikasi.',
          actionLabel: 'Buka Moodle',
          onAction: () => MoodleWebScreen.open(context, widget.task.externalUrl, title: widget.task.title),
        );
      } else {
        showAppSnack(context, e.code == 'removefailed' ? 'Moodle tidak menghapus kiriman.' : e.friendly);
      }
    } catch (_) {
      if (mounted) showAppSnack(context, 'Gagal menghapus. Coba lagi.');
    } finally {
      if (mounted) setState(() => _stage = null);
    }
  }

  Future<void> _close() async {
    if (_busy) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Buang perubahan?'),
          content: const Text('File dan teks yang belum dikirim akan hilang.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Lanjut edit')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Buang')),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Kembali',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _close,
          ),
          title: const Text('Pengumpulan'),
          actions: [
            if (_ctx != null && _canChange && _hasSaved && !_busy)
              IconButton(
                tooltip: 'Hapus kiriman',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: _remove,
              ),
            IconButton(
              tooltip: 'Buka di Moodle',
              icon: const Icon(Icons.language_rounded),
              onPressed: () => MoodleWebScreen.open(
                context,
                widget.task.externalUrl,
                title: widget.task.title,
              ),
            ),
          ],
        ),
        body: ResponsiveCenter(maxWidth: 760, child: _body(context)),
        bottomNavigationBar: _ctx == null ? null : _bottomBar(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading && _ctx == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null && _ctx == null) {
      final e = _loadError!;
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Pengumpulan tidak bisa dimuat',
        message: e.code == 'notfound'
            ? 'Tugas ini tidak ditemukan di Moodle. Sinkronkan ulang, lalu coba lagi.'
            : e.friendly,
        actions: [
          FilledButton.tonalIcon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Coba lagi'),
          ),
        ],
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final task = widget.task;
    final config = _config;
    final state = _state;
    final locked = _lockedReason;
    final editable = locked == null && !_busy && _editing;
    final due = state.extensionDue ?? _ctx!.assignment.dueDate;
    final tone = urgency.of(DueFormat.urgencyOf(due, done: state.status == 'submitted'));
    final types = AcceptedFileTypes.parse(config.fileTypes);

    // Only states worth a word get a pill: "new" is implied by the form.
    final status = switch (state.status) {
      'submitted' => ('Terkumpul', Icons.task_alt_rounded, Urgency.later),
      'draft' => ('Draf', Icons.edit_note_rounded, Urgency.soon),
      _ => null,
    };
    final cutoff = config.cutoffDate;
    final showCutoff = cutoff != null && (due == null || cutoff.isAfter(due));
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);

    Widget heading(String text, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.only(top: 28, bottom: 8),
          child: Row(
            children: [
              Expanded(child: Text(text, style: theme.textTheme.titleMedium)),
              if (trailing != null) trailing,
            ],
          ),
        );

    final rules = [
      types.describe(),
      if (config.maxBytes > 0) 'maks ${formatBytes(config.maxBytes)}',
    ].join(' · ');

    final words = countWords(_text.text);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Text(task.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Pill(
              icon: state.extensionDue != null ? Icons.more_time_rounded : Icons.schedule_rounded,
              label: due == null
                  ? 'Tanpa tenggat'
                  : '${DueFormat.dateTime(due)}'
                      '${state.status == 'submitted' || due.isBefore(DateTime.now()) ? '' : ' · ${DueFormat.countdown(due, long: true)}'}',
              background: tone.background,
              foreground: tone.foreground,
            ),
            if (showCutoff)
              Pill(
                icon: Icons.lock_clock_outlined,
                label: 'Tutup ${DueFormat.dateTime(cutoff)}',
                background: urgency.of(Urgency.none).background,
                foreground: urgency.of(Urgency.none).foreground,
              ),
            if (status != null)
              Pill(
                icon: status.$2,
                label: status.$1,
                background: urgency.of(status.$3).background,
                foreground: urgency.of(status.$3).foreground,
              ),
            if (config.teamSubmission)
              Pill(
                icon: Icons.groups_outlined,
                label: 'Kelompok',
                background: scheme.secondaryContainer,
                foreground: scheme.onSecondaryContainer,
              ),
            if (locked != null)
              Pill(
                icon: Icons.lock_outline_rounded,
                label: locked,
                background: urgency.of(Urgency.none).background,
                foreground: urgency.of(Urgency.none).foreground,
              ),
          ],
        ),
        if (state.gradeText.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 20),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Nilai', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                  Text(htmlToText(state.gradeText),
                      style: theme.textTheme.headlineMedium?.copyWith(color: scheme.primary)),
                  if (state.feedbackText.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    MoodleHtml(
                      state.feedbackText,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                      onLink: (url, label) => openMoodleLink(context, ref, url, label: label),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (!config.fileEnabled && !config.textEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text('Tidak ada pengumpulan lewat Moodle.', style: muted),
          ),

        if (config.fileEnabled) ...[
          heading(
            'File',
            trailing: Text('${_files.length}/${config.maxFiles}',
                style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
          ),
          for (final f in _files)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 4),
                leading: Icon(fileIconFor(f.remote?.mimeType ?? '', f.displayName)),
                title: Text(f.displayName, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: f.displaySize > 0 || f.isLocal
                    ? Text.rich(TextSpan(children: [
                        if (f.displaySize > 0) TextSpan(text: formatBytes(f.displaySize)),
                        if (f.displaySize > 0 && f.isLocal) const TextSpan(text: ' · '),
                        if (f.isLocal)
                          TextSpan(
                            text: 'Baru',
                            style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
                          ),
                      ]))
                    : null,
                onTap: f.remote?.url == null
                    ? null
                    : () => openMoodleFile(context, ref,
                        url: f.remote!.url!, name: f.displayName, timeModified: f.remote!.timeModified),
                trailing: editable
                    ? IconButton(
                        tooltip: 'Hapus file',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _removeFile(f),
                      )
                    : null,
              ),
            ),
          if (editable && _files.length < config.maxFiles)
            _AddFileButton(onTap: _pickFiles, rules: rules)
          else if (_files.isEmpty)
            Text('Belum ada file.', style: muted),
        ],

        if (config.textEnabled) ...[
          heading(
            'Teks',
            trailing: Text(
              config.wordLimit > 0 ? '$words / ${config.wordLimit} kata' : '$words kata',
              style: theme.textTheme.labelLarge?.copyWith(
                color: config.wordLimit > 0 && words > config.wordLimit
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
          TextField(
            controller: _text,
            enabled: editable,
            minLines: 6,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Tulis jawabanmu…'),
          ),
          if (_richOriginal)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('Gambar/tabel hilang jika diubah di sini.',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
        ],

        if (editable && _needsStatement && config.requireSubmitButton) ...[
          const SizedBox(height: 16),
          CheckboxListTile(
            value: _statementAccepted,
            onChanged: (v) => setState(() => _statementAccepted = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(htmlToText(config.statement), style: theme.textTheme.bodySmall),
          ),
        ],
      ],
    );
  }

  Widget _bottomBar(BuildContext context) {
    final theme = Theme.of(context);
    if (!_canChange && !_busy) return const SizedBox.shrink();

    Widget child;
    if (_busy) {
      // Same footprint as the buttons it replaces, so nothing jumps.
      child = FilledButton(
        onPressed: null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Text(_stage!),
          ],
        ),
      );
    } else if (!_editing) {
      child = FilledButton.icon(
        onPressed: () => setState(() => _editing = true),
        icon: const Icon(Icons.edit_outlined, size: 20),
        label: const Text('Ubah kiriman'),
      );
    } else if (_config.requireSubmitButton) {
      final hasContent = _files.isNotEmpty || _text.text.trim().isNotEmpty;
      child = Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _dirty ? () => _save(submit: false) : null,
              child: const Text('Simpan draf'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.icon(
              onPressed: hasContent ? () => _save(submit: true) : null,
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text('Kirim'),
            ),
          ),
        ],
      );
    } else {
      final save = FilledButton.icon(
        onPressed: _dirty ? () => _save(submit: false) : null,
        icon: const Icon(Icons.send_rounded, size: 18),
        label: const Text('Kumpulkan'),
      );
      // Editing something already submitted: a way back without changes.
      child = _state.status == 'submitted'
          ? Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _apply(_ctx!),
                    child: const Text('Batal'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: save),
              ],
            )
          : save;
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: ResponsiveCenter(
          maxWidth: 760,
          shrinkHeight: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Large tap target for adding files, with the accepted types underneath.
class _AddFileButton extends StatelessWidget {
  const _AddFileButton({required this.onTap, required this.rules});

  final VoidCallback onTap;
  final String rules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Column(
            children: [
              Icon(Icons.add_rounded, color: scheme.primary, size: 28),
              const SizedBox(height: 4),
              Text('Tambah file', style: theme.textTheme.titleSmall?.copyWith(color: scheme.primary)),
              const SizedBox(height: 2),
              Text(
                rules,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
