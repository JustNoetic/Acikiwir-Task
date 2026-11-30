/// Moodle's "accepted file types" setting, e.g. `.pdf,.docx`, `document`,
/// `image/*` or empty (anything goes).
class AcceptedFileTypes {
  AcceptedFileTypes._(this.extensions, this.groups, this.mimeTypes, this.unknown, this.any);

  factory AcceptedFileTypes.parse(String raw) {
    final tokens = raw
        .toLowerCase()
        .split(RegExp(r'[\s,;]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty || tokens.contains('*')) {
      return AcceptedFileTypes._(const {}, const [], const [], const [], true);
    }
    final ext = <String>{};
    final groups = <String>[];
    final mimes = <String>[];
    final unknown = <String>[];
    for (final t in tokens) {
      if (t.startsWith('.')) {
        ext.add(t);
      } else if (t.contains('/')) {
        mimes.add(t);
      } else if (_groups.containsKey(t)) {
        groups.add(t);
      } else {
        unknown.add(t);
      }
    }
    return AcceptedFileTypes._(ext, groups, mimes, unknown, false);
  }

  final Set<String> extensions;
  final List<String> groups;
  final List<String> mimeTypes;
  final List<String> unknown;
  final bool any;

  /// true / false when the app can tell, null when only Moodle can
  /// (unknown group names); the server checks again either way.
  bool? allows(String filename) {
    if (any) return true;
    final dot = filename.lastIndexOf('.');
    final ext = dot < 0 ? '' : filename.substring(dot).toLowerCase();
    if (extensions.contains(ext)) return true;
    for (final g in groups) {
      if (_groups[g]!.contains(ext)) return true;
    }
    for (final m in mimeTypes) {
      final prefix = m.endsWith('/*') ? m.substring(0, m.length - 1) : null;
      final group = prefix == null ? null : _mimeFamilies[prefix];
      if (group != null && group.contains(ext)) return true;
      if (_extForMime[m]?.contains(ext) ?? false) return true;
    }
    return unknown.isEmpty ? false : null;
  }

  /// Short Indonesian description, e.g. "PDF, DOCX" or "Dokumen, Gambar".
  String describe() {
    if (any) return 'Semua tipe file';
    return [
      for (final g in groups) _groupLabels[g] ?? g,
      for (final e in extensions) e.substring(1).toUpperCase(),
      for (final m in mimeTypes) m,
      ...unknown,
    ].join(', ');
  }

  static const _document = {'.doc', '.docx', '.epub', '.gdoc', '.odt', '.ott', '.oth', '.pdf', '.rtf'};
  static const _image = {
    '.jpg', '.jpeg', '.jpe', '.png', '.gif', '.bmp', '.svg', '.webp', '.tif', '.tiff', '.heic', '.ico',
  };
  static const _spreadsheet = {'.csv', '.gsheet', '.ods', '.ots', '.xls', '.xlsx', '.xlsm'};
  static const _presentation = {'.gslides', '.odp', '.otp', '.pps', '.ppt', '.pptx', '.pptm', '.potx'};
  static const _archive = {'.zip', '.rar', '.7z', '.tar', '.gz', '.tgz', '.bz2'};
  static const _audio = {'.mp3', '.wav', '.ogg', '.oga', '.m4a', '.aac', '.flac', '.wma'};
  static const _video = {'.mp4', '.m4v', '.mov', '.avi', '.mkv', '.webm', '.3gp', '.mpeg', '.mpg', '.wmv'};

  static const Map<String, Set<String>> _groups = {
    'document': _document,
    'image': _image,
    'web_image': {'.gif', '.jpg', '.jpeg', '.jpe', '.png', '.svg', '.webp'},
    'spreadsheet': _spreadsheet,
    'presentation': _presentation,
    'archive': _archive,
    'audio': _audio,
    'web_audio': {'.mp3', '.ogg', '.oga', '.wav', '.aac', '.m4a'},
    'video': _video,
    'web_video': {'.mp4', '.m4v', '.webm', '.ogv'},
    'web_file': {'.html', '.htm', '.css', '.js', '.xhtml'},
    'html_audio': _audio,
    'html_video': _video,
  };

  static const Map<String, String> _groupLabels = {
    'document': 'Dokumen',
    'image': 'Gambar',
    'web_image': 'Gambar',
    'spreadsheet': 'Spreadsheet',
    'presentation': 'Presentasi',
    'archive': 'Arsip (ZIP/RAR)',
    'audio': 'Audio',
    'web_audio': 'Audio',
    'html_audio': 'Audio',
    'video': 'Video',
    'web_video': 'Video',
    'html_video': 'Video',
    'web_file': 'File web',
  };

  static const Map<String, Set<String>> _mimeFamilies = {
    'image/': _image,
    'audio/': _audio,
    'video/': _video,
  };

  static const Map<String, Set<String>> _extForMime = {
    'application/pdf': {'.pdf'},
    'application/msword': {'.doc'},
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document': {'.docx'},
    'application/zip': {'.zip'},
    'text/plain': {'.txt'},
  };
}

/// "1,2 MB" style sizes.
String formatBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0).replaceAll('.', ',')} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0).replaceAll('.', ',')} MB';
}

/// Plain text typed in the app → simple HTML for Moodle's online text.
String plainTextToHtml(String text) {
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  final paragraphs = text
      .replaceAll('\r\n', '\n')
      .trim()
      .split(RegExp(r'\n\s*\n'))
      .where((p) => p.trim().isNotEmpty);
  return paragraphs.map((p) => '<p>${esc(p.trim()).replaceAll('\n', '<br>')}</p>').join();
}

int countWords(String text) =>
    text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;
