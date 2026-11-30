import 'package:acikiwir_tasks/domain/models/hlc.dart';
import 'package:acikiwir_tasks/services/sync/handshake.dart';
import 'package:acikiwir_tasks/services/sync/hlc_clock.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal model of two peers exchanging hellos over the group channel,
/// counting how many WebRTC offers get created.
class _Peer {
  _Peer(this.hash);

  final String hash;
  bool online = false;
  bool connecting = false;
  int offers = 0;
}

class _Hello {
  const _Hello(this.from, this.to);

  final _Peer from;
  final _Peer? to; // null = broadcast
}

int _simulate(_Peer a, _Peer b, List<_Peer> joinOrder, {bool simultaneous = false}) {
  final queue = <_Hello>[];

  void deliver() {
    while (queue.isNotEmpty) {
      final hello = queue.removeAt(0);
      final peers = [a, b].where((p) => p != hello.from && p.online);
      for (final receiver in peers) {
        if (hello.to != null && hello.to != receiver) continue;
        final action = decideHelloAction(
          selfHash: receiver.hash,
          senderHash: hello.from.hash,
          isBroadcast: hello.to == null,
          peerAlive: receiver.connecting,
        );
        if (action == HelloAction.initiate) {
          receiver.offers++;
          receiver.connecting = true;
        } else if (action == HelloAction.replyHello) {
          queue.add(_Hello(receiver, hello.from));
        }
      }
    }
  }

  if (simultaneous) {
    for (final p in joinOrder) {
      p.online = true;
    }
    for (final p in joinOrder) {
      queue.add(_Hello(p, null));
    }
    deliver();
  } else {
    for (final p in joinOrder) {
      p.online = true;
      queue.add(_Hello(p, null)); // a hello nobody hears yet is simply lost
      deliver();
    }
  }
  return a.offers + b.offers;
}

void main() {
  group('decideHelloAction', () {
    test('higher-hash peer online first still gets connected (was the bug)', () {
      final low = _Peer('aaa');
      final high = _Peer('fff');
      expect(_simulate(low, high, [high, low]), 1);
      expect(low.offers, 1, reason: 'the lower hash creates the offer');
    });

    test('lower-hash peer online first connects', () {
      final low = _Peer('aaa');
      final high = _Peer('fff');
      expect(_simulate(low, high, [low, high]), 1);
      expect(low.offers, 1);
    });

    test('both joining at once creates exactly one offer', () {
      final low = _Peer('aaa');
      final high = _Peer('fff');
      expect(_simulate(low, high, [low, high], simultaneous: true), 1);
    });

    test('targeted hello never triggers another hello', () {
      for (final alive in [true, false]) {
        for (final (self, sender) in [('aaa', 'fff'), ('fff', 'aaa')]) {
          final action = decideHelloAction(
            selfHash: self,
            senderHash: sender,
            isBroadcast: false,
            peerAlive: alive,
          );
          expect(action, isNot(HelloAction.replyHello));
        }
      }
    });
  });

  group('HlcClock', () {
    test('local edit after a remote edit wins even when local wall clock is behind', () async {
      var wall = 1000;
      final clock = HlcClock(
        nodeId: () async => 'local',
        loadLatest: () async => null,
        physicalTimeMs: () => wall,
      );

      // Peer's clock is an hour ahead of ours.
      const remote = Hlc(wallTimeMs: 1000 + 3600000, counter: 5, nodeId: 'remote');
      await clock.observe(remote);

      wall += 10; // our clock barely moves
      final local = await clock.next();
      expect(local > remote, isTrue);
    });

    test('resumes after restart from the newest stored timestamp', () async {
      const stored = Hlc(wallTimeMs: 50000, counter: 3, nodeId: 'local');
      final clock = HlcClock(
        nodeId: () async => 'local',
        loadLatest: () async => stored,
        physicalTimeMs: () => 1000, // wall clock went backwards
      );
      final first = await clock.next();
      final second = await clock.next();
      expect(first > stored, isTrue);
      expect(second > first, isTrue);
    });
  });
}
