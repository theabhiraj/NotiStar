const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatTimeHm(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

String formatClock12h(int epochMs, {bool includeSeconds = false}) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final h24 = dt.hour;
  final suffix = h24 >= 12 ? 'PM' : 'AM';
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mm = dt.minute.toString().padLeft(2, '0');
  if (!includeSeconds) return '$h12:$mm $suffix';
  final ss = dt.second.toString().padLeft(2, '0');
  return '$h12:$mm:$ss $suffix';
}

String formatRelativeOrTime(int epochMs, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final diff = current.difference(dt);

  if (diff.inSeconds < 60 && !diff.isNegative) {
    return 'Just now';
  }
  if (diff.inMinutes < 60 && !diff.isNegative) {
    return '${diff.inMinutes}m ago';
  }
  if (_isSameDay(current, dt)) {
    return formatTimeHm(epochMs);
  }
  final yesterday = current.subtract(const Duration(days: 1));
  if (_isSameDay(yesterday, dt)) {
    return 'Yesterday ${formatTimeHm(epochMs)}';
  }
  return '${dt.day} ${_months[dt.month - 1]} ${formatTimeHm(epochMs)}';
}

String formatDayHeader(int epochMs, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  if (_isSameDay(current, dt)) return 'Today';
  final yesterday = current.subtract(const Duration(days: 1));
  if (_isSameDay(yesterday, dt)) return 'Yesterday';
  if (current.year == dt.year) {
    return '${dt.day} ${_months[dt.month - 1]}';
  }
  return '${dt.day} ${_months[dt.month - 1]} ${dt.year}';
}

String formatTimelineDayHeader(int epochMs, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final datePart = '${_months[dt.month - 1]} ${dt.day}';
  if (_isSameDay(current, dt)) return 'Today • $datePart';
  final yesterday = current.subtract(const Duration(days: 1));
  if (_isSameDay(yesterday, dt)) return 'Yesterday • $datePart';
  if (current.year == dt.year) return datePart;
  return '$datePart, ${dt.year}';
}

String formatFullDateTime(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ss = dt.second.toString().padLeft(2, '0');
  return '${dt.day} ${_months[dt.month - 1]} ${dt.year}, ${formatTimeHm(epochMs)}:$ss';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

String formatDurationMs(int durationMs) {
  if (durationMs <= 0) return '0s';
  final totalSeconds = (durationMs / 1000).round();
  if (totalSeconds < 60) return '${totalSeconds}s';
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  return seconds > 0 ? '${minutes}m ${seconds}s' : '${minutes}m';
}

String formatScreenTimeMs(int durationMs) {
  if (durationMs <= 0) return '0m';
  final totalSeconds = durationMs ~/ 1000;
  if (totalSeconds < 60) return '< 1m';
  final totalMinutes = durationMs ~/ 60000;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  return '${minutes}m';
}

bool isSameCalendarDay(int aMs, int bMs) {
  return _isSameDay(
    DateTime.fromMillisecondsSinceEpoch(aMs),
    DateTime.fromMillisecondsSinceEpoch(bMs),
  );
}

bool _isSameDay(DateTime a, DateTime b) {
  return a.year == b.year && a.month == b.month && a.day == b.day;
}
