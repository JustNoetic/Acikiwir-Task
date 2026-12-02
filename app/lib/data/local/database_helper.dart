import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/security/app_lock_service.dart';
import '../../domain/models/course.dart';
import '../../domain/models/group.dart';
import '../../domain/models/hlc.dart';
import '../../domain/models/personal_task.dart';
import '../../domain/models/sync_change.dart';

/// Encrypted SQLCipher local database (Basis Data Lokal).
/// Stores personal tasks (never synced), group CRDT state, sync change log,
/// cached signed license token, and local-only active-days KPI metrics.
class DatabaseHelper {
  DatabaseHelper({
    required AppLockService appLockService,
    Future<String> Function()? pathResolver,
    Future<Database> Function(String path, String password)? databaseOpener,
    Future<void> Function(String path)? databaseDeleter,
  })  : _appLockService = appLockService,
        _pathResolver = pathResolver,
        _databaseOpener = databaseOpener,
        _databaseDeleter = databaseDeleter;

  static const _dbFileName = 'acikiwir_local.db';
  static const _dbVersion = 3;

  final AppLockService _appLockService;
  final Future<String> Function()? _pathResolver;
  final Future<Database> Function(String path, String password)? _databaseOpener;
  final Future<void> Function(String path)? _databaseDeleter;
  Database? _db;
  Future<Database>? _openingDb;

  Future<Database> get database async {
    final existing = _db;
    if (existing != null && existing.isOpen) {
      return existing;
    }

    final inFlight = _openingDb;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _openAndStoreDatabase();
    _openingDb = future;
    try {
      return await future;
    } finally {
      if (identical(_openingDb, future)) {
        _openingDb = null;
      }
    }
  }

  Future<Database> _openAndStoreDatabase() async {
    final db = await _openEncryptedDatabase();
    _db = db;
    return db;
  }

  Future<String> _resolveDbPath() async {
    if (_pathResolver != null) return _pathResolver();
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, _dbFileName);
  }

  Future<Database> _openEncryptedDatabase() async {
    final dbPath = await _resolveDbPath();
    final password = await _appLockService.getOrCreateDatabaseKey();

    if (_databaseOpener != null) {
      return _databaseOpener(dbPath, password);
    }

    return openDatabase(
      dbPath,
      password: password,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createSchema(db);
        await migrateToV2(db);
        await migrateToV3(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await migrateToV2(db);
        if (oldVersion < 3) await migrateToV3(db);
      },
    );
  }

  /// v2: courses ("matkul") as their own table, Moodle import fields on
  /// personal tasks, and a small key/value table for app state.
  /// Existing free-text course names become manual courses.
  @visibleForTesting
  static Future<void> migrateToV2(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE courses (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        short_name TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'manual',
        external_id TEXT,
        url TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX idx_courses_external
      ON courses (source, external_id) WHERE external_id IS NOT NULL
    ''');

    for (final column in const [
      'course_id TEXT',
      "source TEXT NOT NULL DEFAULT 'manual'",
      'external_id TEXT',
      'external_url TEXT',
      "description TEXT NOT NULL DEFAULT ''",
      "instructions TEXT NOT NULL DEFAULT ''",
      "attachments TEXT NOT NULL DEFAULT '[]'",
      'submission_status TEXT',
    ]) {
      await db.execute('ALTER TABLE personal_tasks ADD COLUMN $column');
    }
    await db.execute('''
      CREATE UNIQUE INDEX idx_personal_tasks_external
      ON personal_tasks (source, external_id) WHERE external_id IS NOT NULL
    ''');
    await db.execute(
      'CREATE INDEX idx_personal_tasks_course ON personal_tasks (course_id)',
    );

    await db.execute('''
      CREATE TABLE app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    // Turn existing free-text course names into manual courses
    // (case-insensitive, first spelling wins).
    final rows = await db.rawQuery('''
      SELECT course, MIN(created_at) AS first_seen FROM personal_tasks
      WHERE TRIM(course) != ''
      GROUP BY LOWER(TRIM(course))
    ''');
    const uuid = Uuid();
    final now = DateTime.now().toUtc().toIso8601String();
    for (final row in rows) {
      final name = (row['course'] as String).trim();
      final id = uuid.v4();
      await db.insert('courses', {
        'id': id,
        'name': name,
        'source': 'manual',
        'is_active': 1,
        'created_at': (row['first_seen'] as String?) ?? now,
        'updated_at': now,
      });
      await db.rawUpdate(
        'UPDATE personal_tasks SET course_id = ?, course = ? '
        'WHERE LOWER(TRIM(course)) = LOWER(?)',
        [id, name, name],
      );
    }
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE personal_tasks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        course TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        due_at TEXT,
        manual_order INTEGER,
        is_completed INTEGER NOT NULL DEFAULT 0,
        completed_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        archived_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE groups (
        id TEXT PRIMARY KEY,
        id_hash TEXT NOT NULL,
        name TEXT NOT NULL,
        group_key_b64 TEXT NOT NULL,
        creator_license_token TEXT,
        created_at TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE group_members (
        group_id TEXT NOT NULL,
        member_id TEXT NOT NULL,
        display_name TEXT NOT NULL,
        role TEXT NOT NULL,
        joined_at TEXT NOT NULL,
        hlc TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (group_id, member_id),
        FOREIGN KEY (group_id) REFERENCES groups(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE group_tasks (
        id TEXT PRIMARY KEY,
        group_id TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        assignee_id TEXT NOT NULL DEFAULT '',
        due_at TEXT,
        is_completed INTEGER NOT NULL DEFAULT 0,
        completed_at TEXT,
        hlc TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        updated_by TEXT NOT NULL,
        FOREIGN KEY (group_id) REFERENCES groups(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_change_log (
        change_id TEXT PRIMARY KEY,
        group_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        hlc TEXT NOT NULL,
        is_tombstone INTEGER NOT NULL DEFAULT 0,
        origin_device_hash TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_sync_change_log_group_hlc
      ON sync_change_log (group_id, hlc)
    ''');

    await db.execute('''
      CREATE TABLE license_cache (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        raw_token TEXT NOT NULL,
        last_checked_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE usage_metrics (
        day_key TEXT PRIMARY KEY,
        opened_count INTEGER NOT NULL DEFAULT 1
      )
    ''');
  }

  /// v3: what kind of item a task is (own task, Moodle assignment, Moodle
  /// quiz) plus a JSON bag for Moodle-specific details (quiz grade, ids).
  @visibleForTesting
  static Future<void> migrateToV3(DatabaseExecutor db) async {
    await db.execute("ALTER TABLE personal_tasks ADD COLUMN kind TEXT NOT NULL DEFAULT 'task'");
    await db.execute("ALTER TABLE personal_tasks ADD COLUMN meta TEXT NOT NULL DEFAULT '{}'");
    await db.execute("UPDATE personal_tasks SET kind = 'assign' WHERE source = 'moodle'");
  }

  // ---- Personal Tasks (Strictly Local) ----

  /// Quizzes count as done once they close, attempted or not: nothing the
  /// student can do changes them after that.
  Future<int> completeClosedQuizzes(DateTime now) async {
    final db = await database;
    final stamp = now.toUtc().toIso8601String();
    return db.rawUpdate(
      "UPDATE personal_tasks SET is_completed = 1, completed_at = ?, updated_at = ? "
      "WHERE kind = 'quiz' AND is_completed = 0 AND due_at IS NOT NULL AND due_at < ?",
      [stamp, stamp, stamp],
    );
  }

  Future<List<PersonalTask>> getActivePersonalTasks() async {
    final db = await database;
    final rows = await db.query(
      'personal_tasks',
      where: 'archived_at IS NULL',
    );
    return rows.map(PersonalTask.fromMap).toList();
  }

  Future<void> upsertPersonalTask(PersonalTask task) async {
    final db = await database;
    await db.insert(
      'personal_tasks',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Writes manual positions for several tasks in one transaction.
  Future<void> setManualOrders(Map<String, int> orderById, DateTime updatedAt) async {
    final db = await database;
    final stamp = updatedAt.toUtc().toIso8601String();
    await db.transaction((txn) async {
      final batch = txn.batch();
      orderById.forEach((id, order) {
        batch.update(
          'personal_tasks',
          {'manual_order': order, 'updated_at': stamp},
          where: 'id = ?',
          whereArgs: [id],
        );
      });
      await batch.commit(noResult: true);
    });
  }

  /// Drops every manual position so the dashboard sorts by deadline again.
  Future<void> clearManualOrders() async {
    final db = await database;
    await db.update(
      'personal_tasks',
      {'manual_order': null},
      where: 'manual_order IS NOT NULL',
    );
  }

  Future<void> upsertPersonalTasks(List<PersonalTask> tasks) async {
    if (tasks.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final task in tasks) {
        batch.insert(
          'personal_tasks',
          task.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Every imported task from [source], including hidden (archived) ones,
  /// keyed by external id.
  Future<Map<String, PersonalTask>> getExternalTasks(ItemSource source) async {
    final db = await database;
    final rows = await db.query(
      'personal_tasks',
      where: 'source = ? AND external_id IS NOT NULL',
      whereArgs: [source.name],
    );
    return {
      for (final task in rows.map(PersonalTask.fromMap)) task.externalId!: task,
    };
  }

  Future<void> deletePersonalTask(String id) async {
    final db = await database;
    await db.delete('personal_tasks', where: 'id = ?', whereArgs: [id]);
  }

  /// Archives/deletes personal tasks older than [retention] per DPS v1.1.
  Future<int> archiveExpiredTasks(Duration retention) async {
    final db = await database;
    final cutoff = DateTime.now().subtract(retention).toUtc().toIso8601String();
    return db.delete(
      'personal_tasks',
      where: 'is_completed = 1 AND completed_at IS NOT NULL AND completed_at < ?',
      whereArgs: [cutoff],
    );
  }

  // ---- Courses (Matkul) ----

  Future<List<Course>> getCourses() async {
    final db = await database;
    final rows = await db.query('courses', orderBy: 'name COLLATE NOCASE');
    return rows.map(Course.fromMap).toList();
  }

  Future<Course?> findCourseByName(String name) async {
    final db = await database;
    final rows = await db.query(
      'courses',
      where: 'LOWER(TRIM(name)) = LOWER(TRIM(?))',
      whereArgs: [name],
      orderBy: 'is_active DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : Course.fromMap(rows.first);
  }

  Future<void> upsertCourse(Course course) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'courses',
        course.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // Keep the denormalised name on tasks in step with renames.
      await txn.update(
        'personal_tasks',
        {'course': course.name},
        where: 'course_id = ? AND course != ?',
        whereArgs: [course.id, course.name],
      );
    });
  }

  /// Removes a course; its tasks stay, just without a course.
  Future<void> deleteCourse(String id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'personal_tasks',
        {'course_id': null, 'course': ''},
        where: 'course_id = ?',
        whereArgs: [id],
      );
      await txn.delete('courses', where: 'id = ?', whereArgs: [id]);
    });
  }

  // ---- App meta (small key/value state) ----

  Future<String?> getMeta(String key) async {
    final db = await database;
    final rows =
        await db.query('app_meta', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setMeta(String key, String? value) async {
    final db = await database;
    if (value == null) {
      await db.delete('app_meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert(
        'app_meta',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  // ---- Groups, Members & Group Tasks ----

  Future<List<TaskGroup>> getGroups() async {
    final db = await database;
    final rows = await db.query(
      'groups',
      where: 'is_deleted = 0',
      orderBy: 'created_at DESC',
    );
    return rows.map(TaskGroup.fromMap).toList();
  }

  Future<TaskGroup?> getGroupByIdHash(String idHash) async {
    final db = await database;
    final rows = await db.query(
      'groups',
      where: 'id_hash = ? AND is_deleted = 0',
      whereArgs: [idHash],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TaskGroup.fromMap(rows.first);
  }

  Future<void> upsertGroup(TaskGroup group) async {
    final db = await database;
    await db.insert(
      'groups',
      group.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> renameGroup(String groupId, String name) async {
    final db = await database;
    await db.update(
      'groups',
      {'name': name.trim()},
      where: 'id = ?',
      whereArgs: [groupId],
    );
  }

  Future<void> softDeleteGroup(String groupId) async {
    final db = await database;
    await db.update(
      'groups',
      {'is_deleted': 1},
      where: 'id = ?',
      whereArgs: [groupId],
    );
  }

  Future<List<GroupMember>> getGroupMembers(
    String groupId, {
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'group_members',
      where: includeDeleted ? 'group_id = ?' : 'group_id = ? AND is_deleted = 0',
      whereArgs: [groupId],
    );
    return rows.map(GroupMember.fromMap).toList();
  }

  Future<GroupMember?> getGroupMember(String groupId, String memberId) async {
    final db = await database;
    final rows = await db.query(
      'group_members',
      where: 'group_id = ? AND member_id = ?',
      whereArgs: [groupId, memberId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GroupMember.fromMap(rows.first);
  }

  Future<void> upsertGroupMember(GroupMember member) async {
    final db = await database;
    await db.insert(
      'group_members',
      member.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<GroupTask>> getGroupTasks(
    String groupId, {
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'group_tasks',
      where: includeDeleted ? 'group_id = ?' : 'group_id = ? AND is_deleted = 0',
      whereArgs: [groupId],
    );
    return rows.map(GroupTask.fromMap).toList();
  }

  Future<GroupTask?> getGroupTaskById(String id) async {
    final db = await database;
    final rows = await db.query(
      'group_tasks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GroupTask.fromMap(rows.first);
  }

  Future<void> upsertGroupTask(GroupTask task) async {
    final db = await database;
    await db.insert(
      'group_tasks',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Every active (non-deleted) task across all active groups.
  Future<List<GroupTask>> getAllActiveGroupTasks() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT gt.* FROM group_tasks gt
      INNER JOIN groups g ON g.id = gt.group_id
      WHERE gt.is_deleted = 0 AND g.is_deleted = 0
    ''');
    return rows.map(GroupTask.fromMap).toList();
  }

  // ---- CRDT Sync Change Log ----

  Future<bool> hasChange(String changeId) async {
    final db = await database;
    final rows = await db.query(
      'sync_change_log',
      columns: ['change_id'],
      where: 'change_id = ?',
      whereArgs: [changeId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> recordSyncChange(SyncChange change) async {
    final db = await database;
    await db.insert(
      'sync_change_log',
      change.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<SyncChange>> getSyncChangesForGroup(
    String groupId, {
    String? afterHlc,
  }) async {
    final db = await database;
    final rows = await db.query(
      'sync_change_log',
      where: afterHlc == null ? 'group_id = ?' : 'group_id = ? AND hlc > ?',
      whereArgs: afterHlc == null ? [groupId] : [groupId, afterHlc],
      orderBy: 'hlc ASC',
    );
    return rows.map(SyncChange.fromDbMap).toList();
  }

  /// Newest HLC in the change log, used to restore [HlcClock] after a restart.
  /// The canonical HLC string (fixed-width ms and counter) sorts correctly
  /// as text.
  Future<Hlc?> getLatestHlc() async {
    final db = await database;
    final rows = await db.query(
      'sync_change_log',
      columns: ['hlc'],
      orderBy: 'hlc DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Hlc.parse(rows.first['hlc'] as String);
  }

  // ---- License Cache ----

  Future<String?> getCachedLicenseToken() async {
    final db = await database;
    final rows = await db.query(
      'license_cache',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['raw_token'] as String?;
  }

  Future<void> saveLicenseToken(String rawToken) async {
    final db = await database;
    await db.insert(
      'license_cache',
      {
        'id': 1,
        'raw_token': rawToken,
        'last_checked_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearLicenseCache() async {
    final db = await database;
    await db.delete('license_cache');
  }

  // ---- N1 Local KPI Metrics ----

  Future<void> recordDailyOpen({DateTime? now}) async {
    final db = await database;
    final current = now ?? DateTime.now();
    final dayKey =
        '${current.year.toString().padLeft(4, '0')}-'
        '${current.month.toString().padLeft(2, '0')}-'
        '${current.day.toString().padLeft(2, '0')}';

    await db.rawInsert(
      '''
      INSERT INTO usage_metrics (day_key, opened_count)
      VALUES (?, 1)
      ON CONFLICT(day_key) DO UPDATE SET opened_count = opened_count + 1
      ''',
      [dayKey],
    );
  }

  Future<int> getActiveDaysCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) AS cnt FROM usage_metrics');
    return (result.first['cnt'] as int?) ?? 0;
  }

  // ---- DPS v1.1 "Hapus Semua Data" ----

  Future<void> wipeAllData() async {
    final inFlight = _openingDb;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {
        // Ignore open failure — we are resetting the database anyway.
      }
      if (identical(_openingDb, inFlight)) {
        _openingDb = null;
      }
    }

    if (_db != null && _db!.isOpen) {
      try {
        await _db!.close();
      } catch (_) {
        // Ignore close failure and continue deleting files.
      }
    }
    _db = null;

    final dbPath = await _resolveDbPath();
    try {
      if (_databaseDeleter != null) {
        await _databaseDeleter(dbPath);
      } else {
        await deleteDatabase(dbPath);
      }
    } catch (_) {
      // Fall through to explicit file deletion below.
    }

    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      final file = File('$dbPath$suffix');
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {
          // Best-effort sidecar cleanup.
        }
      }
    }
    await _appLockService.wipeSecurityState();
  }
}
