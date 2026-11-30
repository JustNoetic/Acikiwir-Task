import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/format/due_format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/license_state.dart';
import '../../providers.dart';
import '../courses/courses_screen.dart';
import '../courses/moodle_login_sheet.dart';

/// N3: Serial Key Activation, Device Lock, & DPS v1.1 "Hapus Semua Data".
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _keyController = TextEditingController();
  bool _lockEnabled = false;
  bool _togglingLock = false;
  bool _activating = false;
  bool _showKeyField = false;

  @override
  void initState() {
    super.initState();
    _loadLockPreference();
  }

  Future<void> _loadLockPreference() async {
    bool enabled;
    try {
      enabled = await ref.read(appLockServiceProvider).isAppLockEnabled();
    } catch (_) {
      enabled = false;
    }
    if (mounted) {
      setState(() => _lockEnabled = enabled);
    }
  }

  Future<void> _toggleAppLock(bool nextValue) async {
    if (_togglingLock) return;
    setState(() => _togglingLock = true);

    try {
      final lockService = ref.read(appLockServiceProvider);
      final supported = await lockService.canCheckBiometricsOrDeviceCredential();

      if (nextValue) {
        if (!supported) {
          if (mounted) {
            showAppSnack(
              context,
              'HP ini belum punya PIN, pola, atau sidik jari. Atur kunci layar '
              'di pengaturan Android dulu.',
            );
          }
          return;
        }

        final verified = await lockService.authenticateNow(
          reason: 'Verifikasi untuk mengaktifkan kunci aplikasi',
        );
        if (!verified) {
          if (mounted) {
            showAppSnack(context, 'Verifikasi dibatalkan. Kunci aplikasi belum aktif.');
          }
          return;
        }
      } else if (supported) {
        final verified = await lockService.authenticateNow(
          reason: 'Verifikasi untuk menonaktifkan kunci aplikasi',
        );
        if (!verified) return;
      }

      await lockService.setAppLockEnabled(nextValue);
      if (mounted) {
        setState(() => _lockEnabled = nextValue);
      }
    } catch (err) {
      if (mounted) {
        showAppSnack(context, 'Gagal mengubah kunci aplikasi. ${friendlyError(err)}');
      }
    } finally {
      if (mounted) {
        setState(() => _togglingLock = false);
      }
    }
  }

  Future<void> _activate() async {
    final key = _keyController.text.trim();
    if (key.isEmpty || _activating) return;
    FocusScope.of(context).unfocus();
    setState(() => _activating = true);
    final result = await ref.read(licenseStateProvider.notifier).activate(key);
    if (!mounted) return;
    setState(() {
      _activating = false;
      if (result.canCreateGroup) {
        _showKeyField = false;
        _keyController.clear();
      }
    });
    showAppSnack(
      context,
      result.canCreateGroup
          ? 'Premium aktif. Kamu sekarang bisa membuat kelompok.'
          : (result.errorMessage ?? 'Aktivasi gagal. Periksa lagi serial key-nya.'),
    );
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final licenseAsync = ref.watch(licenseStateProvider);
    final license = licenseAsync.valueOrNull;
    final showKeyField = license != null && (!license.canCreateGroup || _showKeyField);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lisensi, keamanan, dan data',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text('Pengaturan', style: theme.textTheme.headlineMedium),
                ],
              ),
            ),
            const SectionLabel('Lisensi'),
            _Group(
              children: [
                if (licenseAsync.isLoading)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: LinearProgressIndicator(),
                  )
                else if (license == null)
                  _LicenseError(
                    error: licenseAsync.error ?? 'unknown',
                    onRetry: () => ref.invalidate(licenseStateProvider),
                    onReset: () => _confirmWipeAllData(context),
                  )
                else
                  _LicenseStatusTile(license: license),
                if (showKeyField)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _keyController,
                          textCapitalization: TextCapitalization.characters,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _activate(),
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontFamily: 'monospace',
                            letterSpacing: 1,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'ACIK-XXXX-XXXX-XXXX',
                            prefixIcon: Icon(Icons.key_rounded),
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: _activating ? null : _activate,
                          child: Text(_activating ? 'Memverifikasi…' : 'Aktifkan Premium'),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Premium dibutuhkan untuk membuat kelompok. '
                          'Satu serial key berlaku untuk 2 perangkat.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (license != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      child: TextButton(
                        onPressed: () => setState(() => _showKeyField = true),
                        child: const Text('Ganti serial key'),
                      ),
                    ),
                  ),
              ],
            ),
            const SectionLabel('Moodle'),
            const _Group(children: [_MoodleAccountTile()]),
            const SectionLabel('Keamanan'),
            _Group(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded),
                  title: const Text('Kunci aplikasi'),
                  subtitle: const Text('Minta PIN, pola, atau sidik jari saat membuka.'),
                  value: _lockEnabled,
                  onChanged: _togglingLock ? null : _toggleAppLock,
                ),
              ],
            ),
            const SectionLabel('Data & privasi'),
            _Group(
              children: [
                const ListTile(
                  leading: Icon(Icons.phone_android_rounded),
                  title: Text('Tugas pribadi hanya di HP ini'),
                  subtitle: Text(
                    'Disimpan terenkripsi dan tidak pernah dikirim ke server.',
                  ),
                ),
                const Divider(indent: 16, endIndent: 16),
                ListTile(
                  leading: Icon(Icons.delete_forever_outlined, color: scheme.error),
                  title: Text('Hapus semua data', style: TextStyle(color: scheme.error)),
                  subtitle: const Text('Tugas, kelompok, pengingat, dan lisensi di HP ini.'),
                  onTap: () => _confirmWipeAllData(context),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Center(
              child: Text(
                'Acikiwir Tasks · versi 0.1.0',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmWipeAllData(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.delete_forever_outlined, color: Theme.of(ctx).colorScheme.error),
        title: const Text('Hapus semua data?'),
        content: const Text(
          'Semua tugas pribadi, kelompok, pengingat, dan lisensi di HP ini akan dihapus '
          'permanen. Anggota kelompok akan diberi tahu saat sinkron berikutnya.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus permanen'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await ref.read(groupsProvider.notifier).sendWipeTombstonesBestEffort();
    await ref.read(licenseClientProvider).revokeCurrentDeviceBestEffort();
    try {
      await ref.read(reminderServiceProvider).cancelAll();
    } catch (_) {
      // Best-effort notification cancellation.
    }
    try {
      await ref.read(moodleAccountStoreProvider).clear();
    } catch (_) {
      // Best-effort token removal.
    }
    await clearMoodleWebSession();
    await ref.read(databaseHelperProvider).wipeAllData();

    ref.invalidate(personalTasksProvider);
    ref.invalidate(coursesProvider);
    ref.invalidate(moodleAccountProvider);
    ref.invalidate(groupsProvider);
    ref.invalidate(licenseStateProvider);

    if (mounted) {
      setState(() => _lockEnabled = false);
      showAppSnack(this.context, 'Seluruh data di HP ini sudah dihapus.');
    }
  }
}

class _MoodleAccountTile extends ConsumerWidget {
  const _MoodleAccountTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final account = ref.watch(moodleAccountProvider).valueOrNull;
    final syncing = ref.watch(moodleSyncingProvider);

    if (account == null) {
      return ListTile(
        leading: const Icon(Icons.cloud_download_outlined),
        title: const Text('Hubungkan Moodle UNAI'),
        subtitle: const Text('Ambil matkul dan tugas otomatis.'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => showMoodleLoginSheet(context),
      );
    }

    final last = account.lastSyncAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: Avatar(account.fullName, size: 36),
          title: Text(account.fullName.isEmpty ? account.username : account.fullName),
          subtitle: Text(
            '${account.username} · '
            '${syncing ? 'menyinkronkan…' : last == null ? 'belum sinkron' : 'sinkron ${DueFormat.ago(last)}'}',
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: syncing ? null : () => syncMoodleWithFeedback(context, ref),
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Sinkronkan'),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => _confirmDisconnect(context, ref),
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                child: const Text('Putuskan'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDisconnect(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Putuskan Moodle?'),
        content: const Text(
          'Token akses dihapus dari HP ini. Matkul dan tugas yang sudah diambil '
          'tetap tersimpan, tapi tidak diperbarui lagi.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Putuskan')),
        ],
      ),
    );
    if (ok == true) await ref.read(moodleAccountProvider.notifier).disconnect();
  }
}

/// Card wrapper used for each settings section.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _LicenseError extends StatelessWidget {
  const _LicenseError({
    required this.error,
    required this.onRetry,
    required this.onReset,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Status lisensi tidak bisa dibaca', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            friendlyError(error),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonal(onPressed: onRetry, child: const Text('Coba lagi')),
              TextButton(onPressed: onReset, child: const Text('Reset data lokal')),
            ],
          ),
        ],
      ),
    );
  }
}

class _LicenseStatusTile extends StatelessWidget {
  const _LicenseStatusTile({required this.license});

  final LicenseState license;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgency = UrgencyColors.on(context);
    final fmt = DateFormat('d MMM yyyy', 'id_ID');

    final (icon, tone, title, subtitle) = switch (license.status) {
      LicenseStatus.free => (
          Icons.person_outline_rounded,
          urgency.of(Urgency.none),
          'Paket Gratis',
          'Tugas pribadi dan pengingat tanpa batas. Bisa gabung ke kelompok teman.',
        ),
      LicenseStatus.active => (
          Icons.workspace_premium_rounded,
          urgency.of(Urgency.later),
          'Premium aktif',
          'Berlaku hingga ${fmt.format(license.payload!.expiresAt)}. '
              'Dicek ulang otomatis tiap 7 hari.',
        ),
      LicenseStatus.gracePeriod => (
          Icons.wifi_off_rounded,
          urgency.of(Urgency.soon),
          'Premium · masa tenggang',
          'Belum tervalidasi online. Sambungkan internet sebelum '
              '${fmt.format(license.payload!.graceUntil)}.',
        ),
      LicenseStatus.expired => (
          Icons.history_rounded,
          urgency.of(Urgency.overdue),
          'Lisensi kedaluwarsa',
          license.errorMessage ?? 'Masa tenggang 14 hari atau langganan sudah habis.',
        ),
      LicenseStatus.revoked => (
          Icons.block_rounded,
          urgency.of(Urgency.overdue),
          'Lisensi dicabut',
          license.errorMessage ?? 'Perangkat ini sudah dilepas dari serial key.',
        ),
    };

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: tone.background,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: tone.foreground),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
