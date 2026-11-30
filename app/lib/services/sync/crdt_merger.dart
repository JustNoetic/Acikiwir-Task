import '../../domain/models/group.dart';
import '../../domain/models/sync_change.dart';

/// Pure CRDT Last-Write-Wins (LWW) merger using Hybrid Logical Clocks (HLC).
/// Guarantees deterministic convergence across all group peers without a server,
/// while preserving tombstones (`isDeleted = true`) for DPS v1.1 deletion.
class CrdtMerger {
  const CrdtMerger();

  /// Resolves concurrent edits on a [GroupTask] using HLC comparison.
  /// Higher HLC wins; identical HLC breaks ties deterministically via `nodeId`.
  GroupTask mergeTask(GroupTask? local, GroupTask incoming) {
    if (local == null) return incoming;
    return incoming.hlc >= local.hlc ? incoming : local;
  }

  /// Resolves concurrent edits on a [GroupMember] using HLC comparison.
  GroupMember mergeMember(GroupMember? local, GroupMember incoming) {
    if (local == null) return incoming;
    return incoming.hlc >= local.hlc ? incoming : local;
  }

  /// Applies a batch of [SyncChange]s onto in-memory maps, skipping any
  /// change whose `changeId` is already present in [seenChangeIds] (gossip dedup).
  /// Mutates [tasksById], [membersById], and [seenChangeIds], and returns the
  /// list of newly accepted changes for persistence & gossip forwarding.
  List<SyncChange> applyBatch({
    required List<SyncChange> incomingChanges,
    required Map<String, GroupTask> tasksById,
    required Map<String, GroupMember> membersById,
    required Set<String> seenChangeIds,
  }) {
    final accepted = <SyncChange>[];

    for (final change in incomingChanges) {
      if (seenChangeIds.contains(change.changeId)) {
        continue;
      }

      if (change.entityType == SyncEntityType.groupTask) {
        final incomingTask = GroupTask.fromMap({
          ...change.payload,
          'id': change.entityId,
          'group_id': change.groupId,
          'hlc': change.hlc.toString(),
          'is_deleted': change.isTombstone ? 1 : (change.payload['is_deleted'] ?? 0),
        });
        tasksById[change.entityId] =
            mergeTask(tasksById[change.entityId], incomingTask);
      } else if (change.entityType == SyncEntityType.groupMember) {
        final incomingMember = GroupMember.fromMap({
          ...change.payload,
          'member_id': change.entityId,
          'group_id': change.groupId,
          'hlc': change.hlc.toString(),
          'is_deleted': change.isTombstone ? 1 : (change.payload['is_deleted'] ?? 0),
        });
        membersById[change.entityId] =
            mergeMember(membersById[change.entityId], incomingMember);
      }

      seenChangeIds.add(change.changeId);
      accepted.add(change);
    }

    return accepted;
  }
}
