import 'dart:convert';
import 'dart:io';

import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_account_store.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_client.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_file_types.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_session.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const base = 'https://moodle.example.edu';

class _Req {
  _Req(this.path, this.fields, this.headers, this.body);
  final String path;
  final Map<String, String> fields;
  final Map<String, String> headers;
  final String body;
}

/// Fake Moodle: web-service functions by name, plus upload and file paths.
(MoodleClient, List<_Req>) fakeMoodle(Map<String, dynamic Function(Map<String, String>)> functions) {
  final log = <_Req>[];
  var uploads = 0;
  final client = MockClient((req) async {
    final isMultipart = (req.headers['content-type'] ?? '').startsWith('multipart/');
    final fields = req.method == 'POST' && !isMultipart
        ? Uri.splitQueryString(req.body)
        : req.url.queryParameters;
    log.add(_Req(req.url.path, fields, req.headers, isMultipart ? req.body : ''));
    if (req.url.path == '/webservice/upload.php') {
      uploads++;
      final m = RegExp(r'name="itemid"\r\n\r\n(\d+)').firstMatch(req.body);
      final item = int.parse(m!.group(1)!);
      return http.Response(jsonEncode([
        {'itemid': item == 0 ? 777 : item, 'filename': 'f$uploads'},
      ]), 200);
    }
    if (req.url.path.startsWith('/webservice/pluginfile.php')) {
      return http.Response('REMOTE-BYTES', 200, headers: {'content-type': 'application/pdf'});
    }
    final fn = functions[fields['wsfunction']];
    if (fn == null) return http.Response('<html>?</html>', 404);
    return http.Response.bytes(utf8.encode(jsonEncode(fn(fields))), 200);
  });
  return (MoodleClient(baseUrl: base, httpClient: client), log);
}

class _MemoryStore extends MoodleAccountStore {
  _MemoryStore({this.privateToken = 'priv'});
  final String? privateToken;

  @override
  Future<String?> readToken() async => 'tok';
  @override
  Future<String?> readPrivateToken() async => privateToken;
  @override
  Future<MoodleAccount?> readAccount() async =>
      const MoodleAccount(userId: 7, fullName: 'Mahasiswa', username: 'mhs');
}

void main() {
  group('in-app browser sign-in', () {
    test('asks for a one-time key as a mobile app and builds the auto-login URL', () async {
      final (client, log) = fakeMoodle({
        'tool_mobile_get_autologin_key': (_) =>
            {'key': 'k1', 'autologinurl': '$base/admin/tool/mobile/autologin.php'},
      });
      final session = MoodleSession(client: client, store: _MemoryStore());
      final url = await session.autologinUrl('$base/mod/assign/view.php?id=9');
      final uri = Uri.parse(url!);
      expect(uri.path, '/admin/tool/mobile/autologin.php');
      expect(uri.queryParameters, {
        'userid': '7',
        'key': 'k1',
        'urltogo': '$base/mod/assign/view.php?id=9',
      });
      expect(log.single.fields['privatetoken'], 'priv', reason: 'sent in the POST body');
      expect(log.single.headers['user-agent'] ?? log.single.headers['User-Agent'],
          contains('MoodleMobile'));

      // Moodle allows one key per 6 minutes: don't burn a request.
      expect(await session.autologinUrl('$base/'), isNull);
      expect(session.lastFailure, AutologinUnavailable.rateLimited);
      expect(log, hasLength(1));
    });

    test('accounts connected before auto-login fall back to signing in by hand', () async {
      final (client, log) = fakeMoodle({});
      final session = MoodleSession(client: client, store: _MemoryStore(privateToken: null));
      expect(await session.autologinUrl('$base/'), isNull);
      expect(session.lastFailure, AutologinUnavailable.noPrivateToken);
      expect(log, isEmpty);
    });

    test('web file links become token downloads', () {
      final client = MoodleClient(baseUrl: base);
      expect(
        client.tokenizedFileUrl('$base/pluginfile.php/5/mod_resource/content/1/Modul%201.pdf', 't'),
        '$base/webservice/pluginfile.php/5/mod_resource/content/1/Modul%201.pdf?token=t',
      );
      expect(
        client.tokenizedFileUrl('$base/webservice/pluginfile.php/5/x/a.pdf?forcedownload=1', 't'),
        '$base/webservice/pluginfile.php/5/x/a.pdf?forcedownload=1&token=t',
      );
    });
  });

  group('quizzes', () {
    test('parses quizzes, attempts and best grade', () async {
      final (client, _) = fakeMoodle({
        'mod_quiz_get_quizzes_by_courses': (_) => {
              'quizzes': [
                {
                  'id': 31,
                  'coursemodule': 4031,
                  'course': 12,
                  'name': 'Kuis 1',
                  'intro': '<p>Bab 1-3</p>',
                  'timeopen': 1764460800,
                  'timeclose': 1764547200,
                  'timelimit': 1800,
                  'attempts': 2,
                  'grade': 100,
                  'decimalpoints': 2,
                },
              ],
            },
        'mod_quiz_get_user_attempts': (_) => {
              'attempts': [
                {'state': 'finished'},
                {'state': 'inprogress'},
              ],
            },
        'mod_quiz_get_user_best_grade': (_) => {'hasgrade': true, 'grade': 85.5},
      });
      final q = (await client.quizzes('tok', [12])).single;
      expect(q.cmid, 4031);
      expect(q.timeLimit, 1800);
      expect(q.closesAt, DateTime.fromMillisecondsSinceEpoch(1764547200 * 1000));
      final s = await client.quizState('tok', 31);
      expect(s.finishedAttempts, 1);
      expect(s.inProgress, isTrue);
      expect(s.bestGrade, 85.5);
      expect(s.status, 'finished');
    });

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
    MoodleQuiz quiz({DateTime? closes}) => MoodleQuiz(
          id: 31,
          cmid: 4031,
          courseId: 12,
          name: 'Kuis 1',
          closesAt: closes,
          timeLimit: 1800,
          attemptsAllowed: 2,
          maxGrade: 100,
        );
    PersonalTask map(MoodleQuiz q, MoodleQuizState? s, {PersonalTask? existing}) => mapper.quiz(
          q: q,
          course: course,
          existing: existing,
          state: s,
          newId: () => 'q1',
          now: now,
        );

    test('a finished attempt completes the quiz and keeps the grade', () {
      final t = map(
        quiz(closes: now.add(const Duration(days: 2))),
        const MoodleQuizState(finishedAttempts: 1, bestGrade: 85.5),
      );
      expect(t.kind, TaskKind.quiz);
      expect(t.externalId, 'quiz:31');
      expect(t.externalUrl, '$base/mod/quiz/view.php?id=4031');
      expect(t.isCompleted, isTrue);
      expect(t.isMissedQuiz, isFalse);
      expect(t.completionIsManual, isFalse);
      final info = QuizInfo.of(t);
      expect(info.grade, 85.5);
      expect(info.maxGrade, 100);
      expect(info.attemptsUsed, 1);
      expect(info.timeLimit, const Duration(minutes: 30));
    });

    test('a closed quiz without attempts counts as done, but missed', () {
      final t = map(quiz(closes: now.subtract(const Duration(hours: 1))), const MoodleQuizState());
      expect(t.isCompleted, isTrue);
      expect(t.isMissedQuiz, isTrue);
    });

    test('an open quiz stays open; reopening by the lecturer un-completes it', () {
      final open = map(quiz(closes: now.add(const Duration(days: 1))), const MoodleQuizState());
      expect(open.isCompleted, isFalse);
      final closed = map(quiz(closes: now.subtract(const Duration(days: 1))), const MoodleQuizState());
      final reopened = map(
        quiz(closes: now.add(const Duration(days: 3))),
        const MoodleQuizState(),
        existing: closed,
      );
      expect(reopened.id, closed.id);
      expect(reopened.isCompleted, isFalse);
      expect(reopened.completedAt, isNull);
    });

    test('when Moodle could not be asked, the last grade is kept', () {
      final first = map(
        quiz(closes: now.add(const Duration(days: 1))),
        const MoodleQuizState(finishedAttempts: 1, bestGrade: 70),
      );
      final again = map(quiz(closes: now.add(const Duration(days: 1))), null, existing: first);
      expect(QuizInfo.of(again).grade, 70);
      expect(again.isCompleted, isTrue);
      expect(MoodleMapper.differs(first, again), isFalse);
    });
  });

  group('submissions', () {
    test('reads the assignment rules from its configs', () {
      final c = MoodleClient.parseSubmissionConfig({
        'submissiondrafts': 1,
        'requiresubmissionstatement': 1,
        'submissionstatement': 'Ini karya saya sendiri.',
        'teamsubmission': 0,
        'cutoffdate': 1764633600,
        'configs': [
          {'subtype': 'assignsubmission', 'plugin': 'file', 'name': 'enabled', 'value': '1'},
          {'subtype': 'assignsubmission', 'plugin': 'file', 'name': 'maxfilesubmissions', 'value': '3'},
          {'subtype': 'assignsubmission', 'plugin': 'file', 'name': 'maxsubmissionsizebytes', 'value': '5242880'},
          {'subtype': 'assignsubmission', 'plugin': 'file', 'name': 'filetypeslist', 'value': '.pdf,.docx'},
          {'subtype': 'assignsubmission', 'plugin': 'onlinetext', 'name': 'enabled', 'value': '1'},
          {'subtype': 'assignsubmission', 'plugin': 'onlinetext', 'name': 'wordlimitenabled', 'value': '1'},
          {'subtype': 'assignsubmission', 'plugin': 'onlinetext', 'name': 'wordlimit', 'value': '300'},
          {'subtype': 'assignfeedback', 'plugin': 'file', 'name': 'enabled', 'value': '0'},
        ],
      });
      expect(c.fileEnabled, isTrue);
      expect(c.maxFiles, 3);
      expect(c.maxBytes, 5242880);
      expect(c.fileTypes, '.pdf,.docx');
      expect(c.textEnabled, isTrue);
      expect(c.wordLimit, 300);
      expect(c.requireSubmitButton, isTrue);
      expect(c.requireStatement, isTrue);
      expect(c.cutoffDate, isNotNull);
    });

    test('reads the current submission, preferring the group one', () {
      final s = MoodleClient.parseSubmissionState({
        'lastattempt': {
          'submission': {'status': 'new'},
          'teamsubmission': {
            'status': 'draft',
            'plugins': [
              {
                'type': 'file',
                'fileareas': [
                  {
                    'area': 'submission_files',
                    'files': [
                      {'filename': 'laporan.pdf', 'filesize': 2048, 'fileurl': '$base/webservice/pluginfile.php/1/a/laporan.pdf'},
                    ],
                  },
                ],
              },
              {
                'type': 'onlinetext',
                'editorfields': [
                  {'name': 'onlinetext', 'text': '<p>Jawaban</p>', 'format': 1},
                ],
              },
            ],
          },
          'canedit': true,
          'cansubmit': true,
          'locked': false,
          'graded': false,
        },
        'feedback': {'gradefordisplay': '85,00 / 100,00'},
      });
      expect(s.status, 'draft');
      expect(s.files.single.name, 'laporan.pdf');
      expect(s.files.single.size, 2048);
      expect(s.onlineTextHtml, '<p>Jawaban</p>');
      expect(s.canEdit, isTrue);
      expect(s.gradeText, '85,00 / 100,00');
    });

    test('uploads new and kept files into one draft, saves, then submits', () async {
      final (client, log) = fakeMoodle({
        'mod_assign_save_submission': (_) => [],
        'mod_assign_submit_for_grading': (_) => [],
        'mod_assign_get_submission_status': (_) => {
              'lastattempt': {
                'submission': {'status': 'submitted'},
                'canedit': false,
              },
            },
      });
      final session = MoodleSession(client: client, store: _MemoryStore());
      final service = MoodleSubmissionService(session: session);
      final dir = await Directory.systemTemp.createTemp('acikiwir');
      addTearDown(() => dir.delete(recursive: true));
      final local = File('${dir.path}/baru.pdf')..writeAsStringSync('LOCAL');
      final stages = <String>[];

      final state = await service.save(
        assignId: 501,
        files: [
          const SubmissionFile.remote(MoodleFile(
            name: 'lama.pdf',
            url: '$base/webservice/pluginfile.php/1/assignsubmission_file/submission_files/9/lama.pdf',
          )),
          SubmissionFile.local(localPath: local.path, name: 'baru.pdf', size: 5),
        ],
        textHtml: plainTextToHtml('Halo'),
        submitForGrading: true,
        acceptStatement: true,
        onProgress: stages.add,
      );

      expect(state.status, 'submitted');
      final paths = log.map((r) => r.path).toList();
      expect(paths, [
        '/webservice/pluginfile.php/1/assignsubmission_file/submission_files/9/lama.pdf',
        '/webservice/upload.php',
        '/webservice/upload.php',
        '/webservice/rest/server.php',
        '/webservice/rest/server.php',
        '/webservice/rest/server.php',
      ]);
      expect(log[0].fields['token'], 'tok');
      final uploads = log.where((r) => r.path == '/webservice/upload.php').toList();
      expect(uploads[0].body, contains('REMOTE-BYTES'));
      expect(uploads[0].body, contains('name="itemid"\r\n\r\n0'));
      expect(uploads[1].body, contains('LOCAL'));
      expect(uploads[1].body, contains('name="itemid"\r\n\r\n777'), reason: 'same draft area');
      final save = log[3].fields;
      expect(save['wsfunction'], 'mod_assign_save_submission');
      expect(save['plugindata[files_filemanager]'], '777');
      expect(save['plugindata[onlinetext_editor][text]'], '<p>Halo</p>');
      expect(save['plugindata[onlinetext_editor][format]'], '1');
      final submit = log[4].fields;
      expect(submit['wsfunction'], 'mod_assign_submit_for_grading');
      expect(submit['acceptsubmissionstatement'], '1');
      expect(stages.first, 'Mengunggah 1/2…');
    });

    test('remove submission sends the user and assignment, then re-reads the state', () async {
      final (client, log) = fakeMoodle({
        'mod_assign_remove_submission': (_) => {'status': true, 'warnings': []},
        'mod_assign_get_submission_status': (_) => {
              'lastattempt': {
                'submission': {'status': 'new', 'plugins': []},
                'canedit': true,
              },
            },
      });
      final service = MoodleSubmissionService(session: MoodleSession(client: client, store: _MemoryStore()));
      final st = await service.remove(42);
      expect(st.status, 'new');
      expect(st.files, isEmpty);
      final remove = log.firstWhere((r) => r.fields['wsfunction'] == 'mod_assign_remove_submission').fields;
      expect(remove['userid'], '7');
      expect(remove['assignid'], '42');
    });

    test('remove refused by Moodle surfaces the warning', () async {
      final (client, _) = fakeMoodle({
        'mod_assign_remove_submission': (_) => {
              'status': false,
              'warnings': [
                {'item': 'x', 'warningcode': 'submissionslocked', 'message': 'locked'},
              ],
            },
      });
      final service = MoodleSubmissionService(session: MoodleSession(client: client, store: _MemoryStore()));
      await expectLater(
        service.remove(42),
        throwsA(isA<MoodleException>().having((e) => e.code, 'code', 'submissionslocked')),
      );
    });

    test('Moodle warnings on save become errors', () async {
      final (client, _) = fakeMoodle({
        'mod_assign_save_submission': (_) => [
              {'item': 'x', 'warningcode': 'submissionslocked', 'message': 'locked'},
            ],
      });
      await expectLater(
        client.saveSubmission('tok', assignId: 1, textHtml: '<p>a</p>'),
        throwsA(isA<MoodleException>()
            .having((e) => e.code, 'code', 'submissionslocked')
            .having((e) => e.friendly, 'friendly', contains('dikunci'))),
      );
    });
  });

  group('accepted file types', () {
    test('extensions, groups, mime types and unknown groups', () {
      final pdfDocx = AcceptedFileTypes.parse('.pdf, .docx');
      expect(pdfDocx.allows('Laporan.PDF'), isTrue);
      expect(pdfDocx.allows('foto.png'), isFalse);
      expect(pdfDocx.describe(), 'PDF, DOCX');

      final doc = AcceptedFileTypes.parse('document;.zip');
      expect(doc.allows('tugas.odt'), isTrue);
      expect(doc.allows('arsip.zip'), isTrue);
      expect(doc.describe(), 'Dokumen, ZIP');

      expect(AcceptedFileTypes.parse('image/*').allows('a.jpg'), isTrue);
      expect(AcceptedFileTypes.parse('somethingnew').allows('a.xyz'), isNull);
      expect(AcceptedFileTypes.parse('').allows('apa.saja'), isTrue);
      expect(AcceptedFileTypes.parse('*').describe(), 'Semua tipe file');
    });

    test('plain text becomes safe HTML; words are counted', () {
      expect(plainTextToHtml('a & <b>\nbaris 2\n\nparagraf 2'),
          '<p>a &amp; &lt;b&gt;<br>baris 2</p><p>paragraf 2</p>');
      expect(countWords('  satu dua\ntiga  '), 3);
      expect(countWords(''), 0);
      expect(formatBytes(5242880), '5,0 MB');
    });
  });

  test('kind and meta survive the database map', () {
    final now = DateTime(2026, 11, 30);
    final t = PersonalTask(
      id: 'q',
      title: 'Kuis',
      createdAt: now,
      updatedAt: now,
      source: ItemSource.moodle,
      kind: TaskKind.quiz,
      externalId: 'quiz:31',
      submissionStatus: 'finished',
      meta: const {'grade': 85.5, 'maxGrade': 100, 'courseId': 12},
      attachments: const [TaskAttachment(name: 'a.pdf', url: '$base/x/a.pdf', size: 10)],
    );
    final back = PersonalTask.fromMap(t.toMap());
    expect(back.kind, TaskKind.quiz);
    expect(back.meta['grade'], 85.5);
    expect(back.moodleCourseId, 12);
    expect(back.attachments.single.url, '$base/x/a.pdf');
    expect(PersonalTask.fromMap({...t.toMap(), 'kind': null, 'meta': null}).kind, TaskKind.task);
  });
}
