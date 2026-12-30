import 'package:finapp/utils/amount_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('exact amounts are not shown one step low', () {
    expect(compactAmount(2300), '2.3k');
    expect(compactAmount(-2300), '-2.3k');
    for (int v = 1000; v < 100000; v += 10) {
      expect(double.parse(compactAmount(v.toDouble()).replaceAll('k', '')), v / 1000);
    }
    for (int v = 100000; v < 10000000; v += 1000) {
      expect(double.parse(compactAmount(v.toDouble()).replaceAll('L', '')), v / 100000);
    }
  });

  test('exact rupees keep every digit', () {
    for (final (paise, text) in [
      (0, '₹0'), (5, '₹0.05'), (99900, '₹999'), (100000, '₹1,000'),
      (19790050, '₹1,97,900.50'), (1234567800, '₹1,23,45,678'), (-50000, '-₹500'),
    ]) {
      expect(exactRupees(paise), text);
    }
  });

  test('still truncates instead of rounding up', () {
    expect(compactAmount(197900), '1.97L');
    expect(compactAmount(1999.99), '1.99k');
    expect(compactAmount(9999999.99), '99.99L');
  });
}
