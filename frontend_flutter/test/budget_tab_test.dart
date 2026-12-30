import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/budget_detail_screen.dart';
import 'package:finapp/ui/home/budget_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Opens the tab with one budget. [amounts] is what each account has in it.
/// Returns the accounts that were asked to be shown.
Future<List<String?>> _open(
  WidgetTester tester, {
  required Size size,
  required String available,
  required Map<String, String> amounts,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 0.6;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final app = AppController(
      apiClient: ApiClient(httpClient: MockClient((request) async => http.Response(
          jsonEncode(request.url.path == '/api/accounts/'
              ? {
                  'accounts': [
                    for (final e in amounts.entries)
                      {
                        'id': e.key, 'name': e.key, 'totalBalance': '500000', 'version': 1,
                        'allocations': [
                          {'budgetId': 'M', 'budgetName': 'Monthly', 'amount': e.value},
                        ],
                      },
                  ],
                }
              : {
                  'budgets': [
                    {
                      'id': 'M', 'name': 'Monthly', 'resetType': 'manual', 'estimated': '65912.99',
                      'spent': '12345.67', 'fundsAvailable': available,
                      'version': 1, 'categories': [],
                    },
                  ],
                }),
          200))));
  await app.refreshAccountsBudgets();
  final shown = <String?>[];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildFinappTheme(),
      home: Scaffold(body: BudgetTab(onShowAccount: shown.add)),
    ),
  ));
  await tester.pumpAndSettle();
  return shown;
}

void main() {
  testWidgets('a budget card fits on a narrow screen', (tester) async {
    await _open(tester,
        size: const Size(280, 600), available: '-112453.73', amounts: {'HDFC': '-112453.73'});
    expect(tester.takeException(), isNull);
    expect(find.text('-1.12L'), findsOneWidget);
    expect(find.text('1 account'), findsOneWidget);
  });

  group('accounts of a budget', () {
    Future<List<String?>> open(WidgetTester tester) => _open(tester,
        size: const Size(400, 800),
        available: '900.50',
        amounts: {'HDFC': '1000.50', 'Axis': '0.00', 'Wallet': '-100'});

    testWidgets('only the button opens them, the rest opens the budget', (tester) async {
      await open(tester);
      final sheet = find.byType(BottomSheet);
      await tester.tap(find.text('900.50'));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 accounts')); // not Axis, which has nothing
      await tester.pumpAndSettle();
      for (final text in ['Monthly', '₹900.50', 'HDFC', '₹1,000.50', 'Wallet', '-₹100']) {
        expect(find.descendant(of: sheet, matching: find.text(text)), findsOneWidget, reason: text);
      }
      expect(find.text('Axis'), findsNothing);
      expect(find.byType(BudgetDetailScreen), findsNothing);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);

      for (final text in ['Funds Available', 'Monthly', 'Spent']) {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
        expect(find.byType(BudgetDetailScreen), findsOneWidget, reason: text);
        expect(sheet, findsNothing);
        expect(find.text('2 accounts'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('an account opens at its card, the button opens the tab', (tester) async {
      final shown = await open(tester);
      for (final text in ['Wallet', 'Go to Accounts']) {
        await tester.tap(find.text('2 accounts'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
      }
      expect(shown, ['Wallet', null]);
    });
  });
}
