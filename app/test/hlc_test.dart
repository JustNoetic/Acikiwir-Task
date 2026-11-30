import 'package:acikiwir_tasks/domain/models/hlc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Hlc', () {
    test('now increments counter when physical clock does not advance', () {
      final first = Hlc.now('nodeA', physicalTimeMs: 1700000000000);
      final second = Hlc.now(
        'nodeA',
        last: first,
        physicalTimeMs: 1700000000000,
      );
      final third = Hlc.now(
        'nodeA',
        last: second,
        physicalTimeMs: 1699999999000, // clock skew backwards
      );

      expect(first.counter, 0);
      expect(second.counter, 1);
      expect(third.wallTimeMs, 1700000000000);
      expect(third.counter, 2);
      expect(third > second, isTrue);
    });

    test('receive advances clock past both local and remote', () {
      const local = Hlc(wallTimeMs: 1700000000000, counter: 2, nodeId: 'a');
      const remote = Hlc(wallTimeMs: 1700000005000, counter: 4, nodeId: 'b');

      final merged = Hlc.receive(
        local,
        remote,
        'a',
        physicalTimeMs: 1700000001000,
      );

      expect(merged.wallTimeMs, 1700000005000);
      expect(merged.counter, 5);
      expect(merged > remote, isTrue);
      expect(merged > local, isTrue);
    });

    test('parse and toString roundtrip preserves value and ordering', () {
      const original = Hlc(
        wallTimeMs: 1700000012345,
        counter: 26,
        nodeId: 'device_hash_1',
      );
      final encoded = original.toString();
      final decoded = Hlc.parse(encoded);

      expect(decoded, original);
      expect(encoded, '1700000012345:001a:device_hash_1');
    });
  });
}
