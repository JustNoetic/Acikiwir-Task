import 'package:intl/intl.dart';

import '../theme/app_theme.dart';

/// Indonesian, human-friendly wording for deadlines.
class DueFormat {
  const DueFormat._();

  static const locale = 'id_ID';

  /// Whole calendar days from [now]'s date to [due]'s date (DST-safe).
  static int dayDiff(DateTime due, DateTime now) {
    final a = DateTime.utc(now.year, now.month, now.day);
    final b = DateTime.utc(due.year, due.month, due.day);
    return b.difference(a).inDays;
  }

  static Urgency urgencyOf(DateTime? due, {bool done = false, DateTime? now}) {
    if (done) return Urgency.done;
    if (due == null) return Urgency.none;
    final n = now ?? DateTime.now();
    if (due.isBefore(n)) return Urgency.overdue;
    final days = dayDiff(due, n);
    if (days == 0) return Urgency.today;
    if (days <= 3) return Urgency.soon;
    return Urgency.later;
  }

  /// Short right-aligned countdown: "Telat 2 hari", "5 jam lagi", "Besok", "4 hari".
  /// [long] reads as a sentence end: "4 hari lagi".
  static String countdown(DateTime? due, {bool done = false, DateTime? now, bool long = false}) {
    if (done) return 'Selesai';
    if (due == null) return '';
    final n = now ?? DateTime.now();
    if (due.isBefore(n)) {
      final late = n.difference(due);
      if (late.inMinutes < 60) return 'Telat ${late.inMinutes.clamp(1, 59)} mnt';
      if (late.inHours < 24) return 'Telat ${late.inHours} jam';
      return 'Telat ${late.inDays} hari';
    }
    final days = dayDiff(due, n);
    if (days == 0) {
      final left = due.difference(n);
      if (left.inMinutes < 60) return '${left.inMinutes.clamp(1, 59)} mnt lagi';
      return '${left.inHours} jam lagi';
    }
    if (days == 1) return 'Besok';
    if (days == 2) return 'Lusa';
    return long ? '$days hari lagi' : '$days hari';
  }

  /// Always the real day and date: "Sel, 2 Des · 00:00" (year added when
  /// it isn't this year). Pair with [countdown] for the relative part.
  static String dateTime(DateTime due, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final pattern = due.year == n.year ? 'EEE, d MMM' : 'EEE, d MMM yyyy';
    return '${DateFormat(pattern, locale).format(due)} · ${DateFormat('HH:mm', locale).format(due)}';
  }

  /// "Hari ini · 23:59", "Besok · 10:00", "Rab, 2 Des · 23:59".
  static String dueText(DateTime due, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final time = DateFormat('HH:mm', locale).format(due);
    final days = dayDiff(due, n);
    final String day;
    if (days == 0) {
      day = 'Hari ini';
    } else if (days == 1) {
      day = 'Besok';
    } else if (days == -1) {
      day = 'Kemarin';
    } else if (due.year == n.year) {
      day = DateFormat('EEE, d MMM', locale).format(due);
    } else {
      day = DateFormat('d MMM yyyy', locale).format(due);
    }
    return '$day · $time';
  }

  /// "baru saja", "5 mnt lalu", "3 jam lalu", "2 hari lalu".
  static String ago(DateTime t, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(t);
    if (d.inMinutes < 1) return 'baru saja';
    if (d.inMinutes < 60) return '${d.inMinutes} mnt lalu';
    if (d.inHours < 24) return '${d.inHours} jam lalu';
    return '${d.inDays} hari lalu';
  }

  /// "Senin, 30 November"
  static String longDate(DateTime d) =>
      DateFormat('EEEE, d MMMM', locale).format(d);

  static String shortDate(DateTime d) =>
      DateFormat('d MMM yyyy', locale).format(d);

  /// "Desember 2026"
  static String monthYear(DateTime d) =>
      DateFormat('MMMM yyyy', locale).format(d);

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String sectionTitle(Urgency u) => switch (u) {
        Urgency.overdue => 'Terlambat',
        Urgency.today => 'Hari ini',
        Urgency.soon => '3 hari ke depan',
        Urgency.later => 'Nanti',
        Urgency.none => 'Tanpa tenggat',
        Urgency.done => 'Selesai',
      };
}
