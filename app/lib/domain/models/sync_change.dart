import 'dart:convert';

import 'hlc.dart';

enum SyncEntityType {
  groupTask,
  groupMember,
}

/// Immutable CRDT change-log entry persisted locally and exchanged P2P.
class SyncChange {
  const SyncChange({
    required this.changeId,
    required this.groupId,
    required this.entityType,
    required this.entityId,
    required this.payload,
    required this.hlc,
    this.isTombstone = false,
    required this.originDeviceHash,
  });

  final String changeId;
  final String groupId;
  final SyncEntityType entityType;
  final String entityId;
  final Map<String, dynamic> payload;
  final Hlc hlc;
  final bool isTombstone;
  final String originDeviceHash;

  Map<String, dynamic> toJson() {
    return {
      'change_id': changeId,
      'group_id': groupId,
      'entity_type': entityType.name,
      'entity_id': entityId,
      'payload': payload,
      'hlc': hlc.toString(),
      'is_tombstone': isTombstone,
      'origin_device_hash': originDeviceHash,
    };
  }

  factory SyncChange.fromJson(Map<String, dynamic> json) {
    return SyncChange(
      changeId: json['change_id'] as String,
      groupId: json['group_id'] as String,
      entityType: SyncEntityType.values.byName(json['entity_type'] as String),
      entityId: json['entity_id'] as String,
      payload: Map<String, dynamic>.from(json['payload'] as Map),
      hlc: Hlc.parse(json['hlc'] as String),
      isTombstone: json['is_tombstone'] as bool? ?? false,
      originDeviceHash: json['origin_device_hash'] as String,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'change_id': changeId,
      'group_id': groupId,
      'entity_type': entityType.name,
      'entity_id': entityId,
      'payload_json': jsonEncode(payload),
      'hlc': hlc.toString(),
      'is_tombstone': isTombstone ? 1 : 0,
      'origin_device_hash': originDeviceHash,
    };
  }

  factory SyncChange.fromDbMap(Map<String, dynamic> map) {
    return SyncChange(
      changeId: map['change_id'] as String,
      groupId: map['group_id'] as String,
      entityType: SyncEntityType.values.byName(map['entity_type'] as String),
      entityId: map['entity_id'] as String,
      payload: Map<String, dynamic>.from(
        jsonDecode(map['payload_json'] as String) as Map,
      ),
      hlc: Hlc.parse(map['hlc'] as String),
      isTombstone: (map['is_tombstone'] as int? ?? 0) == 1,
      originDeviceHash: map['origin_device_hash'] as String,
    );
  }
}

/// Wire packet transmitted directly peer-to-peer (WebRTC DataChannel or LAN TCP).
class EncryptedSyncPacket {
  const EncryptedSyncPacket({
    required this.groupIdHash,
    required this.senderDeviceHash,
    required this.encryptedBox,
  });

  final String groupIdHash;
  final String senderDeviceHash;
  final Map<String, dynamic> encryptedBox;

  Map<String, dynamic> toJson() {
    return {
      'group_id_hash': groupIdHash,
      'sender_device_hash': senderDeviceHash,
      'box': encryptedBox,
    };
  }

  factory EncryptedSyncPacket.fromJson(Map<String, dynamic> json) {
    return EncryptedSyncPacket(
      groupIdHash: json['group_id_hash'] as String,
      senderDeviceHash: json['sender_device_hash'] as String,
      encryptedBox: Map<String, dynamic>.from(json['box'] as Map),
    );
  }
}
