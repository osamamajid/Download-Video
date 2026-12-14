/// Sizes, times and dates, written the way Arabic readers expect.
library;

String formatBytes(num bytes) {
  if (bytes <= 0) return '0 ب';
  const units = ['ب', 'ك.ب', 'م.ب', 'ج.ب'];
  var value = bytes.toDouble();
  var i = 0;
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024;
    i++;
  }
  final text = value >= 100 || i == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
  return '${text.replaceAll(RegExp(r'\.0$'), '')} ${units[i]}\u200F';
}

/// 75 -> 1:15, 3700 -> 1:01:40
String formatClock(num seconds) {
  final s = seconds.round();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$sec';
  return '$m:$sec';
}

/// A clock with tenths of a second, for the trim screen: 12:04.5
String formatClockFine(double seconds) {
  final tenths = ((seconds * 10).round() % 10);
  return '${formatClock(seconds.floor())}.$tenths';
}

String formatEta(int seconds) {
  if (seconds < 60) return 'باقي $seconds ث';
  if (seconds < 3600) return 'باقي ${(seconds / 60).ceil()} د';
  return 'باقي ${(seconds / 3600).toStringAsFixed(1)} س';
}

String formatDate(DateTime date, {DateTime? now}) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;
  final hm = '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  if (diff == 0) return 'اليوم $hm';
  if (diff == 1) return 'أمس';
  if (diff < 7) return 'قبل $diff أيام';
  return '${date.day}/${date.month}/${date.year}';
}

/// "3 ملفات", "ملف واحد", "11 ملفًا"
String countFiles(int n) {
  if (n == 0) return 'فارغ';
  if (n == 1) return 'ملف واحد';
  if (n == 2) return 'ملفان';
  if (n <= 10) return '$n ملفات';
  return '$n ملفًا';
}

/// Every http(s) link in a piece of text, in order and without repeats.
List<String> extractLinks(String text) {
  final found = RegExp(r'https?://[^\s<>"]+').allMatches(text).map((m) {
    return m.group(0)!.replaceAll(RegExp(r'[.,;:!?)\]»،]+$'), '');
  });
  final seen = <String>{};
  return [for (final l in found) if (seen.add(l)) l];
}
