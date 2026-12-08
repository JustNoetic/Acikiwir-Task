import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewCookieManager;

import 'core/config/app_config.dart';
import 'core/crypto/crypto_service.dart';
import 'core/security/app_lock_service.dart';
import 'data/local/database_helper.dart';
import 'domain/models/course.dart';
import 'domain/models/license_state.dart';
import 'domain/models/personal_task.dart';
import 'services/license/license_client.dart';
import 'services/moodle/moodle_account_store.dart';
import 'services/moodle/moodle_client.dart';
import 'services/moodle/moodle_session.dart';
import 'services/moodle/moodle_sync_service.dart';
import 'services/notifications/reminder_service.dart';
import 'services/priority/priority_engine.dart';

final cryptoServiceProvider = Provider<CryptoService>((ref) => CryptoService());

final appLockServiceProvider = Provider<AppLockService>(
  (ref) => AppLockService(cryptoService: ref.watch(cryptoServiceProvider)),
);

final databaseHelperProvider = Provider<DatabaseHelper>(
  (ref) => DatabaseHelper(appLockService: ref.watch(appLockServiceProvider)),
);

final priorityEngineProvider = Provider<PriorityEngine>(
  (ref) => const PriorityEngine(),
);

final reminderServiceProvider = Provider<ReminderService>(
  (ref) => ReminderService(priorityEngine: ref.watch(priorityEngineProvider)),
);

final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  if (!AppConfig.isSupabaseConfigured) return null;
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
});

final licenseClientProvider = Provider<LicenseClient>(
  (ref) => LicenseClient(
    db: ref.watch(databaseHelperProvider),
    crypto: ref.watch(cryptoServiceProvider),
    appLockService: ref.watch(appLockServiceProvider),
    supabase: ref.watch(supabaseClientProvider),
  ),
);

/// Thrown when a mutation or Moodle sync is attempted while the app is in
/// read-only paywall mode.
class ReadOnlyAccessException implements Exception {
  const ReadOnlyAccessException([
    this.message = 'Mode baca saja aktif. Masuk dan aktifkan akun untuk mengubah data.',
  ]);

  final String message;

  @override
  String toString() => message;
}

/// True when the user has full write access (active trial, paid account, or grace).
final canEditProvider = Provider<bool>((ref) {
  final license = ref.watch(licenseStateProvider).valueOrNull;
  return license?.canEdit ?? false;
});

final personalTasksProvider =
    AsyncNotifierProvider<PersonalTasksNotifier, List<PersonalTask>>(
  PersonalTasksNotifier.new,
);

class PersonalTasksNotifier extends AsyncNotifier<List<PersonalTask>> {
  static const _uuid = Uuid();

  void _ensureCanEdit() {
    if (!ref.read(canEditProvider)) {
      throw const ReadOnlyAccessException();
    }
  }

  @override
  Future<List<PersonalTask>> build() async {
    final db = ref.watch(databaseHelperProvider);
    final engine = ref.watch(priorityEngineProvider);
    await db.recordDailyOpen();
    await db.archiveExpiredTasks(AppConfig.taskRetentionPeriod);
    await db.completeClosedQuizzes(DateTime.now());
    final tasks = await db.getActivePersonalTasks();
    return engine.sortTasks(tasks);
  }

  Future<void> addTask({
    required String title,
    String course = '',
    String notes = '',
    DateTime? dueAt,
  }) async {
    _ensureCanEdit();
    final db = ref.read(databaseHelperProvider);
    final reminders = ref.read(reminderServiceProvider);
    final now = DateTime.now();
    final resolved = await ref.read(coursesProvider.notifier).resolveByName(course);

    final task = PersonalTask(
      id: _uuid.v4(),
      title: title.trim(),
      course: resolved?.name ?? '',
      courseId: resolved?.id,
      notes: notes.trim(),
      dueAt: dueAt,
      createdAt: now,
      updatedAt: now,
    );

    await db.upsertPersonalTask(task);

    // Once the user has dragged tasks into a manual order, every incomplete
    // task has a position and a new task without one would sink to the
    // bottom. Slot it in by deadline instead.
    final current = state.valueOrNull ?? const <PersonalTask>[];
    final incomplete = current.where((t) => !t.isCompleted).toList();
    if (incomplete.any((t) => t.manualOrder != null)) {
      final engine = ref.read(priorityEngineProvider);
      final placed = engine.insertIntoManualOrder(incomplete, task);
      await db.setManualOrders(
        {for (var i = 0; i < placed.length; i++) placed[i].id: i},
        now,
      );
    }

    await reminders.scheduleTaskReminders(task);
    ref.invalidateSelf();
  }

  /// Applies [change] to the visible list right away so swipes and taps feel
  /// instant (and a dismissed row leaves the tree before the reload lands).
  void _applyLocally(List<PersonalTask> Function(List<PersonalTask>) change) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(ref.read(priorityEngineProvider).sortTasks(change(current)));
  }

  /// Quizzes are skipped: their completion follows Moodle.
  Future<PersonalTask> toggleComplete(PersonalTask task) async {
    _ensureCanEdit();
    if (!task.completionIsManual) return task;
    final now = DateTime.now();
    final updated = task.copyWith(
      isCompleted: !task.isCompleted,
      completedAt: !task.isCompleted ? now : null,
      clearCompletedAt: task.isCompleted,
      updatedAt: now,
    );
    _applyLocally((list) => [for (final t in list) t.id == task.id ? updated : t]);

    final db = ref.read(databaseHelperProvider);
    final reminders = ref.read(reminderServiceProvider);
    try {
      await db.upsertPersonalTask(updated);
      if (updated.isCompleted) {
        await reminders.cancelTaskReminders(updated.id);
      } else {
        await reminders.scheduleTaskReminders(updated);
      }
    } finally {
      ref.invalidateSelf();
    }
    return updated;
  }

  /// Saves edits to an existing task and re-plans its reminders.
  Future<void> updateTask(
    PersonalTask task, {
    required String title,
    required String course,
    String? notes,
    required DateTime? dueAt,
  }) async {
    _ensureCanEdit();
    final resolved = await ref.read(coursesProvider.notifier).resolveByName(course);
    final updated = task.copyWith(
      title: title.trim(),
      course: resolved?.name ?? '',
      courseId: resolved?.id,
      clearCourseId: resolved == null,
      notes: notes?.trim() ?? task.notes,
      dueAt: dueAt,
      clearDueAt: dueAt == null,
      updatedAt: DateTime.now(),
    );
    _applyLocally((list) => [for (final t in list) t.id == task.id ? updated : t]);

    final reminders = ref.read(reminderServiceProvider);
    try {
      await ref.read(databaseHelperProvider).upsertPersonalTask(updated);
      await reminders.cancelTaskReminders(updated.id);
      if (!updated.isCompleted) await reminders.scheduleTaskReminders(updated);
    } finally {
      ref.invalidateSelf();
    }
  }

  /// Updates personal notes on any task (including Moodle assignments/quizzes).
  Future<PersonalTask> updateTaskNotes(PersonalTask task, String notes) async {
    _ensureCanEdit();
    final cleaned = notes.trim();
    if (cleaned == task.notes) return task;
    final updated = task.copyWith(notes: cleaned, updatedAt: DateTime.now());
    _applyLocally((list) => [for (final t in list) t.id == task.id ? updated : t]);
    try {
      await ref.read(databaseHelperProvider).upsertPersonalTask(updated);
    } finally {
      ref.invalidateSelf();
    }
    return updated;
  }

  /// Stores the submission status Moodle reported after submitting from the
  /// app. The checkbox is left alone.
  Future<PersonalTask> setSubmissionStatus(PersonalTask task, String? status) async {
    if (status == null || status == task.submissionStatus) return task;
    final updated = task.copyWith(submissionStatus: status, updatedAt: DateTime.now());
    _applyLocally((list) => [for (final t in list) t.id == task.id ? updated : t]);
    try {
      await ref.read(databaseHelperProvider).upsertPersonalTask(updated);
    } finally {
      ref.invalidateSelf();
    }
    return updated;
  }

  /// Puts back a task removed by [deleteTask] (the "Urungkan" action).
  Future<void> restoreTask(PersonalTask task) async {
    _ensureCanEdit();
    _applyLocally((list) => [...list.where((t) => t.id != task.id), task]);
    try {
      await ref.read(databaseHelperProvider).upsertPersonalTask(task);
      if (!task.isCompleted) {
        await ref.read(reminderServiceProvider).scheduleTaskReminders(task);
      }
    } finally {
      ref.invalidateSelf();
    }
  }

  Future<void> updateManualOrder(List<PersonalTask> reordered) async {
    _ensureCanEdit();
    final db = ref.read(databaseHelperProvider);
    final engine = ref.read(priorityEngineProvider);
    final now = DateTime.now();
    final orderById = <String, int>{};
    var position = 0;
    for (final task in reordered) {
      if (!task.isCompleted && !task.isUnsubmittedClosed(now)) orderById[task.id] = position++;
    }

    // Show the new order immediately instead of snapping back while the
    // database write and reload run.
    state = AsyncData(engine.sortTasks([
      for (final t in reordered)
        orderById.containsKey(t.id)
            ? t.copyWith(manualOrder: orderById[t.id], updatedAt: now)
            : t,
    ]));

    try {
      await db.setManualOrders(orderById, now);
    } finally {
      ref.invalidateSelf();
    }
  }

  /// Returns the dashboard to automatic deadline-based ordering.
  Future<void> resetToAutomaticOrder() async {
    _ensureCanEdit();
    await ref.read(databaseHelperProvider).clearManualOrders();
    ref.invalidateSelf();
  }

  /// Deletes a manual task. Moodle tasks are hidden instead (archived), so
  /// the next sync doesn't bring them back.
  Future<void> deleteTask(PersonalTask task) async {
    _ensureCanEdit();
    _applyLocally((list) => list.where((t) => t.id != task.id).toList());
    final db = ref.read(databaseHelperProvider);
    final reminders = ref.read(reminderServiceProvider);
    try {
      if (task.isMoodle) {
        await db.upsertPersonalTask(task.copyWith(archivedAt: DateTime.now()));
      } else {
        await db.deletePersonalTask(task.id);
      }
      await reminders.cancelTaskReminders(task.id);
    } finally {
      ref.invalidateSelf();
    }
  }
}

final coursesProvider = AsyncNotifierProvider<CoursesNotifier, List<Course>>(
  CoursesNotifier.new,
);

class CoursesNotifier extends AsyncNotifier<List<Course>> {
  static const _uuid = Uuid();

  void _ensureCanEdit() {
    if (!ref.read(canEditProvider)) {
      throw const ReadOnlyAccessException();
    }
  }

  @override
  Future<List<Course>> build() => ref.watch(databaseHelperProvider).getCourses();

  /// Finds a course by name (any source), creating a manual one if needed.
  /// Returns null for an empty name.
  Future<Course?> resolveByName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final db = ref.read(databaseHelperProvider);
    final existing = await db.findCourseByName(trimmed);
    if (existing != null) return existing;
    return addCourse(trimmed);
  }

  Future<Course> addCourse(String name) async {
    _ensureCanEdit();
    final now = DateTime.now();
    final course = Course(
      id: _uuid.v4(),
      name: name.trim(),
      createdAt: now,
      updatedAt: now,
    );
    await ref.read(databaseHelperProvider).upsertCourse(course);
    ref.invalidateSelf();
    return course;
  }

  Future<void> renameCourse(Course course, String name) async {
    _ensureCanEdit();
    if (course.isMoodle || name.trim().isEmpty) return;
    await ref
        .read(databaseHelperProvider)
        .upsertCourse(course.copyWith(name: name.trim(), updatedAt: DateTime.now()));
    ref.invalidateSelf();
    ref.invalidate(personalTasksProvider);
  }

  Future<void> deleteCourse(Course course) async {
    _ensureCanEdit();
    if (course.isMoodle) return;
    await ref.read(databaseHelperProvider).deleteCourse(course.id);
    ref.invalidateSelf();
    ref.invalidate(personalTasksProvider);
  }
}

// ---- Moodle (campus LMS import) ----

final moodleClientProvider = Provider<MoodleClient>((ref) {
  final client = MoodleClient(baseUrl: AppConfig.moodleBaseUrl);
  ref.onDispose(client.close);
  return client;
});

final moodleAccountStoreProvider =
    Provider<MoodleAccountStore>((ref) => MoodleAccountStore());

final moodleSyncServiceProvider = Provider<MoodleSyncService>(
  (ref) => MoodleSyncService(
    client: ref.watch(moodleClientProvider),
    db: ref.watch(databaseHelperProvider),
    reminders: ref.watch(reminderServiceProvider),
  ),
);

final moodleSessionProvider = Provider<MoodleSession>(
  (ref) => MoodleSession(
    client: ref.watch(moodleClientProvider),
    store: ref.watch(moodleAccountStoreProvider),
  ),
);

final moodleSubmissionServiceProvider = Provider<MoodleSubmissionService>(
  (ref) => MoodleSubmissionService(session: ref.watch(moodleSessionProvider)),
);

/// True while a Moodle sync is running (drives spinners).
final moodleSyncingProvider = StateProvider<bool>((ref) => false);

final moodleAccountProvider =
    AsyncNotifierProvider<MoodleAccountNotifier, MoodleAccount?>(
  MoodleAccountNotifier.new,
);

class MoodleAccountNotifier extends AsyncNotifier<MoodleAccount?> {
  @override
  Future<MoodleAccount?> build() async {
    final store = ref.watch(moodleAccountStoreProvider);
    try {
      if (await store.readToken() == null) return null;
      return await store.readAccount();
    } catch (_) {
      return null;
    }
  }

  /// Signs in, stores the token (never the password) and runs a first sync.
  Future<MoodleSyncResult> connect(String username, String password) async {
    if (!ref.read(canEditProvider)) {
      throw const ReadOnlyAccessException();
    }
    final client = ref.read(moodleClientProvider);
    final store = ref.read(moodleAccountStoreProvider);
    final login = await client.login(username, password);
    final token = login.token;
    final info = await client.siteInfo(token);
    final account = MoodleAccount(
      userId: info.userId,
      fullName: info.fullName,
      username: info.username,
    );
    await store.save(token, account, privateToken: login.privateToken);
    state = AsyncData(account);
    return sync();
  }

  /// Pulls courses and assignments. Throws [MoodleException]; an expired
  /// token disconnects the account so the UI asks to sign in again.
  Future<MoodleSyncResult> sync() async {
    if (!ref.read(canEditProvider)) {
      throw const ReadOnlyAccessException();
    }
    final store = ref.read(moodleAccountStoreProvider);
    final token = await store.readToken();
    final account = state.valueOrNull;
    if (token == null || account == null) {
      throw const MoodleException('invalidtoken', 'Not connected');
    }
    final syncing = ref.read(moodleSyncingProvider.notifier);
    syncing.state = true;
    try {
      final result = await ref.read(moodleSyncServiceProvider).sync(token);
      final updated = account.copyWith(lastSyncAt: DateTime.now());
      await store.saveAccount(updated);
      state = AsyncData(updated);
      return result;
    } on MoodleException catch (e) {
      if (e.code == 'invalidtoken') await disconnect();
      rethrow;
    } finally {
      syncing.state = false;
      ref.invalidate(coursesProvider);
      ref.invalidate(personalTasksProvider);
    }
  }

  /// Background-friendly sync on app open; errors are swallowed.
  Future<void> syncIfStale() async {
    try {
      if (!ref.read(canEditProvider)) return;
      final account = await future;
      if (account == null || ref.read(moodleSyncingProvider)) return;
      final last = account.lastSyncAt;
      if (last != null &&
          DateTime.now().difference(last) < AppConfig.moodleAutoSyncAfter) {
        return;
      }
      await sync();
    } catch (_) {
      // Offline or Moodle down: the dashboard keeps working from local data.
    }
  }

  /// Forgets the token and signs the in-app browser out. Imported courses
  /// and tasks stay on the device.
  Future<void> disconnect() async {
    await ref.read(moodleAccountStoreProvider).clear();
    await clearMoodleWebSession();
    state = const AsyncData(null);
  }
}

/// Drops the in-app browser's Moodle cookies.
Future<void> clearMoodleWebSession() async {
  try {
    await WebViewCookieManager().clearCookies();
  } catch (_) {
    // No WebView on this platform (tests, desktop).
  }
}

/// Days the app was opened (N1 KPI); refreshes whenever the task list reloads.
final activeDaysProvider = FutureProvider<int>((ref) async {
  await ref.watch(personalTasksProvider.future);
  return ref.read(databaseHelperProvider).getActiveDaysCount();
});

/// Persisted theme preference ('system', 'light', 'dark').
final themeModeProvider =
    AsyncNotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

class ThemeModeNotifier extends AsyncNotifier<ThemeMode> {
  static const _metaKey = 'theme_mode';

  @override
  Future<ThemeMode> build() async {
    try {
      final raw = await ref.watch(databaseHelperProvider).getMeta(_metaKey);
      return switch (raw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      return ThemeMode.system;
    }
  }

  Future<void> setMode(ThemeMode mode) async {
    state = AsyncData(mode);
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await ref.read(databaseHelperProvider).setMeta(_metaKey, raw);
  }
}

final licenseStateProvider =
    AsyncNotifierProvider<LicenseStateNotifier, LicenseState>(
  LicenseStateNotifier.new,
);

class LicenseStateNotifier extends AsyncNotifier<LicenseState> {
  @override
  Future<LicenseState> build() async {
    final client = ref.watch(licenseClientProvider);
    return client.bootstrap();
  }

  Future<AccountActionResult> signIn({
    required String email,
    required String password,
  }) async {
    final client = ref.read(licenseClientProvider);
    final result = await client.signInWithEmail(
      email: email,
      password: password,
    );
    state = AsyncData(result.licenseState);
    return result;
  }

  Future<AccountActionResult> signUp({
    required String email,
    required String password,
  }) async {
    final client = ref.read(licenseClientProvider);
    final result = await client.signUpWithEmail(
      email: email,
      password: password,
    );
    state = AsyncData(result.licenseState);
    return result;
  }

  Future<CheckoutResult> createCheckout(SubscriptionPlan plan) async {
    final client = ref.read(licenseClientProvider);
    return client.createCheckout(plan);
  }

  Future<AccountActionResult> redeemKey(String serialKey) async {
    final client = ref.read(licenseClientProvider);
    final result = await client.redeemSerialKey(serialKey);
    state = AsyncData(result.licenseState);
    return result;
  }

  Future<void> signOut() async {
    final client = ref.read(licenseClientProvider);
    final next = await client.signOut();
    state = AsyncData(next);
  }

  Future<LicenseState> refreshLicense({String? pendingOrderId}) async {
    final client = ref.read(licenseClientProvider);
    final next = client.currentUser != null
        ? await client.syncEntitlement(pendingOrderId: pendingOrderId)
        : await client.bootstrap();
    state = AsyncData(next);
    return next;
  }
}
