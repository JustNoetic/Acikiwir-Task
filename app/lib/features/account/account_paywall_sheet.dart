import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format/due_format.dart';
import '../../core/widgets/common.dart';
import '../../domain/models/license_state.dart';
import '../../providers.dart';
import '../../services/license/license_client.dart';

/// Checks whether the user currently has write access. If in read-only mode,
/// opens [AccountPaywallSheet] and returns `false`.
bool requireWriteAccess(
  BuildContext context,
  WidgetRef ref, {
  String? reason,
}) {
  if (ref.read(canEditProvider)) return true;
  AccountPaywallSheet.show(context, reason: reason);
  return false;
}

enum _AuthTab { signIn, signUp }

/// Unified bottom sheet for email/password login, sign-up, trial/subscription
/// status, QRIS checkout (1 Bulan / 1 Semester), and serial key redemption.
class AccountPaywallSheet extends ConsumerStatefulWidget {
  const AccountPaywallSheet({super.key, this.reason});

  final String? reason;

  static Future<void> show(BuildContext context, {String? reason}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AccountPaywallSheet(reason: reason),
    );
  }

  @override
  ConsumerState<AccountPaywallSheet> createState() =>
      _AccountPaywallSheetState();
}

class _AccountPaywallSheetState extends ConsumerState<AccountPaywallSheet>
    with WidgetsBindingObserver {
  _AuthTab _tab = _AuthTab.signIn;
  SubscriptionPlan _selectedPlan = SubscriptionPlan.monthly;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _serialKey = TextEditingController();
  bool _obscurePassword = true;
  bool _showSerialKeyForm = false;
  bool _busy = false;
  bool _checkingPayment = false;
  bool _awaitingPaymentReturn = false;
  String? _pendingOrderId;
  String? _pendingCheckoutUrl;
  DateTime? _paidUntilBeforeCheckout;
  String? _feedback;
  bool _feedbackIsError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _email.dispose();
    _password.dispose();
    _serialKey.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingPaymentReturn &&
        !_busy &&
        !_checkingPayment) {
      _checkPaymentStatus(automatic: true);
    }
  }

  Future<void> _submitAuth() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _feedback = 'Masukkan alamat email yang valid.';
        _feedbackIsError = true;
      });
      return;
    }
    if (password.length < 6) {
      setState(() {
        _feedback = 'Kata sandi minimal 6 karakter.';
        _feedbackIsError = true;
      });
      return;
    }

    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackIsError = false;
    });

    final notifier = ref.read(licenseStateProvider.notifier);
    final result = _tab == _AuthTab.signIn
        ? await notifier.signIn(email: email, password: password)
        : await notifier.signUp(email: email, password: password);

    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedback = result.message;
      _feedbackIsError = !result.ok;
      if (result.needsEmailConfirmation) {
        _tab = _AuthTab.signIn;
      }
    });

    if (result.ok &&
        result.licenseState.isPaid &&
        !result.needsEmailConfirmation) {
      showAppSnack(context, result.message ?? 'Berhasil masuk.');
      Navigator.of(context).pop();
    }
  }

  Future<void> _startQrisCheckout() async {
    final currentLicense = ref.read(licenseStateProvider).valueOrNull;
    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackIsError = false;
    });

    final result = await ref
        .read(licenseStateProvider.notifier)
        .createCheckout(_selectedPlan);
    if (!mounted) return;

    if (!result.ok || result.checkoutUrl == null) {
      setState(() {
        _busy = false;
        _feedback = result.message ?? 'Gagal membuka halaman pembayaran QRIS.';
        _feedbackIsError = true;
      });
      return;
    }

    final uri = Uri.tryParse(result.checkoutUrl!);
    if (uri == null) {
      setState(() {
        _busy = false;
        _feedback = 'URL pembayaran tidak valid.';
        _feedbackIsError = true;
      });
      return;
    }

    setState(() {
      _busy = false;
      _pendingOrderId = result.orderId;
      _pendingCheckoutUrl = result.checkoutUrl;
      _paidUntilBeforeCheckout =
          currentLicense?.isPaid == true ? currentLicense?.expiresAt : null;
      _awaitingPaymentReturn = true;
      _feedback = result.environment == 'sandbox'
          ? 'Mode Sandbox: selesaikan simulasi QRIS lalu kembali ke aplikasi.'
          : 'Selesaikan pembayaran QRIS, lalu kembali ke aplikasi untuk mengaktifkan paket.';
      _feedbackIsError = false;
    });

    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      setState(() {
        _feedback =
            'Tidak bisa membuka browser otomatis. Tekan "Buka ulang halaman bayar" untuk mencoba lagi.';
        _feedbackIsError = true;
      });
    }
  }

  Future<void> _reopenCheckoutUrl() async {
    final raw = _pendingCheckoutUrl;
    if (raw == null) return;
    final uri = Uri.tryParse(raw);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _checkPaymentStatus({bool automatic = false}) async {
    setState(() {
      _checkingPayment = true;
      if (!automatic) {
        _feedback = null;
        _feedbackIsError = false;
      }
    });

    final latest = await ref
        .read(licenseStateProvider.notifier)
        .refreshLicense(pendingOrderId: _pendingOrderId);
    if (!mounted) return;

    final prevExpiry = _paidUntilBeforeCheckout;
    final unlockedOrExtended = latest.isPaid &&
        (prevExpiry == null ||
            (latest.expiresAt != null && latest.expiresAt!.isAfter(prevExpiry)));

    if (unlockedOrExtended) {
      setState(() {
        _checkingPayment = false;
        _awaitingPaymentReturn = false;
        _pendingOrderId = null;
        _pendingCheckoutUrl = null;
      });
      showAppSnack(context, 'Pembayaran diterima! Paket aktif.');
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _checkingPayment = false;
      _feedback = automatic
          ? 'Pembayaran belum tercatat. Jika baru saja bayar, tunggu beberapa detik lalu tekan "Cek status bayar".'
          : 'Pembayaran belum diterima. Selesaikan QRIS lalu tekan cek status lagi.';
      _feedbackIsError = !automatic;
    });
  }

  Future<void> _redeemKey() async {
    final key = _serialKey.text.trim().toUpperCase();
    if (key.length < 8) {
      setState(() {
        _feedback = 'Masukkan serial key yang lengkap (minimal 8 karakter).';
        _feedbackIsError = true;
      });
      return;
    }

    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackIsError = false;
    });

    final result =
        await ref.read(licenseStateProvider.notifier).redeemKey(key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedback = result.message;
      _feedbackIsError = !result.ok;
    });

    if (result.ok) {
      _serialKey.clear();
      showAppSnack(context, result.message ?? 'Paket berhasil diaktifkan.');
      Navigator.of(context).pop();
    }
  }

  Future<void> _refreshStatus() async {
    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackIsError = false;
    });
    final latest = await ref
        .read(licenseStateProvider.notifier)
        .refreshLicense(pendingOrderId: _pendingOrderId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedback = latest.isPaid
          ? 'Status diperbarui: paket aktif.'
          : latest.errorMessage ?? 'Status diperbarui.';
      _feedbackIsError = latest.isReadOnly;
    });
  }

  Future<void> _signOut() async {
    setState(() {
      _busy = true;
      _feedback = null;
      _feedbackIsError = false;
      _awaitingPaymentReturn = false;
      _pendingOrderId = null;
      _pendingCheckoutUrl = null;
    });
    await ref.read(licenseStateProvider.notifier).signOut();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedback =
          'Kamu sudah keluar dari akun. Tugas di HP ini tetap tersimpan.';
      _feedbackIsError = false;
    });
  }

  String _formatPlanName(String plan) {
    return switch (plan.toLowerCase()) {
      'monthly' => '1 Bulan',
      'semester' => '1 Semester (4 Bulan)',
      _ => plan,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final license = ref.watch(licenseStateProvider).valueOrNull ??
        const LicenseState.unverified();
    final now = DateTime.now();
    final daysLeft = license.daysRemainingAt(now);
    final isLocked = _busy || _checkingPayment;

    final (IconData icon, String title, String subtitle, Color bg, Color fg) =
        switch (license.status) {
      LicenseStatus.active || LicenseStatus.gracePeriod => (
          Icons.verified_rounded,
          'Paket Aktif',
          license.expiresAt != null
              ? 'Aktif hingga ${DueFormat.longDate(license.expiresAt!)}'
              : 'Seluruh fitur Acikiwir terbuka.',
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
        ),
      LicenseStatus.trial => (
          Icons.timelapse_rounded,
          daysLeft != null
              ? 'Uji coba gratis · sisa $daysLeft hari'
              : 'Uji coba gratis aktif',
          'Masuk dan aktifkan paket sebelum uji coba berakhir agar tetap bisa mengubah data.',
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
        ),
      LicenseStatus.trialExpired => (
          Icons.lock_outline_rounded,
          'Uji coba 7 hari berakhir',
          'Aplikasi dalam mode baca saja. Masuk dan aktifkan paket untuk menambah atau menyinkronkan tugas.',
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      LicenseStatus.unpaid => (
          Icons.lock_outline_rounded,
          'Akun belum memiliki paket aktif',
          'Akunmu dalam mode baca saja. Pilih paket QRIS atau tebus serial key untuk membuka akses penuh.',
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      LicenseStatus.expired => (
          Icons.event_busy_rounded,
          license.clockTampered
              ? 'Verifikasi waktu diperlukan'
              : 'Masa aktif berakhir',
          license.errorMessage ??
              'Aplikasi dalam mode baca saja. Perpanjang paket atau periksa status akun.',
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      LicenseStatus.revoked => (
          Icons.block_rounded,
          'Akses dicabut',
          license.errorMessage ?? 'Akses akun atau perangkat ini telah dicabut.',
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      LicenseStatus.unverified => (
          Icons.wifi_tethering_rounded,
          'Masuk atau Aktifkan Akun',
          license.errorMessage ??
              'Sambungkan internet untuk memulai uji coba 7 hari atau masuk ke akunmu.',
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
        ),
    };

    return SheetBody(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              title: license.isSignedIn ? 'Akun & Lisensi' : 'Akun Acikiwir',
              subtitle: widget.reason,
            ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: fg, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleSmall?.copyWith(color: fg),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: fg.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_feedback != null) ...[
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _feedbackIsError
                      ? scheme.errorContainer
                      : scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _feedback!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _feedbackIsError
                        ? scheme.onErrorContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (!license.isSignedIn) ...[
              SegmentedButton<_AuthTab>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _AuthTab.signIn, label: Text('Masuk')),
                  ButtonSegment(value: _AuthTab.signUp, label: Text('Daftar')),
                ],
                selected: {_tab},
                onSelectionChanged: isLocked
                    ? null
                    : (s) => setState(() {
                          _tab = s.first;
                          _feedback = null;
                        }),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _email,
                enabled: !isLocked,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  hintText: 'nama@email.com',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !isLocked,
                obscureText: _obscurePassword,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => isLocked ? null : _submitAuth(),
                decoration: InputDecoration(
                  labelText: 'Kata sandi',
                  hintText: 'Minimal 6 karakter',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: _obscurePassword ? 'Tampilkan' : 'Sembunyikan',
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: isLocked ? null : _submitAuth,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_tab == _AuthTab.signIn ? 'Masuk' : 'Buat akun'),
              ),
              const SizedBox(height: 10),
              Text(
                'Tugas dan catatan lokal di HP ini tetap aman saat kamu masuk atau mendaftar.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ] else ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  children: [
                    Icon(Icons.account_circle_outlined,
                        color: scheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            license.userEmail ?? 'Akun terdaftar',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          if (license.plan != null &&
                              license.plan != 'none' &&
                              license.plan != 'trial')
                            Text(
                              'Paket: ${_formatPlanName(license.plan!)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Periksa status terbaru',
                      onPressed: isLocked ? null : _refreshStatus,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                license.isPaid
                    ? 'Perpanjang paket (QRIS)'
                    : 'Pilih paket (QRIS)',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                'Aktif otomatis beberapa detik setelah pembayaran QRIS berhasil.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _PlanCard(
                        plan: SubscriptionPlan.monthly,
                        selected: _selectedPlan == SubscriptionPlan.monthly,
                        enabled: !isLocked,
                        onTap: () => setState(
                            () => _selectedPlan = SubscriptionPlan.monthly),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _PlanCard(
                        plan: SubscriptionPlan.semester,
                        selected: _selectedPlan == SubscriptionPlan.semester,
                        enabled: !isLocked,
                        onTap: () => setState(
                            () => _selectedPlan = SubscriptionPlan.semester),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: isLocked ? null : _startQrisCheckout,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.qr_code_2_rounded),
                label: Text('Bayar ${_selectedPlan.priceLabel} (QRIS)'),
              ),
              if (_pendingOrderId != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Pesanan ${_pendingOrderId!} menunggu konfirmasi',
                        style: theme.textTheme.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: isLocked
                                  ? null
                                  : () => _checkPaymentStatus(),
                              icon: _checkingPayment
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.sync_rounded, size: 18),
                              label: const Text('Cek status bayar'),
                            ),
                          ),
                          if (_pendingCheckoutUrl != null) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: isLocked ? null : _reopenCheckoutUrl,
                              child: const Text('Buka ulang'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: isLocked
                    ? null
                    : () => setState(
                          () => _showSerialKeyForm = !_showSerialKeyForm,
                        ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.vpn_key_outlined,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Punya serial key?',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Icon(
                        _showSerialKeyForm
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showSerialKeyForm) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _serialKey,
                  enabled: !isLocked,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => isLocked ? null : _redeemKey(),
                  decoration: const InputDecoration(
                    hintText: 'Contoh: ACIK-2026-SEM1-7842',
                    prefixIcon: Icon(Icons.vpn_key_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: isLocked ? null : _redeemKey,
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: Text(
                    license.isPaid ? 'Perpanjang dengan key' : 'Tebus serial key',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: isLocked ? null : _signOut,
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Keluar dari akun'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final SubscriptionPlan plan;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primaryContainer.withValues(alpha: 0.65)
              : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    plan.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                    ),
                  ),
                ),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 18,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              plan.priceLabel,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: selected ? scheme.primary : scheme.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              plan.durationLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Persistent compact strip shown at the top of the app during trial or
/// read-only mode. Hidden when the user has an active paid subscription.
class AccessStatusBanner extends ConsumerWidget {
  const AccessStatusBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final license = ref.watch(licenseStateProvider).valueOrNull;
    if (license == null || license.isPaid || license.requiresInitialActivation) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();

    if (license.isTrial) {
      final days = license.daysRemainingAt(now) ?? 1;
      return Material(
        color: scheme.secondaryContainer,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(
                  Icons.timelapse_rounded,
                  size: 16,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Uji coba gratis · sisa $days hari',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => AccountPaywallSheet.show(context),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: scheme.onSecondaryContainer,
                  ),
                  child: Text(license.isSignedIn ? 'Aktifkan' : 'Masuk'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Read-only mode banner (trialExpired, unpaid, expired, revoked).
    final label = switch (license.status) {
      LicenseStatus.trialExpired => 'Uji coba berakhir · Mode baca saja',
      LicenseStatus.unpaid => 'Akun belum aktif · Mode baca saja',
      LicenseStatus.revoked => 'Akses dicabut · Mode baca saja',
      _ => license.clockTampered
          ? 'Waktu perangkat mundur · Mode baca saja'
          : 'Paket berakhir · Mode baca saja',
    };

    return Material(
      color: scheme.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 16,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              FilledButton(
                onPressed: () => AccountPaywallSheet.show(context),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
                child: Text(license.isSignedIn ? 'Aktifkan' : 'Masuk'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
