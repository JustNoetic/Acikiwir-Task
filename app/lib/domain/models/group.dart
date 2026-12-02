import 'dart:convert';

import 'hlc.dart';

/// Shared student group synchronized via P2P (WebRTC / LAN) + CRDT.
class TaskGroup {
  const TaskGroup({
    required this.id,
    required this.idHash,
    required this.name,
    required this.groupKeyB64,
    this.creatorLicenseToken,
    required this.createdAt,
    this.isDeleted = false,
  });

  final String id;
  final String idHash;
  final String name;
  final String groupKeyB64;
  final String? creatorLicenseToken;
  final DateTime createdAt;
  final bool isDeleted;

  /// Generates an invite payload encoded as JSON for QR / shareable code.
  String toInvitePayload() {
    return jsonEncode({
      'id': id,
      'name': name,
      'key': groupKeyB64,
      if (creatorLicenseToken != null) 'token': creatorLicenseToken,
    });
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'id_hash': idHash,
      'name': name,
      'group_key_b64': groupKeyB64,
      'creator_license_token': creatorLicenseToken,
      'created_at': createdAt.toUtc().toIso8601String(),
      'is_deleted': isDeleted ? 1 : 0,
    };
  }

  factory TaskGroup.fromMap(Map<String, dynamic> map) {
    return TaskGroup(
      id: map['id'] as String,
      idHash: map['id_hash'] as String,
      name: map['name'] as String,
      groupKeyB64: map['group_key_b64'] as String,
      creatorLicenseToken: map['creator_license_token'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String).toLocal(),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
    );
  }
}

class GroupMember {
  const GroupMember({
    required this.groupId,
    required this.memberId,
    required this.displayName,
    required this.role,
    required this.joinedAt,
    required this.hlc,
    this.isDeleted = false,
  });

  final String groupId;
  final String memberId;
  final String displayName;
  final String role; // 'creator' | 'member'
  final DateTime joinedAt;
  final Hlc hlc;
  final bool isDeleted;

  Map<String, dynamic> toMap() {
    return {
      'group_id': groupId,
      'member_id': memberId,
      'display_name': displayName,
      'role': role,
      'joined_at': joinedAt.toUtc().toIso8601String(),
      'hlc': hlc.toString(),
      'is_deleted': isDeleted ? 1 : 0,
    };
  }

  factory GroupMember.fromMap(Map<String, dynamic> map) {
    return GroupMember(
      groupId: map['group_id'] as String,
      memberId: map['member_id'] as String,
      displayName: map['display_name'] as String,
      role: map['role'] as String,
      joinedAt: DateTime.parse(map['joined_at'] as String).toLocal(),
      hlc: Hlc.parse(map['hlc'] as String),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
    );
  }
}

class GroupTask {
  const GroupTask({
    required this.id,
    required this.groupId,
    required this.title,
    this.description = '',
    this.assigneeId = '',
    this.dueAt,
    this.isCompleted = false,
    this.completedAt,
    required this.hlc,
    this.isDeleted = false,
    required this.updatedBy,
  });

  final String id;
  final String groupId;
  final String title;
  final String description;
  final String assigneeId;
  final DateTime? dueAt;
  final bool isCompleted;
  final DateTime? completedAt;
  final Hlc hlc;
  final bool isDeleted;
  final String updatedBy;

  GroupTask copyWith({
    String? title,
    String? description,
    String? assigneeId,
    DateTime? dueAt,
    bool clearDueAt = false,
    bool? isCompleted,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    Hlc? hlc,
    bool? isDeleted,
    String? updatedBy,
  }) {
    return GroupTask(
      id: id,
      groupId: groupId,
      title: title ?? this.title,
      description: description ?? this.description,
      assigneeId: assigneeId ?? this.assigneeId,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt:
          clearCompletedAt ? null : (completedAt ?? this.completedAt),
      hlc: hlc ?? this.hlc,
      isDeleted: isDeleted ?? this.isDeleted,
      updatedBy: updatedBy ?? this.updatedBy,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'group_id': groupId,
      'title': title,
      'description': description,
      'assignee_id': assigneeId,
      'due_at': dueAt?.toUtc().toIso8601String(),
      'is_completed': isCompleted ? 1 : 0,
      'completed_at': completedAt?.toUtc().toIso8601String(),
      'hlc': hlc.toString(),
      'is_deleted': isDeleted ? 1 : 0,
      'updated_by': updatedBy,
    };
  }

  factory GroupTask.fromMap(Map<String, dynamic> map) {
    return GroupTask(
      id: map['id'] as String,
      groupId: map['group_id'] as String,
      title: map['title'] as String,
      description: (map['description'] as String?) ?? '',
      assigneeId: (map['assignee_id'] as String?) ?? '',
      dueAt: map['due_at'] != null
          ? DateTime.parse(map['due_at'] as String).toLocal()
          : null,
      isCompleted: (map['is_completed'] as int? ?? 0) == 1,
      completedAt: map['completed_at'] != null
          ? DateTime.parse(map['completed_at'] as String).toLocal()
          : null,
      hlc: Hlc.parse(map['hlc'] as String),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
      updatedBy: map['updated_by'] as String,
    );
  }
}
