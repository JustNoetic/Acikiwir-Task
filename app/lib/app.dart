import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/format/due_format.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/common.dart';
import 'domain/models/personal_task.dart';
import 'features/account/account_paywall_sheet.dart';
import 'features/courses/courses_screen.dart';
import 'features/dashboard/priority_dashboard_screen.dart';
import 'features/settings/settings_screen.dart';
import 'providers.dart';

class AcikiwirApp extends ConsumerStatefulWidget {
  const AcikiwirApp({super.key});

  @override
  ConsumerState<AcikiwirApp> createState() => _AcikiwirAppState();
}

class _AcikiwirAppState extends ConsumerState<AcikiwirApp> {
  int _tabIndex = 0;
  bool _unlocked = false;
  bool _checkingLock = true;

  @override
  void initState() {
    super.initState();
    _checkDeviceLock();
  }

  Future<void> _checkDeviceLock() async {
    setState(() => _checkingLock = true);
    bool ok = false;
    try {
      final lock = ref.read(appLockServiceProvider);
      ok = await lock.authenticateIfEnabled();
    } catch (_) {
      ok = false;
    }
    if (mounted) {
      setState(() {
        _unlocked = ok;
        _checkingLock = false;
      });
    }
    // Refresh Moodle data quietly once the app is open.
    if (ok) ref.read(moodleAccountProvider.notifier).syncIfStale();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;

    return MaterialApp(
      title: 'Acikiwir Tasks',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootMessengerKey,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: const Locale('id', 'ID'),
      supportedLocales: const [Locale('id', 'ID'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        child: _buildHome(),
      ),
    );
  }

  int _urgentTaskCount() {
    final tasks = ref.watch(personalTasksProvider).valueOrNull;
    if (tasks == null) return 0;
    final now = DateTime.now();
    var count = 0;
    for (final t in tasks) {
      if (t.statusAt(now) != TaskStatus.open) continue;
      final u = DueFormat.urgencyOf(t.dueAt, now: now);
      if (u == Urgency.overdue || u == Urgency.today) count++;
    }
    return count;
  }

  Widget _buildHome() {
    if (_checkingLock || !_unlocked) {
      return _LockScreen(
        key: const ValueKey('lock'),
        checking: _checkingLock,
        onUnlock: _checkDeviceLock,
      );
    }

    final licenseAsync = ref.watch(licenseStateProvider);
    final license = licenseAsync.valueOrNull;

    if (license == null) {
      if (licenseAsync.hasError) {
        return _ActivationGateScreen(
          key: const ValueKey('activation-error'),
          checking: false,
          errorMessage: friendlyError(licenseAsync.error!),
          onRetry: () => ref.read(licenseStateProvider.notifier).refreshLicense(),
        );
      }
      return _ActivationGateScreen(
        key: const ValueKey('activation-loading'),
        checking: true,
        onRetry: () => ref.read(licenseStateProvider.notifier).refreshLicense(),
      );
    }

    if (license.requiresInitialActivation) {
      return _ActivationGateScreen(
        key: const ValueKey('activation-gate'),
        checking: licenseAsync.isLoading,
        errorMessage: license.errorMessage,
        onRetry: () => ref.read(licenseStateProvider.notifier).refreshLicense(),
      );
    }

    const screens = [
      PriorityDashboardScreen(),
      CoursesScreen(),
      SettingsScreen(),
    ];

    final showAccessBanner = !license.isPaid && !license.requiresInitialActivation;

    Widget tabbedBody = IndexedStack(index: _tabIndex, children: screens);
    if (showAccessBanner) {
      tabbedBody = Column(
        children: [
          const AccessStatusBanner(),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: tabbedBody,
            ),
          ),
        ],
      );
    }

    final urgentCount = _urgentTaskCount();
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= 640;
    final extendedRail = width >= 1040;
    final scheme = Theme.of(context).colorScheme;

    Widget badgedChecklistIcon({required bool selected}) {
      final icon = Icon(selected ? Icons.checklist_rounded : Icons.checklist_rounded);
      if (urgentCount <= 0) return icon;
      return Badge.count(
        count: urgentCount,
        backgroundColor: scheme.error,
        textColor: scheme.onError,
        child: icon,
      );
    }

    if (useRail) {
      return Scaffold(
        key: const ValueKey('home'),
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _tabIndex,
              extended: extendedRail,
              minWidth: 80,
              minExtendedWidth: 220,
              labelType: extendedRail ? NavigationRailLabelType.none : NavigationRailLabelType.all,
              leading: Padding(
                padding: EdgeInsets.fromLTRB(extendedRail ? 16 : 0, 18, extendedRail ? 16 : 0, 20),
                child: extendedRail
                    ? Row(
                        children: [
                          const BrandMark(size: 38),
                          const SizedBox(width: 12),
                          Text(
                            'Acikiwir',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      )
                    : const BrandMark(size: 40),
              ),
              onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
              destinations: [
                NavigationRailDestination(
                  icon: badgedChecklistIcon(selected: false),
                  selectedIcon: badgedChecklistIcon(selected: true),
                  label: const Text('Tugas'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.school_outlined),
                  selectedIcon: Icon(Icons.school_rounded),
                  label: Text('Matkul'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: Text('Pengaturan'),
                ),
              ],
            ),
            VerticalDivider(width: 1, thickness: 1, color: scheme.outlineVariant),
            Expanded(child: tabbedBody),
          ],
        ),
      );
    }

    return Scaffold(
      key: const ValueKey('home'),
      body: tabbedBody,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
          destinations: [
            NavigationDestination(
              icon: badgedChecklistIcon(selected: false),
              selectedIcon: badgedChecklistIcon(selected: true),
              label: 'Tugas',
            ),
            const NavigationDestination(
              icon: Icon(Icons.school_outlined),
              selectedIcon: Icon(Icons.school_rounded),
              label: 'Matkul',
            ),
            const NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Pengaturan',
            ),
          ],
        ),
      ),
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({super.key, required this.checking, required this.onUnlock});

  final bool checking;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(flex: 3),
                  const BrandMark(size: 84),
                  const SizedBox(height: 22),
                  Text('Acikiwir Tasks', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Pill(
                    icon: checking ? Icons.hourglass_top_rounded : Icons.lock_outline_rounded,
                    label: checking ? 'Membuka catatanmu…' : 'Catatanmu terkunci',
                    background: scheme.secondaryContainer,
                    foreground: scheme.onSecondaryContainer,
                  ),
                  const Spacer(flex: 2),
                  SizedBox(
                    height: 56,
                    child: checking
                        ? const Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2.5),
                            ),
                          )
                        : SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: onUnlock,
                              icon: const Icon(Icons.fingerprint_rounded),
                              label: const Text('Buka kunci'),
                            ),
                          ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.verified_user_outlined, size: 15, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Data tersimpan terenkripsi di HP ini',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// First-launch online gate: requires internet once to bind the 7-day device
/// trial on Supabase (or lets returning users sign in immediately).
class _ActivationGateScreen extends StatelessWidget {
  const _ActivationGateScreen({
    super.key,
    required this.checking,
    required this.onRetry,
    this.errorMessage,
  });

  final bool checking;
  final VoidCallback onRetry;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(flex: 2),
                  const BrandMark(size: 84),
                  const SizedBox(height: 22),
                  Text('Acikiwir Tasks', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 10),
                  Text(
                    checking
                        ? 'Memeriksa akses perangkat…'
                        : 'Sambungkan ke internet satu kali untuk mengaktifkan '
                            'uji coba gratis 7 hari di perangkat ini, atau masuk ke akunmu.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (!checking && errorMessage != null && errorMessage!.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        errorMessage!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(flex: 2),
                  if (checking)
                    const SizedBox(
                      height: 56,
                      child: Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      ),
                    )
                  else ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.wifi_rounded),
                        label: const Text('Aktifkan uji coba 7 hari'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => AccountPaywallSheet.show(context),
                        icon: const Icon(Icons.login_rounded),
                        label: const Text('Masuk / Daftar akun'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
