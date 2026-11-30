import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common.dart';
import '../../domain/models/personal_task.dart';
import '../../providers.dart';
import '../../services/moodle/moodle_client.dart';
import '../../services/moodle/moodle_session.dart';

enum PendingPhase {
  /// The save/submit request is on its way or waiting for Moodle's answer.
  sending,

  /// Asking Moodle whether the submission arrived.
  checking,

  /// Moodle shows the submission.
  confirmed,

  /// Moodle refused it (the message says why).
  failed,

  /// Moodle neither answered nor shows it yet.
  unconfirmed,
}

class PendingSubmission {
  const PendingSubmission({
    required this.assignId,
    required this.phase,
    required this.expectStatus,
    this.expectFiles,
    this.message,
  });

  final int assignId;
  final PendingPhase phase;

  /// 'submitted' or 'draft'.
  final String expectStatus;

  /// File names the saved submission should have, when files were changed.
  final Set<String>? expectFiles;
  final String? message;

  bool get busy => phase == PendingPhase.sending || phase == PendingPhase.checking;

  PendingSubmission copyWith({PendingPhase? phase, String? message}) => PendingSubmission(
        assignId: assignId,
        phase: phase ?? this.phase,
        expectStatus: expectStatus,
        expectFiles: expectFiles,
        message: message,
      );
}

/// Result of the save/submit request: null error means Moodle answered OK.
class _Answer {
  const _Answer([this.error]);
  final Object? error;

  /// A clear refusal, as opposed to a timeout or gateway error, which on
  /// UNAI's Moodle often hides a submission that did go through.
  bool get refused =>
      error != null && !(error is MoodleException && const {'network', 'unexpected'}.contains((error as MoodleException).code));
}

/// Sends submissions without making the user wait for Moodle's answer.
///
/// Moodle at UNAI can keep a save or submit request open until it times out
/// even though the submission was stored. So the submission screen closes as
/// soon as the files are uploaded and the request is sent; this tracker
/// then asks Moodle for the submission status after a few seconds (and a
/// few more times if needed) and updates the task.
class SubmissionTracker extends StateNotifier<Map<String, PendingSubmission>> {
  SubmissionTracker(
    this._ref, {
    this.grace = const Duration(seconds: 3),
    this.checks = const [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 30),
    ],
  }) : super(const {});

  final Ref _ref;

  /// How long the screen waits for a quick refusal (locked, too large...)
  /// so it can stay open and keep the user's edits.
  final Duration grace;

  /// Delays between status checks after the screen has closed.
  final List<Duration> checks;

  MoodleSubmissionService get _service => _ref.read(moodleSubmissionServiceProvider);

  /// Sends the request built by [commit]. Throws when Moodle refuses within
  /// [grace]; otherwise returns and keeps following up in the background.
  Future<void> start({
    required PersonalTask task,
    required int assignId,
    required Future<void> Function() commit,
    required String expectStatus,
    Set<String>? expectFiles,
  }) async {
    final pending = PendingSubmission(
      assignId: assignId,
      phase: PendingPhase.sending,
      expectStatus: expectStatus,
      expectFiles: expectFiles,
    );
    _set(task.id, pending);
    final answer = commit().then<_Answer>((_) => const _Answer(), onError: (Object e) => _Answer(e));
    final quick = await Future.any<_Answer?>([answer, Future.delayed(grace)]);
    if (quick != null && quick.refused) {
      _remove(task.id);
      throw quick.error!;
    }
    unawaited(_follow(task, answer, quick));
  }

  /// Ask Moodle again, e.g. from the "Periksa lagi" button.
  Future<void> recheck(PersonalTask task) async {
    final p = state[task.id];
    if (p == null || p.busy) return;
    _set(task.id, p.copyWith(phase: PendingPhase.checking));
    if (!await _check(task, p)) {
      _set(task.id, p.copyWith(phase: PendingPhase.unconfirmed));
    }
  }

  void dismiss(String taskId) => _remove(taskId);

  Future<void> _follow(PersonalTask task, Future<_Answer> answer, _Answer? early) async {
    _Answer? settled = early;
    unawaited(answer.then((a) => settled = a));
    for (final wait in checks) {
      await Future.delayed(wait);
      final p = state[task.id];
      if (p == null) return;
      _set(task.id, p.copyWith(phase: PendingPhase.checking));
      if (await _check(task, p)) return;
      final s = settled;
      if (s != null && s.refused) {
        final msg = s.error is MoodleException
            ? (s.error as MoodleException).friendly
            : 'Moodle menolak pengumpulan.';
        _set(task.id, p.copyWith(phase: PendingPhase.failed, message: msg));
        _snack('Pengumpulan gagal: $msg');
        return;
      }
      _set(task.id, p.copyWith(phase: PendingPhase.sending));
    }
    final p = state[task.id];
    if (p != null) _set(task.id, p.copyWith(phase: PendingPhase.unconfirmed));
  }

  /// True when Moodle shows the expected submission; the task is updated.
  Future<bool> _check(PersonalTask task, PendingSubmission p) async {
    final MoodleSubmissionState st;
    try {
      st = await _service.state(p.assignId);
    } catch (_) {
      return false;
    }
    if (!matches(p, st)) return false;
    final tasks = _ref.read(personalTasksProvider.notifier);
    final current = _ref.read(personalTasksProvider).valueOrNull?.where((t) => t.id == task.id).firstOrNull ?? task;
    final updated = await tasks.setSubmissionStatus(current, st.status!);
    _set(task.id, p.copyWith(phase: PendingPhase.confirmed));
    if (st.status == 'submitted') {
      _snack(
        'Terkumpul di Moodle: ${task.title}',
        action: updated.isCompleted ? null : ('Tandai selesai', () => tasks.toggleComplete(updated)),
      );
    } else {
      _snack('Draf tersimpan di Moodle.');
    }
    // Leave the confirmation visible for a moment in an open sheet.
    Future.delayed(const Duration(seconds: 8), () {
      if (state[task.id]?.phase == PendingPhase.confirmed) _remove(task.id);
    });
    return true;
  }

  static bool matches(PendingSubmission p, MoodleSubmissionState st) {
    if (p.expectStatus == 'submitted') {
      if (st.status != 'submitted') return false;
    } else if (st.status != 'draft' && st.status != 'submitted') {
      return false;
    }
    final files = p.expectFiles;
    if (files == null) return true;
    final got = {for (final f in st.files) f.name};
    return got.length == files.length && got.containsAll(files);
  }

  void _snack(String message, {(String, VoidCallback)? action}) {
    final messenger = rootMessengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: Duration(seconds: action == null ? 4 : 6),
        action: action == null ? null : SnackBarAction(label: action.$1, onPressed: action.$2),
      ));
  }

  void _set(String id, PendingSubmission p) {
    if (!mounted) return;
    state = {...state, id: p};
  }

  void _remove(String id) {
    if (!mounted || !state.containsKey(id)) return;
    state = {...state}..remove(id);
  }
}

final submissionTrackerProvider =
    StateNotifierProvider<SubmissionTracker, Map<String, PendingSubmission>>(SubmissionTracker.new);
