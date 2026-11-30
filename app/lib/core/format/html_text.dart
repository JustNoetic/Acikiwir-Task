/// Turns the HTML Moodle returns (descriptions, course names) into readable
/// plain text: keeps paragraph and list breaks, drops tags, decodes entities.
String htmlToText(String? html) {
  if (html == null || html.trim().isEmpty) return '';
  var s = html;

  // Moodle multi-language filter: keep the first language span only.
  s = s.replaceAllMapped(
    RegExp(r'(<span lang="[^"]*" class="multilang">(.*?)</span>)+', dotAll: true),
    (m) => RegExp(r'<span lang="[^"]*" class="multilang">(.*?)</span>', dotAll: true)
            .firstMatch(m[0]!)
            ?.group(1) ??
        '',
  );

  s = s.replaceAll(RegExp(r'<(script|style)[^>]*>.*?</\1>', dotAll: true, caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '\n• ');
  s = s.replaceAll(
    RegExp(r'</(p|div|h[1-6]|ul|ol|table|blockquote)>', caseSensitive: false),
    '\n\n',
  );
  s = s.replaceAll(RegExp(r'</tr>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = _decodeEntities(s);

  // Tidy whitespace: collapse runs of spaces, at most one blank line.
  s = s.replaceAll('\r', '');
  s = s.split('\n').map((l) => l.replaceAll(RegExp(r'[ \t ]+'), ' ').trim()).join('\n');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

String _decodeEntities(String s) {
  const named = {
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
    'ndash': '–',
    'mdash': '—',
    'hellip': '…',
    'rsquo': '’',
    'lsquo': '‘',
    'rdquo': '”',
    'ldquo': '“',
    'bull': '•',
  };
  return s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
    final body = m[1]!;
    if (body.startsWith('#x') || body.startsWith('#X')) {
      final code = int.tryParse(body.substring(2), radix: 16);
      return code == null ? m[0]! : String.fromCharCode(code);
    }
    if (body.startsWith('#')) {
      final code = int.tryParse(body.substring(1));
      return code == null ? m[0]! : String.fromCharCode(code);
    }
    return named[body] ?? m[0]!;
  });
}
