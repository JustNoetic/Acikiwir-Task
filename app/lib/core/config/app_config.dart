/// Application-wide configuration injected via `--dart-define`.
class AppConfig {
  AppConfig._();

  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  /// Base64-encoded Ed25519 SPKI (44 bytes) or raw (32 bytes) public key
  /// used for offline verification of server-signed license tokens.
  static const String licensePublicKeyB64 = String.fromEnvironment(
    'LICENSE_PUBLIC_KEY_B64',
    defaultValue: '',
  );

  /// Campus Moodle (UNAI). Override with --dart-define=MOODLE_URL=...
  static const String moodleBaseUrl = String.fromEnvironment(
    'MOODLE_URL',
    defaultValue: 'https://moodle.unai.edu',
  );

  /// How old the last Moodle sync may be before opening the app re-syncs.
  static const Duration moodleAutoSyncAfter = Duration(minutes: 30);

  /// Periodic online revalidation cadence for active Premium licenses.
  static const Duration revalidateInterval = Duration(days: 7);

  /// Maximum offline grace window from token issuance before Premium pauses.
  static const Duration offlineGracePeriod = Duration(days: 14);

  /// DPS v1.1 retention window: personal/completed tasks older than 1 academic year.
  static const Duration taskRetentionPeriod = Duration(days: 365);

  static bool get isSupabaseConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
