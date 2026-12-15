/// Display formatting. Pure functions, so every screen shows times and sizes the same way.
String two(int n) => n.toString().padLeft(2, '0');

/// Local wall-clock time, `HH:mm:ss`.
String fmtTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// Local date, `yyyy-MM-dd`.
String fmtDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';

/// Durations: `850 ms`, `4.2 s`, `3 m 05 s`, `2 h 10 m`.
String fmtDuration(int? ms) {
  if (ms == null) return '–';
  if (ms < 1000) return '$ms ms';
  if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)} s';
  final s = ms ~/ 1000;
  if (s < 3600) return '${s ~/ 60} m ${two(s % 60)} s';
  return '${s ~/ 3600} h ${two((s % 3600) ~/ 60)} m';
}

/// File sizes: `512 B`, `3.4 KB`, `1.2 MB`.
String fmtBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1024 * 1024 * 1024) return '${(n / 1048576).toStringAsFixed(1)} MB';
  return '${(n / 1073741824).toStringAsFixed(2)} GB';
}

/// Counts: `999`, `1.2k`, `3.4M`.
String fmtCount(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) return '${(n / 1000).toStringAsFixed(n < 10000 ? 1 : 0)}k';
  return '${(n / 1000000).toStringAsFixed(1)}M';
}

/// "5 s ago", "3 min ago", or the clock time when older than an hour.
String fmtAgo(DateTime at, DateTime now) {
  final s = now.difference(at).inSeconds;
  if (s < 5) return 'just now';
  if (s < 60) return '$s s ago';
  if (s < 3600) return '${s ~/ 60} min ago';
  return fmtTime(at.millisecondsSinceEpoch);
}

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _monthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String prettyDay(String day) {
  final d = DateTime.parse(day);
  return '${_weekdayNames[d.weekday - 1]} ${d.day} ${_monthShort[d.month - 1]} ${d.year}';
}
