import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../core/format/html_text.dart';
import '../../data/local/database_helper.dart';
import '../../domain/models/course.dart';
import '../../domain/models/personal_task.dart';
import '../notifications/reminder_service.dart';
import 'moodle_client.dart';

class MoodleSyncResult {
  const MoodleSyncResult({
    required this.courses,
    required this.newTasks,
    required this.updatedTasks,
  });

  final int courses;
  final int newTasks;
  final int updatedTasks;
}

/// Pure mapping from Moodle data to local rows, kept separate so it can be
/// unit-tested without a database or network.
class MoodleMapper {
  const MoodleMapper({required this.baseUrl});

  final String baseUrl;

  Course course(MoodleCourse c, Course? existing, String Function() newId, DateTime now) {
    final name = htmlToText(c.fullName);
    return Course(
      id: existing?.id ?? newId(),
      name: name.isEmpty ? htmlToText(c.shortName) : name,
      shortName: htmlToText(c.shortName),
      source: ItemSource.moodle,
      externalId: '${c.id}',
      url: c.viewUrl,
      isActive: true,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
  }

  /// Moodle owns title, deadline, description and files; the user owns the
  /// checkbox, order, notes and whether the task is hidden.
  ///
  /// Two exceptions tick the checkbox by themselves:
  /// - a task seen for the first time that Moodle already shows as
  ///   submitted, so connecting mid-semester doesn't flood the list;
  /// - a task that gets graded without a submission (offline work, paper,
  ///   or a score given directly). Only when the grade first appears, so
  ///   unticking it afterwards sticks.
  ///
  /// [state] is null when Moodle wasn't asked this time; what was known
  /// before is kept.
  PersonalTask task({
    required MoodleAssignment a,
    required Course course,
    required PersonalTask? existing,
    required MoodleSubmissionState? state,
    required String Function() newId,
    required DateTime now,
  }) {
    final old = existing?.meta ?? const {};
    final status = state?.status ?? existing?.submissionStatus;
    final graded = state == null ? old['graded'] == true : state.graded;
    final submittedOnArrival = existing == null && status == 'submitted';
    final gradedUnsubmitted = graded && old['graded'] != true && status != 'submitted';
    final done = submittedOnArrival || gradedUnsubmitted || (existing?.isCompleted ?? false);
    final extension = state == null ? old['extensionDue'] : state.extensionDue?.toUtc().toIso8601String();
    return PersonalTask(
      id: existing?.id ?? newId(),
      title: htmlToText(a.name),
      course: course.name,
      courseId: course.id,
      notes: existing?.notes ?? '',
      dueAt: a.dueDate,
      manualOrder: existing?.manualOrder,
      isCompleted: done,
      completedAt: done ? (existing?.completedAt ?? now) : existing?.completedAt,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      archivedAt: existing?.archivedAt,
      source: ItemSource.moodle,
      kind: TaskKind.assign,
      externalId: '${a.id}',
      externalUrl: '$baseUrl/mod/assign/view.php?id=${a.cmid}',
      description: a.introHtml.trim(),
      instructions: a.activityHtml.trim(),
      attachments: [
        for (final f in a.files)
          TaskAttachment(name: f.name, mimeType: f.mimeType, url: f.url, size: f.size),
      ],
      submissionStatus: status,
      meta: {
        'courseId': a.courseId,
        'cmid': a.cmid,
        if (a.noSubmissions) 'noSubmissions': true,
        if (a.config.cutoffDate != null) 'cutoffAt': a.config.cutoffDate!.toUtc().toIso8601String(),
        if (extension != null) 'extensionDue': extension,
        if (graded) 'graded': true,
      },
    );
  }

  /// Quizzes complete themselves: done once there is a finished attempt or
  /// once the quiz has closed (nothing left to do either way). [state] is
  /// null when Moodle couldn't be asked; the last known state is kept.
  PersonalTask quiz({
    required MoodleQuiz q,
    required Course course,
    required PersonalTask? existing,
    required MoodleQuizState? state,
    required String Function() newId,
    required DateTime now,
  }) {
    final status = state?.status ?? existing?.submissionStatus ?? 'new';
    final closed = q.closesAt != null && q.closesAt!.isBefore(now);
    final done = status == 'finished' || closed;
    final old = existing?.meta ?? const {};
    return PersonalTask(
      id: existing?.id ?? newId(),
      title: htmlToText(q.name),
      course: course.name,
      courseId: course.id,
      notes: existing?.notes ?? '',
      dueAt: q.closesAt,
      manualOrder: existing?.manualOrder,
      isCompleted: done,
      completedAt: done ? (existing?.completedAt ?? now) : null,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      archivedAt: existing?.archivedAt,
      source: ItemSource.moodle,
      kind: TaskKind.quiz,
      externalId: 'quiz:${q.id}',
      externalUrl: '$baseUrl/mod/quiz/view.php?id=${q.cmid}',
      description: q.introHtml.trim(),
      submissionStatus: status,
      meta: {
        'courseId': q.courseId,
        'cmid': q.cmid,
        if (q.opensAt != null) 'opensAt': q.opensAt!.toUtc().toIso8601String(),
        if (q.timeLimit > 0) 'timeLimit': q.timeLimit,
        'attemptsAllowed': q.attemptsAllowed,
        'attemptsUsed': state?.finishedAttempts ?? old['attemptsUsed'] ?? 0,
        if ((state == null ? old['grade'] : state.bestGrade) != null)
          'grade': state == null ? old['grade'] : state.bestGrade,
        if (q.maxGrade != null) 'maxGrade': q.maxGrade,
        'decimals': q.decimals,
      },
    );
  }

  /// Whether anything the user can see changed since [before].
  static bool differs(PersonalTask before, PersonalTask after) =>
      before.title != after.title ||
      before.dueAt != after.dueAt ||
      before.course != after.course ||
      before.courseId != after.courseId ||
      before.description != after.description ||
      before.instructions != after.instructions ||
      before.submissionStatus != after.submissionStatus ||
      before.externalUrl != after.externalUrl ||
      before.isCompleted != after.isCompleted ||
      before.kind != after.kind ||
      jsonEncode(before.meta) != jsonEncode(after.meta) ||
      !_sameList(before.attachments, after.attachments);

  static bool _sameList(List<TaskAttachment> a, List<TaskAttachment> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Pulls in-progress courses, their assignments and quizzes from Moodle
/// into the local database. Read-only towards Moodle.
class MoodleSyncService {
  MoodleSyncService({
    required MoodleClient client,
    required DatabaseHelper db,
    required ReminderService reminders,
  })  : _client = client,
        _db = db,
        _reminders = reminders,
        _mapper = MoodleMapper(baseUrl: client.baseUrl);

  final MoodleClient _client;
  final DatabaseHelper _db;
  final ReminderService _reminders;
  final MoodleMapper _mapper;
  static const _uuid = Uuid();

  Future<MoodleSyncResult> sync(String token) async {
    final now = DateTime.now();
    String newId() => _uuid.v4();

    // 1. Courses: upsert in-progress ones, mark the rest inactive.
    final remoteCourses = await _client.inProgressCourses(token);
    final localCourses = await _db.getCourses();
    final localMoodle = {
      for (final c in localCourses)
        if (c.isMoodle && c.externalId != null) c.externalId!: c,
    };
    final byRemoteId = <int, Course>{};
    for (final rc in remoteCourses) {
      final course = _mapper.course(rc, localMoodle['${rc.id}'], newId, now);
      byRemoteId[rc.id] = course;
      await _db.upsertCourse(course);
    }
    for (final c in localMoodle.values) {
      if (c.isActive && !byRemoteId.values.any((x) => x.id == c.id)) {
        await _db.upsertCourse(c.copyWith(isActive: false, updatedAt: now));
      }
    }

    // 2. Assignments of those courses.
    final assignments = await _client.assignments(token, byRemoteId.keys.toList());
    final existing = await _db.getExternalTasks(ItemSource.moodle);

    // 3. Submission status (and whether it was graded), only where that
    // can still change something: not yet submitted, not hidden.
    final needStatus = assignments.where((a) {
      final e = existing['${a.id}'];
      if (e == null) return true;
      if (e.archivedAt != null || e.submissionStatus == 'submitted') return false;
      return !(e.isCompleted && (a.noSubmissions || e.meta['graded'] == true));
    }).toList();
    final states = <int, MoodleSubmissionState>{};
    for (var i = 0; i < needStatus.length; i += 4) {
      final chunk = needStatus.skip(i).take(4);
      await Future.wait(chunk.map((a) async {
        try {
          states[a.id] = await _client.submissionState(token, a.id);
        } on MoodleException catch (e) {
          if (e.isAuthError) rethrow;
          // Some assignments refuse status (e.g. not open yet): skip quietly.
        }
      }));
    }

    // 4. Quizzes: attempts decide completion. Older sites or restricted
    // roles may refuse; assignments still sync then.
    var quizzes = const <MoodleQuiz>[];
    try {
      quizzes = await _client.quizzes(token, byRemoteId.keys.toList());
    } on MoodleException catch (e) {
      if (e.isAuthError) rethrow;
    }
    final quizStates = <int, MoodleQuizState>{};
    final liveQuizzes =
        quizzes.where((q) => existing['quiz:${q.id}']?.archivedAt == null).toList();
    for (var i = 0; i < liveQuizzes.length; i += 4) {
      final chunk = liveQuizzes.skip(i).take(4);
      await Future.wait(chunk.map((q) async {
        try {
          quizStates[q.id] = await _client.quizState(token, q.id);
        } on MoodleException catch (e) {
          if (e.isAuthError) rethrow;
        }
      }));
    }

    // 5. Map and save.
    final toSave = <PersonalTask>[];
    final toReschedule = <PersonalTask>[];
    var created = 0;
    var updated = 0;
    for (final a in assignments) {
      final course = byRemoteId[a.courseId];
      if (course == null) continue;
      final before = existing['${a.id}'];
      final after = _mapper.task(
        a: a,
        course: course,
        existing: before,
        state: states[a.id],
        newId: newId,
        now: now,
      );
      if (before == null) {
        created++;
        toSave.add(after);
        toReschedule.add(after);
      } else if (MoodleMapper.differs(before, after)) {
        updated++;
        toSave.add(after);
        if (before.dueAt != after.dueAt ||
            before.title != after.title ||
            before.isCompleted != after.isCompleted) {
          toReschedule.add(after);
        }
      }
    }
    for (final q in quizzes) {
      final course = byRemoteId[q.courseId];
      if (course == null) continue;
      final before = existing['quiz:${q.id}'];
      final after = _mapper.quiz(
        q: q,
        course: course,
        existing: before,
        state: quizStates[q.id],
        newId: newId,
        now: now,
      );
      if (before == null) {
        created++;
        toSave.add(after);
        toReschedule.add(after);
      } else if (MoodleMapper.differs(before, after)) {
        updated++;
        toSave.add(after);
        if (before.dueAt != after.dueAt ||
            before.title != after.title ||
            before.isCompleted != after.isCompleted) {
          toReschedule.add(after);
        }
      }
    }
    await _db.upsertPersonalTasks(toSave);

    for (final t in toReschedule) {
      if (t.archivedAt != null || t.isCompleted) {
        await _reminders.cancelTaskReminders(t.id);
      } else {
        await _reminders.scheduleTaskReminders(t);
      }
    }

    return MoodleSyncResult(
      courses: byRemoteId.length,
      newTasks: created,
      updatedTasks: updated,
    );
  }
}
