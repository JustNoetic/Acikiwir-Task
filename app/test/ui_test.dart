import 'package:acikiwir_tasks/core/format/due_format.dart';
import 'package:acikiwir_tasks/core/theme/app_theme.dart';
import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/group.dart';
import 'package:acikiwir_tasks/domain/models/license_state.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/features/courses/course_detail_screen.dart';
import 'package:acikiwir_tasks/features/courses/courses_screen.dart';
import 'package:acikiwir_tasks/features/dashboard/priority_dashboard_screen.dart';
import 'package:acikiwir_tasks/features/groups/group_board_screen.dart';
import 'package:acikiwir_tasks/features/moodle/submission_screen.dart';
import 'package:acikiwir_tasks/features/settings/settings_screen.dart';
import 'package:acikiwir_tasks/features/tasks/moodle_task_sheet.dart';
import 'package:acikiwir_tasks/providers.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_account_store.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_client.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _FakeTasks extends PersonalTasksNotifier {
  _FakeTasks(this.tasks);
  final List<PersonalTask> tasks;

  @override
  Future<List<PersonalTask>> build() async => tasks;
}

class _FakeGroups extends GroupsNotifier {
  @override
  Future<List<TaskGroup>> build() async => const [];
}

class _FakeLicense extends LicenseStateNotifier {
  @override
  Future<LicenseState> build() async => const LicenseState.free();
}

class _FakeCourses extends CoursesNotifier {
  _FakeCourses(this.courses);
  final List<Course> courses;
  @override
  Future<List<Course>> build() async => courses;
}

class _FakeMoodle extends MoodleAccountNotifier {
  _FakeMoodle(this.account);
  final MoodleAccount? account;
  @override
  Future<MoodleAccount?> build() async => account;
}

class _FakeSubmissions extends MoodleSubmissionService {
  _FakeSubmissions({this.status = 'draft', this.requireSubmitButton = true})
      : super(
          session: MoodleSession(
            client: MoodleClient(baseUrl: 'https://moodle.example.edu'),
            store: MoodleAccountStore(),
          ),
        );

  final String status;
  final bool requireSubmitButton;

  @override
  Future<SubmissionContext> load({required int assignId, required int courseId}) async =>
      SubmissionContext(
        assignment: MoodleAssignment(
          id: assignId,
          cmid: 9001,
          courseId: courseId,
          name: 'Laporan',
          dueDate: DateTime.now().add(const Duration(days: 2)),
          config: MoodleSubmissionConfig(
            fileEnabled: true,
            maxFiles: 2,
            maxBytes: 5242880,
            fileTypes: '.pdf,.docx',
            textEnabled: true,
            wordLimit: 300,
            requireSubmitButton: requireSubmitButton,
            requireStatement: true,
            statement: 'Tugas ini adalah karya saya sendiri.',
          ),
        ),
        state: MoodleSubmissionState(
          status: status,
          canEdit: true,
          files: const [
            MoodleFile(
              name: 'laporan_v1.pdf',
              size: 312000,
              url: 'https://moodle.example.edu/webservice/pluginfile.php/1/a/laporan_v1.pdf',
            ),
          ],
          onlineTextHtml: '<p>Ringkasan hasil praktikum.</p>',
        ),
      );
}

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  group('DueFormat', () {
    final now = DateTime(2026, 11, 30, 14, 0); // Monday

    test('urgency follows calendar days, not 24h windows', () {
      expect(DueFormat.urgencyOf(now.subtract(const Duration(minutes: 1)), now: now),
          Urgency.overdue);
      expect(DueFormat.urgencyOf(DateTime(2026, 11, 30, 23, 59), now: now), Urgency.today);
      expect(DueFormat.urgencyOf(DateTime(2026, 12, 3, 8), now: now), Urgency.soon);
      expect(DueFormat.urgencyOf(DateTime(2026, 12, 4, 8), now: now), Urgency.later);
      expect(DueFormat.urgencyOf(null, now: now), Urgency.none);
      expect(DueFormat.urgencyOf(now, done: true, now: now), Urgency.done);
    });

    test('countdown reads naturally in Indonesian', () {
      expect(DueFormat.countdown(now.subtract(const Duration(days: 2)), now: now),
          'Telat 2 hari');
      expect(DueFormat.countdown(now.subtract(const Duration(hours: 3)), now: now),
          'Telat 3 jam');
      expect(DueFormat.countdown(DateTime(2026, 11, 30, 19, 30), now: now), '5 jam lagi');
      expect(DueFormat.countdown(DateTime(2026, 12, 1, 9), now: now), 'Besok');
      expect(DueFormat.countdown(DateTime(2026, 12, 2, 9), now: now), 'Lusa');
      expect(DueFormat.countdown(DateTime(2026, 12, 7, 9), now: now), '7 hari');
      expect(DueFormat.countdown(null, now: now), '');
    });

    test('dateTime always names the day and date; long countdown says "lagi"', () {
      expect(DueFormat.dateTime(DateTime(2026, 12, 1, 0, 0), now: now), 'Sel, 1 Des · 00:00');
      expect(DueFormat.dateTime(DateTime(2027, 1, 4, 9, 5), now: now), 'Sen, 4 Jan 2027 · 09:05');
      expect(DueFormat.countdown(DateTime(2026, 12, 1, 0, 0), now: now, long: true), 'Besok');
      expect(DueFormat.countdown(DateTime(2026, 12, 5, 10), now: now, long: true), '5 hari lagi');
      expect(DueFormat.countdown(DateTime(2026, 12, 5, 10), now: now), '5 hari');
    });

    test('dueText uses relative day names', () {
      expect(DueFormat.dueText(DateTime(2026, 11, 30, 23, 59), now: now), 'Hari ini · 23:59');
      expect(DueFormat.dueText(DateTime(2026, 12, 1, 10), now: now), 'Besok · 10:00');
      expect(DueFormat.dueText(DateTime(2026, 12, 2, 10), now: now), 'Rab, 2 Des · 10:00');
      expect(DueFormat.dueText(DateTime(2027, 1, 5, 10), now: now), '5 Jan 2027 · 10:00');
    });
  });

  group('screens render without layout errors', () {
    final now = DateTime.now();
    final courses = [
      Course(
        id: 'c-moodle',
        name: 'Basis Data',
        source: ItemSource.moodle,
        externalId: '12',
        createdAt: now,
        updatedAt: now,
      ),
      Course(id: 'c-manual', name: 'Pemrograman Mobile', createdAt: now, updatedAt: now),
    ];
    PersonalTask task(String id, String title, {Duration? due, bool done = false}) =>
        PersonalTask(
          id: id,
          title: title,
          course: id == 'a' ? 'Basis Data' : (id.hashCode.isEven ? 'Pemrograman Mobile' : ''),
          courseId: id == 'a' ? 'c-moodle' : (id.hashCode.isEven ? 'c-manual' : null),
          source: id == 'a' ? ItemSource.moodle : ItemSource.manual,
          kind: id == 'a' ? TaskKind.assign : TaskKind.task,
          externalId: id == 'a' ? '501' : null,
          submissionStatus: id == 'a' ? 'submitted' : null,
          description: id == 'a' ? 'Kerjakan modul 4.' : '',
          dueAt: due == null ? null : now.add(due),
          isCompleted: done,
          completedAt: done ? now : null,
          createdAt: now,
          updatedAt: now,
        );

    final tasks = [
      task('a', 'Laporan praktikum basis data yang judulnya panjang sekali sampai dua baris',
          due: const Duration(hours: -5)),
      // Halfway to midnight, so it is "Hari ini" whatever time the test runs.
      task('b', 'Kuis statistik',
          due: DateTime(now.year, now.month, now.day, 23, 59, 59).difference(now) ~/ 2),
      task('c', 'Makalah etika profesi', due: const Duration(days: 2)),
      task('d', 'Presentasi PPL', due: const Duration(days: 9)),
      task('e', 'Baca jurnal'),
      task('f', 'Tugas 1 kalkulus', due: const Duration(days: -1), done: true),
      PersonalTask(
        id: 'q-open',
        title: 'Kuis 2: Normalisasi',
        course: 'Basis Data',
        courseId: 'c-moodle',
        source: ItemSource.moodle,
        kind: TaskKind.quiz,
        externalId: 'quiz:32',
        submissionStatus: 'new',
        dueAt: now.add(const Duration(days: 1)),
        meta: const {'timeLimit': 1800, 'attemptsAllowed': 2, 'attemptsUsed': 0, 'maxGrade': 100},
        createdAt: now,
        updatedAt: now,
      ),
      PersonalTask(
        id: 'q-missed',
        title: 'Kuis 0: Pengantar',
        course: 'Basis Data',
        courseId: 'c-moodle',
        source: ItemSource.moodle,
        kind: TaskKind.quiz,
        externalId: 'quiz:30',
        submissionStatus: 'new',
        isCompleted: true,
        completedAt: now,
        dueAt: now.subtract(const Duration(days: 3)),
        createdAt: now,
        updatedAt: now,
      ),
    ];
    final finishedQuiz = PersonalTask(
      id: 'q-done',
      title: 'Kuis 1: ERD',
      course: 'Basis Data',
      courseId: 'c-moodle',
      source: ItemSource.moodle,
      kind: TaskKind.quiz,
      externalId: 'quiz:31',
      submissionStatus: 'finished',
      isCompleted: true,
      completedAt: now,
      dueAt: now.subtract(const Duration(days: 1)),
      description: 'Materi pertemuan 1 sampai 3.',
      meta: const {
        'timeLimit': 1800,
        'attemptsAllowed': 2,
        'attemptsUsed': 1,
        'grade': 85.5,
        'maxGrade': 100,
      },
      createdAt: now,
      updatedAt: now,
    );
    final assignmentTask = tasks.first.copyWith(
      submissionStatus: 'draft',
      meta: const {'courseId': 12, 'cmid': 9001},
    );

    Widget app(Widget screen, ThemeData theme, {MoodleAccount? moodle, MoodleSubmissionService? submissions}) =>
        ProviderScope(
          overrides: [
            coursesProvider.overrideWith(() => _FakeCourses(courses)),
            moodleAccountProvider.overrideWith(() => _FakeMoodle(moodle)),
            personalTasksProvider.overrideWith(() => _FakeTasks(tasks)),
            activeDaysProvider.overrideWith((ref) async => 12),
            groupsProvider.overrideWith(_FakeGroups.new),
            licenseStateProvider.overrideWith(_FakeLicense.new),
            moodleSubmissionServiceProvider.overrideWithValue(submissions ?? _FakeSubmissions()),
          ],
          child: MaterialApp(theme: theme, home: screen),
        );

    for (final (name, theme) in [('light', AppTheme.light()), ('dark', AppTheme.dark())]) {
      testWidgets('dashboard ($name)', (tester) async {
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app(const PriorityDashboardScreen(), theme));
        await tester.pumpAndSettle();

        expect(find.text('Tugasmu'), findsOneWidget);
        expect(find.text('Terlambat'), findsOneWidget);
        expect(find.text('Hari ini'), findsOneWidget);
        expect(find.text('1 terlambat'), findsOneWidget);
        expect(find.text('12 hari aktif'), findsOneWidget);

        await tester.tap(find.text('Tugas baru'));
        await tester.pumpAndSettle();
        expect(find.text('Mau ngerjain apa?'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Lusa'), findsOneWidget);
      });

      testWidgets('matkul tab, course page and Moodle task ($name)', (tester) async {
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app(const CoursesScreen(), theme));
        await tester.pumpAndSettle();
        expect(find.text('Hubungkan Moodle'), findsOneWidget);
        expect(find.byTooltip('Diambil dari Moodle'), findsOneWidget, reason: 'badge on the Moodle course');
        expect(find.byTooltip('Dibuat manual'), findsOneWidget, reason: 'badge on the manual course');

        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app(
          const CoursesScreen(),
          theme,
          moodle: MoodleAccount(userId: 1, fullName: 'Arya', username: 'arya', lastSyncAt: now),
        ));
        await tester.pumpAndSettle();
        expect(find.textContaining('sinkron baru saja'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app(const CourseDetailScreen(courseId: 'c-moodle'), theme));
        await tester.pumpAndSettle();
        expect(find.text('Akan datang'), findsOneWidget);
        expect(find.text('Terkumpul'), findsOneWidget);

        await tester.tap(find.textContaining('Laporan praktikum'));
        await tester.pumpAndSettle();
        expect(find.text('Lihat kiriman'), findsOneWidget);
        expect(find.byTooltip('Buka di Moodle'), findsWidgets);
        expect(find.text('Kerjakan modul 4.'), findsOneWidget);
      });

      testWidgets('quiz sheet: grade, automatic status ($name)', (tester) async {
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app(
          Scaffold(
            body: Builder(
              builder: (context) => MoodleTaskSheet(
                task: finishedQuiz,
                messenger: ScaffoldMessenger.of(context),
              ),
            ),
          ),
          theme,
        ));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Kuis dari Moodle'), findsOneWidget);
        expect(find.text('85,5'), findsOneWidget);
        expect(find.text(' / 100'), findsOneWidget);
        expect(find.text('30 menit'), findsOneWidget);
        expect(find.text('1 dari 2'), findsOneWidget);
        expect(find.text('Lihat kuis'), findsOneWidget);
        expect(find.byTooltip('Tandai selesai'), findsNothing, reason: 'quiz status is automatic');

        // Open and missed quizzes on the course page.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app(const CourseDetailScreen(courseId: 'c-moodle'), theme));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Kuis 2: Normalisasi'));
        await tester.pumpAndSettle();
        expect(find.text('Kerjakan kuis'), findsOneWidget);
      });

      testWidgets('submission screen ($name)', (tester) async {
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app(SubmissionScreen(task: assignmentTask), theme));
        await tester.pumpAndSettle();
        expect(find.text('PDF, DOCX · maks 5,0 MB'), findsOneWidget);
        expect(find.text('laporan_v1.pdf'), findsOneWidget);
        expect(find.text('1/2'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('3 / 300 kata'), 200,
            scrollable: find.byType(Scrollable).first);
        expect(find.text('3 / 300 kata'), findsOneWidget);
        expect(find.text('Kirim'), findsOneWidget);
        final draft = find.widgetWithText(OutlinedButton, 'Simpan draf');
        expect(tester.widget<OutlinedButton>(draft).onPressed, isNull, reason: 'nothing changed yet');

        await tester.enterText(find.byType(TextField), 'Ringkasan hasil praktikum minggu ini.');
        await tester.pump();
        expect(find.text('5 / 300 kata'), findsOneWidget);
        expect(tester.widget<OutlinedButton>(draft).onPressed, isNotNull);
      });

      testWidgets('submitted: view first, then edit or remove ($name)', (tester) async {
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app(
          SubmissionScreen(task: assignmentTask),
          theme,
          submissions: _FakeSubmissions(status: 'submitted', requireSubmitButton: false),
        ));
        await tester.pumpAndSettle();
        expect(find.text('Terkumpul'), findsOneWidget);
        expect(find.byTooltip('Hapus kiriman'), findsOneWidget);
        expect(find.byTooltip('Hapus file'), findsNothing, reason: 'read-only until "Ubah kiriman"');

        await tester.tap(find.text('Ubah kiriman'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Hapus file'), findsOneWidget);
        expect(find.text('Batal'), findsOneWidget);
        expect(find.text('Kumpulkan'), findsOneWidget);

        await tester.tap(find.byTooltip('Hapus kiriman'));
        await tester.pumpAndSettle();
        expect(find.text('Hapus kiriman?'), findsOneWidget);
      });

      testWidgets('groups empty state ($name)', (tester) async {
        await tester.pumpWidget(app(GroupBoardScreen(onRequestActivateLicense: () {}), theme));
        await tester.pumpAndSettle();
        expect(find.text('Belum ada kelompok'), findsOneWidget);
      });

      testWidgets('settings ($name)', (tester) async {
        await tester.pumpWidget(app(const SettingsScreen(), theme));
        await tester.pumpAndSettle();
        expect(find.text('Paket Gratis'), findsOneWidget);
        expect(find.text('Aktifkan Premium'), findsOneWidget);
      });
    }
  });
}
