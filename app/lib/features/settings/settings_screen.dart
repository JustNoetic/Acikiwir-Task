import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/due_format.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/license_state.dart';
import '../../providers.dart';
import '../account/account_paywall_sheet.dart';
import '../courses/courses_screen.dart';
import '../courses/moodle_login_sheet.dart';

/// Moodle account, app lock, and DPS v1.1 "Hapus Semua Data".
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _lockEnabled = false;
  bool _togglingLock = false;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final themeMode = ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 760,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Moodle, tampilan, keamanan, dan data',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text('Pengaturan', style: theme.textTheme.headlineMedium),
                  ],
                ),
              ),
              const SectionLabel('Ringkasan lokal'),
              const _LocalOverviewCard(),
              const SectionLabel('Akun & akses'),
              const _SettingsSectionCard(children: [_AccountAccessTile()]),
              const SectionLabel('Moodle'),
              const _SettingsSectionCard(children: [_MoodleAccountTile()]),
              const SectionLabel('Tampilan'),
              _SettingsSectionCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.palette_outlined, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text('Tema aplikasi', style: theme.textTheme.titleSmall),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<ThemeMode>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: ThemeMode.system,
                                icon: Icon(Icons.brightness_auto_outlined, size: 17),
                                label: Text('Sistem'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.light,
                                icon: Icon(Icons.light_mode_outlined, size: 17),
                                label: Text('Terang'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                icon: Icon(Icons.dark_mode_outlined, size: 17),
                                label: Text('Gelap'),
                              ),
                            ],
                            selected: {themeMode},
                            onSelectionChanged: (s) =>
                                ref.read(themeModeProvider.notifier).setMode(s.first),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SectionLabel('Pengingat & keamanan'),
              _SettingsSectionCard(
                children: [
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: const Text('Pengingat tenggat otomatis'),
                    subtitle: const Text('Notifikasi lokal dipasang otomatis pada H-3 dan H-1.'),
                    trailing: TextButton(
                      onPressed: () async {
                        final ok = await ref.read(reminderServiceProvider).initialize();
                        if (!context.mounted) return;
                        showAppSnack(
                          context,
                          ok
                              ? 'Notifikasi lokal aktif untuk pengingat H-3 dan H-1.'
                              : 'Notifikasi tidak tersedia di perangkat ini.',
                        );
                      },
                      child: const Text('Periksa'),
                    ),
                  ),
                  const Divider(indent: 16, endIndent: 16),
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
              _SettingsSectionCard(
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
                    subtitle: const Text('Tugas, pengingat, dan akun Moodle di HP ini.'),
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
          'Semua tugas pribadi, pengingat, dan akun Moodle di HP ini akan dihapus permanen.',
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
    ref.invalidate(activeDaysProvider);
    ref.invalidate(themeModeProvider);
    ref.invalidate(licenseStateProvider);

    if (mounted) {
      setState(() => _lockEnabled = false);
      showAppSnack(this.context, 'Seluruh data di HP ini sudah dihapus.');
    }
  }
}

class _AccountAccessTile extends ConsumerWidget {
  const _AccountAccessTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final license =
        ref.watch(licenseStateProvider).valueOrNull ?? const LicenseState.unverified();
    final days = license.daysRemainingAt(DateTime.now());

    final (IconData icon, String title, String subtitle, Color badgeBg, Color badgeFg, String badgeText) =
        switch (license.status) {
      LicenseStatus.active || LicenseStatus.gracePeriod => (
          Icons.verified_outlined,
          license.userEmail ?? 'Akun aktif',
          license.expiresAt != null
              ? 'Aktif hingga ${DueFormat.longDate(license.expiresAt!)}'
              : 'Seluruh fitur terbuka.',
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
          'Aktif',
        ),
      LicenseStatus.trial => (
          Icons.timelapse_rounded,
          license.userEmail ?? 'Belum masuk akun',
          days != null
              ? 'Uji coba perangkat tersisa $days hari.'
              : 'Uji coba 7 hari sedang berjalan.',
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
          'Uji coba',
        ),
      LicenseStatus.trialExpired => (
          Icons.lock_outline_rounded,
          'Masa uji coba berakhir',
          'Mode baca saja. Masuk dan aktifkan akun untuk mengubah data.',
          scheme.errorContainer,
          scheme.onErrorContainer,
          'Baca saja',
        ),
      LicenseStatus.unpaid => (
          Icons.lock_outline_rounded,
          license.userEmail ?? 'Akun belum aktif',
          'Mode baca saja. Tebus serial key untuk membuka akses penuh.',
          scheme.errorContainer,
          scheme.onErrorContainer,
          'Baca saja',
        ),
      LicenseStatus.expired || LicenseStatus.revoked => (
          Icons.lock_outline_rounded,
          license.userEmail ?? 'Akses berakhir',
          license.errorMessage ?? 'Mode baca saja.',
          scheme.errorContainer,
          scheme.onErrorContainer,
          'Baca saja',
        ),
      LicenseStatus.unverified => (
          Icons.account_circle_outlined,
          'Belum terverifikasi',
          'Masuk akun atau sambungkan internet untuk verifikasi.',
          scheme.surfaceContainerHigh,
          scheme.onSurfaceVariant,
          'Offline',
        ),
    };

    return ListTile(
      leading: Icon(icon, color: badgeFg),
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              badgeText,
              style: theme.textTheme.labelSmall?.copyWith(
                color: badgeFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => AccountPaywallSheet.show(context),
    );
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
        onTap: () {
          if (!requireWriteAccess(
            context,
            ref,
            reason: 'Aktifkan akun untuk menghubungkan Moodle.',
          )) {
            return;
          }
          showMoodleLoginSheet(context);
        },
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
                  onPressed: syncing
                      ? null
                      : () {
                          if (!requireWriteAccess(
                            context,
                            ref,
                            reason: 'Aktifkan akun untuk menyinkronkan Moodle.',
                          )) {
                            return;
                          }
                          syncMoodleWithFeedback(context, ref);
                        },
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
class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({required this.children});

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

class _LocalOverviewCard extends ConsumerWidget {
  const _LocalOverviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(personalTasksProvider).valueOrNull ?? const [];
    final courses = ref.watch(coursesProvider).valueOrNull ?? const [];
    final activeDays = ref.watch(activeDaysProvider).valueOrNull ?? 0;

    final openTasks = tasks.where((t) => !t.isCompleted).length;

    Widget stat(IconData icon, String value, String label) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Icon(icon, size: 18, color: scheme.primary),
              const SizedBox(height: 6),
              Text(value, style: theme.textTheme.titleMedium),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              stat(Icons.checklist_rounded, '$openTasks', 'Tugas aktif'),
              const SizedBox(width: 8),
              stat(Icons.school_outlined, '${courses.length}', 'Matkul'),
              const SizedBox(width: 8),
              stat(Icons.local_fire_department_outlined, '$activeDays', 'Hari aktif'),
            ],
          ),
        ),
      ),
    );
  }
}
