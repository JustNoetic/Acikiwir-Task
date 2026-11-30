import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as std_crypto;
import 'package:cryptography/cryptography.dart';

/// Cryptographic primitives for local-first group encryption, key hashing,
/// and offline Ed25519 license token verification.
class CryptoService {
  CryptoService({
    AesGcm? aesGcm,
    Ed25519? ed25519,
  })  : _aesGcm = aesGcm ?? AesGcm.with256bits(),
        _ed25519 = ed25519 ?? Ed25519();

  final AesGcm _aesGcm;
  final Ed25519 _ed25519;

  /// Computes lowercase hexadecimal SHA-256 hash of [input].
  String sha256Hex(String input) {
    final digest = std_crypto.sha256.convert(utf8.encode(input));
    return digest.toString();
  }

  /// Generates a 256-bit (32-byte) random symmetric group key encoded as base64.
  String generateGroupKeyBase64() {
    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    return base64Encode(bytes);
  }

  /// Encrypts [plaintext] using AES-256-GCM with [groupKeyB64].
  Future<Map<String, dynamic>> encryptAesGcm(
    Uint8List plaintext,
    String groupKeyB64,
  ) async {
    final keyBytes = base64Decode(groupKeyB64.trim());
    final secretKey = SecretKey(keyBytes);
    final secretBox = await _aesGcm.encrypt(
      plaintext,
      secretKey: secretKey,
    );

    return {
      'nonce': base64Encode(secretBox.nonce),
      'ciphertext': base64Encode(secretBox.cipherText),
      'mac': base64Encode(secretBox.mac.bytes),
    };
  }

  /// Decrypts an AES-256-GCM [box] using [groupKeyB64].
  /// Throws [SecretBoxAuthenticationError] if the group key or payload is invalid.
  Future<Uint8List> decryptAesGcm(
    Map<String, dynamic> box,
    String groupKeyB64,
  ) async {
    final keyBytes = base64Decode(groupKeyB64.trim());
    final secretKey = SecretKey(keyBytes);
    final secretBox = SecretBox(
      base64Decode(box['ciphertext'] as String),
      nonce: base64Decode(box['nonce'] as String),
      mac: Mac(base64Decode(box['mac'] as String)),
    );

    final clearBytes = await _aesGcm.decrypt(
      secretBox,
      secretKey: secretKey,
    );
    return Uint8List.fromList(clearBytes);
  }

  /// Verifies an Ed25519-signed license token (`<payload_b64url>.<sig_b64url>`).
  /// Returns the decoded JSON payload map if valid, or `null` otherwise.
  Future<Map<String, dynamic>?> verifyEd25519Token(
    String token,
    String spkiOrRawPublicKeyB64,
  ) async {
    if (spkiOrRawPublicKeyB64.trim().isEmpty) return null;

    final parts = token.split('.');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      return null;
    }

    try {
      final rawPubBytes = _extractEd25519PublicKeyBytes(
        base64Decode(spkiOrRawPublicKeyB64.trim()),
      );
      if (rawPubBytes == null) return null;

      final publicKey = SimplePublicKey(
        rawPubBytes,
        type: KeyPairType.ed25519,
      );
      final sigBytes = _decodeBase64Url(parts[1]);
      final signature = Signature(sigBytes, publicKey: publicKey);

      final isValid = await _ed25519.verify(
        utf8.encode(parts[0]),
        signature: signature,
      );
      if (!isValid) return null;

      final payloadJson = utf8.decode(_decodeBase64Url(parts[0]));
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Uint8List? _extractEd25519PublicKeyBytes(Uint8List keyBytes) {
    // Raw 32-byte Ed25519 public key
    if (keyBytes.length == 32) {
      return keyBytes;
    }
    // Standard 44-byte X.509 SPKI DER wrapper for Ed25519 (12-byte ASN.1 prefix)
    if (keyBytes.length == 44 &&
        keyBytes[0] == 0x30 &&
        keyBytes[1] == 0x2a) {
      return Uint8List.sublistView(keyBytes, 12);
    }
    return null;
  }

  Uint8List _decodeBase64Url(String input) {
    final normalized = base64Url.normalize(input);
    return base64Url.decode(normalized);
  }
}
