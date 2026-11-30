/// Hybrid Logical Clock (HLC) for deterministic CRDT conflict resolution
/// without requiring synchronized device clocks or a central server.
class Hlc implements Comparable<Hlc> {
  const Hlc({
    required this.wallTimeMs,
    required this.counter,
    required this.nodeId,
  });

  final int wallTimeMs;
  final int counter;
  final String nodeId;

  /// Generates a monotonic HLC timestamp for a local mutation.
  factory Hlc.now(
    String nodeId, {
    Hlc? last,
    int? physicalTimeMs,
  }) {
    final nowMs = physicalTimeMs ?? DateTime.now().millisecondsSinceEpoch;
    if (last == null) {
      return Hlc(wallTimeMs: nowMs, counter: 0, nodeId: nodeId);
    }

    if (nowMs > last.wallTimeMs) {
      return Hlc(wallTimeMs: nowMs, counter: 0, nodeId: nodeId);
    }
    return Hlc(
      wallTimeMs: last.wallTimeMs,
      counter: last.counter + 1,
      nodeId: nodeId,
    );
  }

  /// Advances the local HLC after receiving a [remote] HLC timestamp.
  factory Hlc.receive(
    Hlc local,
    Hlc remote,
    String nodeId, {
    int? physicalTimeMs,
  }) {
    final nowMs = physicalTimeMs ?? DateTime.now().millisecondsSinceEpoch;
    final maxWall = [nowMs, local.wallTimeMs, remote.wallTimeMs].reduce(
      (a, b) => a > b ? a : b,
    );

    if (maxWall == local.wallTimeMs && maxWall == remote.wallTimeMs) {
      final maxCounter =
          local.counter > remote.counter ? local.counter : remote.counter;
      return Hlc(wallTimeMs: maxWall, counter: maxCounter + 1, nodeId: nodeId);
    } else if (maxWall == local.wallTimeMs) {
      return Hlc(
        wallTimeMs: maxWall,
        counter: local.counter + 1,
        nodeId: nodeId,
      );
    } else if (maxWall == remote.wallTimeMs) {
      return Hlc(
        wallTimeMs: maxWall,
        counter: remote.counter + 1,
        nodeId: nodeId,
      );
    }
    return Hlc(wallTimeMs: maxWall, counter: 0, nodeId: nodeId);
  }

  /// Parses canonical string format `<13-digit-ms>:<4-hex-counter>:<nodeId>`.
  factory Hlc.parse(String raw) {
    final firstColon = raw.indexOf(':');
    final secondColon = raw.indexOf(':', firstColon + 1);
    if (firstColon <= 0 || secondColon <= firstColon + 1) {
      throw FormatException('Invalid HLC string: $raw');
    }

    final wallTimeMs = int.parse(raw.substring(0, firstColon));
    final counter = int.parse(raw.substring(firstColon + 1, secondColon), radix: 16);
    final nodeId = raw.substring(secondColon + 1);
    if (nodeId.isEmpty) {
      throw FormatException('Missing nodeId in HLC string: $raw');
    }

    return Hlc(wallTimeMs: wallTimeMs, counter: counter, nodeId: nodeId);
  }

  @override
  int compareTo(Hlc other) {
    final wallCmp = wallTimeMs.compareTo(other.wallTimeMs);
    if (wallCmp != 0) return wallCmp;

    final counterCmp = counter.compareTo(other.counter);
    if (counterCmp != 0) return counterCmp;

    return nodeId.compareTo(other.nodeId);
  }

  bool operator >(Hlc other) => compareTo(other) > 0;
  bool operator <(Hlc other) => compareTo(other) < 0;
  bool operator >=(Hlc other) => compareTo(other) >= 0;
  bool operator <=(Hlc other) => compareTo(other) <= 0;

  @override
  String toString() {
    final msPart = wallTimeMs.toString().padLeft(13, '0');
    final cntPart = counter.toRadixString(16).padLeft(4, '0');
    return '$msPart:$cntPart:$nodeId';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Hlc &&
          wallTimeMs == other.wallTimeMs &&
          counter == other.counter &&
          nodeId == other.nodeId;

  @override
  int get hashCode => Object.hash(wallTimeMs, counter, nodeId);
}
