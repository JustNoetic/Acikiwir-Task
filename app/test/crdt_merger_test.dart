import 'package:acikiwir_tasks/domain/models/group.dart';
import 'package:acikiwir_tasks/domain/models/hlc.dart';
import 'package:acikiwir_tasks/domain/models/sync_change.dart';
import 'package:acikiwir_tasks/services/sync/crdt_merger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const merger = CrdtMerger();

  group('CrdtMerger', () {
    test('newer HLC wins concurrent group task edits', () {
      const local = GroupTask(
        id: 't1',
        groupId: 'g1',
        title: 'Buat slide',
        isCompleted: false,
        hlc: Hlc(wallTimeMs: 1700000001000, counter: 0, nodeId: 'devA'),
        updatedBy: 'devA',
      );
      const remote = GroupTask(
        id: 't1',
        groupId: 'g1',
        title: 'Buat slide',
        isCompleted: true,
        hlc: Hlc(wallTimeMs: 1700000002000, counter: 0, nodeId: 'devB'),
        updatedBy: 'devB',
      );

      final merged1 = merger.mergeTask(local, remote);
      final merged2 = merger.mergeTask(remote, local);

      expect(merged1.isCompleted, isTrue);
      expect(merged2.isCompleted, isTrue);
    });

    test('applyBatch deduplicates gossip changes and preserves tombstones', () {
      final tasks = <String, GroupTask>{};
      final members = <String, GroupMember>{};
      final seen = <String>{};

      const createChange = SyncChange(
        changeId: 'c1',
        groupId: 'g1',
        entityType: SyncEntityType.groupTask,
        entityId: 't1',
        payload: {
          'title': 'Review bab 2',
          'is_completed': 0,
          'updated_by': 'devA',
        },
        hlc: Hlc(wallTimeMs: 1700000001000, counter: 0, nodeId: 'devA'),
        originDeviceHash: 'devA',
      );

      const tombstoneChange = SyncChange(
        changeId: 'c2',
        groupId: 'g1',
        entityType: SyncEntityType.groupTask,
        entityId: 't1',
        payload: {
          'title': 'Review bab 2',
          'is_completed': 0,
          'updated_by': 'devA',
        },
        hlc: Hlc(wallTimeMs: 1700000003000, counter: 0, nodeId: 'devA'),
        isTombstone: true,
        originDeviceHash: 'devA',
      );

      final firstPass = merger.applyBatch(
        incomingChanges: [createChange, tombstoneChange],
        tasksById: tasks,
        membersById: members,
        seenChangeIds: seen,
      );
      expect(firstPass.length, 2);
      expect(tasks['t1']?.isDeleted, isTrue);

      // Re-receiving same gossip changes is idempotent.
      final secondPass = merger.applyBatch(
        incomingChanges: [createChange, tombstoneChange],
        tasksById: tasks,
        membersById: members,
        seenChangeIds: seen,
      );
      expect(secondPass, isEmpty);
    });
  });
}
