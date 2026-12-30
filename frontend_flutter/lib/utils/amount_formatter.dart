/// Formats a [double] amount into a compact Indian-style string.
///
/// Uses truncation (not rounding) to avoid showing inflated values, e.g.
/// 197900 → "1.97L" instead of "2.0L". Trailing zeros are trimmed for
/// cleaner display: 200000 → "2L", 150000 → "1.5L", 197900 → "1.97L".
String compactAmount(double v) {
  final neg = v < 0;
  final abs = v.abs();
  final sign = neg ? '-' : '';

  if (abs >= 1e7) return '$sign${_fmt(abs / 1e7)}Cr';
  if (abs >= 1e5) return '$sign${_fmt(abs / 1e5)}L';
  if (abs >= 1e3) return '$sign${_fmt(abs / 1e3)}k';
  if (abs == abs.truncateToDouble()) return '$sign${abs.toStringAsFixed(0)}';
  return '$sign${abs.toStringAsFixed(2)}';
}

/// Whole paise, so sums of amounts can be compared exactly.
int toPaise(String amount) => ((double.tryParse(amount) ?? 0) * 100).round();

/// The full amount with Indian grouping, e.g. "-₹1,97,900.50". For screens
/// where [compactAmount] would hide a small change.
String exactRupees(int paise) {
  final abs = paise.abs();
  final digits = (abs ~/ 100).toString();
  final split = digits.length > 3 ? digits.length - 3 : 0;
  final head = digits
      .substring(0, split)
      .replaceAllMapped(RegExp(r'\B(?=(\d{2})+$)'), (_) => ',');
  final fraction = abs % 100;
  return '${paise < 0 ? '-' : ''}₹'
      '${head.isEmpty ? '' : '$head,'}${digits.substring(split)}'
      '${fraction == 0 ? '' : '.${fraction.toString().padLeft(2, '0')}'}';
}

/// Truncates [val] to 2 decimal places and strips trailing zeros.
String _fmt(double val) {
  // The tiny allowance undoes float error: 2.3 * 100 is 229.99999999999997.
  final truncated = (val * 100 + 1e-6).floor() / 100;
  final raw = truncated.toStringAsFixed(2);
  var trimmed = raw.replaceAll(RegExp(r'0+$'), '');
  if (trimmed.endsWith('.')) trimmed = trimmed.substring(0, trimmed.length - 1);
  return trimmed;
}
