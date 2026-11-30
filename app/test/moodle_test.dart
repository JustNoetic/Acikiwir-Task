import 'dart:convert';

import 'package:acikiwir_tasks/core/format/html_text.dart';
import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_client.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const base = 'https://moodle.example.edu';

/// Fake Moodle answering token.php and a few web-service functions.
MoodleClient fakeMoodle({
  Map<String, dynamic Function(Map<String, String>)> functions = const {},
  List<Map<String, String>>? log,
}) {
  final client = MockClient((req) async {
    final fields = Uri.splitQueryString(req.body);
    log?.add(fields);
    if (req.url.path == '/login/token.php') {
      if (fields['username'] == 'mhs' && fields['password'] == 'benar') {
        return http.Response(jsonEncode({'token': 'tok123', 'privatetoken': 'x'}), 200);
      }
      return http.Response(
        jsonEncode({'error': 'Invalid login', 'errorcode': 'invalidlogin'}),
        200,
      );
    }
    if (fields['wstoken'] != 'tok123') {
      return http.Response(
        jsonEncode({
          'exception': 'moodle_exception',
          'errorcode': 'invalidtoken',
          'message': 'Invalid token',
        }),
        200,
      );
    }
    final fn = functions[fields['wsfunction']];
    if (fn == null) return http.Response('<html>maintenance</html>', 503);
    return http.Response.bytes(utf8.encode(jsonEncode(fn(fields))), 200);
  });
  return MoodleClient(baseUrl: base, httpClient: client);
}

void main() {
  group('htmlToText', () {
    test('keeps structure, drops tags, decodes entities', () {
      const html = '<p>Buat <strong>laporan</strong> &amp; slide.</p>'
          '<ul><li>Maks 10&nbsp;halaman</li><li>Format PDF</li></ul>'
          '<p>Kirim sebelum&#160;Jumat<br/>Terima kasih</p>';
      expect(
        htmlToText(html),
        'Buat laporan & slide.\n\n• Maks 10 halaman\n• Format PDF\n\n'
        'Kirim sebelum Jumat\nTerima kasih',
      );
    });

    test('multilang spans keep the first language', () {
      const name = '<span lang="id" class="multilang">Basis Data</span>'
          '<span lang="en" class="multilang">Databases</span>';
      expect(htmlToText(name), 'Basis Data');
    });

    test('empty and null are empty', () {
      expect(htmlToText(null), '');
      expect(htmlToText('  <p></p> '), '');
    });
  });

  group('MoodleClient', () {
    test('login returns a token; wrong password maps to a friendly error', () async {
      final moodle = fakeMoodle();
      final login = await moodle.login(' mhs ', 'benar');
      expect(login.token, 'tok123');
      expect(login.privateToken, 'x');
      await expectLater(
        moodle.login('mhs', 'salah'),
        throwsA(isA<MoodleException>()
            .having((e) => e.code, 'code', 'invalidlogin')
            .having((e) => e.friendly, 'friendly', contains('salah'))),
      );
    });

    test('lists and nested params use Moodle REST encoding', () {
      expect(
        MoodleClient.flattenParams({
          'courseids': [3, 7],
          'options': {'a': true, 'b': 'x'},
          'skip': null,
        }),
        {'courseids[0]': '3', 'courseids[1]': '7', 'options[a]': '1', 'options[b]': 'x'},
      );
    });

    test('expired token surfaces as invalidtoken', () async {
      final moodle = fakeMoodle();
      await expectLater(
        moodle.siteInfo('old'),
        throwsA(isA<MoodleException>().having((e) => e.isAuthError, 'auth', isTrue)),
      );
    });

    test('non-JSON error page is reported, not crashed on', () async {
      final moodle = fakeMoodle();
      await expectLater(
        moodle.call('tok123', 'unknown_function'),
        throwsA(isA<MoodleException>()),
      );
    });

    test('parses in-progress courses, assignments and submission status', () async {
      final log = <Map<String, String>>[];
      final moodle = fakeMoodle(log: log, functions: {
        'core_course_get_enrolled_courses_by_timeline_classification': (_) => {
              'courses': [
                {'id': 12, 'fullname': 'Basis Data', 'shortname': 'BD-A', 'viewurl': '$base/course/view.php?id=12'},
              ],
              'nextoffset': 1,
            },
        'mod_assign_get_assignments': (_) => {
              'courses': [
                {
                  'id': 12,
                  'assignments': [
                    {
                      'id': 501,
                      'cmid': 9001,
                      'course': 12,
                      'name': 'Laporan Modul 4',
                      'duedate': 1764525540,
                      'intro': '<p>Kerjakan modul 4</p>',
                      'activity': '<p>Upload PDF</p>',
                      'introattachments': [
                        {'filename': 'template.docx', 'mimetype': 'application/msword'},
                      ],
                      'nosubmissions': 0,
                    },
                    {'id': 502, 'cmid': 9002, 'course': 12, 'name': 'Presentasi', 'duedate': 0, 'nosubmissions': 1},
                  ],
                },
              ],
            },
        'mod_assign_get_submission_status': (f) => {
              'lastattempt': {
                'submission': {'status': f['assignid'] == '501' ? 'submitted' : 'new'},
              },
            },
      });

      final courses = await moodle.inProgressCourses('tok123');
      expect(courses.single.fullName, 'Basis Data');
      expect(log.last['classification'], 'inprogress');

      final assignments = await moodle.assignments('tok123', [12]);
      expect(log.last['courseids[0]'], '12');
      expect(assignments, hasLength(2));
      final a = assignments.first;
      expect(a.dueDate, DateTime.fromMillisecondsSinceEpoch(1764525540 * 1000));
      expect(a.files.single.name, 'template.docx');
      expect(a.activityHtml, contains('Upload PDF'));
      expect(assignments.last.dueDate, isNull);
      expect(assignments.last.noSubmissions, isTrue);

      expect(await moodle.submissionStatus('tok123', 501), 'submitted');
    });
  });

  group('MoodleMapper', () {
    const mapper = MoodleMapper(baseUrl: base);
    final now = DateTime(2026, 11, 30, 10);
    final course = Course(
      id: 'c1',
      name: 'Basis Data',
      source: ItemSource.moodle,
      externalId: '12',
      createdAt: now,
      updatedAt: now,
    );
    final assignment = MoodleAssignment(
      id: 501,
      cmid: 9001,
      courseId: 12,
      name: 'Laporan &amp; Analisis',
      dueDate: DateTime(2026, 12, 3, 23, 59),
      introHtml: '<p>Kerjakan</p>',
      activityHtml: '<p>Upload PDF</p>',
      files: const [MoodleFile(name: 'template.docx')],
    );
    var ids = 0;
    String newId() => 'id${ids++}';

    test('new task: Moodle fields, link to activity page, cleaned title', () {
      final t = mapper.task(
        a: assignment,
        course: course,
        existing: null,
        state: const MoodleSubmissionState(status: 'new'),
        newId: newId,
        now: now,
      );
      expect(t.title, 'Laporan & Analisis');
      expect(t.source, ItemSource.moodle);
      expect(t.externalId, '501');
      expect(t.courseId, 'c1');
      expect(t.course, 'Basis Data');
      expect(t.externalUrl, '$base/mod/assign/view.php?id=9001');
      // Kept as HTML so tables and formatting survive; rendered by MoodleHtml.
      expect(t.description, '<p>Kerjakan</p>');
      expect(t.instructions, '<p>Upload PDF</p>');
      expect(t.attachments.single.name, 'template.docx');
      expect(t.isCompleted, isFalse);
    });

    test('already submitted on first import arrives as done', () {
      final t = mapper.task(
        a: assignment,
        course: course,
        existing: null,
        state: const MoodleSubmissionState(status: 'submitted'),
        newId: newId,
        now: now,
      );
      expect(t.isCompleted, isTrue);
      expect(t.completedAt, now);
    });

    test('re-sync keeps the user\'s checkbox, order, notes and hidden state', () {
      final existing = PersonalTask(
        id: 'keep-me',
        title: 'Old title',
        dueAt: DateTime(2026, 12, 1),
        notes: 'tanya asdos',
        manualOrder: 2,
        isCompleted: false,
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now.subtract(const Duration(days: 3)),
        archivedAt: now.subtract(const Duration(days: 1)),
        source: ItemSource.moodle,
        externalId: '501',
      );
      final t = mapper.task(
        a: assignment,
        course: course,
        existing: existing,
        state: const MoodleSubmissionState(status: 'submitted'), // submitted later: checkbox stays manual
        newId: newId,
        now: now,
      );
      expect(t.id, 'keep-me');
      expect(t.title, 'Laporan & Analisis');
      expect(t.dueAt, DateTime(2026, 12, 3, 23, 59));
      expect(t.notes, 'tanya asdos');
      expect(t.manualOrder, 2);
      expect(t.isCompleted, isFalse);
      expect(t.isSubmitted, isTrue);
      expect(t.archivedAt, existing.archivedAt);
      expect(t.createdAt, existing.createdAt);
      expect(MoodleMapper.differs(existing, t), isTrue);
    });

    test('a missing status keeps the last known one', () {
      final first = mapper.task(
        a: assignment, course: course, existing: null, state: const MoodleSubmissionState(status: 'draft'), newId: newId, now: now);
      final again = mapper.task(
        a: assignment, course: course, existing: first, state: null, newId: newId, now: now);
      expect(again.submissionStatus, 'draft');
      expect(MoodleMapper.differs(first, again), isFalse);
    });

    test('graded without a submission ticks itself once', () {
      final t = mapper.task(
        a: assignment,
        course: course,
        existing: null,
        state: const MoodleSubmissionState(status: 'new', graded: true, gradeText: '80,00 / 100,00'),
        newId: newId,
        now: now,
      );
      expect(t.isCompleted, isTrue);
      expect(t.meta['graded'], isTrue);
      // The user unticks it: the next sync must not tick it again.
      final unticked = t.copyWith(isCompleted: false);
      final again = mapper.task(
        a: assignment,
        course: course,
        existing: unticked,
        state: const MoodleSubmissionState(status: 'new', graded: true),
        newId: newId,
        now: now,
      );
      expect(again.isCompleted, isFalse);
    });

    test('closed and never submitted becomes "Tidak kumpul"', () {
      final closed = MoodleAssignment(
        id: 502,
        cmid: 9002,
        courseId: 12,
        name: 'Kuis lama',
        dueDate: now.subtract(const Duration(days: 3)),
        config: MoodleSubmissionConfig(cutoffDate: now.subtract(const Duration(days: 1))),
      );
      PersonalTask map(MoodleSubmissionState s) => mapper.task(
          a: closed, course: course, existing: null, state: s, newId: newId, now: now);
      expect(map(const MoodleSubmissionState(status: 'new')).isUnsubmittedClosed(now), isTrue);
      expect(map(const MoodleSubmissionState(status: 'draft')).isUnsubmittedClosed(now), isTrue);
      // An extension past today keeps it open.
      final ext = map(MoodleSubmissionState(status: 'new', extensionDue: now.add(const Duration(days: 2))));
      expect(ext.isUnsubmittedClosed(now), isFalse);
      // No cut-off: Moodle takes late work, so it stays "Terlambat".
      final open = mapper.task(
          a: assignment, course: course, existing: null,
          state: const MoodleSubmissionState(status: 'new'), newId: newId,
          now: DateTime(2027, 1, 1));
      expect(open.isUnsubmittedClosed(DateTime(2027, 1, 1)), isFalse);
    });

    test('course name falls back to short name', () {
      final c = mapper.course(
        const MoodleCourse(id: 4, fullName: '', shortName: 'PPL-B', viewUrl: '$base/c'),
        null,
        newId,
        now,
      );
      expect(c.name, 'PPL-B');
      expect(c.isMoodle, isTrue);
      expect(c.externalId, '4');
    });
  });

  test('PersonalTask round-trips Moodle fields through the database map', () {
    final now = DateTime(2026, 11, 30, 10);
    final t = PersonalTask(
      id: 'x',
      title: 'Tugas',
      courseId: 'c1',
      course: 'Basis Data',
      createdAt: now,
      updatedAt: now,
      source: ItemSource.moodle,
      externalId: '501',
      externalUrl: '$base/mod/assign/view.php?id=9001',
      description: 'd',
      instructions: 'i',
      attachments: const [TaskAttachment(name: 'a.pdf', mimeType: 'application/pdf')],
      submissionStatus: 'submitted',
    );
    final back = PersonalTask.fromMap(t.toMap());
    expect(back.source, ItemSource.moodle);
    expect(back.courseId, 'c1');
    expect(back.attachments, t.attachments);
    expect(back.submissionStatus, 'submitted');
    expect(MoodleMapper.differs(t, back), isFalse);
  });
}
