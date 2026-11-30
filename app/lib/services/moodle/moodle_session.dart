import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'moodle_account_store.dart';
import 'moodle_client.dart';

/// Why the in-app browser could not sign in by itself.
enum AutologinUnavailable {
  /// Account connected before auto-login existed: sign in again once.
  noPrivateToken,

  /// Moodle allows one auto-login key every 6 minutes.
  rateLimited,

  /// Offline, or Moodle refused (e.g. site policy).
  failed,
}

/// Things that need the stored token outside a sync: signing the in-app
/// browser in, and downloading files.
class MoodleSession {
  MoodleSession({required MoodleClient client, required MoodleAccountStore store})
      : _client = client,
        _store = store;

  final MoodleClient _client;
  final MoodleAccountStore _store;

  String get baseUrl => _client.baseUrl;
  MoodleClient get client => _client;

  static const keyInterval = Duration(minutes: 6);
  DateTime? _lastKeyAt;

  /// Reason the last [autologinUrl] call returned null.
  AutologinUnavailable? lastFailure;

  Future<String> requireToken() async {
    final token = await _store.readToken();
    if (token == null) throw const MoodleException('invalidtoken', 'Not connected');
    return token;
  }

  Future<int> requireUserId() async {
    final account = await _store.readAccount();
    if (account == null) throw const MoodleException('invalidtoken', 'Not connected');
    return account.userId;
  }

  /// One-time sign-in URL for the in-app browser that lands on [urlToGo],
  /// or null (see [lastFailure]) when the page has to be signed into by hand.
  Future<String?> autologinUrl(String urlToGo) async {
    lastFailure = null;
    final token = await _store.readToken();
    final privateToken = await _store.readPrivateToken();
    final account = await _store.readAccount();
    if (token == null || account == null || privateToken == null) {
      lastFailure = AutologinUnavailable.noPrivateToken;
      return null;
    }
    final last = _lastKeyAt;
    if (last != null && DateTime.now().difference(last) < keyInterval) {
      lastFailure = AutologinUnavailable.rateLimited;
      return null;
    }
    try {
      final url = await _client.autologinUrl(
        token: token,
        privateToken: privateToken,
        userId: account.userId,
        urlToGo: urlToGo,
      );
      _lastKeyAt = DateTime.now();
      return url;
    } on MoodleException catch (e) {
      // Only a key actually handed out (here or by the lockout, which means
      // one was used minutes ago) starts the 6-minute wait; a network error
      // must not.
      if (e.code == 'autologinkeygenerationlockout') {
        _lastKeyAt = DateTime.now();
        lastFailure = AutologinUnavailable.rateLimited;
      } else {
        lastFailure = AutologinUnavailable.failed;
      }
      return null;
    }
  }

  /// Downloads a Moodle file into the app's cache (reused while unchanged)
  /// and returns it. Nothing is written to shared storage.
  Future<File> downloadToCache(String url, String name, {int timeModified = 0}) async {
    final token = await requireToken();
    final tmp = await getTemporaryDirectory();
    final key = sha1.convert(utf8.encode('$url|$timeModified')).toString().substring(0, 16);
    final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File('${tmp.path}/moodle_files/$key/${safeName.isEmpty ? 'file' : safeName}');
    if (timeModified > 0 && await file.exists() && await file.length() > 0) return file;
    final bytes = await _client.downloadFile(token, url);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}

/// A file in the submission being edited: either already on Moodle
/// ([remote]) or picked on the phone ([localPath]).
class SubmissionFile {
  const SubmissionFile.remote(MoodleFile this.remote)
      : localPath = null,
        name = '',
        size = 0;

  const SubmissionFile.local({required String this.localPath, required this.name, required this.size})
      : remote = null;

  final MoodleFile? remote;
  final String? localPath;
  final String name;
  final int size;

  String get displayName => remote?.name ?? name;
  int get displaySize => remote?.size ?? size;
  bool get isLocal => localPath != null;
}

class SubmissionContext {
  const SubmissionContext({required this.assignment, required this.state});

  final MoodleAssignment assignment;
  final MoodleSubmissionState state;
}

/// Loads and saves assignment submissions through the mobile API.
class MoodleSubmissionService {
  MoodleSubmissionService({required MoodleSession session}) : _session = session;

  final MoodleSession _session;
  MoodleClient get _client => _session.client;

  Future<SubmissionContext> load({required int assignId, required int courseId}) async {
    final token = await _session.requireToken();
    final assignments = await _client.assignments(token, [courseId]);
    final assignment = assignments.where((a) => a.id == assignId).firstOrNull;
    if (assignment == null) {
      throw const MoodleException('notfound', 'Assignment not visible');
    }
    final state = await _client.submissionState(token, assignId);
    return SubmissionContext(assignment: assignment, state: state);
  }

  /// UNAI's Moodle can take minutes to answer a save or submit (it sends
  /// notification mail before replying) even though the work is stored, so
  /// those calls get a long timeout and the app checks the status instead.
  static const commitTimeout = Duration(minutes: 3);

  /// Puts [files] into a fresh draft area and returns its id: the files
  /// Moodle should keep after the save. Files already on Moodle are
  /// re-uploaded, because Moodle replaces the whole file area on save.
  Future<int> uploadFiles(List<SubmissionFile> files, {void Function(String stage)? onProgress}) async {
    final token = await _session.requireToken();
    if (files.isEmpty) {
      try {
        return await _client.unusedDraftItemId(token);
      } on MoodleException catch (e) {
        if (e.isAuthError) rethrow;
        // Older Moodle: any unused draft id is an empty area.
        return 100000000 + Random().nextInt(800000000);
      }
    }
    var item = 0;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      onProgress?.call(files.length == 1 ? 'Mengunggah…' : 'Mengunggah ${i + 1}/${files.length}…');
      final bytes = f.isLocal
          ? await File(f.localPath!).readAsBytes()
          : await _client.downloadFile(token, f.remote!.url!);
      item = await _client.uploadDraftFile(token, bytes: bytes, filename: f.displayName, itemId: item);
    }
    return item;
  }

  /// Saves the uploaded draft area and/or text, then optionally submits for
  /// grading. May take very long on a slow server; see [commitTimeout].
  Future<void> commit({
    required int assignId,
    int? draftItemId,
    String? textHtml,
    bool submitForGrading = false,
    bool acceptStatement = false,
    void Function(String stage)? onProgress,
  }) async {
    final token = await _session.requireToken();
    if (draftItemId != null || textHtml != null) {
      onProgress?.call('Menyimpan ke Moodle…');
      await _client.saveSubmission(
        token,
        assignId: assignId,
        draftItemId: draftItemId,
        textHtml: textHtml,
        timeout: commitTimeout,
      );
    }
    if (submitForGrading) {
      onProgress?.call('Mengirim untuk dinilai…');
      await _client.submitForGrading(
        token,
        assignId: assignId,
        acceptStatement: acceptStatement,
        timeout: commitTimeout,
      );
    }
  }

  /// Deletes the submitted files and text, then returns the new state.
  /// A slow or dropped answer is checked against Moodle before failing.
  Future<MoodleSubmissionState> remove(int assignId) async {
    final token = await _session.requireToken();
    final userId = await _session.requireUserId();
    try {
      await _client.removeSubmission(token, userId: userId, assignId: assignId, timeout: const Duration(seconds: 45));
    } on MoodleException catch (e) {
      if (e.code != 'network' && e.code != 'unexpected') rethrow;
      final st = await state(assignId);
      if (st.files.isEmpty && st.onlineTextHtml.trim().isEmpty) return st;
      rethrow;
    }
    return state(assignId);
  }

  Future<MoodleSubmissionState> state(int assignId) async =>
      _client.submissionState(await _session.requireToken(), assignId);

  /// Upload, save, submit and re-read the state in one go.
  Future<MoodleSubmissionState> save({
    required int assignId,
    List<SubmissionFile>? files,
    String? textHtml,
    bool submitForGrading = false,
    bool acceptStatement = false,
    void Function(String stage)? onProgress,
  }) async {
    final draftId = files == null ? null : await uploadFiles(files, onProgress: onProgress);
    await commit(
      assignId: assignId,
      draftItemId: draftId,
      textHtml: textHtml,
      submitForGrading: submitForGrading,
      acceptStatement: acceptStatement,
      onProgress: onProgress,
    );
    onProgress?.call('Memeriksa status…');
    return state(assignId);
  }
}
