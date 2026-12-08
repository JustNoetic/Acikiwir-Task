import 'package:acikiwir_tasks/core/security/app_lock_service.dart';
import 'package:acikiwir_tasks/domain/models/license_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final issuedAt = DateTime(2026, 11, 1, 10, 0);
  final paidPayload = LicenseTokenPayload(
    kind: LicenseTokenKind.paid,
    licenseId: 'user-1',
    userId: 'user-1',
    email: 'student@unai.edu',
    plan: 'semester',
    deviceIdHash: 'dev-hash-1',
    issuedAt: issuedAt,
    expiresAt: issuedAt.add(const Duration(days: 180)),
    revalidateAfter: issuedAt.add(const Duration(days: 7)),
    graceUntil: issuedAt.add(const Duration(days: 14)),
  );

  final trialPayload = LicenseTokenPayload(
    kind: LicenseTokenKind.trial,
    licenseId: 'trial:dev-hash-1',
    plan: 'trial',
    deviceIdHash: 'dev-hash-1',
    issuedAt: issuedAt,
    expiresAt: issuedAt.add(const Duration(days: 7)),
    revalidateAfter: issuedAt.add(const Duration(days: 7)),
    graceUntil: issuedAt.add(const Duration(days: 7)),
  );

  group('LicenseState.evaluate', () {
    test('returns unverified on brand-new install with no cached token', () {
      final state = LicenseState.evaluate(
        payload: null,
        rawToken: null,
        now: issuedAt,
        signatureValid: false,
      );

      expect(state.status, LicenseStatus.unverified);
      expect(state.requiresInitialActivation, isTrue);
      expect(state.canEdit, isFalse);
      expect(state.isReadOnly, isFalse);
    });

    test('returns trialExpired when trial was already marked expired locally', () {
      final state = LicenseState.evaluate(
        payload: null,
        rawToken: null,
        now: issuedAt,
        signatureValid: false,
        trialKnownExpired: true,
      );

      expect(state.status, LicenseStatus.trialExpired);
      expect(state.canEdit, isFalse);
      expect(state.isReadOnly, isTrue);
    });

    test('returns unpaid read-only when signed in without active token', () {
      final state = LicenseState.evaluate(
        payload: null,
        rawToken: null,
        now: issuedAt,
        signatureValid: false,
        signedInUserId: 'user-1',
        signedInEmail: 'student@unai.edu',
      );

      expect(state.status, LicenseStatus.unpaid);
      expect(state.isSignedIn, isTrue);
      expect(state.userEmail, 'student@unai.edu');
      expect(state.canEdit, isFalse);
      expect(state.isReadOnly, isTrue);
    });

    test('returns active trial during 7-day window and read-only immediately after', () {
      final activeTrial = LicenseState.evaluate(
        payload: trialPayload,
        rawToken: 'trial.sig',
        now: issuedAt.add(const Duration(days: 2)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
      );

      expect(activeTrial.status, LicenseStatus.trial);
      expect(activeTrial.canEdit, isTrue);
      expect(activeTrial.isTrial, isTrue);
      expect(activeTrial.daysRemainingAt(issuedAt.add(const Duration(days: 2))), 5);

      final expiredAnonymous = LicenseState.evaluate(
        payload: trialPayload,
        rawToken: 'trial.sig',
        now: issuedAt.add(const Duration(days: 7, minutes: 1)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
      );
      expect(expiredAnonymous.status, LicenseStatus.trialExpired);
      expect(expiredAnonymous.canEdit, isFalse);
      expect(expiredAnonymous.isReadOnly, isTrue);

      final expiredSignedIn = LicenseState.evaluate(
        payload: trialPayload,
        rawToken: 'trial.sig',
        now: issuedAt.add(const Duration(days: 7, minutes: 1)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
        signedInUserId: 'user-1',
        signedInEmail: 'student@unai.edu',
      );
      expect(expiredSignedIn.status, LicenseStatus.unpaid);
      expect(expiredSignedIn.canEdit, isFalse);
      expect(expiredSignedIn.isReadOnly, isTrue);
    });

    test('paid token: active <= 7d, gracePeriod 7..14d, expired > 14d', () {
      final active = LicenseState.evaluate(
        payload: paidPayload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 3)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
        signedInUserId: 'user-1',
      );
      expect(active.status, LicenseStatus.active);
      expect(active.canEdit, isTrue);
      expect(active.isPaid, isTrue);
      expect(active.needsRevalidation, isFalse);

      final grace = LicenseState.evaluate(
        payload: paidPayload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 10)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
        signedInUserId: 'user-1',
      );
      expect(grace.status, LicenseStatus.gracePeriod);
      expect(grace.canEdit, isTrue);
      expect(grace.needsRevalidation, isTrue);

      final afterGrace = LicenseState.evaluate(
        payload: paidPayload,
        rawToken: 'tok.sig',
        now: issuedAt.add(const Duration(days: 15)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
        signedInUserId: 'user-1',
      );
      expect(afterGrace.status, LicenseStatus.expired);
      expect(afterGrace.canEdit, isFalse);
      expect(afterGrace.isReadOnly, isTrue);
    });

    test('rejects invalid signature, mismatched device, and clock rollback', () {
      final forged = LicenseState.evaluate(
        payload: paidPayload,
        rawToken: 'tok.bad',
        now: issuedAt.add(const Duration(days: 1)),
        signatureValid: false,
        expectedDeviceHash: 'dev-hash-1',
      );
      expect(forged.status, LicenseStatus.expired);
      expect(forged.canEdit, isFalse);

      final wrongDevice = LicenseState.evaluate(
        payload: trialPayload,
        rawToken: 'trial.sig',
        now: issuedAt.add(const Duration(days: 1)),
        signatureValid: true,
        expectedDeviceHash: 'other-device',
      );
      expect(wrongDevice.status, LicenseStatus.expired);
      expect(wrongDevice.canEdit, isFalse);

      final rolledBack = LicenseState.evaluate(
        payload: trialPayload,
        rawToken: 'trial.sig',
        now: issuedAt.add(const Duration(days: 2)),
        signatureValid: true,
        expectedDeviceHash: 'dev-hash-1',
        maxSeenAt: issuedAt.add(const Duration(days: 5)),
      );
      expect(rolledBack.status, LicenseStatus.expired);
      expect(rolledBack.clockTampered, isTrue);
      expect(rolledBack.canEdit, isFalse);
      expect(rolledBack.isReadOnly, isTrue);
    });
  });

  group('Persistent Android device hash', () {
    test('produces identical SHA-256 hash across reinstalls when ANDROID_ID matches', () async {
      final serviceA = AppLockService(
        hardwareDeviceIdProvider: () async => '9774d56d682e549c',
      );
      final serviceB = AppLockService(
        hardwareDeviceIdProvider: () async => '9774d56d682e549c',
      );

      final hashA = await serviceA.getDeviceIdHash();
      final hashB = await serviceB.getDeviceIdHash();

      expect(hashA, equals(hashB));
      expect(hashA.length, 64);
    });
  });
}
