import 'dart:io';

import 'package:acikiwir_tasks/core/security/app_lock_service.dart';
import 'package:acikiwir_tasks/data/local/database_helper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> store = {};
  int readCount = 0;
  int writeCount = 0;
  Duration delay = const Duration(milliseconds: 20);

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readCount++;
    await Future<void>.delayed(delay);
    return store[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writeCount++;
    await Future<void>.delayed(delay);
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await Future<void>.delayed(delay);
    store.remove(key);
  }
}

class _FakeLocalAuth extends LocalAuthentication {
  bool supported = true;
  bool canCheck = true;
  bool authResult = true;
  PlatformException? authException;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    if (authException != null) {
      throw authException!;
    }
    return authResult;
  }
}

class _FakeDatabase implements Database {
  @override
  bool isOpen = true;
  int closeCount = 0;

  @override
  Future<void> close() async {
    closeCount++;
    isOpen = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('AppLockService concurrency & biometric safety', () {
    test('concurrent getOrCreateDatabaseKey generates and writes only one key', () async {
      final storage = _FakeSecureStorage();
      final service = AppLockService(secureStorage: storage);

      final keys = await Future.wait(
        List.generate(5, (_) => service.getOrCreateDatabaseKey()),
      );

      expect(keys.toSet().length, 1);
      expect(storage.writeCount, 1);
      expect(storage.readCount, 1);
      expect(storage.store['acikiwir_sqlcipher_key'], keys.first);
    });

    test('concurrent getOrCreateDeviceId generates and writes only one ID', () async {
      final storage = _FakeSecureStorage();
      final service = AppLockService(secureStorage: storage);

      final ids = await Future.wait(
        List.generate(5, (_) => service.getOrCreateDeviceId()),
      );

      expect(ids.toSet().length, 1);
      expect(storage.writeCount, 1);
      expect(storage.readCount, 1);
    });

    test('wipeSecurityState clears cached key so a fresh key is generated later', () async {
      final storage = _FakeSecureStorage();
      final service = AppLockService(secureStorage: storage);

      final firstKey = await service.getOrCreateDatabaseKey();
      await service.setAppLockEnabled(true);
      await service.wipeSecurityState();

      expect(await service.isAppLockEnabled(), isFalse);
      final secondKey = await service.getOrCreateDatabaseKey();
      expect(secondKey, isNot(equals(firstKey)));
    });

    test('authenticateIfEnabled disables lock instead of locking out when passcode removed', () async {
      final storage = _FakeSecureStorage();
      final localAuth = _FakeLocalAuth()
        ..authException = PlatformException(code: auth_error.passcodeNotSet);
      final service = AppLockService(
        secureStorage: storage,
        localAuth: localAuth,
      );

      await service.setAppLockEnabled(true);
      final unlocked = await service.authenticateIfEnabled();

      expect(unlocked, isTrue);
      expect(await service.isAppLockEnabled(), isFalse);
    });

    test('authenticateIfEnabled keeps app locked when authentication fails or is cancelled', () async {
      final storage = _FakeSecureStorage();
      final localAuth = _FakeLocalAuth()..authResult = false;
      final service = AppLockService(
        secureStorage: storage,
        localAuth: localAuth,
      );

      await service.setAppLockEnabled(true);
      final unlocked = await service.authenticateIfEnabled();

      expect(unlocked, isFalse);
      expect(await service.isAppLockEnabled(), isTrue);
    });
  });

  group('DatabaseHelper concurrency & wipe recovery', () {
    test('concurrent database accesses open encrypted database only once with same password', () async {
      final storage = _FakeSecureStorage();
      final lockService = AppLockService(secureStorage: storage);
      var openCalls = 0;
      final usedPasswords = <String>[];

      final helper = DatabaseHelper(
        appLockService: lockService,
        pathResolver: () async => '/virtual/acikiwir_local.db',
        databaseOpener: (path, password) async {
          openCalls++;
          usedPasswords.add(password);
          await Future<void>.delayed(const Duration(milliseconds: 25));
          return _FakeDatabase();
        },
      );

      final dbs = await Future.wait(List.generate(5, (_) => helper.database));

      expect(openCalls, 1);
      expect(usedPasswords.length, 1);
      expect(dbs.toSet().length, 1);
      expect(storage.store['acikiwir_sqlcipher_key'], usedPasswords.first);
    });

    test('wipeAllData recovers after an open failure and deletes sidecar files', () async {
      final tempDir = await Directory.systemTemp.createTemp('acikiwir_db_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dbPath = '${tempDir.path}${Platform.pathSeparator}acikiwir_local.db';
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        await File('$dbPath$suffix').writeAsString('stale');
      }

      final storage = _FakeSecureStorage();
      final lockService = AppLockService(secureStorage: storage);
      var failNextOpen = true;
      var deleteCalls = 0;

      final helper = DatabaseHelper(
        appLockService: lockService,
        pathResolver: () async => dbPath,
        databaseOpener: (path, password) async {
          if (failNextOpen) {
            throw StateError('DatabaseException(open_failed $path)');
          }
          return _FakeDatabase();
        },
        databaseDeleter: (path) async {
          deleteCalls++;
        },
      );

      await expectLater(helper.database, throwsStateError);
      await helper.wipeAllData();

      expect(deleteCalls, 1);
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        expect(await File('$dbPath$suffix').exists(), isFalse);
      }

      failNextOpen = false;
      final recovered = await helper.database;
      expect(recovered.isOpen, isTrue);
    });
  });
}
