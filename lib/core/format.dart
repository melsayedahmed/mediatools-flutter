/// Numbers for people. Digits are Latin in both languages, as on the website.
abstract final class Fmt {
  /// Keeps "2 KB" in that order inside an Arabic sentence.
  static String ltr(String text) => '\u2066$text\u2069';

  static String size(num bytes) {
    if (bytes < 1000) return '$bytes B';
    if (bytes < 1000 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    final mb = bytes / (1024 * 1024);
    if (mb < 1000) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }

  /// 75 → 1:15, 3675 → 1:01:15. With [tenths], 1:15.5.
  static String time(double seconds, {bool tenths = false}) {
    final all = tenths ? (seconds * 10).round() / 10 : seconds.floorToDouble();
    final h = all ~/ 3600, m = all ~/ 60 % 60;
    final s = all - h * 3600 - m * 60;
    final whole = s.floor();
    final part = tenths ? ((s - whole) * 10).round() : 0;
    final ss = whole.toString().padLeft(2, '0') + (part > 0 ? '.$part' : '');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  /// "90", "1:30", "1:01:30.5" → seconds, or null. Arabic digits work too.
  static double? parseTime(String text) {
    final parts = latinDigits(text).trim().split(':');
    if (parts.length > 3) return null;
    var total = 0.0;
    for (final (i, p) in parts.indexed) {
      final v = double.tryParse(p);
      if (v == null || v < 0 || !v.isFinite || (i > 0 && v >= 60) || (i < parts.length - 1 && p.contains('.'))) return null;
      total = total * 60 + v;
    }
    return total;
  }

  static String latinDigits(String text) => text.replaceAllMapped(RegExp('[٠-٩۰-۹٫]'), (m) {
        final c = m[0]!.codeUnitAt(0);
        return c == 0x66B ? '.' : '${c >= 0x6F0 ? c - 0x6F0 : c - 0x660}';
      });

  /// 2026-12-23, the same in both languages.
  static String date(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  static String number(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}
