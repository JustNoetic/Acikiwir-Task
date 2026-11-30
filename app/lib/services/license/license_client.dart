import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/crypto/crypto_service.dart';
import '../../core/security/app_lock_service.dart';
import '../../data/local/database_helper.dart';
import '../../domain/models/license_state.dart';

/// Client for Premium serial-key activation, 7-day validation, and
/// offline 14-day grace verification via Ed25519 signatures.
class LicenseClient {
  LicenseClient({
    required DatabaseHelper db,
    required CryptoService crypto,
    required AppLockService appLockService,
    SupabaseClient? supabase,
  })  : _db = db,
        _crypto = crypto,
        _appLockService = appLockService,
        _supabase = supabase;

  final DatabaseHelper _db;
  final CryptoService _crypto;
  final AppLockService _appLockService;
  final SupabaseClient? _supabase;

  /// Loads cached token and verifies signature offline without network calls.
  Future<LicenseState> loadLocalState({DateTime? now}) async {
    final rawToken = await _db.getCachedLicenseToken();
    if (rawToken == null || rawToken.isEmpty) {
      return const LicenseState.free();
    }

    final deviceHash = await _appLockService.getDeviceIdHash();
    final decoded = await _crypto.verifyEd25519Token(
      rawToken,
      AppConfig.licensePublicKeyB64,
    );

    final payload =
        decoded != null ? LicenseTokenPayload.fromJson(decoded) : null;

    return LicenseState.evaluate(
      payload: payload,
      rawToken: rawToken,
      now: now ?? DateTime.now(),
      signatureValid: payload != null,
      expectedDeviceHash: deviceHash,
    );
  }

  /// Activates a serial key online via Supabase Edge Function `activate-license`.
  Future<LicenseState> activateSerialKey(String serialKey) async {
    final client = _supabase;
    if (client == null) {
      return const LicenseState(
        status: LicenseStatus.free,
        errorMessage: 'Supabase belum dikonfigurasi pada build ini.',
      );
    }

    final deviceHash = await _appLockService.getDeviceIdHash();
    final response = await client.functions.invoke(
      'activate-license',
      body: {
        'serial_key': serialKey.trim().toUpperCase(),
        'device_id_hash': deviceHash,
      },
    );

    if (response.status != 200 || response.data is! Map) {
      final errMsg = (response.data is Map)
          ? (response.data['error'] as String? ?? 'Aktivasi serial key gagal')
          : 'Aktivasi serial key gagal (${response.status})';
      return LicenseState(
        status: LicenseStatus.free,
        errorMessage: errMsg,
      );
    }

    final rawToken = response.data['token'] as String?;
    if (rawToken == null || rawToken.isEmpty) {
      return const LicenseState(
        status: LicenseStatus.free,
        errorMessage: 'Token lisensi tidak ditemukan pada respons server.',
      );
    }

    await _db.saveLicenseToken(rawToken);
    return loadLocalState();
  }

  /// Revalidates an existing token every 7 days when internet is available.
  Future<LicenseState> revalidateIfNeeded() async {
    final current = await loadLocalState();
    if (!current.needsRevalidation || current.rawToken == null) {
      return current;
    }

    final client = _supabase;
    if (client == null) return current;

    try {
      final deviceHash = await _appLockService.getDeviceIdHash();
      final response = await client.functions.invoke(
        'validate-license',
        body: {
          'token': current.rawToken,
          'device_id_hash': deviceHash,
        },
      );

      if (response.status == 200 && response.data is Map) {
        final newToken = response.data['token'] as String?;
        if (newToken != null && newToken.isNotEmpty) {
          await _db.saveLicenseToken(newToken);
          return await loadLocalState();
        }
      } else if (response.status == 403) {
        await _db.clearLicenseCache();
        return const LicenseState(
          status: LicenseStatus.revoked,
          errorMessage: 'Lisensi dicabut atau sudah kedaluwarsa di server.',
        );
      }
    } catch (_) {
      // Offline: stay within 14-day grace period evaluated by loadLocalState.
    }

    return current;
  }

  /// Revokes this device on the server when the user triggers DPS v1.1 wipe.
  Future<void> revokeCurrentDeviceBestEffort() async {
    final client = _supabase;
    if (client == null) return;

    try {
      final rawToken = await _db.getCachedLicenseToken();
      if (rawToken == null || rawToken.isEmpty) return;

      final deviceHash = await _appLockService.getDeviceIdHash();
      await client.functions.invoke(
        'revoke-device',
        body: {
          'token': rawToken,
          'device_id_hash': deviceHash,
        },
      );
    } catch (_) {
      // Best-effort revocation if offline or if local DB is unreadable; local cache is still wiped.
    }
  }
}
