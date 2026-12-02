import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:nsd/nsd.dart' as nsd;

import '../../core/config/app_config.dart';
import '../../core/crypto/crypto_service.dart';
import '../../core/security/app_lock_service.dart';
import '../../data/local/database_helper.dart';
import '../../domain/models/group.dart';
import '../../domain/models/sync_change.dart';
import 'crdt_merger.dart';
import 'handshake.dart';
import 'hlc_clock.dart';
import 'signaling_service.dart';

/// Direct Peer-to-Peer synchronization engine (Back End Lokal):
/// 1. Exchanges connection offers via [SignalingService] (never task content).
/// 2. Establishes encrypted WebRTC DataChannels (internet) or LAN sockets (`nsd`).
/// 3. Encrypts every sync payload with the shared AES-256-GCM group key.
/// 4. Applies incoming CRDT changes via [CrdtMerger] and gossips unseen deltas.
class P2pSyncEngine {
  P2pSyncEngine({
    required DatabaseHelper db,
    required CryptoService crypto,
    required AppLockService appLockService,
    required SignalingService signaling,
    required HlcClock clock,
    CrdtMerger? crdtMerger,
  })  : _db = db,
        _crypto = crypto,
        _appLockService = appLockService,
        _signaling = signaling,
        _clock = clock,
        _merger = crdtMerger ?? const CrdtMerger();

  /// How long a connection attempt may stay unconnected before a new hello
  /// from that peer is allowed to replace it.
  static const _connectTimeout = Duration(seconds: 20);

  /// Delay before re-establishing a connection that failed or closed.
  static const _reconnectDelay = Duration(seconds: 3);

  final DatabaseHelper _db;
  final CryptoService _crypto;
  final AppLockService _appLockService;
  final SignalingService _signaling;
  final HlcClock _clock;
  final CrdtMerger _merger;

  final Map<String, RTCPeerConnection> _peerConnections = {};
  final Map<String, DateTime> _peerCreatedAt = {};
  final Map<String, RTCDataChannel> _dataChannels = {};
  final Map<String, List<RTCIceCandidate>> _pendingCandidates = {};
  final Set<String> _hasRemoteDescription = {};
  final Map<String, Timer> _reconnectTimers = {};
  final _syncUpdatedController = StreamController<String>.broadcast();

  StreamSubscription<SignalingMessage>? _signalSub;
  Future<void> _signalQueue = Future.value();
  nsd.Registration? _lanRegistration;
  nsd.Discovery? _lanDiscovery;
  ServerSocket? _lanServer;
  bool _started = false;
  bool _disposed = false;

  /// Emits `groupId` whenever new remote CRDT changes are merged locally.
  Stream<String> get onGroupSynced => _syncUpdatedController.stream;

  Future<void> start() async {
    if (_started) return;
    _started = true;

    try {
      // Signaling messages are handled strictly one at a time, in arrival
      // order. Handling them concurrently let a hello tear down a connection
      // that a later offer had just created, and let ICE candidates race
      // ahead of the offer they belong to.
      _signalSub = _signaling.incomingMessages.listen(
        (msg) => _enqueue(() => _handleSignalingMessage(msg)),
      );
      await _startLanTransport();

      final groups = await _db.getGroups();
      final selfHash = await _appLockService.getDeviceIdHash();
      for (final group in groups) {
        await _signaling.joinGroupChannel(
          groupIdHash: group.idHash,
          selfDeviceHash: selfHash,
          creatorLicenseToken: group.creatorLicenseToken,
        );
      }
    } catch (_) {
      await _signalSub?.cancel();
      _signalSub = null;
      _started = false;
      rethrow;
    }
  }

  /// Joins signaling for a newly created or joined group.
  Future<void> registerGroup(TaskGroup group) async {
    final selfHash = await _appLockService.getDeviceIdHash();
    await _signaling.joinGroupChannel(
      groupIdHash: group.idHash,
      selfDeviceHash: selfHash,
      creatorLicenseToken: group.creatorLicenseToken,
    );
  }

  /// Leaves signaling and closes active peer connections for a group.
  Future<void> unregisterGroup(TaskGroup group) async {
    await _signaling.leaveGroupChannel(group.idHash);
    final keys = _peerConnections.keys
        .where((k) => k.startsWith('${group.idHash}:'))
        .toList();
    for (final k in keys) {
      await _teardownPeer(k);
    }
  }

  /// Broadcasts a locally recorded [SyncChange] encrypted with the group's key
  /// to all currently connected WebRTC peers. Peers that are offline get it
  /// from the full change-log exchange when their data channel next opens.
  Future<void> broadcastChange(TaskGroup group, SyncChange change) async {
    final packet = await _encryptChanges(group, [change]);
    await _sendToGroupPeers(group, jsonEncode(packet.toJson()));
  }

  /// Processes an incoming [EncryptedSyncPacket].
  /// Access control enforcement (per TGS-11): packets for unknown groups or
  /// failing AES-256-GCM authentication with the group key are rejected silently.
  Future<int> handleIncomingPacket(EncryptedSyncPacket packet) async {
    final group = await _db.getGroupByIdHash(packet.groupIdHash);
    if (group == null) return 0;

    Uint8List plainBytes;
    try {
      plainBytes = await _crypto.decryptAesGcm(
        packet.encryptedBox,
        group.groupKeyB64,
      );
    } catch (_) {
      // Group-key verification failed — reject unauthorized peer data.
      return 0;
    }

    final decoded = jsonDecode(utf8.decode(plainBytes)) as List<dynamic>;
    final incomingChanges = decoded
        .map((e) => SyncChange.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    // Advance our clock past everything the peer has seen, so our next local
    // edit wins over these changes even if our wall clock is behind theirs.
    for (final change in incomingChanges) {
      await _clock.observe(change.hlc);
    }

    final existingTasks = await _db.getGroupTasks(group.id, includeDeleted: true);
    final existingMembers = await _db.getGroupMembers(group.id, includeDeleted: true);
    final existingChanges = await _db.getSyncChangesForGroup(group.id);

    final tasksById = {for (final t in existingTasks) t.id: t};
    final membersById = {for (final m in existingMembers) m.memberId: m};
    final seenIds = {for (final c in existingChanges) c.changeId};

    final accepted = _merger.applyBatch(
      incomingChanges: incomingChanges,
      tasksById: tasksById,
      membersById: membersById,
      seenChangeIds: seenIds,
    );

    if (accepted.isEmpty) return 0;

    for (final change in accepted) {
      await _db.recordSyncChange(change);
      if (change.entityType == SyncEntityType.groupTask) {
        final task = tasksById[change.entityId];
        if (task != null) await _db.upsertGroupTask(task);
      } else if (change.entityType == SyncEntityType.groupMember) {
        final member = membersById[change.entityId];
        if (member != null) await _db.upsertGroupMember(member);
      }
    }

    if (!_disposed) _syncUpdatedController.add(group.id);

    // Gossip accepted changes to other peers in the same group.
    await _gossipAcceptedChanges(group, accepted, excludeSender: packet.senderDeviceHash);
    return accepted.length;
  }

  Future<void> _gossipAcceptedChanges(
    TaskGroup group,
    List<SyncChange> accepted, {
    required String excludeSender,
  }) async {
    final packet = await _encryptChanges(group, accepted);
    await _sendToGroupPeers(
      group,
      jsonEncode(packet.toJson()),
      excludePeerKey: _peerKey(group.idHash, excludeSender),
    );
  }

  Future<void> _sendToGroupPeers(
    TaskGroup group,
    String encoded, {
    String? excludePeerKey,
  }) async {
    for (final entry in _dataChannels.entries.toList()) {
      if (entry.key == excludePeerKey ||
          !entry.key.startsWith('${group.idHash}:') ||
          entry.value.state != RTCDataChannelState.RTCDataChannelOpen) {
        continue;
      }
      try {
        await entry.value.send(RTCDataChannelMessage(encoded));
      } catch (err) {
        debugPrint('P2pSyncEngine: send to ${entry.key} failed: $err');
      }
    }
  }

  Future<EncryptedSyncPacket> _encryptChanges(
    TaskGroup group,
    List<SyncChange> changes,
  ) async {
    final selfHash = await _appLockService.getDeviceIdHash();
    final jsonBytes = Uint8List.fromList(
      utf8.encode(jsonEncode(changes.map((c) => c.toJson()).toList())),
    );
    final box = await _crypto.encryptAesGcm(jsonBytes, group.groupKeyB64);
    return EncryptedSyncPacket(
      groupIdHash: group.idHash,
      senderDeviceHash: selfHash,
      encryptedBox: box,
    );
  }

  static String _peerKey(String groupIdHash, String deviceHash) =>
      '$groupIdHash:$deviceHash';

  /// Runs [task] after every previously queued signaling task. Errors are
  /// logged, never propagated, so one failure cannot stall the queue.
  void _enqueue(Future<void> Function() task) {
    _signalQueue = _signalQueue.then((_) => task()).catchError((Object err) {
      debugPrint('P2pSyncEngine: queued signaling task failed: $err');
    });
  }

  // ---- WebRTC signaling ----

  Future<void> _handleSignalingMessage(SignalingMessage msg) async {
    if (_disposed) return;
    try {
      final group = await _db.getGroupByIdHash(msg.groupIdHash);
      if (group == null) return;

      final selfHash = await _appLockService.getDeviceIdHash();
      final remote = msg.senderDeviceHash;
      final peerKey = _peerKey(msg.groupIdHash, remote);

      switch (msg.type) {
        case 'hello':
          final isBroadcast = msg.targetDeviceHash == null;
          final action = decideHelloAction(
            selfHash: selfHash,
            senderHash: remote,
            isBroadcast: isBroadcast,
            peerAlive: _isPeerAlive(peerKey),
          );
          // A broadcast hello means the peer (re)joined from scratch, so any
          // connection we still hold to it is dead even if not yet detected.
          if (isBroadcast) await _teardownPeer(peerKey);
          if (action == HelloAction.initiate) {
            await _createOffer(group, remote, selfHash);
          } else if (action == HelloAction.replyHello) {
            await _sendHello(group, selfHash, target: remote);
          }
        case 'offer':
          if (msg.sdp == null) return;
          // An offer always starts a fresh connection: the remote side has
          // discarded whatever it had before.
          await _teardownPeer(peerKey, keepPendingCandidates: true);
          final pc = await _createPeerConnection(peerKey, group, remote, selfHash);
          await pc.setRemoteDescription(
            RTCSessionDescription(msg.sdp!, msg.sdpType ?? 'offer'),
          );
          await _onRemoteDescriptionSet(peerKey, pc);
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          await _signaling.sendSignal(
            SignalingMessage(
              type: 'answer',
              groupIdHash: group.idHash,
              senderDeviceHash: selfHash,
              targetDeviceHash: remote,
              sdp: answer.sdp,
              sdpType: answer.type,
            ),
          );
        case 'answer':
          final pc = _peerConnections[peerKey];
          if (msg.sdp == null || pc == null || _hasRemoteDescription.contains(peerKey)) {
            return;
          }
          await pc.setRemoteDescription(
            RTCSessionDescription(msg.sdp!, msg.sdpType ?? 'answer'),
          );
          await _onRemoteDescriptionSet(peerKey, pc);
        case 'ice':
          final raw = msg.candidate;
          if (raw == null) return;
          final candidate = RTCIceCandidate(
            raw['candidate'] as String?,
            raw['sdpMid'] as String?,
            raw['sdpMLineIndex'] as int?,
          );
          final pc = _peerConnections[peerKey];
          // Candidates can arrive before the offer/answer they belong to,
          // because ICE gathering starts as soon as the sender sets its local
          // description. Adding them early throws, so hold them until the
          // remote description is in place.
          if (pc == null || !_hasRemoteDescription.contains(peerKey)) {
            _pendingCandidates.putIfAbsent(peerKey, () => []).add(candidate);
          } else {
            await pc.addCandidate(candidate);
          }
      }
    } catch (err) {
      debugPrint('P2pSyncEngine: signaling ${msg.type} failed: $err');
    }
  }

  Future<void> _onRemoteDescriptionSet(String peerKey, RTCPeerConnection pc) async {
    _hasRemoteDescription.add(peerKey);
    final pending = _pendingCandidates.remove(peerKey) ?? const [];
    for (final candidate in pending) {
      try {
        await pc.addCandidate(candidate);
      } catch (err) {
        debugPrint('P2pSyncEngine: buffered ICE candidate rejected: $err');
      }
    }
  }

  Future<void> _sendHello(TaskGroup group, String selfHash, {String? target}) {
    return _signaling.sendSignal(
      SignalingMessage(
        type: 'hello',
        groupIdHash: group.idHash,
        senderDeviceHash: selfHash,
        targetDeviceHash: target,
        creatorLicenseToken: group.creatorLicenseToken,
      ),
    );
  }

  /// True while a connection to [peerKey] is connected, or still being set
  /// up and not yet timed out.
  bool _isPeerAlive(String peerKey) {
    final pc = _peerConnections[peerKey];
    if (pc == null) return false;
    switch (pc.connectionState) {
      case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        return true;
      case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
      case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
      case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        return false;
      default:
        final createdAt = _peerCreatedAt[peerKey];
        return createdAt != null &&
            DateTime.now().difference(createdAt) < _connectTimeout;
    }
  }

  Future<void> _createOffer(
    TaskGroup group,
    String remoteDeviceHash,
    String selfHash,
  ) async {
    final peerKey = _peerKey(group.idHash, remoteDeviceHash);
    await _teardownPeer(peerKey);
    final pc = await _createPeerConnection(peerKey, group, remoteDeviceHash, selfHash);
    final channel = await pc.createDataChannel(
      'crdt-sync',
      RTCDataChannelInit()..ordered = true,
    );
    _attachDataChannel(peerKey, group, channel);

    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _signaling.sendSignal(
      SignalingMessage(
        type: 'offer',
        groupIdHash: group.idHash,
        senderDeviceHash: selfHash,
        targetDeviceHash: remoteDeviceHash,
        sdp: offer.sdp,
        sdpType: offer.type,
      ),
    );
  }

  Future<RTCPeerConnection> _createPeerConnection(
    String peerKey,
    TaskGroup group,
    String remoteDeviceHash,
    String selfHash,
  ) async {
    final config = {
      'iceServers': [
        {'urls': AppConfig.stunServers},
      ],
    };
    final pc = await createPeerConnection(config);
    pc.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      _signaling.sendSignal(
        SignalingMessage(
          type: 'ice',
          groupIdHash: group.idHash,
          senderDeviceHash: selfHash,
          targetDeviceHash: remoteDeviceHash,
          candidate: {
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          },
        ),
      );
    };
    pc.onDataChannel = (channel) {
      _attachDataChannel(peerKey, group, channel);
    };
    pc.onConnectionState = (state) {
      // Ignore events from connections we already replaced or tore down.
      if (!identical(_peerConnections[peerKey], pc)) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _scheduleReconnect(group, remoteDeviceHash, selfHash);
      }
    };

    _peerConnections[peerKey] = pc;
    _peerCreatedAt[peerKey] = DateTime.now();
    return pc;
  }

  /// After a connection drops, the lower-hash side offers again and the
  /// higher-hash side asks it to with a targeted hello. If the peer has
  /// really gone offline nothing answers, and the pair reconnects when the
  /// peer broadcasts its hello on rejoining.
  void _scheduleReconnect(TaskGroup group, String remoteDeviceHash, String selfHash) {
    if (_disposed) return;
    final peerKey = _peerKey(group.idHash, remoteDeviceHash);
    _reconnectTimers.remove(peerKey)?.cancel();
    _reconnectTimers[peerKey] = Timer(_reconnectDelay, () {
      _reconnectTimers.remove(peerKey);
      _enqueue(() async {
        if (_disposed || _isPeerAlive(peerKey)) return;
        if (selfHash.compareTo(remoteDeviceHash) < 0) {
          await _createOffer(group, remoteDeviceHash, selfHash);
        } else {
          await _teardownPeer(peerKey);
          await _sendHello(group, selfHash, target: remoteDeviceHash);
        }
      });
    });
  }

  Future<void> _teardownPeer(
    String peerKey, {
    bool keepPendingCandidates = false,
  }) async {
    _reconnectTimers.remove(peerKey)?.cancel();
    _hasRemoteDescription.remove(peerKey);
    _peerCreatedAt.remove(peerKey);
    if (!keepPendingCandidates) _pendingCandidates.remove(peerKey);
    final channel = _dataChannels.remove(peerKey);
    final pc = _peerConnections.remove(peerKey);
    try {
      await channel?.close();
      await pc?.close();
    } catch (err) {
      debugPrint('P2pSyncEngine: closing $peerKey failed: $err');
    }
  }

  void _attachDataChannel(
    String peerKey,
    TaskGroup group,
    RTCDataChannel channel,
  ) {
    _dataChannels[peerKey] = channel;
    channel.onDataChannelState = (state) async {
      if (state == RTCDataChannelState.RTCDataChannelClosed) {
        if (identical(_dataChannels[peerKey], channel)) {
          _dataChannels.remove(peerKey);
        }
        return;
      }
      if (state != RTCDataChannelState.RTCDataChannelOpen) return;
      try {
        // Catch-up: send the whole change log, which also delivers every
        // change made while this peer was offline.
        final history = await _db.getSyncChangesForGroup(group.id);
        if (history.isEmpty) return;
        final packet = await _encryptChanges(group, history);
        await channel.send(RTCDataChannelMessage(jsonEncode(packet.toJson())));
      } catch (err) {
        debugPrint('P2pSyncEngine: catch-up to $peerKey failed: $err');
      }
    };
    channel.onMessage = (message) async {
      if (message.isBinary) return;
      try {
        final json = jsonDecode(message.text) as Map<String, dynamic>;
        await handleIncomingPacket(EncryptedSyncPacket.fromJson(json));
      } catch (err) {
        debugPrint('P2pSyncEngine: bad packet from $peerKey: $err');
      }
    };
  }

  // ---- LAN transport ----

  /// Starts mDNS/NSD LAN transport for same-Wi-Fi sync (mitigates strict campus NAT).
  Future<void> _startLanTransport() async {
    try {
      _lanServer = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      _lanServer!.listen((socket) {
        // One JSON packet per line. LineSplitter reassembles lines that the
        // network splits across several chunks; splitting each chunk on its
        // own broke every packet larger than a single TCP read.
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          (line) async {
            if (line.trim().isEmpty) return;
            try {
              final json = jsonDecode(line) as Map<String, dynamic>;
              await handleIncomingPacket(EncryptedSyncPacket.fromJson(json));
            } catch (err) {
              debugPrint('P2pSyncEngine: bad LAN packet: $err');
            }
          },
          onError: (Object err) => debugPrint('P2pSyncEngine: LAN socket error: $err'),
          cancelOnError: true,
        );
      });

      final selfHash = await _appLockService.getDeviceIdHash();
      _lanRegistration = await nsd.register(
        nsd.Service(
          name: 'acikiwir-${selfHash.substring(0, 8)}',
          type: AppConfig.lanServiceType,
          port: _lanServer!.port,
        ),
      );
      _lanDiscovery = await nsd.startDiscovery(AppConfig.lanServiceType);
      _lanDiscovery?.addServiceListener((service, status) async {
        if (status != nsd.ServiceStatus.found) return;
        final host = service.host;
        final port = service.port;
        if (host == null || port == null || port == _lanServer?.port) return;
        await _pushAllGroupsOverLan(host, port);
      });
    } catch (_) {
      // LAN discovery is best-effort and may be unavailable in test environments.
    }
  }

  Future<void> _pushAllGroupsOverLan(String host, int port) async {
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 3),
      );
      final groups = await _db.getGroups();
      for (final group in groups) {
        final history = await _db.getSyncChangesForGroup(group.id);
        if (history.isEmpty) continue;
        final packet = await _encryptChanges(group, history);
        socket.writeln(jsonEncode(packet.toJson()));
      }
      await socket.flush();
      await socket.close();
    } catch (_) {
      // Ignore unreachable LAN peer.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _signalSub?.cancel();
    for (final timer in _reconnectTimers.values) {
      timer.cancel();
    }
    _reconnectTimers.clear();
    for (final dc in _dataChannels.values) {
      await dc.close();
    }
    for (final pc in _peerConnections.values) {
      await pc.close();
    }
    _dataChannels.clear();
    _peerConnections.clear();
    _peerCreatedAt.clear();
    _pendingCandidates.clear();
    _hasRemoteDescription.clear();

    if (_lanDiscovery != null) {
      await nsd.stopDiscovery(_lanDiscovery!);
    }
    if (_lanRegistration != null) {
      await nsd.unregister(_lanRegistration!);
    }
    await _lanServer?.close();
    await _syncUpdatedController.close();
  }
}
