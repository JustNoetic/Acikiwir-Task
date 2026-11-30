import 'package:acikiwir_tasks/domain/models/license_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final issuedAt = DateTime(2026, 11, 1, 10, 0);
  final payload = LicenseTokenPayload(
    licenseId: 'lic-1',
    deviceIdHash: 'dev-hash-1',
    issuedAt: issuedAt,
    expiresAt: issuedAt.add(const Duration(days: 30)),
    revalidateAfter: issuedAt.add(const Duration(days: 7)),
    graceUntil: issuedAt.add(const Duration(days: 14)),
  );

  group('LicenseState.evaluate', () {
    test('returns free when no token is cached', () {
      final state = LicenseState.evaluate(
        payload: null,
        rawToken: null,
        now: issuedAt,
        signatureValid: false,
      );

      expect(state.status, LicenseStatus.free);
      expect(state.canCreateGroup, isFalse);
    });

    test('returns active within first 7 days', () {
      final state = LicenseState.evaluate(
        payload: payload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 3)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
      );

      expect(state.status, LicenseStatus.active);
      expect(state.canCreateGroup, isTrue);
      expect(state.needsRevalidation, isFalse);
    });

    test('returns gracePeriod between day 7 and day 14 offline', () {
      final state = LicenseState.evaluate(
        payload: payload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 10)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
      );

      expect(state.status, LicenseStatus.gracePeriod);
      expect(state.canCreateGroup, isTrue);
      expect(state.needsRevalidation, isTrue);
    });

    test('returns expired after 14-day grace or on invalid signature', () {
      final afterGrace = LicenseState.evaluate(
        payload: payload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 15)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
      );
      expect(afterGrace.status, LicenseStatus.expired);
      expect(afterGrace.canCreateGroup, isFalse);

      final forged = LicenseState.evaluate(
        payload: payload,
        rawToken: 'tok.bad',
        now: issuedAt.add(const Duration(days: 1)),
        signatureValid: false,
        expectedDeviceHash: 'dev-hash-1',
      );
      expect(forged.status, LicenseStatus.expired);
      expect(forged.canCreateGroup, isFalse);
    });
  });
}
