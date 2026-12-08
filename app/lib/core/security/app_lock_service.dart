import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:uuid/uuid.dart';

import '../crypto/crypto_service.dart';

/// Manages local SQLCipher encryption key, device identity hash,
/// and device PIN / biometric lock preferences.
class AppLockService {
  AppLockService({
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
    CryptoService? cryptoService,
    Future<String?> Function()? hardwareDeviceIdProvider,
    Future<String?> Function()? deviceLabelProvider,
  })  : _storage = secureStorage ?? const FlutterSecureStorage(),
        _localAuth = localAuth ?? LocalAuthentication(),
        _crypto = cryptoService ?? CryptoService(),
        _hardwareDeviceIdProvider =
            hardwareDeviceIdProvider ?? _defaultReadAndroidId,
        _deviceLabelProvider = deviceLabelProvider ?? _defaultReadDeviceLabel;

  static const _deviceChannel = MethodChannel('id.acikiwir.acikiwir_tasks/device');
  static const _dbKeyStorageKey = 'acikiwir_sqlcipher_key';
  static const _deviceIdStorageKey = 'acikiwir_device_id';
  static const _appLockEnabledKey = 'acikiwir_app_lock_enabled';

  final FlutterSecureStorage _storage;
  final LocalAuthentication _localAuth;
  final CryptoService _crypto;
  final Future<String?> Function() _hardwareDeviceIdProvider;
  final Future<String?> Function() _deviceLabelProvider;
  final Uuid _uuid = const Uuid();

  String? _cachedDbKey;
  Future<String>? _dbKeyFuture;
  String? _cachedDeviceId;
  Future<String>? _deviceIdFuture;
  String? _cachedHardwareId;
  bool _hardwareIdChecked = false;

  static Future<String?> _defaultReadAndroidId() async {
    try {
      final raw = await _deviceChannel.invokeMethod<String>('getAndroidId');
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return null;
      return trimmed;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _defaultReadDeviceLabel() async {
    try {
      final raw = await _deviceChannel.invokeMethod<String>('getDeviceLabel');
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return null;
      return trimmed;
    } catch (_) {
      return null;
    }
  }

  /// Retrieves or generates the 256-bit passphrase for SQLCipher.
  ///
  /// Serializes concurrent callers via [_dbKeyFuture] so parallel providers on
  /// first launch cannot generate different keys and overwrite each other.
  Future<String> getOrCreateDatabaseKey() async {
    final cached = _cachedDbKey;
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    final inFlight = _dbKeyFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _loadOrCreateDatabaseKey();
    _dbKeyFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_dbKeyFuture, future)) {
        _dbKeyFuture = null;
      }
    }
  }

  Future<String> _loadOrCreateDatabaseKey() async {
    final existing = await _storage.read(key: _dbKeyStorageKey);
    if (existing != null && existing.isNotEmpty) {
      _cachedDbKey = existing;
      return existing;
    }

    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    final generated = base64Encode(bytes);
    await _storage.write(key: _dbKeyStorageKey, value: generated);
    _cachedDbKey = generated;
    return generated;
  }

  /// Returns a stable per-install device UUID (stored locally only).
  Future<String> getOrCreateDeviceId() async {
    final cached = _cachedDeviceId;
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    final inFlight = _deviceIdFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _loadOrCreateDeviceId();
    _deviceIdFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_deviceIdFuture, future)) {
        _deviceIdFuture = null;
      }
    }
  }

  Future<String> _loadOrCreateDeviceId() async {
    final existing = await _storage.read(key: _deviceIdStorageKey);
    if (existing != null && existing.isNotEmpty) {
      _cachedDeviceId = existing;
      return existing;
    }

    final generated = _uuid.v4();
    await _storage.write(key: _deviceIdStorageKey, value: generated);
    _cachedDeviceId = generated;
    return generated;
  }

  /// Returns the SHA-256 hash of the persistent hardware device ID on Android
  /// (`Settings.Secure.ANDROID_ID`, survives reinstalls on the same signing key),
  /// falling back to the per-install UUID on platforms without Android ID.
  /// This hash is the only device identifier ever sent to the server.
  Future<String> getDeviceIdHash() async {
    if (!_hardwareIdChecked) {
      _hardwareIdChecked = true;
      _cachedHardwareId = await _hardwareDeviceIdProvider();
    }
    final hardwareId = _cachedHardwareId;
    if (hardwareId != null && hardwareId.isNotEmpty) {
      return _crypto.sha256Hex('acikiwir:android:$hardwareId');
    }
    final deviceId = await getOrCreateDeviceId();
    return _crypto.sha256Hex(deviceId);
  }

  /// Human-readable device label (e.g. "Samsung SM-A546E") for account device slots.
  Future<String> getDeviceLabel() async {
    try {
      return (await _deviceLabelProvider()) ?? 'Perangkat Android';
    } catch (_) {
      return 'Perangkat Android';
    }
  }

  Future<bool> isAppLockEnabled() async {
    try {
      final raw = await _storage.read(key: _appLockEnabledKey);
      return raw == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> setAppLockEnabled(bool enabled) async {
    await _storage.write(
      key: _appLockEnabledKey,
      value: enabled ? 'true' : 'false',
    );
  }

  Future<bool> canCheckBiometricsOrDeviceCredential() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported || canCheck;
    } catch (_) {
      return false;
    }
  }

  /// Prompts device PIN / biometric authentication unconditionally.
  Future<bool> authenticateNow({
    String reason = 'Verifikasi PIN / biometrik untuk melanjutkan',
  }) async {
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  /// Prompts device PIN / biometric authentication if enabled.
  ///
  /// If the OS no longer has any device credential or biometric enrolled,
  /// disables the app lock flag to avoid permanently locking the user out.
  Future<bool> authenticateIfEnabled() async {
    final enabled = await isAppLockEnabled();
    if (!enabled) return true;

    try {
      return await _localAuth.authenticate(
        localizedReason: 'Buka kunci basis data tugas lokal Acikiwir',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } on PlatformException catch (e) {
      if (e.code == auth_error.notAvailable ||
          e.code == auth_error.notEnrolled ||
          e.code == auth_error.passcodeNotSet ||
          e.code == auth_error.otherOperatingSystem) {
        try {
          await setAppLockEnabled(false);
        } catch (_) {
          // Best-effort cleanup if secure storage is unavailable.
        }
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Clears stored SQLCipher key & lock settings (used during DPS v1.1 full wipe).
  Future<void> wipeSecurityState() async {
    _cachedDbKey = null;
    _dbKeyFuture = null;
    await _storage.delete(key: _dbKeyStorageKey);
    await _storage.delete(key: _appLockEnabledKey);
  }
}
