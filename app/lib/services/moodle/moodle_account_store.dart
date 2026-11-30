import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The connected Moodle account as shown in the app.
class MoodleAccount {
  const MoodleAccount({
    required this.userId,
    required this.fullName,
    required this.username,
    this.lastSyncAt,
  });

  final int userId;
  final String fullName;
  final String username;
  final DateTime? lastSyncAt;

  MoodleAccount copyWith({DateTime? lastSyncAt}) => MoodleAccount(
        userId: userId,
        fullName: fullName,
        username: username,
        lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      );

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'fullName': fullName,
        'username': username,
        'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(),
      };

  factory MoodleAccount.fromJson(Map<String, dynamic> json) => MoodleAccount(
        userId: (json['userId'] as num).toInt(),
        fullName: (json['fullName'] as String?) ?? '',
        username: (json['username'] as String?) ?? '',
        lastSyncAt: json['lastSyncAt'] != null
            ? DateTime.parse(json['lastSyncAt'] as String).toLocal()
            : null,
      );
}

/// Keeps the Moodle token and profile in Android Keystore-backed secure
/// storage. The password itself is never stored.
class MoodleAccountStore {
  MoodleAccountStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _tokenKey = 'moodle_token';
  static const _accountKey = 'moodle_account';
  static const _privateTokenKey = 'moodle_private_token';

  Future<String?> readToken() => _storage.read(key: _tokenKey);

  /// Only used to request one-time web auto-login keys from Moodle.
  Future<String?> readPrivateToken() => _storage.read(key: _privateTokenKey);

  Future<MoodleAccount?> readAccount() async {
    final raw = await _storage.read(key: _accountKey);
    if (raw == null) return null;
    try {
      return MoodleAccount.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String token, MoodleAccount account, {String? privateToken}) async {
    await _storage.write(key: _tokenKey, value: token);
    if (privateToken == null) {
      await _storage.delete(key: _privateTokenKey);
    } else {
      await _storage.write(key: _privateTokenKey, value: privateToken);
    }
    await saveAccount(account);
  }

  Future<void> saveAccount(MoodleAccount account) =>
      _storage.write(key: _accountKey, value: jsonEncode(account.toJson()));

  Future<void> clear() async {
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _accountKey);
    await _storage.delete(key: _privateTokenKey);
  }
}
