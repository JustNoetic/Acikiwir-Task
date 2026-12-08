enum LicenseTokenKind {
  trial,
  paid,
}

enum LicenseStatus {
  /// Brand-new install that has not verified trial/account online yet.
  unverified,

  /// Active 7-day device-bound trial (full access).
  trial,

  /// Active paid account (full access).
  active,

  /// Paid account within 7–14 day offline grace window (full access).
  gracePeriod,

  /// 7-day device trial ended and user has not signed in to a paid account (read-only).
  trialExpired,

  /// Signed in, but account has no active paid plan and no active trial (read-only).
  unpaid,

  /// Paid plan or 14-day offline grace window expired, or clock rollback detected (read-only).
  expired,

  /// Account or device revoked by server (read-only).
  revoked,
}

class LicenseTokenPayload {
  const LicenseTokenPayload({
    this.kind = LicenseTokenKind.paid,
    required this.licenseId,
    this.userId,
    this.email,
    this.plan,
    required this.deviceIdHash,
    required this.issuedAt,
    required this.expiresAt,
    required this.revalidateAfter,
    required this.graceUntil,
  });

  final LicenseTokenKind kind;
  final String licenseId;
  final String? userId;
  final String? email;
  final String? plan;
  final String deviceIdHash;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final DateTime revalidateAfter;
  final DateTime graceUntil;

  factory LicenseTokenPayload.fromJson(Map<String, dynamic> json) {
    final rawKind = json['kind'] as String?;
    final kind = rawKind == 'trial' ? LicenseTokenKind.trial : LicenseTokenKind.paid;

    return LicenseTokenPayload(
      kind: kind,
      licenseId: json['license_id'] as String,
      userId: json['user_id'] as String?,
      email: json['email'] as String?,
      plan: json['plan'] as String?,
      deviceIdHash: json['device_id_hash'] as String,
      issuedAt: DateTime.parse(json['issued_at'] as String).toLocal(),
      expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
      revalidateAfter:
          DateTime.parse(json['revalidate_after'] as String).toLocal(),
      graceUntil: DateTime.parse(json['grace_until'] as String).toLocal(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'kind': kind.name,
      'license_id': licenseId,
      if (userId != null) 'user_id': userId,
      if (email != null) 'email': email,
      if (plan != null) 'plan': plan,
      'device_id_hash': deviceIdHash,
      'issued_at': issuedAt.toUtc().toIso8601String(),
      'expires_at': expiresAt.toUtc().toIso8601String(),
      'revalidate_after': revalidateAfter.toUtc().toIso8601String(),
      'grace_until': graceUntil.toUtc().toIso8601String(),
    };
  }
}

class LicenseState {
  const LicenseState({
    required this.status,
    this.rawToken,
    this.payload,
    this.userEmail,
    this.isSignedIn = false,
    this.plan,
    this.expiresAt,
    this.needsRevalidation = false,
    this.clockTampered = false,
    this.errorMessage,
  });

  final LicenseStatus status;
  final String? rawToken;
  final LicenseTokenPayload? payload;
  final String? userEmail;
  final bool isSignedIn;
  final String? plan;
  final DateTime? expiresAt;
  final bool needsRevalidation;
  final bool clockTampered;
  final String? errorMessage;

  const LicenseState.unverified({this.errorMessage})
      : status = LicenseStatus.unverified,
        rawToken = null,
        payload = null,
        userEmail = null,
        isSignedIn = false,
        plan = null,
        expiresAt = null,
        needsRevalidation = true,
        clockTampered = false;

  /// Full write access: active trial, active paid account, or offline grace.
  bool get canEdit =>
      status == LicenseStatus.trial ||
      status == LicenseStatus.active ||
      status == LicenseStatus.gracePeriod;

  /// App is open for viewing existing local data, but all mutations & syncs are locked.
  bool get isReadOnly => !canEdit && status != LicenseStatus.unverified;

  /// First-launch online gate before trial or account has ever been verified.
  bool get requiresInitialActivation => status == LicenseStatus.unverified;

  bool get isTrial => status == LicenseStatus.trial;

  bool get isPaid =>
      status == LicenseStatus.active || status == LicenseStatus.gracePeriod;

  /// Remaining full/partial days until [expiresAt] (or `payload.expiresAt`).
  int? daysRemainingAt(DateTime now) {
    final target = expiresAt ?? payload?.expiresAt;
    if (target == null) return null;
    final diff = target.difference(now);
    if (diff.isNegative || diff == Duration.zero) return 0;
    return (diff.inSeconds / Duration.secondsPerDay).ceil();
  }

  /// Pure evaluation of offline signed token state:
  /// - Revoked => `revoked` (read-only).
  /// - No token => `unpaid` if signed in, `trialExpired` if trial already ended, else `unverified`.
  /// - Invalid signature / mismatched device => `expired` (read-only).
  /// - Clock rolled back past tolerance => `expired` + `clockTampered = true`.
  /// - Trial token: active until `expiresAt`, then `unpaid` (signed in) or `trialExpired`.
  /// - Paid token: active until `revalidateAfter` (7d), `gracePeriod` until `graceUntil` (14d),
  ///   then `expired` (read-only).
  static LicenseState evaluate({
    required LicenseTokenPayload? payload,
    required String? rawToken,
    required DateTime now,
    required bool signatureValid,
    String? expectedDeviceHash,
    String? signedInUserId,
    String? signedInEmail,
    bool trialKnownExpired = false,
    DateTime? maxSeenAt,
    bool isRevoked = false,
  }) {
    final isSignedIn = signedInUserId != null && signedInUserId.isNotEmpty;
    final resolvedEmail = signedInEmail ?? payload?.email;

    if (isRevoked) {
      return LicenseState(
        status: LicenseStatus.revoked,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        errorMessage: 'Akses perangkat atau akun ini telah dicabut.',
      );
    }

    if (payload == null || rawToken == null || rawToken.isEmpty) {
      if (isSignedIn) {
        return LicenseState(
          status: LicenseStatus.unpaid,
          userEmail: signedInEmail,
          isSignedIn: true,
          needsRevalidation: true,
          errorMessage: 'Akun belum memiliki paket aktif.',
        );
      }
      if (trialKnownExpired) {
        return const LicenseState(
          status: LicenseStatus.trialExpired,
          needsRevalidation: false,
          errorMessage: 'Masa uji coba 7 hari pada perangkat ini sudah berakhir.',
        );
      }
      return const LicenseState.unverified();
    }

    if (!signatureValid) {
      return LicenseState(
        status: LicenseStatus.expired,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        needsRevalidation: true,
        errorMessage: 'Tanda tangan token lisensi tidak valid.',
      );
    }

    if (expectedDeviceHash != null &&
        payload.deviceIdHash != expectedDeviceHash) {
      return LicenseState(
        status: LicenseStatus.expired,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        needsRevalidation: true,
        errorMessage: 'Token lisensi tidak cocok dengan perangkat ini.',
      );
    }

    // If a different user signed in than the paid token owner, force re-sync.
    if (payload.kind == LicenseTokenKind.paid &&
        isSignedIn &&
        payload.userId != null &&
        payload.userId!.isNotEmpty &&
        payload.userId != signedInUserId) {
      return LicenseState(
        status: LicenseStatus.unpaid,
        userEmail: signedInEmail,
        isSignedIn: true,
        needsRevalidation: true,
        errorMessage: 'Memerlukan verifikasi status akun baru.',
      );
    }

    // Detect clock rollback (> 5 minutes behind highest seen timestamp or issuedAt).
    const clockSkewTolerance = Duration(minutes: 5);
    final rolledBackFromMax = maxSeenAt != null &&
        now.isBefore(maxSeenAt.subtract(clockSkewTolerance));
    final rolledBackFromIssued =
        now.isBefore(payload.issuedAt.subtract(clockSkewTolerance));
    if (rolledBackFromMax || rolledBackFromIssued) {
      return LicenseState(
        status: LicenseStatus.expired,
        rawToken: rawToken,
        payload: payload,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        plan: payload.plan,
        expiresAt: payload.expiresAt,
        needsRevalidation: true,
        clockTampered: true,
        errorMessage:
            'Waktu perangkat terdeteksi mundur. Sambungkan ke internet untuk memverifikasi ulang akses.',
      );
    }

    if (payload.kind == LicenseTokenKind.trial) {
      if (now.isAfter(payload.expiresAt)) {
        return LicenseState(
          status:
              isSignedIn ? LicenseStatus.unpaid : LicenseStatus.trialExpired,
          rawToken: rawToken,
          payload: payload,
          userEmail: resolvedEmail,
          isSignedIn: isSignedIn,
          plan: 'trial',
          expiresAt: payload.expiresAt,
          needsRevalidation: isSignedIn,
          errorMessage: isSignedIn
              ? 'Masa uji coba berakhir dan akun belum memiliki paket aktif.'
              : 'Masa uji coba 7 hari pada perangkat ini sudah berakhir.',
        );
      }

      return LicenseState(
        status: LicenseStatus.trial,
        rawToken: rawToken,
        payload: payload,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        plan: 'trial',
        expiresAt: payload.expiresAt,
        needsRevalidation: false,
      );
    }

    // Paid license token evaluation.
    if (now.isAfter(payload.expiresAt) || now.isAfter(payload.graceUntil)) {
      return LicenseState(
        status: LicenseStatus.expired,
        rawToken: rawToken,
        payload: payload,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        plan: payload.plan,
        expiresAt: payload.expiresAt,
        needsRevalidation: true,
        errorMessage: now.isAfter(payload.expiresAt)
            ? 'Masa aktif paket sudah berakhir.'
            : 'Masa tenggang offline 14 hari habis. Sambungkan internet untuk verifikasi.',
      );
    }

    if (now.isAfter(payload.revalidateAfter)) {
      return LicenseState(
        status: LicenseStatus.gracePeriod,
        rawToken: rawToken,
        payload: payload,
        userEmail: resolvedEmail,
        isSignedIn: isSignedIn,
        plan: payload.plan,
        expiresAt: payload.expiresAt,
        needsRevalidation: true,
      );
    }

    return LicenseState(
      status: LicenseStatus.active,
      rawToken: rawToken,
      payload: payload,
      userEmail: resolvedEmail,
      isSignedIn: isSignedIn,
      plan: payload.plan,
      expiresAt: payload.expiresAt,
      needsRevalidation: false,
    );
  }
}
