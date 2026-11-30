import 'dart:async';

import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/features/courses/courses_screen.dart';
import 'package:acikiwir_tasks/features/moodle/submission_tracker.dart';
import 'package:acikiwir_tasks/providers.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_account_store.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_client.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_session.dart';
import 'package:acikiwir_tasks/services/priority/priority_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 30, 12);

PersonalTask _assignment({String status = 'new', Map<String, dynamic> meta = const {}, DateTime? due}) =>
    PersonalTask(
      id: 't1',
      title: 'Laporan',
      source: ItemSource.moodle,
      kind: TaskKind.assign,
      externalId: '501',
      submissionStatus: status,
      dueAt: due,
      meta: meta,
      createdAt: _now,
      updatedAt: _now,
    );

class _Tasks extends PersonalTasksNotifier {
  _Tasks(this.initial);
  final List<PersonalTask> initial;

  @override
  Future<List<PersonalTask>> build() async => initial;

  @override
  Future<PersonalTask> setSubmissionStatus(PersonalTask task, String? status) async {
    final updated = task.copyWith(submissionStatus: status);
    state = AsyncData([for (final t in state.value ?? initial) t.id == task.id ? updated : t]);
    return updated;
  }
}

/// Moodle that answers status checks from a script.
class _Service extends MoodleSubmissionService {
  _Service(this.states)
      : super(
          session: MoodleSession(
            client: MoodleClient(baseUrl: 'https://moodle.example.edu'),
            store: MoodleAccountStore(),
          ),
        );

  final List<MoodleSubmissionState> states;
  int checks = 0;

  @override
  Future<MoodleSubmissionState> state(int assignId) async =>
      states[(checks++).clamp(0, states.length - 1)];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const fast = [Duration(milliseconds: 20), Duration(milliseconds: 20), Duration(milliseconds: 20)];

  (ProviderContainer, _Service) setup(List<MoodleSubmissionState> states) {
    final service = _Service(states);
    final container = ProviderContainer(overrides: [
      personalTasksProvider.overrideWith(() => _Tasks([_assignment()])),
      moodleSubmissionServiceProvider.overrideWithValue(service),
      submissionTrackerProvider.overrideWith(
        (ref) => SubmissionTracker(ref, grace: const Duration(milliseconds: 10), checks: fast),
      ),
    ]);
    addTearDown(container.dispose);
    return (container, service);
  }

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 150));

  group('submission tracker', () {
    test('a request Moodle never answers is confirmed by checking the status', () async {
      final (c, _) = setup(const [
        MoodleSubmissionState(status: 'new'),
        MoodleSubmissionState(status: 'submitted', files: [MoodleFile(name: 'laporan.pdf')]),
      ]);
      await c.read(personalTasksProvider.future);
      final hang = Completer<void>();
      await c.read(submissionTrackerProvider.notifier).start(
            task: _assignment(),
            assignId: 501,
            commit: () => hang.future,
            expectStatus: 'submitted',
            expectFiles: {'laporan.pdf'},
          );
      // Returned without waiting for Moodle.
      expect(c.read(submissionTrackerProvider)['t1']?.busy, isTrue);
      await settle();
      expect(c.read(submissionTrackerProvider)['t1']?.phase, PendingPhase.confirmed);
      expect(c.read(personalTasksProvider).value!.single.submissionStatus, 'submitted');
    });

    test('a quick refusal stays on the form', () async {
      final (c, _) = setup(const [MoodleSubmissionState(status: 'new')]);
      await expectLater(
        c.read(submissionTrackerProvider.notifier).start(
              task: _assignment(),
              assignId: 501,
              commit: () async => throw const MoodleException('submissionslocked', 'locked'),
              expectStatus: 'submitted',
            ),
        throwsA(isA<MoodleException>()),
      );
      expect(c.read(submissionTrackerProvider), isEmpty);
    });

    test('a timeout is not a refusal; nothing showing up ends as unconfirmed', () async {
      final (c, service) = setup(const [MoodleSubmissionState(status: 'draft')]);
      await c.read(submissionTrackerProvider.notifier).start(
            task: _assignment(),
            assignId: 501,
            commit: () async => throw const MoodleException('network', 'timeout'),
            expectStatus: 'submitted',
          );
      await settle();
      expect(c.read(submissionTrackerProvider)['t1']?.phase, PendingPhase.unconfirmed);
      expect(service.checks, fast.length);
    });

    test('a late refusal that Moodle confirms by its status fails', () async {
      final (c, _) = setup(const [MoodleSubmissionState(status: 'new')]);
      await c.read(submissionTrackerProvider.notifier).start(
            task: _assignment(),
            assignId: 501,
            commit: () => Future.delayed(
              const Duration(milliseconds: 15),
              () => throw const MoodleException('submissionstatementrequired', 'statement'),
            ),
            expectStatus: 'submitted',
          );
      await settle();
      final p = c.read(submissionTrackerProvider)['t1']!;
      expect(p.phase, PendingPhase.failed);
      expect(p.message, isNotEmpty);
    });

    test('a draft save needs the same files on Moodle', () {
      const p = PendingSubmission(
        assignId: 1,
        phase: PendingPhase.checking,
        expectStatus: 'draft',
        expectFiles: {'a.pdf', 'b.pdf'},
      );
      expect(
        SubmissionTracker.matches(p, const MoodleSubmissionState(status: 'draft', files: [MoodleFile(name: 'a.pdf')])),
        isFalse,
      );
      expect(
        SubmissionTracker.matches(
          p,
          const MoodleSubmissionState(
            status: 'draft',
            files: [MoodleFile(name: 'b.pdf'), MoodleFile(name: 'a.pdf')],
          ),
        ),
        isTrue,
      );
    });
  });

  group('Tidak kumpul', () {
    final closed = _assignment(
      due: _now.subtract(const Duration(days: 5)),
      meta: {'cutoffAt': _now.subtract(const Duration(days: 2)).toUtc().toIso8601String()},
    );

    test('only unsubmitted assignments past the cut-off', () {
      expect(closed.isUnsubmittedClosed(_now), isTrue);
      expect(closed.copyWith(submissionStatus: 'submitted').isUnsubmittedClosed(_now), isFalse);
      expect(closed.copyWith(isCompleted: true).isUnsubmittedClosed(_now), isFalse);
      // No cut-off: late work is still accepted.
      expect(closed.copyWith(meta: const {}).isUnsubmittedClosed(_now), isFalse);
    });

    test('sorted below open tasks, newest deadline first, above done', () {
      PersonalTask t(String id, {required int dueDays, bool closedTask = false, bool done = false}) =>
          _assignment(
            due: _now.add(Duration(days: dueDays)),
            meta: closedTask ? {'cutoffAt': _now.toUtc().subtract(const Duration(hours: 1)).toIso8601String()} : const {},
          ).copyWith(id: id, isCompleted: done);
      final sorted = const PriorityEngine().sortTasks([
        t('done', dueDays: -1, done: true),
        t('missed-old', dueDays: -20, closedTask: true),
        t('later', dueDays: 9),
        t('missed-new', dueDays: -3, closedTask: true),
        t('late-open', dueDays: -2),
        t('soon', dueDays: 1),
      ], now: _now);
      expect(
        sorted.map((t) => t.id),
        ['late-open', 'soon', 'later', 'missed-new', 'missed-old', 'done'],
      );
      expect(const PriorityEngine().urgencyLabel(sorted[3], now: _now), 'Tidak kumpul');
    });

    test('course stats: counted in the total, never as next due', () {
      PersonalTask t(String id, {required int dueDays, bool closedTask = false, bool done = false}) =>
          _assignment(
            due: _now.add(Duration(days: dueDays)),
            meta: closedTask ? {'cutoffAt': _now.toUtc().subtract(const Duration(hours: 1)).toIso8601String()} : const {},
          ).copyWith(id: id, isCompleted: done, courseId: 'c1');
      final tasks = [
        t('missed-old', dueDays: -84, closedTask: true),
        t('missed-new', dueDays: -70, closedTask: true),
        t('soon', dueDays: 2),
        t('done-1', dueDays: -10, done: true),
        t('done-2', dueDays: -5, done: true),
      ];
      expect(tasks.map((x) => x.statusAt(_now)), [
        TaskStatus.missed,
        TaskStatus.missed,
        TaskStatus.open,
        TaskStatus.done,
        TaskStatus.done,
      ]);
      final stats = CourseStats.of(tasks, now: _now)['c1']!;
      expect(stats.total, 5, reason: '2 of 5 done, not 2 of 3');
      expect(stats.done.length, 2);
      expect(stats.missed.length, 2);
      expect(stats.nextDue, _now.add(const Duration(days: 2)), reason: 'missed tasks are not "Telat 84 hari"');
    });
  });
}
