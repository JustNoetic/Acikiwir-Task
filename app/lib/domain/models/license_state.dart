enum LicenseStatus {
  free,
  active,
  gracePeriod,
  expired,
  revoked,
}

class LicenseTokenPayload {
  const LicenseTokenPayload({
    required this.licenseId,
    required this.deviceIdHash,
    required this.issuedAt,
    required this.expiresAt,
    required this.revalidateAfter,
    required this.graceUntil,
  });

  final String licenseId;
  final String deviceIdHash;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final DateTime revalidateAfter;
  final DateTime graceUntil;

  factory LicenseTokenPayload.fromJson(Map<String, dynamic> json) {
    return LicenseTokenPayload(
      licenseId: json['license_id'] as String,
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
      'license_id': licenseId,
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
    this.needsRevalidation = false,
    this.errorMessage,
  });

  final LicenseStatus status;
  final String? rawToken;
  final LicenseTokenPayload? payload;
  final bool needsRevalidation;
  final String? errorMessage;

  const LicenseState.free()
      : status = LicenseStatus.free,
        rawToken = null,
        payload = null,
        needsRevalidation = false,
        errorMessage = null;

  /// Only Premium users (active or within 14-day offline grace) may create groups.
  /// Invited group members remain free forever.
  bool get canCreateGroup =>
      status == LicenseStatus.active || status == LicenseStatus.gracePeriod;

  /// Pure evaluation of offline token state according to TGS-11 rules:
  /// - Invalid signature or mismatched device => expired/rejected.
  /// - Past `expiresAt` or `graceUntil` => expired.
  /// - Between `revalidateAfter` (7d) and `graceUntil` (14d) => `gracePeriod` + `needsRevalidation = true`.
  /// - Before `revalidateAfter` => `active`.
  static LicenseState evaluate({
    required LicenseTokenPayload? payload,
    required String? rawToken,
    required DateTime now,
    required bool signatureValid,
    String? expectedDeviceHash,
    bool isRevoked = false,
  }) {
    if (isRevoked) {
      return const LicenseState(
        status: LicenseStatus.revoked,
        errorMessage: 'Lisensi perangkat ini telah dicabut.',
      );
    }

    if (payload == null || rawToken == null || rawToken.isEmpty) {
      return const LicenseState.free();
    }

    if (!signatureValid) {
      return const LicenseState(
        status: LicenseStatus.expired,
        errorMessage: 'Tanda tangan token lisensi tidak valid.',
      );
    }

    if (expectedDeviceHash != null &&
        payload.deviceIdHash != expectedDeviceHash) {
      return const LicenseState(
        status: LicenseStatus.expired,
        errorMessage: 'Token lisensi tidak cocok dengan perangkat ini.',
      );
    }

    if (now.isAfter(payload.expiresAt) || now.isAfter(payload.graceUntil)) {
      return LicenseState(
        status: LicenseStatus.expired,
        rawToken: rawToken,
        payload: payload,
        needsRevalidation: true,
        errorMessage:
            'Masa tenggang offline 14 hari atau masa aktif lisensi habis.',
      );
    }

    if (now.isAfter(payload.revalidateAfter)) {
      return LicenseState(
        status: LicenseStatus.gracePeriod,
        rawToken: rawToken,
        payload: payload,
        needsRevalidation: true,
      );
    }

    return LicenseState(
      status: LicenseStatus.active,
      rawToken: rawToken,
      payload: payload,
      needsRevalidation: false,
    );
  }
}
