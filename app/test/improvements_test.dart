import 'package:acikiwir_tasks/app.dart';
import 'package:acikiwir_tasks/core/security/app_lock_service.dart';
import 'package:acikiwir_tasks/core/theme/app_theme.dart';
import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/group.dart';
import 'package:acikiwir_tasks/domain/models/hlc.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/features/courses/courses_screen.dart';
import 'package:acikiwir_tasks/features/dashboard/priority_dashboard_screen.dart';
import 'package:acikiwir_tasks/features/groups/group_board_screen.dart';
import 'package:acikiwir_tasks/features/groups/group_detail_screen.dart';
import 'package:acikiwir_tasks/features/settings/settings_screen.dart';
import 'package:acikiwir_tasks/features/tasks/moodle_task_sheet.dart';
import 'package:acikiwir_tasks/providers.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_account_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _FakeTasks extends PersonalTasksNotifier {
  _FakeTasks(this.initial);
  final List<PersonalTask> initial;
  String? lastAddedNotes;
  String? lastUpdatedNotes;

  @override
  Future<List<PersonalTask>> build() async => initial;

  @override
  Future<void> addTask({
    required String title,
    String course = '',
    String notes = '',
    DateTime? dueAt,
  }) async {
    lastAddedNotes = notes;
    final now = DateTime.now();
    final created = PersonalTask(
      id: 'new-${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim(),
      course: course.trim(),
      notes: notes.trim(),
      dueAt: dueAt,
      createdAt: now,
      updatedAt: now,
    );
    state = AsyncData([...(state.valueOrNull ?? initial), created]);
  }

  @override
  Future<PersonalTask> updateTaskNotes(PersonalTask task, String notes) async {
    lastUpdatedNotes = notes.trim();
    final updated = task.copyWith(notes: notes.trim(), updatedAt: DateTime.now());
    state = AsyncData([
      for (final t in state.valueOrNull ?? initial) t.id == task.id ? updated : t,
    ]);
    return updated;
  }
}

class _FakeCourses extends CoursesNotifier {
  _FakeCourses(this.initial);
  final List<Course> initial;

  @override
  Future<List<Course>> build() async => initial;
}

class _FakeGroups extends GroupsNotifier {
  _FakeGroups(this.initial);
  final List<TaskGroup> initial;

  @override
  Future<List<TaskGroup>> build() async => initial;
}

class _FakeMoodle extends MoodleAccountNotifier {
  @override
  Future<MoodleAccount?> build() async => null;

  @override
  Future<void> syncIfStale() async {}
}

class _FakeThemeMode extends ThemeModeNotifier {
  ThemeMode _mode = ThemeMode.system;

  @override
  Future<ThemeMode> build() async => _mode;

  @override
  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    state = AsyncData(mode);
  }
}

class _FakeLockService extends AppLockService {
  @override
  Future<bool> authenticateIfEnabled() async => true;

  @override
  Future<bool> isAppLockEnabled() async => false;
}

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  final now = DateTime.now();
  final hlc = Hlc(wallTimeMs: now.millisecondsSinceEpoch, counter: 0, nodeId: 'dev1');

  final courses = [
    Course(
      id: 'c1',
      name: 'Basis Data',
      shortName: 'IF-BD',
      source: ItemSource.moodle,
      externalId: '10',
      createdAt: now,
      updatedAt: now,
    ),
    Course(
      id: 'c2',
      name: 'Pemrograman Mobile',
      createdAt: now,
      updatedAt: now,
    ),
    Course(
      id: 'c3',
      name: 'Kecerdasan Buatan',
      createdAt: now,
      updatedAt: now,
    ),
    Course(
      id: 'c4',
      name: 'Rekayasa Perangkat Lunak',
      createdAt: now,
      updatedAt: now,
    ),
  ];

  final tasks = [
    PersonalTask(
      id: 't1',
      title: 'Laporan Normalisasi',
      course: 'Basis Data',
      courseId: 'c1',
      source: ItemSource.moodle,
      kind: TaskKind.assign,
      externalId: '501',
      dueAt: DateTime(now.year, now.month, now.day, 23, 59),
      description: '<p>Kumpulkan PDF</p>',
      createdAt: now,
      updatedAt: now,
    ),
    PersonalTask(
      id: 't2',
      title: 'Kuis SQL Lanjutan',
      course: 'Basis Data',
      courseId: 'c1',
      source: ItemSource.moodle,
      kind: TaskKind.quiz,
      externalId: 'quiz:601',
      dueAt: now.add(const Duration(days: 2)),
      createdAt: now,
      updatedAt: now,
    ),
    PersonalTask(
      id: 't3',
      title: 'Belajar Flutter State',
      course: 'Pemrograman Mobile',
      courseId: 'c2',
      notes: 'Baca dokumentasi Riverpod',
      dueAt: now.add(const Duration(days: 5)),
      createdAt: now,
      updatedAt: now,
    ),
  ];

  final group = TaskGroup(
    id: 'g1',
    idHash: 'hash-g1',
    name: 'Kelompok 3 PPL',
    groupKeyB64: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    createdAt: now,
  );

  final members = [
    GroupMember(
      groupId: 'g1',
      memberId: 'm1',
      displayName: 'Andi',
      role: 'creator',
      joinedAt: now,
      hlc: hlc,
    ),
    GroupMember(
      groupId: 'g1',
      memberId: 'm2',
      displayName: 'Budi',
      role: 'member',
      joinedAt: now,
      hlc: hlc,
    ),
  ];

  final groupTasks = [
    GroupTask(
      id: 'gt1',
      groupId: 'g1',
      title: 'Desain ERD',
      description: 'Pakai dbdiagram.io',
      assigneeId: 'm1',
      dueAt: DateTime(now.year, now.month, now.day, 23, 59),
      hlc: hlc,
      updatedBy: 'm1',
    ),
    GroupTask(
      id: 'gt2',
      groupId: 'g1',
      title: 'Susun Slide Presentasi',
      assigneeId: 'm2',
      isCompleted: true,
      completedAt: now,
      hlc: hlc,
      updatedBy: 'm2',
    ),
  ];

  Widget buildScope(
    Widget child, {
    _FakeTasks? tasksNotifier,
    _FakeThemeMode? themeNotifier,
  }) {
    final tNotifier = tasksNotifier ?? _FakeTasks(tasks);
    final thNotifier = themeNotifier ?? _FakeThemeMode();
    return ProviderScope(
      overrides: [
        personalTasksProvider.overrideWith(() => tNotifier),
        coursesProvider.overrideWith(() => _FakeCourses(courses)),
        groupsProvider.overrideWith(() => _FakeGroups([group])),
        groupMembersProvider('g1').overrideWith((ref) async => members),
        groupTasksProvider('g1').overrideWith((ref) async => groupTasks),
        allGroupTasksProvider.overrideWith((ref) async => [(group, groupTasks.first)]),
        moodleAccountProvider.overrideWith(_FakeMoodle.new),
        activeDaysProvider.overrideWith((ref) async => 7),
        themeModeProvider.overrideWith(() => thNotifier),
        savedDisplayNameProvider.overrideWith((ref) async => 'Andi'),
        appLockServiceProvider.overrideWithValue(_FakeLockService()),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: child,
      ),
    );
  }

  testWidgets('dashboard calendar view and week/month switch render cleanly', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildScope(const PriorityDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Jadwal'), findsOneWidget);
    await tester.tap(find.text('Jadwal'));
    await tester.pumpAndSettle();

    expect(find.text('Titik menandakan tenggat tugas'), findsOneWidget);
    expect(find.text('Jadwalkan'), findsOneWidget);
    expect(find.text('Laporan Normalisasi'), findsOneWidget);
    expect(find.text('Desain ERD'), findsOneWidget);

    await tester.tap(find.text('Minggu'));
    await tester.pumpAndSettle();
    expect(find.text('Jadwalkan'), findsOneWidget);
  });

  testWidgets('dashboard search and filter chips filter tasks accurately', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildScope(const PriorityDashboardScreen()));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Kuis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kuis'));
    await tester.pumpAndSettle();
    expect(find.text('Kuis SQL Lanjutan'), findsOneWidget);
    expect(find.text('Laporan Normalisasi'), findsNothing);

    await tester.ensureVisible(find.text('Semua'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();
    expect(find.text('Belajar Flutter State'), findsOneWidget);

    await tester.tap(find.byTooltip('Cari tugas'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Riverpod');
    await tester.pumpAndSettle();
    expect(find.text('Belajar Flutter State'), findsOneWidget);
    expect(find.text('Laporan Normalisasi'), findsNothing);
  });

  testWidgets('notes can be added in TaskEditorSheet and MoodleTaskSheet', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final tasksNotifier = _FakeTasks(tasks);
    await tester.pumpWidget(buildScope(
      const PriorityDashboardScreen(),
      tasksNotifier: tasksNotifier,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tugas baru'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Mau ngerjain apa?'), 'Ringkas BAB 5');
    await tester.tap(find.text('Tambah catatan'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Catatan pribadi (opsional)'),
      'Pakai contoh kode',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(tasksNotifier.lastAddedNotes, 'Pakai contoh kode');

    await tester.pumpWidget(buildScope(
      Scaffold(
        body: Builder(
          builder: (ctx) => MoodleTaskSheet(
            task: tasks.first,
            messenger: ScaffoldMessenger.of(ctx),
          ),
        ),
      ),
      tasksNotifier: tasksNotifier,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tambah catatan pribadi'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Tulis pengingat atau catatan belajar…'),
      'Cek rubrik penilaian',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(tasksNotifier.lastUpdatedNotes, 'Cek rubrik penilaian');
  });

  testWidgets('group board & detail render tasks, member filter, and task editor sheet',
      (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildScope(const GroupBoardScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Kelompok 3 PPL'), findsOneWidget);
    expect(find.text('1 dari 2 tugas selesai'), findsOneWidget);

    await tester.pumpWidget(buildScope(const GroupDetailScreen(groupId: 'g1')));
    await tester.pumpAndSettle();
    expect(find.text('Desain ERD'), findsOneWidget);
    expect(find.text('Susun Slide Presentasi'), findsOneWidget);

    await tester.tap(find.text('Desain ERD'));
    await tester.pumpAndSettle();
    expect(find.text('Ubah tugas kelompok'), findsOneWidget);
    expect(find.text('Simpan perubahan'), findsOneWidget);
  });

  testWidgets('settings screen changes theme mode and displays local summary', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final themeNotifier = _FakeThemeMode();
    await tester.pumpWidget(buildScope(
      const SettingsScreen(),
      themeNotifier: themeNotifier,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ringkasan lokal'), findsOneWidget);
    expect(find.text('Tema aplikasi'), findsOneWidget);

    await tester.tap(find.text('Gelap'));
    await tester.pumpAndSettle();
    expect(await themeNotifier.future, ThemeMode.dark);
  });

  testWidgets('adaptive navigation renders NavigationRail on desktop and NavigationBar on phone',
      (tester) async {
    final notifier = _FakeTasks(tasks);
    final themeNotifier = _FakeThemeMode();
    final scope = ProviderScope(
      overrides: [
        personalTasksProvider.overrideWith(() => notifier),
        coursesProvider.overrideWith(() => _FakeCourses(courses)),
        groupsProvider.overrideWith(() => _FakeGroups([group])),
        groupMembersProvider('g1').overrideWith((ref) async => members),
        groupTasksProvider('g1').overrideWith((ref) async => groupTasks),
        allGroupTasksProvider.overrideWith((ref) async => [(group, groupTasks.first)]),
        moodleAccountProvider.overrideWith(_FakeMoodle.new),
        activeDaysProvider.overrideWith((ref) async => 7),
        themeModeProvider.overrideWith(() => themeNotifier),
        savedDisplayNameProvider.overrideWith((ref) async => 'Andi'),
        appLockServiceProvider.overrideWithValue(_FakeLockService()),
      ],
      child: const AcikiwirApp(),
    );

    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.tap(find.text('Matkul'));
    await tester.pumpAndSettle();
    expect(find.text('Semester ini'), findsOneWidget);

    tester.view.physicalSize = const Size(360, 760);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('courses screen search filters courses', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildScope(const CoursesScreen()));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Cari matkul'), findsOneWidget);
    await tester.tap(find.byTooltip('Cari matkul'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Kecerdasan');
    await tester.pumpAndSettle();
    expect(find.text('Kecerdasan Buatan'), findsOneWidget);
    expect(find.text('Basis Data'), findsNothing);
  });

  test('AppTheme uses Poppins as primary font family in light and dark modes', () {
    final light = AppTheme.light();
    final dark = AppTheme.dark();
    expect(light.textTheme.headlineMedium?.fontFamily, 'Poppins');
    expect(light.textTheme.bodyMedium?.fontFamily, 'Poppins');
    expect(dark.textTheme.titleLarge?.fontFamily, 'Poppins');
    expect(dark.textTheme.labelMedium?.fontFamily, 'Poppins');
  });
}
