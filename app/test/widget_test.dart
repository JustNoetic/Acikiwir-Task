import 'dart:convert';

import 'package:acikiwir_tasks/core/crypto/crypto_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CryptoService generates 32-byte base64 group keys and hashes input', () {
    final crypto = CryptoService();
    final key = crypto.generateGroupKeyBase64();
    expect(base64Decode(key).length, 32);
    expect(
      crypto.sha256Hex('acikiwir'),
      'cfa348e12deeb9a19d7d16c832273efdbe0fe4b3deebbc541edad01df4dff6a9',
    );
  });
}
