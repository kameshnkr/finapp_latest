import '../data/models/models.dart';

const _shortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const _fullMonths = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// YYYY-MM-DD for a local calendar day, as the API expects it.
String apiDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// "26 Dec", or "26 Dec 2025" outside the current year.
String shortDate(DateTime d, {DateTime? now}) {
  final year = d.year == (now ?? DateTime.now()).year ? '' : ' ${d.year}';
  return '${d.day} ${_shortMonths[d.month - 1]}$year';
}

/// The month's name when the period is exactly one calendar month, else null.
String? _monthName(DateTime? start, DateTime? end, DateTime now) {
  if (start == null || end == null) return null;
  final lastDay = DateTime(start.year, start.month + 1, 0);
  if (start.day != 1 || end != lastDay) return null;
  final year = start.year == now.year ? '' : ' ${start.year}';
  return '${_fullMonths[start.month - 1]}$year';
}

DateTime? _parse(String? date) => date == null ? null : DateTime.parse(date);

/// Label for a finished period. Dates are YYYY-MM-DD and [endDate] is its last
/// day: "December", "1 Dec – 14 Dec" or "Until 30 Nov".
String periodLabel(String? startDate, String endDate, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final start = _parse(startDate);
  final end = DateTime.parse(endDate);
  final month = _monthName(start, end, today);
  if (month != null) return month;
  if (start == null) return 'Until ${shortDate(end, now: today)}';
  if (start == end) return shortDate(start, now: today);
  return '${shortDate(start, now: today)} – ${shortDate(end, now: today)}';
}

/// Message after settling. Says where transactions went only when some of them
/// didn't land in the current period: "Settled 3 in December, 5 in January".
String settledMessage(List<SettledPeriodDto> periods, {DateTime? now}) {
  if (periods.every((p) => p.isActive == true)) return 'Settled';
  final today = now ?? DateTime.now();

  String place(SettledPeriodDto p) {
    if (p.isActive == null) return "outside this budget's periods";
    final month = _monthName(_parse(p.startDate), _parse(p.endDate), today);
    if (month != null) return 'in $month';
    return p.isActive!
        ? 'in the current period'
        : 'in ${periodLabel(p.startDate, p.endDate!, now: today)}';
  }

  return 'Settled ${periods.map((p) => '${p.count} ${place(p)}').join(', ')}';
}
