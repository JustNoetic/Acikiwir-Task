import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Error from Moodle (bad login, expired token, missing permission) or the
/// network. [code] is Moodle's errorcode where there is one.
class MoodleException implements Exception {
  const MoodleException(this.code, this.message);

  final String code;
  final String message;

  bool get isAuthError =>
      code == 'invalidtoken' || code == 'invalidlogin' || code == 'accessexception';

  bool get isNetwork => code == 'network';

  /// Indonesian, user-facing explanation.
  String get friendly => switch (code) {
        'invalidlogin' => 'Username atau kata sandi salah.',
        'invalidtoken' => 'Sesi Moodle berakhir. Masuk lagi untuk sinkron.',
        'network' => 'Tidak bisa terhubung ke Moodle. Periksa koneksi internetmu.',
        'restoredaccountresetpassword' || 'forcepasswordchangenotice' =>
          'Moodle meminta kamu mengganti kata sandi. Buka moodle.unai.edu di browser dulu.',
        'usernotfullysetup' =>
          'Profil Moodle-mu belum lengkap. Lengkapi dulu di moodle.unai.edu.',
        'sitemaintenance' => 'Moodle sedang dalam perbaikan. Coba lagi nanti.',
        'enablewsdescription' || 'servicenotavailable' =>
          'Akses aplikasi seluler sedang dimatikan oleh admin Moodle.',
        'submissionnotopen' => 'Pengumpulan belum dibuka.',
        'submissionslocked' || 'submissionlocked' => 'Pengumpulan dikunci oleh dosen.',
        'maxbytes' || 'maxbytesfile' || 'userquotalimit' => 'File terlalu besar untuk Moodle.',
        'filetypenotallowed' || 'invalidfiletype' => 'Tipe file ini tidak diterima tugas ini.',
        'submissionstatementrequired' => 'Centang pernyataan keaslian dulu.',
        'couldnotsavesubmission' => 'Moodle tidak bisa menyimpan pengumpulan.',
        _ => message.isNotEmpty && code == 'warning'
            ? message
            : 'Moodle menolak permintaan ($code).',
      };

  @override
  String toString() => 'MoodleException($code): $message';
}

class MoodleLogin {
  const MoodleLogin({required this.token, this.privateToken});

  final String token;

  /// Lets the app ask for one-time web auto-login keys, so pages opened
  /// inside the app are already signed in. Only sent over HTTPS.
  final String? privateToken;
}

class MoodleSiteInfo {
  const MoodleSiteInfo({
    required this.userId,
    required this.fullName,
    required this.username,
    required this.siteName,
    this.release = '',
  });

  final int userId;
  final String fullName;
  final String username;
  final String siteName;
  final String release;
}

class MoodleCourse {
  const MoodleCourse({
    required this.id,
    required this.fullName,
    required this.shortName,
    required this.viewUrl,
  });

  final int id;
  final String fullName;
  final String shortName;
  final String viewUrl;
}

class MoodleFile {
  const MoodleFile({
    required this.name,
    this.mimeType = '',
    this.url,
    this.size = 0,
    this.timeModified = 0,
  });

  final String name;
  final String mimeType;

  /// webservice/pluginfile.php URL; needs the token to download.
  final String? url;
  final int size;
  final int timeModified;

  static MoodleFile fromJson(Map f) => MoodleFile(
        name: (f['filename'] ?? '').toString(),
        mimeType: (f['mimetype'] ?? '').toString(),
        url: f['fileurl']?.toString(),
        size: (f['filesize'] as num?)?.toInt() ?? 0,
        timeModified: (f['timemodified'] as num?)?.toInt() ?? 0,
      );
}

/// What an assignment accepts, from its plugin configs.
class MoodleSubmissionConfig {
  const MoodleSubmissionConfig({
    this.fileEnabled = false,
    this.maxFiles = 1,
    this.maxBytes = 0,
    this.fileTypes = '',
    this.textEnabled = false,
    this.wordLimit = 0,
    this.requireSubmitButton = false,
    this.requireStatement = false,
    this.statement = '',
    this.teamSubmission = false,
    this.cutoffDate,
    this.allowFrom,
  });

  final bool fileEnabled;
  final int maxFiles;

  /// 0 = Moodle's course or site limit (unknown to the app).
  final int maxBytes;

  /// Raw "accepted file types" setting, e.g. ".pdf,.docx" or "document".
  final String fileTypes;
  final bool textEnabled;

  /// 0 = no limit.
  final int wordLimit;

  /// "Require students to click the submit button": saving keeps a draft
  /// until submitted for grading.
  final bool requireSubmitButton;
  final bool requireStatement;
  final String statement;
  final bool teamSubmission;
  final DateTime? cutoffDate;
  final DateTime? allowFrom;
}

class MoodleAssignment {
  const MoodleAssignment({
    required this.id,
    required this.cmid,
    required this.courseId,
    required this.name,
    this.dueDate,
    this.introHtml = '',
    this.activityHtml = '',
    this.files = const [],
    this.noSubmissions = false,
    this.config = const MoodleSubmissionConfig(),
  });

  final int id;
  final int cmid;
  final int courseId;
  final String name;
  final DateTime? dueDate;
  final String introHtml;

  /// Moodle 4 "activity instructions", only shown on the submission page.
  final String activityHtml;
  final List<MoodleFile> files;

  /// True for "offline" assignments with no online submission.
  final bool noSubmissions;
  final MoodleSubmissionConfig config;
}

/// The student's current submission for one assignment.
class MoodleSubmissionState {
  const MoodleSubmissionState({
    this.status,
    this.files = const [],
    this.onlineTextHtml = '',
    this.canEdit = false,
    this.canSubmit = false,
    this.locked = false,
    this.graded = false,
    this.gradeText = '',
    this.feedbackText = '',
    this.extensionDue,
  });

  /// 'new', 'draft', 'submitted' or null.
  final String? status;
  final List<MoodleFile> files;
  final String onlineTextHtml;
  final bool canEdit;
  final bool canSubmit;
  final bool locked;
  final bool graded;

  /// e.g. "85,00 / 100,00", empty until graded and released.
  final String gradeText;
  final String feedbackText;
  final DateTime? extensionDue;
}

class MoodleQuiz {
  const MoodleQuiz({
    required this.id,
    required this.cmid,
    required this.courseId,
    required this.name,
    this.introHtml = '',
    this.opensAt,
    this.closesAt,
    this.timeLimit = 0,
    this.attemptsAllowed = 0,
    this.maxGrade,
    this.decimals = 2,
  });

  final int id;
  final int cmid;
  final int courseId;
  final String name;
  final String introHtml;
  final DateTime? opensAt;
  final DateTime? closesAt;

  /// Seconds; 0 = no limit.
  final int timeLimit;

  /// 0 = unlimited.
  final int attemptsAllowed;
  final double? maxGrade;
  final int decimals;
}

/// Attempts and best grade of the signed-in student on one quiz.
class MoodleQuizState {
  const MoodleQuizState({
    this.finishedAttempts = 0,
    this.inProgress = false,
    this.bestGrade,
  });

  final int finishedAttempts;
  final bool inProgress;
  final double? bestGrade;

  String get status => finishedAttempts > 0
      ? 'finished'
      : inProgress
          ? 'inprogress'
          : 'new';
}

DateTime? _time(dynamic secs) {
  final v = (secs as num?)?.toInt() ?? 0;
  return v > 0 ? DateTime.fromMillisecondsSinceEpoch(v * 1000) : null;
}

/// Thin client for Moodle's official mobile web-service API (the same API the
/// official Moodle app uses). The password is only ever sent to the Moodle
/// site itself, once, to obtain a token.
class MoodleClient {
  MoodleClient({required this.baseUrl, http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _http;

  static const _service = 'moodle_mobile_app';
  static const _timeout = Duration(seconds: 25);
  static const _fileTimeout = Duration(minutes: 3);

  /// Moodle only hands out web auto-login keys to clients that identify as a
  /// mobile app ("MoodleMobile" in the user agent).
  static const userAgent = 'AcikiwirTasks/0.1 (Android; MoodleMobile-compatible)';

  /// Exchanges username + password for a web-service token.
  Future<MoodleLogin> login(String username, String password) async {
    final res = await _post(
      Uri.parse('$baseUrl/login/token.php'),
      {'username': username.trim(), 'password': password, 'service': _service},
    );
    final body = _decode(res);
    if (body is Map && body['token'] is String) {
      final private = body['privatetoken'];
      return MoodleLogin(
        token: body['token'] as String,
        privateToken: private is String && private.isNotEmpty ? private : null,
      );
    }
    if (body is Map && body['errorcode'] != null) {
      throw MoodleException(
        body['errorcode'].toString(),
        (body['error'] ?? body['errorcode']).toString(),
      );
    }
    throw const MoodleException('unexpected', 'Unexpected login response');
  }

  /// Calls one web-service function and returns the decoded JSON.
  Future<dynamic> call(
    String token,
    String function, [
    Map<String, dynamic> params = const {},
    Duration? timeout,
  ]) async {
    final fields = <String, String>{
      'wstoken': token,
      'wsfunction': function,
      'moodlewsrestformat': 'json',
      ...flattenParams(params),
    };
    final res = await _post(Uri.parse('$baseUrl/webservice/rest/server.php'), fields, timeout: timeout);
    final body = _decode(res);
    if (body is Map && body['exception'] != null) {
      throw MoodleException(
        (body['errorcode'] ?? 'exception').toString(),
        (body['message'] ?? body['exception']).toString(),
      );
    }
    return body;
  }

  Future<MoodleSiteInfo> siteInfo(String token) async {
    final body = await call(token, 'core_webservice_get_site_info') as Map;
    return MoodleSiteInfo(
      userId: (body['userid'] as num).toInt(),
      fullName: (body['fullname'] ?? '').toString(),
      username: (body['username'] ?? '').toString(),
      siteName: (body['sitename'] ?? '').toString(),
      release: (body['release'] ?? '').toString(),
    );
  }

  /// One-time URL that signs the in-app browser in and then opens [urlToGo].
  /// Moodle allows one key every 6 minutes per user, valid for 60 seconds.
  Future<String> autologinUrl({
    required String token,
    required String privateToken,
    required int userId,
    required String urlToGo,
  }) async {
    final body = await call(token, 'tool_mobile_get_autologin_key', {
      'privatetoken': privateToken,
    }) as Map;
    final key = body['key']?.toString();
    final base = (body['autologinurl'] ?? '$baseUrl/admin/tool/mobile/autologin.php').toString();
    if (key == null || key.isEmpty) {
      throw const MoodleException('unexpected', 'No autologin key');
    }
    return Uri.parse(base).replace(queryParameters: {
      'userid': '$userId',
      'key': key,
      'urltogo': urlToGo,
    }).toString();
  }

  /// Courses shown under "In progress" on My courses.
  Future<List<MoodleCourse>> inProgressCourses(String token) async {
    final body = await call(
      token,
      'core_course_get_enrolled_courses_by_timeline_classification',
      {'classification': 'inprogress', 'limit': 0, 'offset': 0},
    ) as Map;
    return [
      for (final c in (body['courses'] as List? ?? const []))
        if (c is Map)
          MoodleCourse(
            id: (c['id'] as num).toInt(),
            fullName: (c['fullname'] ?? c['displayname'] ?? '').toString(),
            shortName: (c['shortname'] ?? '').toString(),
            viewUrl: (c['viewurl'] ?? '$baseUrl/course/view.php?id=${c['id']}').toString(),
          ),
    ];
  }

  Future<List<MoodleAssignment>> assignments(String token, List<int> courseIds) async {
    if (courseIds.isEmpty) return const [];
    final body = await call(token, 'mod_assign_get_assignments', {'courseids': courseIds}) as Map;
    final out = <MoodleAssignment>[];
    for (final course in (body['courses'] as List? ?? const [])) {
      if (course is! Map) continue;
      for (final a in (course['assignments'] as List? ?? const [])) {
        if (a is! Map) continue;
        List<MoodleFile> files(String key) => [
              for (final f in (a[key] as List? ?? const []))
                if (f is Map) MoodleFile.fromJson(f),
            ];
        out.add(MoodleAssignment(
          id: (a['id'] as num).toInt(),
          cmid: (a['cmid'] as num).toInt(),
          courseId: (a['course'] as num? ?? course['id'] as num).toInt(),
          name: (a['name'] ?? '').toString(),
          dueDate: _time(a['duedate']),
          introHtml: (a['intro'] ?? '').toString(),
          activityHtml: (a['activity'] ?? '').toString(),
          files: [...files('introattachments'), ...files('activityattachments')],
          noSubmissions: (a['nosubmissions'] as num?)?.toInt() == 1,
          config: parseSubmissionConfig(a),
        ));
      }
    }
    return out;
  }

  static MoodleSubmissionConfig parseSubmissionConfig(Map a) {
    String? cfg(String plugin, String name) {
      for (final c in (a['configs'] as List? ?? const [])) {
        if (c is Map &&
            c['subtype'] == 'assignsubmission' &&
            c['plugin'] == plugin &&
            c['name'] == name) {
          return c['value']?.toString();
        }
      }
      return null;
    }

    int intOf(String? v) => int.tryParse(v ?? '') ?? 0;
    bool flag(dynamic v) => (v is num ? v.toInt() : int.tryParse('$v') ?? 0) == 1;

    final maxFiles = intOf(cfg('file', 'maxfilesubmissions'));
    return MoodleSubmissionConfig(
      fileEnabled: cfg('file', 'enabled') == '1',
      maxFiles: maxFiles > 0 ? maxFiles : 1,
      maxBytes: intOf(cfg('file', 'maxsubmissionsizebytes')),
      fileTypes: cfg('file', 'filetypeslist') ?? '',
      textEnabled: cfg('onlinetext', 'enabled') == '1',
      wordLimit: cfg('onlinetext', 'wordlimitenabled') == '1'
          ? intOf(cfg('onlinetext', 'wordlimit'))
          : 0,
      requireSubmitButton: flag(a['submissiondrafts']),
      requireStatement: flag(a['requiresubmissionstatement']),
      statement: (a['submissionstatement'] ?? '').toString(),
      teamSubmission: flag(a['teamsubmission']),
      cutoffDate: _time(a['cutoffdate']),
      allowFrom: _time(a['allowsubmissionsfromdate']),
    );
  }

  Future<MoodleSubmissionState> submissionState(String token, int assignId) async {
    final body = await call(token, 'mod_assign_get_submission_status', {'assignid': assignId});
    return parseSubmissionState(body);
  }

  static MoodleSubmissionState parseSubmissionState(dynamic body) {
    if (body is! Map) return const MoodleSubmissionState();
    final feedback = body['feedback'];
    var feedbackText = '';
    if (feedback is Map) {
      for (final p in (feedback['plugins'] as List? ?? const [])) {
        if (p is Map && p['type'] == 'comments') {
          for (final field in (p['editorfields'] as List? ?? const [])) {
            if (field is Map) feedbackText = (field['text'] ?? '').toString();
          }
        }
      }
    }
    final gradeText = feedback is Map ? (feedback['gradefordisplay'] ?? '').toString() : '';
    final attempt = body['lastattempt'];
    // Offline assignments can come without an attempt but with a grade.
    if (attempt is! Map) {
      return MoodleSubmissionState(
        graded: gradeText.trim().isNotEmpty,
        gradeText: gradeText,
        feedbackText: feedbackText,
      );
    }
    final team = attempt['teamsubmission'];
    final own = attempt['submission'];
    // Group assignments keep the shared work on the team submission.
    final sub = team is Map ? team : (own is Map ? own : null);

    final files = <MoodleFile>[];
    var text = '';
    for (final p in (sub?['plugins'] as List? ?? const [])) {
      if (p is! Map) continue;
      if (p['type'] == 'file') {
        for (final area in (p['fileareas'] as List? ?? const [])) {
          if (area is! Map) continue;
          for (final f in (area['files'] as List? ?? const [])) {
            if (f is Map) files.add(MoodleFile.fromJson(f));
          }
        }
      } else if (p['type'] == 'onlinetext') {
        for (final field in (p['editorfields'] as List? ?? const [])) {
          if (field is Map && field['name'] == 'onlinetext') text = (field['text'] ?? '').toString();
        }
      }
    }

    bool flag(String k) => attempt[k] == true || attempt[k] == 1;
    return MoodleSubmissionState(
      status: (sub?['status'] ?? (own is Map ? own['status'] : null))?.toString(),
      files: files,
      onlineTextHtml: text,
      canEdit: flag('canedit'),
      canSubmit: flag('cansubmit'),
      locked: flag('locked'),
      graded: flag('graded') || gradeText.trim().isNotEmpty,
      gradeText: gradeText,
      feedbackText: feedbackText,
      extensionDue: _time(attempt['extensionduedate']),
    );
  }

  /// 'new', 'draft', 'submitted' or null when Moodle doesn't say.
  Future<String?> submissionStatus(String token, int assignId) async =>
      (await submissionState(token, assignId)).status;

  Future<List<MoodleQuiz>> quizzes(String token, List<int> courseIds) async {
    if (courseIds.isEmpty) return const [];
    final body = await call(token, 'mod_quiz_get_quizzes_by_courses', {'courseids': courseIds}) as Map;
    return [
      for (final q in (body['quizzes'] as List? ?? const []))
        if (q is Map)
          MoodleQuiz(
            id: (q['id'] as num).toInt(),
            cmid: (q['coursemodule'] as num).toInt(),
            courseId: (q['course'] as num).toInt(),
            name: (q['name'] ?? '').toString(),
            introHtml: (q['intro'] ?? '').toString(),
            opensAt: _time(q['timeopen']),
            closesAt: _time(q['timeclose']),
            timeLimit: (q['timelimit'] as num?)?.toInt() ?? 0,
            attemptsAllowed: (q['attempts'] as num?)?.toInt() ?? 0,
            maxGrade: (q['grade'] as num?)?.toDouble(),
            decimals: (q['decimalpoints'] as num?)?.toInt() ?? 2,
          ),
    ];
  }

  Future<MoodleQuizState> quizState(String token, int quizId) async {
    final attempts = await call(token, 'mod_quiz_get_user_attempts', {
      'quizid': quizId,
      'status': 'all',
      'includepreviews': 0,
    }) as Map;
    var finished = 0;
    var inProgress = false;
    for (final a in (attempts['attempts'] as List? ?? const [])) {
      if (a is! Map) continue;
      final state = a['state']?.toString();
      if (state == 'finished') finished++;
      if (state == 'inprogress' || state == 'overdue') inProgress = true;
    }
    double? best;
    if (finished > 0) {
      try {
        final grade = await call(token, 'mod_quiz_get_user_best_grade', {'quizid': quizId}) as Map;
        if (grade['hasgrade'] == true) best = (grade['grade'] as num?)?.toDouble();
      } on MoodleException catch (e) {
        if (e.isAuthError) rethrow;
        // Grade hidden by review options: show the quiz without it.
      }
    }
    return MoodleQuizState(finishedAttempts: finished, inProgress: inProgress, bestGrade: best);
  }

  /// Uploads one file to the user's draft area. Pass the [itemId] returned
  /// by the first upload to put several files in the same draft area.
  Future<int> uploadDraftFile(
    String token, {
    required List<int> bytes,
    required String filename,
    int itemId = 0,
  }) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/webservice/upload.php'))
      ..headers['User-Agent'] = userAgent
      ..fields['token'] = token
      ..fields['filearea'] = 'draft'
      ..fields['itemid'] = '$itemId'
      ..files.add(http.MultipartFile.fromBytes('file_1', bytes, filename: filename));
    final http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(_fileTimeout));
    } on SocketException catch (e) {
      throw MoodleException('network', e.message);
    } on TimeoutException {
      throw const MoodleException('network', 'timeout');
    } on http.ClientException catch (e) {
      throw MoodleException('network', e.message);
    }
    final body = _decode(res);
    if (body is List && body.isNotEmpty && body.first is Map) {
      final first = body.first as Map;
      if (first['itemid'] != null) return (first['itemid'] as num).toInt();
      if (first['errortype'] != null || first['error'] != null) {
        throw MoodleException(
          (first['errortype'] ?? 'uploadfailed').toString(),
          (first['error'] ?? '').toString(),
        );
      }
    }
    if (body is Map && (body['errorcode'] != null || body['error'] != null)) {
      throw MoodleException(
        (body['errorcode'] ?? 'uploadfailed').toString(),
        (body['error'] ?? body['message'] ?? '').toString(),
      );
    }
    throw const MoodleException('uploadfailed', 'Unexpected upload response');
  }

  /// An empty draft area, used to clear every file from a submission.
  Future<int> unusedDraftItemId(String token) async {
    final body = await call(token, 'core_files_get_unused_draft_itemid') as Map;
    return (body['itemid'] as num).toInt();
  }

  /// Saves the submission. [draftItemId] replaces the files (omit to leave
  /// them); [textHtml] replaces the online text (omit to leave it).
  Future<void> saveSubmission(
    String token, {
    required int assignId,
    int? draftItemId,
    String? textHtml,
    Duration? timeout,
  }) async {
    final plugindata = <String, dynamic>{
      if (draftItemId != null) 'files_filemanager': draftItemId,
      if (textHtml != null)
        'onlinetext_editor': {'text': textHtml, 'format': 1, 'itemid': 0},
    };
    if (plugindata.isEmpty) return;
    final body = await call(token, 'mod_assign_save_submission', {
      'assignmentid': assignId,
      'plugindata': plugindata,
    }, timeout);
    _throwWarnings(body);
  }

  Future<void> submitForGrading(
    String token, {
    required int assignId,
    required bool acceptStatement,
    Duration? timeout,
  }) async {
    final body = await call(token, 'mod_assign_submit_for_grading', {
      'assignmentid': assignId,
      'acceptsubmissionstatement': acceptStatement,
    }, timeout);
    _throwWarnings(body);
  }

  /// Removes the user's own submission (files and text). Moodle 4.0+;
  /// older sites answer with an unknown-function error.
  Future<void> removeSubmission(
    String token, {
    required int userId,
    required int assignId,
    Duration? timeout,
  }) async {
    final body = await call(token, 'mod_assign_remove_submission', {
      'userid': userId,
      'assignid': assignId,
    }, timeout);
    _throwWarnings(body);
    if (body is Map && body['status'] == false) {
      throw const MoodleException('removefailed', 'Moodle did not remove the submission');
    }
  }

  void _throwWarnings(dynamic body) {
    final warnings = body is List ? body : (body is Map ? body['warnings'] : null);
    if (warnings is List && warnings.isNotEmpty && warnings.first is Map) {
      final w = warnings.first as Map;
      throw MoodleException(
        (w['warningcode'] ?? 'warning').toString(),
        (w['message'] ?? w['item'] ?? '').toString(),
      );
    }
  }

  /// Download URL with the token attached. Converts web `pluginfile.php`
  /// links into the token-authenticated web-service variant.
  String tokenizedFileUrl(String url, String token) {
    var u = url;
    if (!u.contains('/webservice/pluginfile.php') && u.contains('/pluginfile.php')) {
      u = u.replaceFirst('/pluginfile.php', '/webservice/pluginfile.php');
    }
    final uri = Uri.parse(u);
    return uri.replace(queryParameters: {...uri.queryParameters, 'token': token}).toString();
  }

  Future<List<int>> downloadFile(String token, String url) async {
    final http.Response res;
    try {
      res = await _http.get(
        Uri.parse(tokenizedFileUrl(url, token)),
        headers: {'User-Agent': userAgent},
      ).timeout(_fileTimeout);
    } on SocketException catch (e) {
      throw MoodleException('network', e.message);
    } on TimeoutException {
      throw const MoodleException('network', 'timeout');
    } on http.ClientException catch (e) {
      throw MoodleException('network', e.message);
    }
    final type = res.headers['content-type'] ?? '';
    if (res.statusCode != 200) {
      throw MoodleException('download', 'HTTP ${res.statusCode}');
    }
    // Errors come back as JSON instead of the file.
    if (type.contains('application/json')) {
      final body = _decode(res);
      if (body is Map && (body['errorcode'] != null || body['error'] != null)) {
        throw MoodleException(
          (body['errorcode'] ?? 'download').toString(),
          (body['error'] ?? '').toString(),
        );
      }
    }
    return res.bodyBytes;
  }

  void close() => _http.close();

  Future<http.Response> _post(Uri uri, Map<String, String> fields, {Duration? timeout}) async {
    try {
      return await _http
          .post(uri, body: fields, headers: {'User-Agent': userAgent})
          .timeout(timeout ?? _timeout);
    } on SocketException catch (e) {
      throw MoodleException('network', e.message);
    } on TimeoutException {
      throw const MoodleException('network', 'timeout');
    } on http.ClientException catch (e) {
      throw MoodleException('network', e.message);
    }
  }

  dynamic _decode(http.Response res) {
    if (res.statusCode >= 500) {
      throw MoodleException('network', 'HTTP ${res.statusCode}');
    }
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      // Maintenance pages and proxies answer with HTML.
      final text = res.body.toLowerCase();
      if (text.contains('maintenance')) {
        throw const MoodleException('sitemaintenance', 'Site in maintenance');
      }
      throw MoodleException('unexpected', 'HTTP ${res.statusCode}: not JSON');
    }
  }

  /// Moodle's REST format: lists and maps become `key[0]`, `key[a][b]`.
  static Map<String, String> flattenParams(Map<String, dynamic> params) {
    final out = <String, String>{};
    void walk(String prefix, dynamic value) {
      if (value is Map) {
        value.forEach((k, v) => walk('$prefix[$k]', v));
      } else if (value is List) {
        for (var i = 0; i < value.length; i++) {
          walk('$prefix[$i]', value[i]);
        }
      } else if (value is bool) {
        out[prefix] = value ? '1' : '0';
      } else if (value != null) {
        out[prefix] = value.toString();
      }
    }

    params.forEach((k, v) => walk(k, v));
    return out;
  }
}
