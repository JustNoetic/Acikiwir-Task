import 'dart:convert';

import 'course.dart';

/// What a task row stands for.
enum TaskKind {
  /// Created by the user.
  task,

  /// Moodle assignment ("tugas").
  assign,

  /// Moodle quiz ("kuis"). Its completion follows Moodle, not the checkbox.
  quiz;

  static TaskKind parse(String? value) =>
      TaskKind.values.firstWhere((k) => k.name == value, orElse: () => TaskKind.task);
}

/// Where a task stands. Only [open] tasks count toward deadlines and
/// "next due"; every task counts toward a course's total.
enum TaskStatus {
  /// Still to do (upcoming or late but still accepted).
  open,

  /// "Tidak kumpul": never submitted and Moodle no longer accepts it.
  /// Not ticked, but nothing left to act on.
  missed,

  /// Ticked by the user (or completed by Moodle, for quizzes).
  done,
}

/// A file the lecturer attached to an imported assignment.
class TaskAttachment {
  const TaskAttachment({required this.name, this.mimeType = '', this.url, this.size = 0});

  final String name;
  final String mimeType;

  /// Moodle file URL without the token (the token is added when downloading).
  final String? url;
  final int size;

  Map<String, dynamic> toJson() => {
        'name': name,
        'mime': mimeType,
        if (url != null) 'url': url,
        if (size > 0) 'size': size,
      };

  factory TaskAttachment.fromJson(Map<String, dynamic> json) => TaskAttachment(
        name: (json['name'] as String?) ?? '',
        mimeType: (json['mime'] as String?) ?? '',
        url: json['url'] as String?,
        size: (json['size'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is TaskAttachment &&
      other.name == name &&
      other.mimeType == mimeType &&
      other.url == url &&
      other.size == size;

  @override
  int get hashCode => Object.hash(name, mimeType, url, size);
}

/// Quiz details kept in [PersonalTask.meta].
class QuizInfo {
  const QuizInfo({
    this.opensAt,
    this.timeLimit,
    this.attemptsAllowed = 0,
    this.attemptsUsed = 0,
    this.grade,
    this.maxGrade,
    this.decimals = 2,
  });

  final DateTime? opensAt;

  /// Time allowed per attempt; null when unlimited.
  final Duration? timeLimit;

  /// 0 = unlimited.
  final int attemptsAllowed;
  final int attemptsUsed;

  /// Best grade, already scaled to [maxGrade]; null when Moodle hides it.
  final double? grade;
  final double? maxGrade;
  final int decimals;

  static QuizInfo of(PersonalTask task) {
    final m = task.meta;
    final opens = m['opensAt'] as String?;
    final limit = (m['timeLimit'] as num?)?.toInt() ?? 0;
    return QuizInfo(
      opensAt: opens == null ? null : DateTime.tryParse(opens)?.toLocal(),
      timeLimit: limit > 0 ? Duration(seconds: limit) : null,
      attemptsAllowed: (m['attemptsAllowed'] as num?)?.toInt() ?? 0,
      attemptsUsed: (m['attemptsUsed'] as num?)?.toInt() ?? 0,
      grade: (m['grade'] as num?)?.toDouble(),
      maxGrade: (m['maxGrade'] as num?)?.toDouble(),
      decimals: (m['decimals'] as num?)?.toInt() ?? 2,
    );
  }
}

/// Personal academic task stored strictly in local encrypted SQLite.
/// Never transmitted over signaling or P2P channels.
///
/// Tasks imported from Moodle carry [source] = moodle and an [externalId];
/// their title, deadline and description are refreshed on every sync, while
/// the checkbox, order and notes stay under the user's control (except for
/// quizzes, whose completion follows Moodle).
class PersonalTask {
  const PersonalTask({
    required this.id,
    required this.title,
    this.course = '',
    this.courseId,
    this.notes = '',
    this.dueAt,
    this.manualOrder,
    this.isCompleted = false,
    this.completedAt,
    required this.createdAt,
    required this.updatedAt,
    this.archivedAt,
    this.source = ItemSource.manual,
    this.kind = TaskKind.task,
    this.externalId,
    this.externalUrl,
    this.description = '',
    this.instructions = '',
    this.attachments = const [],
    this.submissionStatus,
    this.meta = const {},
  });

  final String id;
  final String title;

  /// Course display name (denormalised for fast rendering and reminders).
  final String course;
  final String? courseId;
  final String notes;
  final DateTime? dueAt;
  final int? manualOrder;
  final bool isCompleted;
  final DateTime? completedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? archivedAt;

  final ItemSource source;
  final TaskKind kind;

  /// Moodle id: the assignment id, or `quiz:<id>` for quizzes.
  final String? externalId;

  /// Moodle activity page.
  final String? externalUrl;
  final String description;

  /// Moodle 4 "activity instructions" (only shown on the submission page).
  final String instructions;
  final List<TaskAttachment> attachments;

  /// Assignments: 'new', 'draft' or 'submitted'.
  /// Quizzes: 'new', 'inprogress' or 'finished'.
  final String? submissionStatus;

  /// Moodle-specific extras (course and module ids, quiz details).
  final Map<String, dynamic> meta;

  bool get isMoodle => source == ItemSource.moodle;
  bool get isQuiz => kind == TaskKind.quiz;
  bool get isAssignment => kind == TaskKind.assign;
  bool get isSubmitted => isAssignment && submissionStatus == 'submitted';

  /// Quiz closed without a finished attempt.
  bool get isMissedQuiz => isQuiz && isCompleted && submissionStatus != 'finished';

  /// Whether the checkbox is the user's to change.
  bool get completionIsManual => !isQuiz;

  /// Assignment that takes online submissions (files or text).
  bool get acceptsSubmissions => isAssignment && meta['noSubmissions'] != true;

  int? get moodleCourseId => (meta['courseId'] as num?)?.toInt();

  /// Last moment Moodle still takes a submission: the cut-off date, pushed
  /// back by a personal extension. Null when late work is accepted forever.
  DateTime? get submissionClosesAt {
    DateTime? at(String k) => DateTime.tryParse(meta[k] as String? ?? '')?.toLocal();
    final cutoff = at('cutoffAt');
    if (cutoff == null) return null;
    final ext = at('extensionDue');
    return ext != null && ext.isAfter(cutoff) ? ext : cutoff;
  }

  /// "Tidak kumpul": an assignment that was never submitted and that Moodle
  /// no longer accepts. Nothing can be done about it, so it isn't "late"
  /// and isn't put at the top of the list.
  bool isUnsubmittedClosed([DateTime? now]) {
    if (!isAssignment || isCompleted || submissionStatus == 'submitted') return false;
    final closes = submissionClosesAt;
    return closes != null && closes.isBefore(now ?? DateTime.now());
  }

  TaskStatus statusAt([DateTime? now]) => isCompleted
      ? TaskStatus.done
      : isUnsubmittedClosed(now)
          ? TaskStatus.missed
          : TaskStatus.open;

  PersonalTask copyWith({
    String? id,
    String? title,
    String? course,
    String? courseId,
    bool clearCourseId = false,
    String? notes,
    DateTime? dueAt,
    bool clearDueAt = false,
    int? manualOrder,
    bool clearManualOrder = false,
    bool? isCompleted,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
    String? externalUrl,
    String? description,
    String? instructions,
    List<TaskAttachment>? attachments,
    String? submissionStatus,
    Map<String, dynamic>? meta,
  }) {
    return PersonalTask(
      id: id ?? this.id,
      title: title ?? this.title,
      course: course ?? this.course,
      courseId: clearCourseId ? null : (courseId ?? this.courseId),
      notes: notes ?? this.notes,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      manualOrder: clearManualOrder ? null : (manualOrder ?? this.manualOrder),
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt:
          clearCompletedAt ? null : (completedAt ?? this.completedAt),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
      source: source,
      kind: kind,
      externalId: externalId,
      externalUrl: externalUrl ?? this.externalUrl,
      description: description ?? this.description,
      instructions: instructions ?? this.instructions,
      attachments: attachments ?? this.attachments,
      submissionStatus: submissionStatus ?? this.submissionStatus,
      meta: meta ?? this.meta,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'course': course,
      'course_id': courseId,
      'notes': notes,
      'due_at': dueAt?.toUtc().toIso8601String(),
      'manual_order': manualOrder,
      'is_completed': isCompleted ? 1 : 0,
      'completed_at': completedAt?.toUtc().toIso8601String(),
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'archived_at': archivedAt?.toUtc().toIso8601String(),
      'source': source.name,
      'kind': kind.name,
      'external_id': externalId,
      'external_url': externalUrl,
      'description': description,
      'instructions': instructions,
      'attachments': jsonEncode([for (final a in attachments) a.toJson()]),
      'submission_status': submissionStatus,
      'meta': jsonEncode(meta),
    };
  }

  factory PersonalTask.fromMap(Map<String, dynamic> map) {
    DateTime? date(String key) => map[key] != null
        ? DateTime.parse(map[key] as String).toLocal()
        : null;

    List<TaskAttachment> attachments = const [];
    final rawAttachments = map['attachments'] as String?;
    if (rawAttachments != null && rawAttachments.isNotEmpty) {
      try {
        attachments = [
          for (final item in jsonDecode(rawAttachments) as List)
            TaskAttachment.fromJson(item as Map<String, dynamic>),
        ];
      } catch (_) {
        attachments = const [];
      }
    }

    Map<String, dynamic> meta = const {};
    final rawMeta = map['meta'] as String?;
    if (rawMeta != null && rawMeta.length > 2) {
      try {
        meta = Map<String, dynamic>.from(jsonDecode(rawMeta) as Map);
      } catch (_) {
        meta = const {};
      }
    }

    return PersonalTask(
      id: map['id'] as String,
      title: map['title'] as String,
      course: (map['course'] as String?) ?? '',
      courseId: map['course_id'] as String?,
      notes: (map['notes'] as String?) ?? '',
      dueAt: date('due_at'),
      manualOrder: map['manual_order'] as int?,
      isCompleted: (map['is_completed'] as int? ?? 0) == 1,
      completedAt: date('completed_at'),
      createdAt: date('created_at')!,
      updatedAt: date('updated_at')!,
      archivedAt: date('archived_at'),
      source: ItemSource.parse(map['source'] as String?),
      kind: TaskKind.parse(map['kind'] as String?),
      externalId: map['external_id'] as String?,
      externalUrl: map['external_url'] as String?,
      description: (map['description'] as String?) ?? '',
      instructions: (map['instructions'] as String?) ?? '',
      attachments: attachments,
      submissionStatus: map['submission_status'] as String?,
      meta: meta,
    );
  }
}
