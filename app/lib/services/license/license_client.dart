import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/crypto/crypto_service.dart';
import '../../core/security/app_lock_service.dart';
import '../../data/local/database_helper.dart';
import '../../domain/models/license_state.dart';

/// Available subscription plans (pricing is enforced server-side).
enum SubscriptionPlan {
  monthly(
    id: 'monthly',
    title: '1 Bulan',
    durationLabel: '30 hari akses penuh',
    priceLabel: 'Rp 5.000',
    amount: 5000,
  ),
  semester(
    id: 'semester',
    title: '1 Semester',
    durationLabel: '4 bulan (120 hari)',
    priceLabel: 'Rp 20.000',
    amount: 20000,
  );

  const SubscriptionPlan({
    required this.id,
    required this.title,
    required this.durationLabel,
    required this.priceLabel,
    required this.amount,
  });

  final String id;
  final String title;
  final String durationLabel;
  final String priceLabel;
  final int amount;
}

/// Result of creating a Midtrans QRIS checkout session.
class CheckoutResult {
  const CheckoutResult({
    required this.ok,
    this.orderId,
    this.checkoutUrl,
    this.environment,
    this.message,
  });

  final bool ok;
  final String? orderId;
  final String? checkoutUrl;
  final String? environment;
  final String? message;
}

/// Result of an explicit account/paywall action (sign in, sign up, redeem key).
class AccountActionResult {
  const AccountActionResult({
    required this.ok,
    required this.licenseState,
    this.message,
    this.needsEmailConfirmation = false,
  });

  final bool ok;
  final LicenseState licenseState;
  final String? message;
  final bool needsEmailConfirmation;
}

/// Manages Supabase Auth accounts, 7-day device-bound trials, redeemable serial
/// keys, and offline Ed25519 entitlement verification.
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

  static const _maxSeenAtKey = 'license_max_seen_at';
  static const _trialExpiredAtKey = 'license_trial_expired_at';
  static const _pendingOrderIdKey = 'license_pending_order_id';

  final DatabaseHelper _db;
  final CryptoService _crypto;
  final AppLockService _appLockService;
  final SupabaseClient? _supabase;

  User? get currentUser => _supabase?.auth.currentUser;

  /// Evaluates cached Ed25519 token offline with monotonic clock guard.
  Future<LicenseState> loadLocalState({DateTime? now}) async {
    final currentNow = now ?? DateTime.now();
    final user = currentUser;
    final rawToken = await _db.getCachedLicenseToken();
    final trialExpiredRaw = await _db.getMeta(_trialExpiredAtKey);
    final trialKnownExpired =
        trialExpiredRaw != null && trialExpiredRaw.isNotEmpty;

    final maxSeenAt = await _readMaxSeenAt();
    // Only advance high-water mark forward (never backward).
    if (maxSeenAt == null || currentNow.isAfter(maxSeenAt)) {
      await _writeMaxSeenAt(currentNow);
    }

    if (rawToken == null || rawToken.isEmpty) {
      return LicenseState.evaluate(
        payload: null,
        rawToken: null,
        now: currentNow,
        signatureValid: false,
        signedInUserId: user?.id,
        signedInEmail: user?.email,
        trialKnownExpired: trialKnownExpired,
        maxSeenAt: maxSeenAt,
      );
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
      now: currentNow,
      signatureValid: payload != null,
      expectedDeviceHash: deviceHash,
      signedInUserId: user?.id,
      signedInEmail: user?.email,
      trialKnownExpired: trialKnownExpired,
      maxSeenAt: maxSeenAt,
    );
  }

  /// App startup bootstrap:
  /// - Uses valid cached token offline immediately when fresh.
  /// - Calls `sync-entitlement` when signed in and revalidation is needed.
  /// - Calls `start-trial` once on first launch to bind the 7-day device trial.
  Future<LicenseState> bootstrap() async {
    final local = await loadLocalState();
    final client = _supabase;

    if (client == null) {
      if (local.canEdit || local.isReadOnly) return local;
      return const LicenseState.unverified(
        errorMessage:
            'Konfigurasi server belum diatur pada build ini (SUPABASE_URL / SUPABASE_ANON_KEY).',
      );
    }

    final user = client.auth.currentUser;
    if (user != null) {
      if (local.status == LicenseStatus.active && !local.needsRevalidation) {
        return local;
      }
      if (local.status == LicenseStatus.trial &&
          !local.needsRevalidation &&
          local.payload?.userId == user.id) {
        return local;
      }
      return syncEntitlement(fallbackLocal: local);
    }

    // Anonymous (not signed in yet):
    if (local.status == LicenseStatus.trial && !local.needsRevalidation) {
      return local;
    }

    // Either brand-new install (unverified), trial expired, or clock tampered:
    // check/start device trial on server.
    return startOrCheckTrial(fallbackLocal: local);
  }

  /// Registers or checks the 7-day device-bound trial via `start-trial`.
  Future<LicenseState> startOrCheckTrial({LicenseState? fallbackLocal}) async {
    final local = fallbackLocal ?? await loadLocalState();
    final client = _supabase;
    if (client == null) {
      return local.isReadOnly
          ? local
          : const LicenseState.unverified(
              errorMessage: 'Server belum dikonfigurasi pada build ini.',
            );
    }

    try {
      final deviceHash = await _appLockService.getDeviceIdHash();
      final response = await client.functions.invoke(
        'start-trial',
        body: {'device_id_hash': deviceHash},
      );

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : const <String, dynamic>{};

      await _advanceClockFromServer(data['server_now'] as String?);
      final status = data['status'] as String?;

      if (status == 'trial') {
        final rawToken = data['token'] as String?;
        if (rawToken != null && rawToken.isNotEmpty) {
          await _db.saveLicenseToken(rawToken);
          await _db.setMeta(_trialExpiredAtKey, null);
          return await loadLocalState();
        }
      }

      if (status == 'trial_expired') {
        final expiresAtRaw = data['expires_at'] as String?;
        await _db.clearLicenseCache();
        await _db.setMeta(
          _trialExpiredAtKey,
          expiresAtRaw ?? DateTime.now().toUtc().toIso8601String(),
        );
        return LicenseState(
          status: LicenseStatus.trialExpired,
          expiresAt:
              expiresAtRaw != null ? DateTime.tryParse(expiresAtRaw)?.toLocal() : null,
          errorMessage: (data['message'] as String?) ??
              'Masa uji coba 7 hari pada perangkat ini sudah berakhir.',
        );
      }

      return _fallbackOrUnverified(
        local,
        (data['error'] as String?) ?? 'Gagal memverifikasi uji coba perangkat.',
      );
    } on FunctionException catch (e) {
      return _fallbackOrUnverified(
        local,
        _extractFunctionError(e, 'Gagal memverifikasi uji coba perangkat.'),
      );
    } catch (_) {
      return _fallbackOrUnverified(
        local,
        'Tidak dapat terhubung ke internet. Sambungkan internet sekali untuk mengaktifkan uji coba 7 hari.',
      );
    }
  }

  /// Syncs the logged-in account's paid status (or remaining device trial).
  /// When [pendingOrderId] (or a stored pending order) is present, the server
  /// reconciles it against Midtrans in case the webhook is still in flight.
  Future<LicenseState> syncEntitlement({
    LicenseState? fallbackLocal,
    String? pendingOrderId,
  }) async {
    final local = fallbackLocal ?? await loadLocalState();
    final client = _supabase;
    final session = client?.auth.currentSession;
    final user = client?.auth.currentUser;

    if (client == null || session == null || user == null) {
      return startOrCheckTrial(fallbackLocal: local);
    }

    try {
      final deviceHash = await _appLockService.getDeviceIdHash();
      final deviceLabel = await _appLockService.getDeviceLabel();
      final storedOrderId = pendingOrderId ?? await _readPendingOrderId();
      final response = await client.functions.invoke(
        'sync-entitlement',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
        body: {
          'device_id_hash': deviceHash,
          'device_label': deviceLabel,
          if (storedOrderId != null && storedOrderId.isNotEmpty)
            'order_id': storedOrderId,
        },
      );

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : const <String, dynamic>{};

      await _advanceClockFromServer(data['server_now'] as String?);
      final status = data['status'] as String?;

      if (status == 'active' || status == 'trial') {
        final rawToken = data['token'] as String?;
        if (rawToken != null && rawToken.isNotEmpty) {
          await _db.saveLicenseToken(rawToken);
          if (status == 'active') {
            await _db.setMeta(_trialExpiredAtKey, null);
            await _writePendingOrderId(null);
          }
          return await loadLocalState();
        }
      }

      if (status == 'revoked') {
        await _db.clearLicenseCache();
        return LicenseState(
          status: LicenseStatus.revoked,
          userEmail: user.email,
          isSignedIn: true,
          errorMessage: (data['message'] as String?) ??
              'Akses akun ini telah dicabut.',
        );
      }

      if (status == 'unpaid' || status == 'expired') {
        await _db.clearLicenseCache();
        final paidUntilRaw = data['paid_until'] as String?;
        return LicenseState(
          status: status == 'expired'
              ? LicenseStatus.expired
              : LicenseStatus.unpaid,
          userEmail: user.email,
          isSignedIn: true,
          plan: data['plan'] as String?,
          expiresAt: paidUntilRaw != null
              ? DateTime.tryParse(paidUntilRaw)?.toLocal()
              : null,
          errorMessage: (data['message'] as String?) ??
              'Akun belum memiliki paket aktif.',
        );
      }

      return _fallbackForSignedIn(
        local,
        user,
        (data['error'] as String?) ?? 'Gagal memeriksa status akun.',
      );
    } on FunctionException catch (e) {
      if (e.status == 409) {
        await _db.clearLicenseCache();
        return LicenseState(
          status: LicenseStatus.unpaid,
          userEmail: user.email,
          isSignedIn: true,
          errorMessage: _extractFunctionError(
            e,
            'Batas maksimal perangkat untuk akun ini sudah tercapai.',
          ),
        );
      }
      if (e.status == 401) {
        await client.auth.signOut();
        return startOrCheckTrial();
      }
      return _fallbackForSignedIn(
        local,
        user,
        _extractFunctionError(e, 'Gagal memeriksa status akun.'),
      );
    } catch (_) {
      // Offline: stay in gracePeriod/trial if still locally valid.
      return _fallbackForSignedIn(
        local,
        user,
        'Offline: tidak dapat memeriksa status akun saat ini.',
      );
    }
  }

  /// Signs into an existing email/password account and syncs its entitlement.
  Future<AccountActionResult> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final client = _supabase;
    if (client == null) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Server akun belum dikonfigurasi pada build ini.',
      );
    }

    try {
      await client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final synced = await syncEntitlement();
      return AccountActionResult(
        ok: true,
        licenseState: synced,
        message: synced.isPaid
            ? 'Berhasil masuk. Paket aktif!'
            : synced.isTrial
                ? 'Berhasil masuk. Masa uji coba perangkatmu tetap berjalan.'
                : 'Berhasil masuk. Akun belum memiliki paket aktif (mode baca saja).',
      );
    } on AuthException catch (e) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: _friendlyAuthError(e.message),
      );
    } catch (_) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Gagal masuk. Periksa koneksi internetmu lalu coba lagi.',
      );
    }
  }

  /// Creates a new email/password account and links any remaining trial.
  Future<AccountActionResult> signUpWithEmail({
    required String email,
    required String password,
  }) async {
    final client = _supabase;
    if (client == null) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Server akun belum dikonfigurasi pada build ini.',
      );
    }

    try {
      final res = await client.auth.signUp(
        email: email.trim(),
        password: password,
      );

      if (res.session == null) {
        final current = await loadLocalState();
        return AccountActionResult(
          ok: true,
          licenseState: current,
          needsEmailConfirmation: true,
          message:
              'Akun dibuat! Cek emailmu untuk konfirmasi, lalu masuk kembali.',
        );
      }

      final synced = await syncEntitlement();
      return AccountActionResult(
        ok: true,
        licenseState: synced,
        message: synced.isTrial
            ? 'Akun berhasil dibuat. Uji coba perangkatmu tetap aktif.'
            : 'Akun berhasil dibuat. Tebus serial key untuk membuka akses penuh.',
      );
    } on AuthException catch (e) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: _friendlyAuthError(e.message),
      );
    } catch (_) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Gagal mendaftar. Periksa koneksi internetmu lalu coba lagi.',
      );
    }
  }

  /// Creates a Midtrans Snap QRIS checkout link for the selected [plan].
  Future<CheckoutResult> createCheckout(SubscriptionPlan plan) async {
    final client = _supabase;
    final session = client?.auth.currentSession;
    final user = client?.auth.currentUser;

    if (client == null) {
      return const CheckoutResult(
        ok: false,
        message: 'Server pembayaran belum dikonfigurasi pada build ini.',
      );
    }
    if (session == null || user == null) {
      return const CheckoutResult(
        ok: false,
        message: 'Masuk ke akun terlebih dahulu sebelum membeli paket.',
      );
    }

    try {
      final response = await client.functions.invoke(
        'create-checkout',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
        body: {'plan': plan.id},
      );

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : const <String, dynamic>{};

      final orderId = data['order_id'] as String?;
      final checkoutUrl = data['checkout_url'] as String?;
      final environment = data['environment'] as String?;

      if (orderId == null ||
          orderId.isEmpty ||
          checkoutUrl == null ||
          checkoutUrl.isEmpty) {
        return CheckoutResult(
          ok: false,
          message: (data['error'] as String?) ??
              'Respons server tidak valid saat membuat transaksi QRIS.',
        );
      }

      await _writePendingOrderId(orderId);
      return CheckoutResult(
        ok: true,
        orderId: orderId,
        checkoutUrl: checkoutUrl,
        environment: environment,
      );
    } on FunctionException catch (e) {
      return CheckoutResult(
        ok: false,
        message: _extractFunctionError(e, 'Gagal membuat transaksi QRIS.'),
      );
    } catch (_) {
      return const CheckoutResult(
        ok: false,
        message: 'Tidak dapat terhubung ke server pembayaran. Coba lagi saat online.',
      );
    }
  }

  /// Redeems a serial key onto the currently logged-in account.
  Future<AccountActionResult> redeemSerialKey(String serialKey) async {
    final client = _supabase;
    final session = client?.auth.currentSession;
    final user = client?.auth.currentUser;

    if (client == null) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Server akun belum dikonfigurasi pada build ini.',
      );
    }
    if (session == null || user == null) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Masuk ke akun terlebih dahulu sebelum menebus serial key.',
      );
    }

    try {
      final deviceHash = await _appLockService.getDeviceIdHash();
      final deviceLabel = await _appLockService.getDeviceLabel();
      final response = await client.functions.invoke(
        'redeem-key',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
        body: {
          'serial_key': serialKey.trim().toUpperCase(),
          'device_id_hash': deviceHash,
          'device_label': deviceLabel,
        },
      );

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : const <String, dynamic>{};

      await _advanceClockFromServer(data['server_now'] as String?);
      final rawToken = data['token'] as String?;

      if (rawToken == null || rawToken.isEmpty) {
        final current = await loadLocalState();
        return AccountActionResult(
          ok: false,
          licenseState: current,
          message: (data['error'] as String?) ??
              'Respons server tidak valid saat menebus serial key.',
        );
      }

      await _db.saveLicenseToken(rawToken);
      await _db.setMeta(_trialExpiredAtKey, null);
      final updated = await loadLocalState();
      return AccountActionResult(
        ok: true,
        licenseState: updated,
        message: 'Serial key berhasil ditebus! Akses penuh sudah aktif.',
      );
    } on FunctionException catch (e) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: _extractFunctionError(e, 'Gagal menebus serial key.'),
      );
    } catch (_) {
      final current = await loadLocalState();
      return AccountActionResult(
        ok: false,
        licenseState: current,
        message: 'Tidak dapat terhubung ke server. Coba lagi saat online.',
      );
    }
  }

  /// Signs out of the account (frees device slot on server best-effort),
  /// keeps local tasks intact, and falls back to device trial status.
  Future<LicenseState> signOut() async {
    await revokeCurrentDeviceBestEffort();
    await _db.clearLicenseCache();
    try {
      await _supabase?.auth.signOut();
    } catch (_) {
      // Best-effort remote sign-out.
    }
    return startOrCheckTrial();
  }

  /// Revokes this device slot on the server (used on sign-out and full wipe).
  Future<void> revokeCurrentDeviceBestEffort() async {
    final client = _supabase;
    if (client == null) return;

    try {
      final deviceHash = await _appLockService.getDeviceIdHash();
      final accessToken = client.auth.currentSession?.accessToken;
      final rawToken = await _db.getCachedLicenseToken();
      if (accessToken == null && (rawToken == null || rawToken.isEmpty)) {
        return;
      }

      await client.functions.invoke(
        'revoke-device',
        headers: accessToken != null
            ? {'Authorization': 'Bearer $accessToken'}
            : null,
        body: {
          if (rawToken != null && rawToken.isNotEmpty) 'token': rawToken,
          'device_id_hash': deviceHash,
        },
      );
    } catch (_) {
      // Best-effort revocation if offline or local DB is unreadable.
    }
  }

  /// Revalidates entitlement in the background if needed.
  Future<LicenseState> revalidateIfNeeded() async {
    final local = await loadLocalState();
    if (!local.needsRevalidation) return local;
    return bootstrap();
  }

  LicenseState _fallbackOrUnverified(LicenseState local, String errorMessage) {
    if (local.canEdit || local.isReadOnly) {
      return LicenseState(
        status: local.status,
        rawToken: local.rawToken,
        payload: local.payload,
        userEmail: local.userEmail,
        isSignedIn: local.isSignedIn,
        plan: local.plan,
        expiresAt: local.expiresAt,
        needsRevalidation: local.needsRevalidation,
        clockTampered: local.clockTampered,
        errorMessage: errorMessage,
      );
    }
    return LicenseState.unverified(errorMessage: errorMessage);
  }

  LicenseState _fallbackForSignedIn(
    LicenseState local,
    User user,
    String errorMessage,
  ) {
    if (local.canEdit &&
        (local.payload?.userId == null || local.payload?.userId == user.id)) {
      return local;
    }
    return LicenseState(
      status: local.status == LicenseStatus.unverified
          ? LicenseStatus.unpaid
          : local.status,
      rawToken: local.rawToken,
      payload: local.payload,
      userEmail: user.email,
      isSignedIn: true,
      plan: local.plan,
      expiresAt: local.expiresAt,
      needsRevalidation: true,
      errorMessage: errorMessage,
    );
  }

  Future<DateTime?> _readMaxSeenAt() async {
    try {
      final raw = await _db.getMeta(_maxSeenAtKey);
      if (raw == null || raw.isEmpty) return null;
      return DateTime.tryParse(raw)?.toLocal();
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMaxSeenAt(DateTime time) async {
    try {
      await _db.setMeta(_maxSeenAtKey, time.toUtc().toIso8601String());
    } catch (_) {
      // Best-effort local persistence.
    }
  }

  Future<String?> _readPendingOrderId() async {
    try {
      final raw = await _db.getMeta(_pendingOrderIdKey);
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writePendingOrderId(String? orderId) async {
    try {
      await _db.setMeta(_pendingOrderIdKey, orderId);
    } catch (_) {
      // Best-effort local persistence.
    }
  }

  Future<void> _advanceClockFromServer(String? serverNowIso) async {
    if (serverNowIso == null || serverNowIso.isEmpty) return;
    final serverNow = DateTime.tryParse(serverNowIso)?.toLocal();
    if (serverNow == null) return;
    final currentMax = await _readMaxSeenAt();
    if (currentMax == null || serverNow.isAfter(currentMax)) {
      await _writeMaxSeenAt(serverNow);
    }
  }

  String _extractFunctionError(FunctionException e, String fallback) {
    final details = e.details;
    if (details is Map) {
      final err = details['error'] ?? details['message'];
      if (err is String && err.trim().isNotEmpty) return err.trim();
    }
    if (details is String && details.trim().isNotEmpty) {
      return details.trim();
    }
    return fallback;
  }

  String _friendlyAuthError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('invalid login credentials')) {
      return 'Email atau kata sandi salah.';
    }
    if (lower.contains('user already registered')) {
      return 'Email ini sudah terdaftar. Silakan masuk.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Email belum dikonfirmasi. Cek kotak masuk emailmu.';
    }
    if (lower.contains('password') && lower.contains('6')) {
      return 'Kata sandi minimal 6 karakter.';
    }
    if (lower.contains('invalid email') || lower.contains('unable to validate email')) {
      return 'Format email tidak valid.';
    }
    if (lower.contains('rate limit')) {
      return 'Terlalu banyak percobaan. Tunggu sebentar lalu coba lagi.';
    }
    return raw;
  }
}
