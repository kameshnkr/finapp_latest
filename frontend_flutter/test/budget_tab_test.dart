import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/budget_detail_screen.dart';
import 'package:finapp/ui/home/budget_tab.dart';
import 'package:finapp/ui/home/move_funds_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Opens the tab with one budget. [amounts] is what each account has in it, and
/// changes with a move. Returns how often the Accounts tab was asked for.
Future<int Function()> _open(
  WidgetTester tester, {
  required Size size,
  required Map<String, String> amounts,
  String balance = '500000',
  String? other, // what another budget has in each account
  String? cash, // the account that is a cash one
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 0.6;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final app = AppController(
      apiClient: ApiClient(httpClient: MockClient((request) async {
        if (request.url.pathSegments.last == 'reallocate') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final account = request.url.pathSegments[2];
          for (final s in body['sources'] as List) {
            amounts[account] =
                '${double.parse(amounts[account]!) - double.parse(s['deductAmount'] as String)}';
          }
          if (body['targetBudgetId'] != null) amounts[account] = body['targetNewAmount'] as String;
          return http.Response('{"success": true}', 200);
        }
        return http.Response(
          jsonEncode(request.url.path == '/api/accounts/'
              ? {
                  'accounts': [
                    for (final e in amounts.entries)
                      {
                        'id': e.key, 'name': e.key, 'totalBalance': balance, 'version': 1,
                        'accountType': e.key == cash ? 'cash' : 'bank',
                        'allocations': [
                          {'budgetId': 'M', 'budgetName': 'Monthly', 'amount': e.value},
                          if (other != null) {'budgetId': 'O', 'budgetName': 'Other', 'amount': other},
                        ],
                      },
                  ],
                }
              : {
                  'budgets': [
                    {
                      'id': 'M', 'name': 'Monthly', 'resetType': 'manual', 'estimated': '65912.99',
                      'spent': '12345.67', 'fundsAvailable': '${amounts.values.fold(0.0, (s, v) => s + double.parse(v))}',
                      'version': 1, 'categories': [],
                    },
                  ],
                }),
          200);
      })));
  await app.refreshAccountsBudgets();
  var shown = 0;
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildFinappTheme(),
      home: Scaffold(body: BudgetTab(budgetToShow: ValueNotifier(null), onShowAccounts: () => shown++)),
    ),
  ));
  await tester.pumpAndSettle();
  return () => shown;
}

void main() {
  testWidgets('a budget card fits on a narrow screen', (tester) async {
    await _open(tester,
        size: const Size(280, 600), amounts: {'HDFC': '-112453.73'});
    expect(tester.takeException(), isNull);
    expect(find.text('-1.12L'), findsOneWidget);
    expect(find.text('1 account'), findsOneWidget);
  });

  group('accounts of a budget', () {
    Future<int Function()> open(WidgetTester tester) => _open(tester,
        size: const Size(400, 800),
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

    const noBalance = 'No accounts have balance, upload statement to update balance';
    Finder inSheet(String text) =>
        find.descendant(of: find.byType(BottomSheet), matching: find.text(text));
    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> move(WidgetTester tester, String amount) async {
      await tester.enterText(find.byType(TextField), amount);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Move ₹$amount'));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      expect(find.byType(MoveFundsScreen), findsNothing);
    }

    testWidgets('Go to Accounts closes them', (tester) async {
      final shown = await open(tester);
      await tap(tester, find.text('2 accounts'));
      await tap(tester, find.text('Go to Accounts'));
      expect(find.byType(BottomSheet), findsNothing);
      expect(shown(), 1);
    });

    testWidgets('the budget itself has the same button', (tester) async {
      final shown = await open(tester);
      await tap(tester, find.text('Spent'));
      expect(find.text('Reallocate Funds'), findsNothing);
      await tap(tester, find.text('2 accounts'));
      await tap(tester, find.text('Adjust').first);
      await move(tester, '500');
      expect(inSheet('₹1,500.50'), findsOneWidget);
      await tester.tapAt(const Offset(200, 200)); // below the success message
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(BudgetDetailScreen), findsOneWidget);
      expect(find.text('1.4k'), findsOneWidget);

      await tap(tester, find.text('2 accounts'));
      await tap(tester, find.text('Go to Accounts'));
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(BudgetDetailScreen), findsNothing);
      expect(shown(), 1);
    });

    testWidgets('adjusting one comes back to the new amounts', (tester) async {
      await open(tester);
      await tap(tester, find.text('2 accounts'));
      await tap(tester, find.text('Wallet')); // the line, not only its button
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Adjust').first);
      expect(tester.widget<MoveFundsScreen>(find.byType(MoveFundsScreen)).budgetId, 'M');
      await move(tester, '500');
      expect(inSheet('₹1,500.50'), findsOneWidget);
      expect(inSheet('₹1,400.50'), findsOneWidget); // the total

      // At zero it stays in the list
      await tap(tester, find.text('Adjust').last);
      await move(tester, '100');
      expect(inSheet('Wallet'), findsOneWidget);
      expect(inSheet('₹0'), findsOneWidget);
    });

    testWidgets('another account can be added, until all are there', (tester) async {
      await open(tester);
      await tap(tester, find.text('2 accounts'));
      await tap(tester, find.text('Add another account'));
      expect(find.text('Adjust from unallocated'), findsOneWidget); // no other budgets
      await tap(tester, find.text('Axis'));
      await move(tester, '250');
      expect(inSheet('Axis'), findsOneWidget);
      expect(inSheet('₹250'), findsOneWidget);
      expect(find.text('Add another account'), findsNothing);
    });

    testWidgets('a budget without any asks for the first', (tester) async {
      await _open(tester, size: const Size(400, 800), amounts: {'HDFC': '0.00', 'Axis': '0'});
      await tap(tester, find.text('Add funds'));
      expect(find.text('No funds allocated, choose accounts to allocate money to this budget'), findsOneWidget);
      expect(find.text('Adjust'), findsNothing);
      await tap(tester, find.text('Choose Account'));
      expect(find.textContaining(' to create or modify accounts'), findsNothing);
      await tap(tester, find.text('HDFC'));
      await move(tester, '300');
      expect(inSheet('HDFC'), findsOneWidget);
      expect(inSheet('₹300'), findsNWidgets(2));
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('1 account'), findsOneWidget);
    });

    for (final (balance, sources) in [
      ('700', 'Adjust from other budgets'),
      ('900', 'Adjust from unallocated or other budgets'),
    ]) {
      testWidgets('an account to add says: $sources', (tester) async {
        await _open(tester,
            size: const Size(400, 800), balance: balance, amounts: {'HDFC': '0'}, other: '700');
        await tap(tester, find.text('Add funds'));
        await tap(tester, find.text('Choose Account'));
        expect(find.text(sources), findsOneWidget);
        // An amount could be taken for the balance
        expect(find.descendant(of: find.byType(BottomSheet).last, matching: find.textContaining('₹')),
            findsNothing);
        await tap(tester, find.text('HDFC'));
        expect(find.byType(MoveFundsScreen), findsOneWidget);
      });
    }

    testWidgets('an account without any money cannot be added', (tester) async {
      await _open(tester, size: const Size(400, 800), balance: '0', amounts: {'HDFC': '0', 'Cash': '0'}, cash: 'Cash');
      await tap(tester, find.text('Add funds'));
      expect(find.text(noBalance), findsOneWidget);
      await tap(tester, find.text('Choose Account'));
      expect(find.text('No balance, upload latest statement'), findsOneWidget);
      expect(find.text('No balance, add a manual transaction'), findsOneWidget);
      expect(find.textContaining(' to create or modify accounts'), findsOneWidget);
      expect(find.textContaining(' to add transactions'), findsOneWidget);
      await tap(tester, find.text('HDFC'));
      expect(find.byType(MoveFundsScreen), findsNothing);
    });

    for (final (balance, amount, text) in [
      ('0', '0', noBalance),
      ('700', '700', 'All funds allocated'),
    ]) {
      testWidgets('nothing unallocated: $text', (tester) async {
        await _open(tester, size: const Size(400, 800), balance: balance, amounts: {'HDFC': amount});
        await tap(tester, find.text('Unallocated'));
        expect(inSheet(text), findsOneWidget);
        expect(inSheet('Not allocated funds'), findsOneWidget);
        expect(find.textContaining(' to add transactions'), text == noBalance ? findsOneWidget : findsNothing);
        expect(find.text('Choose Account'), findsNothing);
        expect(find.text('Go to Accounts'), text == noBalance ? findsNothing : findsOneWidget);
      });
    }

    testWidgets('amounts that add up to zero are still accounts', (tester) async {
      await _open(tester, size: const Size(400, 800), amounts: {'HDFC': '500', 'Axis': '-500'});
      expect(find.text('2 accounts'), findsOneWidget);
      expect(find.text('Add funds'), findsNothing);
    });

    testWidgets('Unallocated has them too, and gives from there', (tester) async {
      await _open(tester,
          size: const Size(400, 800), balance: '1000', amounts: {'HDFC': '400', 'Axis': '1000'});
      await tap(tester, find.text('Unallocated'));
      expect(inSheet('HDFC'), findsOneWidget);
      expect(inSheet('₹600'), findsNWidgets(2));
      expect(inSheet('Axis'), findsNothing); // all of it is in the budget
      expect(find.textContaining('Add another'), findsNothing);
      expect(inSheet('Go to Accounts'), findsOneWidget);
      await tap(tester, find.text('Adjust'));
      expect(find.descendant(of: find.byKey(const ValueKey('from')), matching: find.text('Unallocated')),
          findsOneWidget);
    });
  });
}
