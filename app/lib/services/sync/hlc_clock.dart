import '../../domain/models/hlc.dart';

/// Device-wide Hybrid Logical Clock.
///
/// Remembers the newest timestamp this device has issued or received, so a
/// local edit made after seeing a remote edit always gets a later HLC, even
/// when this device's wall clock is behind the other device's. Without this,
/// conflict resolution would just compare raw device clocks.
class HlcClock {
  HlcClock({
    required Future<String> Function() nodeId,
    required Future<Hlc?> Function() loadLatest,
    int Function()? physicalTimeMs,
  })  : _nodeIdLoader = nodeId,
        _loadLatest = loadLatest,
        _physicalTimeMs = physicalTimeMs;

  final Future<String> Function() _nodeIdLoader;
  final Future<Hlc?> Function() _loadLatest;
  final int Function()? _physicalTimeMs;

  String? _nodeId;
  Hlc? _last;
  Future<void>? _loading;

  Future<void> _ensureLoaded() {
    return _loading ??= () async {
      _nodeId = await _nodeIdLoader();
      final stored = await _loadLatest();
      if (stored != null && (_last == null || stored > _last!)) {
        _last = stored;
      }
    }();
  }

  /// Issues a timestamp for a local mutation, strictly later than anything
  /// this device has issued or observed before.
  Future<Hlc> next() async {
    await _ensureLoaded();
    final hlc = Hlc.now(
      _nodeId!,
      last: _last,
      physicalTimeMs: _physicalTimeMs?.call(),
    );
    _last = hlc;
    return hlc;
  }

  /// Folds a timestamp received from a peer into the local clock.
  Future<void> observe(Hlc remote) async {
    await _ensureLoaded();
    final local = _last ?? Hlc(wallTimeMs: 0, counter: 0, nodeId: _nodeId!);
    _last = Hlc.receive(
      local,
      remote,
      _nodeId!,
      physicalTimeMs: _physicalTimeMs?.call(),
    );
  }
}
