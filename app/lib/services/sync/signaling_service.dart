import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Signal message exchanged via Supabase Realtime Broadcast.
/// Strictly carries connection metadata only (±2 KB) — NEVER task contents.
class SignalingMessage {
  const SignalingMessage({
    required this.type,
    required this.groupIdHash,
    required this.senderDeviceHash,
    this.targetDeviceHash,
    this.sdp,
    this.sdpType,
    this.candidate,
    this.creatorLicenseToken,
  });

  final String type; // 'hello' | 'offer' | 'answer' | 'ice'
  final String groupIdHash;
  final String senderDeviceHash;
  final String? targetDeviceHash;
  final String? sdp;
  final String? sdpType;
  final Map<String, dynamic>? candidate;
  final String? creatorLicenseToken;

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'group_id_hash': groupIdHash,
      'sender_device_hash': senderDeviceHash,
      if (targetDeviceHash != null) 'target_device_hash': targetDeviceHash,
      if (sdp != null) 'sdp': sdp,
      if (sdpType != null) 'sdp_type': sdpType,
      if (candidate != null) 'candidate': candidate,
      if (creatorLicenseToken != null)
        'creator_license_token': creatorLicenseToken,
    };
  }

  factory SignalingMessage.fromJson(Map<String, dynamic> json) {
    return SignalingMessage(
      type: json['type'] as String,
      groupIdHash: json['group_id_hash'] as String,
      senderDeviceHash: json['sender_device_hash'] as String,
      targetDeviceHash: json['target_device_hash'] as String?,
      sdp: json['sdp'] as String?,
      sdpType: json['sdp_type'] as String?,
      candidate: json['candidate'] != null
          ? Map<String, dynamic>.from(json['candidate'] as Map)
          : null,
      creatorLicenseToken: json['creator_license_token'] as String?,
    );
  }
}

/// Lightweight signaling over Supabase Realtime Broadcast (`group:<groupIdHash>`).
class SignalingService {
  SignalingService({SupabaseClient? supabase}) : _supabase = supabase;

  final SupabaseClient? _supabase;
  final Map<String, RealtimeChannel> _channels = {};
  final _incomingController = StreamController<SignalingMessage>.broadcast();

  Stream<SignalingMessage> get incomingMessages => _incomingController.stream;

  Future<void> joinGroupChannel({
    required String groupIdHash,
    required String selfDeviceHash,
    String? creatorLicenseToken,
  }) async {
    final client = _supabase;
    if (client == null || _channels.containsKey(groupIdHash)) return;

    final channel = client.channel('group:$groupIdHash');
    channel.onBroadcast(
      event: 'signal',
      callback: (payload) {
        final msg = SignalingMessage.fromJson(payload);
        if (msg.senderDeviceHash == selfDeviceHash) return;
        if (msg.targetDeviceHash != null &&
            msg.targetDeviceHash != selfDeviceHash) {
          return;
        }
        _incomingController.add(msg);
      },
    );

    channel.subscribe((status, [error]) async {
      if (status == RealtimeSubscribeStatus.subscribed) {
        await sendSignal(
          SignalingMessage(
            type: 'hello',
            groupIdHash: groupIdHash,
            senderDeviceHash: selfDeviceHash,
            creatorLicenseToken: creatorLicenseToken,
          ),
        );
      }
    });

    _channels[groupIdHash] = channel;
  }

  Future<void> sendSignal(SignalingMessage message) async {
    final channel = _channels[message.groupIdHash];
    if (channel == null) return;
    await channel.sendBroadcastMessage(
      event: 'signal',
      payload: message.toJson(),
    );
  }

  Future<void> leaveGroupChannel(String groupIdHash) async {
    final channel = _channels.remove(groupIdHash);
    if (channel != null) {
      await _supabase?.removeChannel(channel);
    }
  }

  Future<void> dispose() async {
    for (final channel in _channels.values) {
      await _supabase?.removeChannel(channel);
    }
    _channels.clear();
    await _incomingController.close();
  }
}
