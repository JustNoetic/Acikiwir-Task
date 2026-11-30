import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/widgets/common.dart';
import '../../providers.dart';
import '../../services/moodle/moodle_session.dart';
import '../courses/moodle_login_sheet.dart';
import 'moodle_files.dart';

/// Moodle pages inside the app. Signs itself in with a one-time key from
/// the app's Moodle login *before* the page loads, so the first thing shown
/// is the page itself, already signed in. The session cookie then stays in
/// the app's own WebView (not the phone's browser) until Moodle ends it or
/// the account is disconnected.
class MoodleWebScreen extends ConsumerStatefulWidget {
  const MoodleWebScreen({super.key, required this.url, this.title});

  final String url;
  final String? title;

  static Future<void> open(BuildContext context, String? url, {String? title}) async {
    if (url == null || url.isEmpty) return;
    if (!Platform.isAndroid && !Platform.isIOS) return openInBrowser(context, url);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => MoodleWebScreen(url: url, title: title),
    ));
  }

  @override
  ConsumerState<MoodleWebScreen> createState() => _MoodleWebScreenState();
}

class _MoodleWebScreenState extends ConsumerState<MoodleWebScreen> {
  late final WebViewController _controller;
  late final String _host;
  late String _currentUrl;
  int _progress = 0;
  String? _pageTitle;
  String? _error;
  bool _triedAutologin = false;
  AutologinUnavailable? _manualLogin;

  /// True while the one-time sign-in key is being fetched.
  bool _signingIn = true;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _host = Uri.parse(ref.read(moodleClientProvider).baseUrl).host;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageStarted: _onPageStarted,
        // Redirects (e.g. Moodle bouncing to its login page) don't always
        // start a new page, but they do change the URL.
        onUrlChange: (change) {
          final url = change.url;
          if (url != null) _onPageStarted(url);
        },
        onPageFinished: (url) async {
          if (_isAutologinPage(url) && !_skippedContinue) {
            // Sites that print notices show Moodle's "Continue" page instead
            // of redirecting; the cookie is already set, so go on directly.
            _skippedContinue = true;
            await _controller.loadRequest(Uri.parse(widget.url));
            return;
          }
          final title = await _controller.getTitle();
          if (mounted) setState(() => _pageTitle = title);
        },
        onNavigationRequest: _onNavigationRequest,
        onWebResourceError: (e) {
          if ((e.isForMainFrame ?? false) && mounted) {
            setState(() => _error = e.description);
          }
        },
      ));
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      // <input type="file"> on Moodle pages (e.g. the web submission form).
      platform.setOnShowFileSelector(_pickFilesForPage);
    }
    _openSignedIn();
  }

  /// Goes through Moodle's auto-login page first, which sets the session
  /// cookie and then redirects to the page (or redirects straight away when
  /// the WebView is still signed in). When no key can be had right now
  /// (one per 6 minutes, and one was just used) the last sign-in is recent,
  /// so the stored cookie is used as is.
  Future<void> _openSignedIn() async {
    final session = ref.read(moodleSessionProvider);
    final login = await session.autologinUrl(widget.url);
    if (!mounted) return;
    setState(() => _signingIn = false);
    if (login != null) {
      _triedAutologin = true;
      await _controller.loadRequest(Uri.parse(login));
    } else {
      // Remember why, in case Moodle shows its login page anyway.
      _pendingReason = session.lastFailure;
      await _controller.loadRequest(Uri.parse(widget.url));
    }
  }

  AutologinUnavailable? _pendingReason;
  String? _handledLoginUrl;

  bool _skippedContinue = false;

  bool _isMoodle(Uri uri) => uri.host == _host;

  bool _isAutologinPage(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && _isMoodle(uri) && uri.path.endsWith('/admin/tool/mobile/autologin.php');
  }

  bool _isLoginPage(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && _isMoodle(uri) && uri.path.endsWith('/login/index.php');
  }

  Future<void> _onPageStarted(String url) async {
    if (!mounted) return;
    // Page start and URL change can both report the same login page.
    if (_isLoginPage(url)) {
      if (url == _handledLoginUrl) return;
      _handledLoginUrl = url;
    } else {
      _handledLoginUrl = null;
    }
    setState(() {
      _currentUrl = url;
      _error = null;
    });
    if (!_isLoginPage(url)) {
      if (_manualLogin != null && Uri.tryParse(url)?.host == _host) {
        setState(() => _manualLogin = null);
      }
      return;
    }
    if (_triedAutologin) {
      // The one-time key was refused (expired, or IP changed).
      if (_manualLogin == null) setState(() => _manualLogin = AutologinUnavailable.failed);
      return;
    }
    _triedAutologin = true;
    final reason = _pendingReason;
    if (reason == AutologinUnavailable.noPrivateToken || reason == AutologinUnavailable.rateLimited) {
      // Asking again can't help: the cookie expired early, or this account
      // has no auto-login yet.
      setState(() => _manualLogin = reason);
      return;
    }
    final session = ref.read(moodleSessionProvider);
    final login = await session.autologinUrl(widget.url);
    if (!mounted) return;
    if (login != null) {
      await _controller.loadRequest(Uri.parse(login));
    } else {
      setState(() => _manualLogin = session.lastFailure ?? AutologinUnavailable.failed);
    }
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.navigate;
    if (!uri.scheme.startsWith('http')) {
      launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
      return NavigationDecision.prevent;
    }
    if (_isMoodle(uri) && uri.path.contains('/pluginfile.php/')) {
      // WebView can't show PDFs or save downloads: fetch it with the token.
      final segments = uri.pathSegments;
      openMoodleFile(
        context,
        ref,
        url: request.url,
        name: segments.isEmpty ? 'file' : Uri.decodeComponent(segments.last),
      );
      return NavigationDecision.prevent;
    }
    if (!_isMoodle(uri) && request.isMainFrame) {
      // Lecturer links to Drive, YouTube, etc. belong in their own apps.
      launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<List<String>> _pickFilesForPage(FileSelectorParams params) async {
    final result = await FilePicker.pickFiles(
      allowMultiple: params.mode == FileSelectorMode.openMultiple,
    );
    if (result == null) return const [];
    return [
      for (final f in result.files)
        if (f.path != null) Uri.file(f.path!).toString(),
    ];
  }

  Future<void> _retryAutologin() async {
    final ok = await showMoodleLoginSheet(context);
    if (!ok || !mounted) return;
    setState(() {
      _triedAutologin = false;
      _manualLogin = null;
      _pendingReason = null;
      _handledLoginUrl = null;
      _signingIn = true;
    });
    await _openSignedIn();
  }

  Future<void> _back() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = (_pageTitle?.trim().isNotEmpty ?? false) ? _pageTitle! : (widget.title ?? 'Moodle');
    final secure = _currentUrl.startsWith('https://');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Tutup',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
              Row(
                children: [
                  Icon(secure ? Icons.lock_outline_rounded : Icons.public_rounded,
                      size: 12, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      Uri.tryParse(_currentUrl)?.host ?? _host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Buka di browser',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: () => openInBrowser(context, _currentUrl),
            ),
            PopupMenuButton<String>(
              tooltip: 'Lainnya',
              onSelected: (value) async {
                switch (value) {
                  case 'reload':
                    await _controller.reload();
                  case 'copy':
                    await Clipboard.setData(ClipboardData(text: _currentUrl));
                    if (context.mounted) showAppSnack(context, 'Tautan disalin.');
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'reload', child: Text('Muat ulang')),
                PopupMenuItem(value: 'copy', child: Text('Salin tautan')),
              ],
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _signingIn
                ? const LinearProgressIndicator(minHeight: 2)
                : _progress < 100
                    ? LinearProgressIndicator(value: _progress / 100, minHeight: 2)
                    : const SizedBox(height: 2),
          ),
        ),
        body: Column(
          children: [
            if (_manualLogin != null) _LoginBanner(
              reason: _manualLogin!,
              onReconnect: _retryAutologin,
              onClose: () => setState(() => _manualLogin = null),
            ),
            Expanded(
              child: Stack(
                children: [
                  WebViewWidget(controller: _controller),
                  if (_signingIn)
                    Positioned.fill(
                      child: ColoredBox(
                        color: scheme.surface,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_open_rounded, color: scheme.primary),
                              const SizedBox(height: 10),
                              Text('Masuk ke Moodle…', style: theme.textTheme.bodyMedium),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_error != null)
                    Positioned.fill(
                      child: ColoredBox(
                        color: scheme.surface,
                        child: EmptyState(
                          icon: Icons.wifi_off_rounded,
                          title: 'Halaman tidak bisa dimuat',
                          message: 'Periksa koneksi internetmu, lalu coba lagi.',
                          actions: [
                            FilledButton(
                              onPressed: () {
                                setState(() => _error = null);
                                _controller.reload();
                              },
                              child: const Text('Coba lagi'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginBanner extends StatelessWidget {
  const _LoginBanner({required this.reason, required this.onReconnect, required this.onClose});

  final AutologinUnavailable reason;
  final VoidCallback onReconnect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = switch (reason) {
      AutologinUnavailable.noPrivateToken =>
        'Masuk sekali di halaman ini, sesinya akan diingat. Agar berikutnya '
            'otomatis, masuk ulang Moodle di aplikasi.',
      AutologinUnavailable.rateLimited =>
        'Moodle hanya mengizinkan masuk otomatis sekali tiap 6 menit. '
            'Masuk manual di sini, atau tutup dan coba lagi sebentar.',
      AutologinUnavailable.failed =>
        'Masuk otomatis gagal. Masuk manual di halaman ini; sesinya akan diingat.',
    };
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.info_outline_rounded, size: 18, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSecondaryContainer)),
                  if (reason == AutologinUnavailable.noPrivateToken)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: onReconnect,
                      child: const Text('Masuk ulang Moodle'),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Tutup',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSecondaryContainer),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
