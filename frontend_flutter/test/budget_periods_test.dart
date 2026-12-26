import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/models/models.dart';
import 'package:finapp/ui/home/budget_stats.dart';
import 'package:finapp/ui/home/previous_periods_sheet.dart';
import 'package:finapp/utils/period_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SettledPeriodDto _settled(int count, String? start, String? end, bool? active) =>
    SettledPeriodDto(count: count, startDate: start, endDate: end, isActive: active);

void main() {
  final now = DateTime(2027, 1, 5);

  group('periodLabel', () {
    test('names full calendar months', () {
      expect(periodLabel('2027-01-01', '2027-01-31', now: now), 'January');
      expect(periodLabel('2026-12-01', '2026-12-31', now: now), 'December 2026');
      expect(periodLabel('2028-02-01', '2028-02-29', now: now), 'February 2028');
    });
    test('shows dates otherwise', () {
      expect(periodLabel('2027-01-01', '2027-01-14', now: now), '1 Jan – 14 Jan');
      expect(periodLabel('2026-12-10', '2027-01-09', now: now), '10 Dec 2026 – 9 Jan');
      expect(periodLabel(null, '2026-11-30', now: now), 'Until 30 Nov 2026');
      expect(periodLabel('2027-01-02', '2027-01-02', now: now), '2 Jan');
    });
  });

  group('settledMessage', () {
    test('stays short when everything is in the current period', () {
      expect(settledMessage([]), 'Settled');
      expect(settledMessage([_settled(4, '2027-01-01', '2027-01-31', true)]), 'Settled');
    });
    test('names the periods when they differ', () {
      expect(
        settledMessage([
          _settled(3, '2026-12-01', '2026-12-31', false),
          _settled(5, '2027-01-01', '2027-01-31', true),
        ], now: now),
        'Settled 3 in December 2026, 5 in January',
      );
      expect(
        settledMessage([
          _settled(1, '2026-12-01', '2026-12-14', false),
          _settled(2, '2026-12-15', null, true),
        ], now: now),
        'Settled 1 in 1 Dec 2026 – 14 Dec 2026, 2 in the current period',
      );
    });
    test('says when a transaction is outside every period', () {
      expect(
        settledMessage([_settled(1, null, null, null)], now: now),
        "Settled 1 outside this budget's periods",
      );
    });
  });

  testWidgets('previous periods expand to their categories', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final periods = [
      BudgetPeriodDto(
        id: '2',
        startDate: '2020-02-01',
        endDate: '2020-02-29',
        estimated: '3000.00',
        spent: '3500.00',
        fundsAvailable: '-250.00',
        categories: [
          PeriodCategoryDto(name: 'A rather long category name that must not overflow',
              categoryType: 'variable', estimated: '1000.00', spent: '1500.00', remaining: '-500.00'),
          PeriodCategoryDto(name: 'Rent', categoryType: 'fixed', estimated: '2000.00', spent: '2000.00', remaining: '0.00'),
        ],
      ),
      BudgetPeriodDto(
        id: '1',
        startDate: '2020-01-01',
        endDate: '2020-01-31',
        estimated: '0.00',
        spent: '0.00',
        categories: [],
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: buildFinappTheme(),
      home: Scaffold(body: PreviousPeriodsSheet(periods: Future.value(periods))),
    ));
    await tester.pumpAndSettle();

    expect(find.text('February 2020'), findsOneWidget);
    expect(find.text('January 2020'), findsOneWidget);
    expect(find.text('Rent'), findsNothing);

    await tester.tap(find.text('February 2020'));
    await tester.pumpAndSettle();
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('-500'), findsOneWidget);

    // Used % — budget bar (over budget, capped) and one circle per category
    expect(find.text('100%'), findsNWidgets(3));
    // Fixed / variable breakdown: each label also appears on a category badge
    expect(find.text('Fixed'), findsNWidgets(2));
    expect(find.text('Variable'), findsNWidgets(2));
    final breakdown = find.byType(BreakdownSection);
    for (final amount in ['1k', '1.5k']) {
      expect(find.descendant(of: breakdown, matching: find.text(amount)), findsOneWidget);
    }
    expect(find.descendant(of: breakdown, matching: find.text('2k')), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('previous periods: close button closes the sheet', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => PreviousPeriodsSheet(periods: Future.value([])),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Previous periods'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Previous periods'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('previous periods: empty and failed states', (tester) async {
    Future<void> show(Future<List<BudgetPeriodDto>> f) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PreviousPeriodsSheet(key: UniqueKey(), periods: f)),
      ));
      await tester.pumpAndSettle();
    }

    await show(Future.value([]));
    expect(find.text('No previous periods yet'), findsOneWidget);
    await show(Future.delayed(const Duration(milliseconds: 1), () => throw Exception('x')));
    expect(find.text("Couldn't load previous periods"), findsOneWidget);
  });
}
