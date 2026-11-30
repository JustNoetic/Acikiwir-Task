import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/widgets/common.dart';
import '../../providers.dart';
import '../../services/moodle/moodle_client.dart';
import '../../services/moodle/moodle_file_types.dart';
import 'moodle_web_screen.dart';

/// Opens a link in the phone's default browser (signed out there).
Future<void> openInBrowser(BuildContext context, String? url) async {
  final uri = url == null ? null : Uri.tryParse(url);
  var ok = false;
  if (uri != null) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
  }
  if (!ok && context.mounted) showAppSnack(context, 'Tidak bisa membuka browser.');
}

/// Downloads [url] into the cache and opens it in another app. Returns a
/// message for the user when that didn't work, or null.
Future<String?> downloadAndOpen(WidgetRef ref, {required String url, required String name, int timeModified = 0}) async {
  try {
    final file = await ref.read(moodleSessionProvider).downloadToCache(url, name, timeModified: timeModified);
    final result = await OpenFilex.open(file.path);
    return switch (result.type) {
      ResultType.done => null,
      ResultType.noAppToOpen => 'Tidak ada aplikasi untuk membuka $name. Simpan dulu ke HP.',
      _ => 'File tidak bisa dibuka.',
    };
  } on MoodleException catch (e) {
    return e.isNetwork ? e.friendly : 'Gagal mengunduh: ${e.friendly}';
  } catch (_) {
    return 'Gagal mengunduh file.';
  }
}

/// Downloads [url] and lets the user pick where to keep it (Downloads,
/// Drive...). Returns a message for the user, or null when cancelled.
Future<String?> downloadAndSave(WidgetRef ref, {required String url, required String name, int timeModified = 0}) async {
  try {
    final file = await ref.read(moodleSessionProvider).downloadToCache(url, name, timeModified: timeModified);
    final bytes = await file.readAsBytes();
    final path = await FilePicker.saveFile(dialogTitle: 'Simpan $name', fileName: name, bytes: bytes);
    if (path == null) return null;
    // Desktop pickers only return the chosen path.
    if (!Platform.isAndroid && !Platform.isIOS) await File(path).writeAsBytes(bytes, flush: true);
    return 'Tersimpan: $name';
  } on MoodleException catch (e) {
    return e.isNetwork ? e.friendly : 'Gagal mengunduh: ${e.friendly}';
  } catch (_) {
    return 'Gagal menyimpan file.';
  }
}

/// Downloads a Moodle file with the app's token (no browser sign-in needed)
/// and hands it to whatever app opens that file type. Progress and errors
/// go to the nearest [ScaffoldMessenger].
Future<void> openMoodleFile(
  BuildContext context,
  WidgetRef ref, {
  required String url,
  required String name,
  int timeModified = 0,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(minutes: 2),
      content: Row(
        children: [
          const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(child: Text('Mengunduh $name…', maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
    ));
  final problem = await downloadAndOpen(ref, url: url, name: name, timeModified: timeModified);
  messenger.hideCurrentSnackBar();
  if (problem != null) {
    messenger.showSnackBar(SnackBar(content: Text(problem)));
  }
}

/// A Moodle file as a card: tap opens it in another app, the download
/// button saves a copy on the phone. Shows its own progress so it works
/// inside bottom sheets too.
class MoodleFileTile extends ConsumerStatefulWidget {
  const MoodleFileTile({
    super.key,
    required this.url,
    required this.name,
    this.mimeType = '',
    this.size = 0,
    this.timeModified = 0,
    this.onNoUrl,
  });

  final String? url;
  final String name;
  final String mimeType;
  final int size;
  final int timeModified;

  /// Fallback when Moodle didn't give a file URL (e.g. open the activity).
  final VoidCallback? onNoUrl;

  @override
  ConsumerState<MoodleFileTile> createState() => _MoodleFileTileState();
}

class _MoodleFileTileState extends ConsumerState<MoodleFileTile> {
  bool _busy = false;

  Future<void> _run(Future<String?> Function(String url) action) async {
    final url = widget.url;
    if (url == null) return widget.onNoUrl?.call();
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    final message = await action(url);
    if (mounted) setState(() => _busy = false);
    if (message != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        leading: Icon(fileIconFor(w.mimeType, w.name)),
        title: Text(w.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: _busy ? const Text('Mengunduh…') : (w.size > 0 ? Text(formatBytes(w.size)) : null),
        onTap: () => _run((url) => downloadAndOpen(ref, url: url, name: w.name, timeModified: w.timeModified)),
        trailing: _busy
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : w.url == null
                ? null
                : IconButton(
                    tooltip: 'Simpan ke HP',
                    icon: const Icon(Icons.download_rounded),
                    onPressed: () =>
                        _run((url) => downloadAndSave(ref, url: url, name: w.name, timeModified: w.timeModified)),
                  ),
      ),
    );
  }
}

IconData fileIconFor(String mime, String name) {
  final lower = name.toLowerCase();
  if (mime.contains('pdf') || lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
  if (mime.contains('word') || lower.endsWith('.docx') || lower.endsWith('.doc')) {
    return Icons.description_outlined;
  }
  if (mime.contains('presentation') || lower.endsWith('.pptx') || lower.endsWith('.ppt')) {
    return Icons.slideshow_outlined;
  }
  if (mime.contains('sheet') || lower.endsWith('.xlsx') || lower.endsWith('.csv')) {
    return Icons.table_chart_outlined;
  }
  if (mime.startsWith('image/') ||
      RegExp(r'\.(png|jpe?g|gif|webp|heic)$').hasMatch(lower)) {
    return Icons.image_outlined;
  }
  if (RegExp(r'\.(zip|rar|7z)$').hasMatch(lower)) return Icons.folder_zip_outlined;
  return Icons.insert_drive_file_outlined;
}

/// Opens a link found in Moodle HTML: Moodle files download with the
/// token, other Moodle pages open in the signed-in in-app browser, and
/// anything else goes to the phone's browser.
Future<void> openMoodleLink(BuildContext context, WidgetRef ref, String href, {String? label}) async {
  final base = Uri.parse(ref.read(moodleClientProvider).baseUrl);
  final uri = base.resolve(href.trim());
  if (uri.scheme == 'mailto' || uri.scheme == 'tel') {
    return openInBrowser(context, uri.toString());
  }
  final isMoodle = uri.host == base.host;
  if (isMoodle && uri.path.contains('pluginfile.php')) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final name = segments.isEmpty ? (label ?? 'file') : segments.last;
    final params = {
      for (final e in uri.queryParameters.entries)
        if (e.key != 'token' && e.key != 'forcedownload') e.key: e.value,
    };
    final clean = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      queryParameters: params.isEmpty ? null : params,
    );
    return openMoodleFile(context, ref, url: clean.toString(), name: Uri.decodeComponent(name));
  }
  if (isMoodle) {
    return MoodleWebScreen.open(context, uri.toString(), title: label);
  }
  return openInBrowser(context, uri.toString());
}
