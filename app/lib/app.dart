import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'core/widgets/common.dart';
import 'features/courses/courses_screen.dart';
import 'features/dashboard/priority_dashboard_screen.dart';
import 'features/groups/group_board_screen.dart';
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
    return MaterialApp(
      title: 'Acikiwir Tasks',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootMessengerKey,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      locale: const Locale('id', 'ID'),
      supportedLocales: const [Locale('id', 'ID'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _buildHome(),
      ),
    );
  }

  Widget _buildHome() {
    if (_checkingLock || !_unlocked) {
      return _LockScreen(
        key: const ValueKey('lock'),
        checking: _checkingLock,
        onUnlock: _checkDeviceLock,
      );
    }

    final screens = [
      const PriorityDashboardScreen(),
      const CoursesScreen(),
      GroupBoardScreen(
        onRequestActivateLicense: () => setState(() => _tabIndex = 3),
      ),
      const SettingsScreen(),
    ];

    return Scaffold(
      key: const ValueKey('home'),
      body: IndexedStack(index: _tabIndex, children: screens),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.checklist_rounded),
              selectedIcon: Icon(Icons.checklist_rounded),
              label: 'Tugas',
            ),
            NavigationDestination(
              icon: Icon(Icons.school_outlined),
              selectedIcon: Icon(Icons.school_rounded),
              label: 'Matkul',
            ),
            NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups_rounded),
              label: 'Kelompok',
            ),
            NavigationDestination(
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
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [
              const Spacer(flex: 3),
              const BrandMark(size: 80),
              const SizedBox(height: 20),
              Text('Acikiwir Tasks', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                checking ? 'Membuka catatanmu…' : 'Catatanmu terkunci',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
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
              const SizedBox(height: 8),
              Text(
                'Data tersimpan terenkripsi di HP ini',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
