/// A due date read from text; [hasTime] is false when only a day was given
/// (then [date] is midnight).
typedef DueDate = ({DateTime date, bool hasTime});

const _months = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];
const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// Reads a due date as written in a screenshot ("Jan 16 at 11:59pm",
/// "1/14, 11:59 PM", "next Friday"), or null if there's no date in it.
///
/// Done here rather than by the model, which copies text well but gets
/// date arithmetic wrong. Without a year, the date is the one nearest
/// [now], leaning towards the future: up to two months back (an assignment
/// that's already past), otherwise ahead. Numeric dates are month first.
/// Time zones are ignored.
DueDate? parseDueText(String? text, DateTime now) {
  if (text == null) return null;
  final s = text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  final day = _day(s, now);
  if (day == null) return null;
  final time = _time(s);
  return time == null
      ? (date: day, hasTime: false)
      : (
          date: DateTime(day.year, day.month, day.day, time.$1, time.$2),
          hasTime: true,
        );
}

DateTime? _day(String s, DateTime now) {
  // 2027-01-14
  final iso = RegExp(r'\b(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (iso != null) {
    return _date(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  }

  final month = '(${_months.join('|')})[a-z]*\\.?';
  // January 14th, 2027 (the year must not be the hour of "Jan 14 11:59").
  final monthFirst = RegExp(
    '\\b$month (\\d{1,2})(?:st|nd|rd|th)?\\b(?:,? (\\d{4})\\b)?',
  ).firstMatch(s);
  if (monthFirst != null) {
    return _inYear(
      monthFirst[3],
      _months.indexOf(monthFirst[1]!) + 1,
      int.parse(monthFirst[2]!),
      now,
    );
  }
  // 14 January 2027
  final dayFirst = RegExp(
    '\\b(\\d{1,2})(?:st|nd|rd|th)?(?: of)? $month(?:,? (\\d{4})\\b)?',
  ).firstMatch(s);
  if (dayFirst != null) {
    return _inYear(
      dayFirst[3],
      _months.indexOf(dayFirst[2]!) + 1,
      int.parse(dayFirst[1]!),
      now,
    );
  }
  // 1/14 or 1/14/27
  final numeric = RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?\b')
      .firstMatch(s);
  if (numeric != null) {
    return _inYear(
      numeric[3],
      int.parse(numeric[1]!),
      int.parse(numeric[2]!),
      now,
    );
  }

  DateTime inDays(int n) => DateTime(now.year, now.month, now.day + n);
  if (RegExp(r'\b(today|tonight)\b').hasMatch(s)) return inDays(0);
  if (RegExp(r'\btomorrow\b').hasMatch(s)) return inDays(1);
  // "Friday" is the coming one; "next Friday" is the one in next week
  // (weeks starting Monday).
  final weekday = RegExp('\\b(next )?(${_weekdays.join('|')})(?:[a-z]*day)?\\b')
      .firstMatch(s);
  if (weekday != null) {
    final target = _weekdays.indexOf(weekday[2]!) + 1;
    return weekday[1] != null
        ? inDays(7 - now.weekday + target)
        : inDays((target - now.weekday) % 7);
  }
  return null;
}

/// [month]/[day] in the written [year], or in the likeliest one.
DateTime? _inYear(String? year, int month, int day, DateTime now) {
  if (year != null) {
    final y = int.parse(year);
    return _date(y < 100 ? 2000 + y : y, month, day);
  }
  final earliest = DateTime(now.year, now.month - 2, now.day);
  // Up to 8 years on, for Feb 29.
  for (var y = now.year - 1; y <= now.year + 8; y++) {
    final d = _date(y, month, day);
    if (d != null && !d.isBefore(earliest)) return d;
  }
  return null;
}

/// Null for days that don't exist, like Feb 30.
DateTime? _date(int year, int month, int day) {
  final d = DateTime(year, month, day);
  return d.month == month && d.day == day ? d : null;
}

/// Hour and minute, or null if no time is written.
(int, int)? _time(String s) {
  if (RegExp(r'\b(noon|midday)\b').hasMatch(s)) return (12, 0);
  // Due "at midnight" means the end of that day.
  if (RegExp(r'\bmidnight\b').hasMatch(s)) return (23, 59);
  final m =
      RegExp(r'\b(\d{1,2})(?::(\d{2}))?(?::\d{2})? ?([ap])\.?m\b')
          .firstMatch(s) ??
      RegExp(r'(?<!\d)(\d{1,2}):(\d{2})()').firstMatch(s);
  if (m == null) return null;
  var hour = int.parse(m[1]!);
  final minute = int.parse(m[2] ?? '0');
  final half = m[3];
  if (half == 'p' && hour < 12) hour += 12;
  if (half == 'a' && hour == 12) hour = 0;
  return hour > 23 || minute > 59 ? null : (hour, minute);
}
