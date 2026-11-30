import 'package:acikiwir_tasks/core/theme/app_theme.dart';
import 'package:acikiwir_tasks/core/widgets/moodle_html.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shaped like the "Tugas Akhir" description on UNAI's Moodle.
const _assignmentHtml = '''
<p dir="ltr">7. Analisis kelayakan</p>
<p dir="ltr" style="text-align: justify;">Perkirakan biaya, kebutuhan sumber daya, risiko, dan cara menjaga
keberlanjutan solusi.</p>
<p><strong>Format Penulisan</strong></p>
<table class="table" border="1">
  <tbody>
    <tr><td><strong>Komponen</strong></td><td><strong>Ketentuan</strong></td></tr>
    <tr><td>Ukuran kertas</td><td>A4</td></tr>
    <tr><td>Perataan paragraf</td><td>Rata kiri dan kanan (<em>justify</em>)</td></tr>
    <tr><td>Panjang laporan</td><td>8–12 halaman isi, di luar bagian awal, daftar pustaka, dan lampiran</td></tr>
  </tbody>
</table>
<ul><li>Satu</li><li>Dua <a href="https://moodle.unai.edu/mod/resource/view.php?id=5">materi</a></li></ul>
<span lang="en" class="multilang">English</span><span lang="id" class="multilang">Indonesia</span>
''';

Widget _host(Widget child) => MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(20), child: child)),
    );

void main() {
  testWidgets('tables, emphasis, lists and links keep their structure', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final taps = <String>[];
    await tester.pumpWidget(_host(MoodleHtml(_assignmentHtml, onLink: (url, _) => taps.add(url))));
    await tester.pumpAndSettle();

    final table = tester.widget<Table>(find.byType(Table));
    expect(table.children, hasLength(4));
    expect(table.children.first.children, hasLength(2));
    expect(table.children.first.decoration, isNotNull, reason: 'bold first row is a header');
    expect(find.textContaining('Ukuran kertas'), findsOneWidget);
    expect(find.textContaining('8–12 halaman isi'), findsOneWidget);

    expect(find.text('•'), findsNWidgets(2));
    expect(find.textContaining('Indonesia'), findsNothing, reason: 'only the first multilang variant');
    expect(find.textContaining('English'), findsOneWidget);

    await tester.tapOnText(find.textRange.ofSubstring('materi'));
    expect(taps, ['https://moodle.unai.edu/mod/resource/view.php?id=5']);
  });

  testWidgets('plain text stored before HTML was kept still shows', (tester) async {
    await tester.pumpWidget(_host(const MoodleHtml('Kerjakan modul 4.')));
    expect(find.text('Kerjakan modul 4.'), findsOneWidget);
  });
}
