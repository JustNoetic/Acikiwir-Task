import 'package:acikiwir_tasks/app.dart';
import 'package:acikiwir_tasks/core/security/app_lock_service.dart';
import 'package:acikiwir_tasks/domain/models/course.dart';
import 'package:acikiwir_tasks/domain/models/license_state.dart';
import 'package:acikiwir_tasks/domain/models/personal_task.dart';
import 'package:acikiwir_tasks/providers.dart';
import 'package:acikiwir_tasks/services/moodle/moodle_account_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _FakeLicense extends LicenseStateNotifier {
  _FakeLicense(this.initial);
  final LicenseState initial;

  @override
  Future<LicenseState> build() async => initial;
}

class _FakeTasks extends PersonalTasksNotifier {
  _FakeTasks(this.tasks);
  final List<PersonalTask> tasks;

  @override
  Future<List<PersonalTask>> build() async => tasks;
}

class _FakeCourses extends CoursesNotifier {
  @override
  Future<List<Course>> build() async => const [];
}

class _FakeMoodle extends MoodleAccountNotifier {
  @override
  Future<MoodleAccount?> build() async => null;

  @override
  Future<void> syncIfStale() async {}
}

class _FakeTheme extends ThemeModeNotifier {
  @override
  Future<ThemeMode> build() async => ThemeMode.light;
}

class _FakeLock extends AppLockService {
  @override
  Future<bool> authenticateIfEnabled() async => true;

  @override
  Future<bool> isAppLockEnabled() async => false;
}

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  final now = DateTime.now();
  final sampleTask = PersonalTask(
    id: 't-1',
    title: 'Tugas Algoritma',
    course: 'Algoritma',
    notes: 'Bab 3 halaman 42',
    dueAt: now.add(const Duration(days: 2)),
    createdAt: now,
    updatedAt: now,
  );

  Widget buildApp(LicenseState licenseState) {
    return ProviderScope(
      overrides: [
        licenseStateProvider.overrideWith(() => _FakeLicense(licenseState)),
        personalTasksProvider.overrideWith(() => _FakeTasks([sampleTask])),
        coursesProvider.overrideWith(_FakeCourses.new),
        moodleAccountProvider.overrideWith(_FakeMoodle.new),
        activeDaysProvider.overrideWith((ref) async => 3),
        themeModeProvider.overrideWith(_FakeTheme.new),
        appLockServiceProvider.overrideWithValue(_FakeLock()),
      ],
      child: const AcikiwirApp(),
    );
  }

  testWidgets('unverified first launch shows online activation gate', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildApp(
      const LicenseState.unverified(
        errorMessage: 'Tidak dapat terhubung ke internet.',
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Aktifkan uji coba 7 hari'), findsOneWidget);
    expect(find.text('Masuk / Daftar akun'), findsOneWidget);
    expect(find.text('Tugas Algoritma'), findsNothing);
  });

  testWidgets('active trial shows countdown banner and opens task editor', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildApp(
      LicenseState(
        status: LicenseStatus.trial,
        plan: 'trial',
        expiresAt: now.add(const Duration(days: 5)),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Uji coba gratis · sisa'), findsOneWidget);
    expect(find.text('Tugas Algoritma'), findsOneWidget);

    await tester.tap(find.text('Tugas baru'));
    await tester.pumpAndSettle();
    expect(find.text('Mau ngerjain apa?'), findsOneWidget);
  });

  testWidgets('expired trial enforces read-only mode while allowing viewing tasks',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildApp(
      const LicenseState(status: LicenseStatus.trialExpired),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Uji coba berakhir · Mode baca saja'), findsOneWidget);
    expect(find.text('Tugas Algoritma'), findsOneWidget);

    // Tapping "Tugas baru" opens AccountPaywallSheet instead of TaskEditorSheet.
    await tester.tap(find.text('Tugas baru'));
    await tester.pumpAndSettle();
    expect(find.text('Akun Acikiwir'), findsOneWidget);
    expect(find.text('Uji coba 7 hari berakhir'), findsOneWidget);
    expect(find.text('Mau ngerjain apa?'), findsNothing);

    // Dismiss sheet, then tap existing task -> opens read-only Detail tugas.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tugas Algoritma'));
    await tester.pumpAndSettle();
    expect(find.text('Detail tugas'), findsOneWidget);
    expect(find.text('Aktifkan untuk mengubah'), findsOneWidget);
    expect(find.text('Simpan perubahan'), findsNothing);
  });

  testWidgets('signed-in unpaid account shows read-only banner and redeem key form',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildApp(
      const LicenseState(
        status: LicenseStatus.unpaid,
        isSignedIn: true,
        userEmail: 'mhs@unai.edu',
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Akun belum aktif · Mode baca saja'), findsOneWidget);

    await tester.tap(find.text('Aktifkan'));
    await tester.pumpAndSettle();
    expect(find.text('mhs@unai.edu'), findsOneWidget);
    expect(find.text('Tebus serial key'), findsOneWidget);
    expect(find.text('Aktifkan sekarang'), findsOneWidget);
  });

  testWidgets('active paid account hides top banner and allows full access',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildApp(
      LicenseState(
        status: LicenseStatus.active,
        isSignedIn: true,
        userEmail: 'paid@unai.edu',
        plan: 'semester',
        expiresAt: now.add(const Duration(days: 120)),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Mode baca saja'), findsNothing);
    expect(find.textContaining('Uji coba gratis'), findsNothing);
    expect(find.text('Tugas Algoritma'), findsOneWidget);
  });

  test('PersonalTasksNotifier blocks mutations when read-only', () async {
    final container = ProviderContainer(
      overrides: [
        licenseStateProvider.overrideWith(
          () => _FakeLicense(const LicenseState(status: LicenseStatus.unpaid, isSignedIn: true)),
        ),
        personalTasksProvider.overrideWith(() => _FakeTasks([sampleTask])),
      ],
    );
    addTearDown(container.dispose);

    await container.read(licenseStateProvider.future);
    expect(container.read(canEditProvider), isFalse);

    await expectLater(
      container.read(personalTasksProvider.notifier).addTask(title: 'Blocked'),
      throwsA(isA<ReadOnlyAccessException>()),
    );
  });
}
