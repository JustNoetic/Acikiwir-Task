import 'package:acikiwir_tasks/core/crypto/crypto_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CryptoService hashes input with SHA-256', () {
    final crypto = CryptoService();
    expect(
      crypto.sha256Hex('acikiwir'),
      'cfa348e12deeb9a19d7d16c832273efdbe0fe4b3deebbc541edad01df4dff6a9',
    );
  });
}
