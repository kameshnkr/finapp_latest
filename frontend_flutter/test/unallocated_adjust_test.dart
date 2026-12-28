import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/account_edit_sheet.dart';
import 'package:finapp/ui/home/budget_reallocation_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Opens Edit Account and returns the moves sent to the server.
Future<List<Map<String, dynamic>>> _open(
    WidgetTester tester, String balance, Map<String, String> budgets) async {
  tester.platformDispatcher.textScaleFactorTestValue = 0.5;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final moves = <Map<String, dynamic>>[];
  final client = ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/accounts/':
        return ok({
          'accounts': [
            {
              'id': 'A', 'name': 'HDFC', 'totalBalance': balance, 'version': 3,
              'allocations': [
                for (final e in budgets.entries)
                  {'budgetId': e.key, 'budgetName': e.key, 'amount': e.value},
              ],
            },
          ],
        });
      case '/api/budgets/':
        return ok({'budgets': []});
      case '/api/accounts/A':
      case '/api/accounts/A/reallocate':
        moves.add(jsonDecode(request.body) as Map<String, dynamic>);
        return ok({'success': true});
    }
    return http.Response('not found', 404);
  }));
  final app = AppController(apiClient: client);
  await app.refreshAccountsBudgets();
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildFinappTheme(),
      home: const Scaffold(body: AccountEditSheet(accountId: 'A')),
    ),
  ));
  await tester.pumpAndSettle();
  return moves;
}

Finder _inRow(String name, Type type) => find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
    matching: find.byType(type));

Future<void> _adjust(WidgetTester tester, String name) async {
  await tester.tap(find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
      matching: find.text('Adjust')));
  await tester.pumpAndSettle();
}

Finder get _sheet => find.byType(BudgetReallocationSheet);
Finder _button(String label) => find.widgetWithText(FilledButton, label);
bool _enabled(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(_button(label)).onPressed != null;

Future<void> _setTarget(WidgetTester tester, String value) async {
  await tester.enterText(
      find.descendant(of: _sheet, matching: find.byType(TextField)).first, value);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String budget, String value) async {
  await tester.enterText(
      find.descendant(
          of: find.ancestor(
              of: find.descendant(of: _sheet, matching: find.text(budget)),
              matching: find.byType(Row)).first,
          matching: find.byType(TextField)),
      value);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Unallocated can be moved into budgets, also negative ones', (tester) async {
    final moves = await _open(tester, '1000', {'Food': '-50', 'Fuel': '400'});
    expect(find.text('free'), findsNothing);
    await _adjust(tester, 'Unallocated');
    expect(find.text('₹ 650.00'), findsOneWidget);
    await _setTarget(tester, '100');
    expect(find.text('DISTRIBUTE TO'), findsOneWidget);
    // Only as the title: it can't be moved into itself
    expect(find.descendant(of: _sheet, matching: find.text('Unallocated')), findsOneWidget);
    expect(_enabled(tester, 'Allocate ₹550'), isFalse);
    await _enter(tester, 'Food', '500');
    await _enter(tester, 'Fuel', '50');
    await tester.tap(_button('Allocate ₹550'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(moves.single, {
      'targetBudgetId': null,
      'targetNewAmount': '100.00',
      'unallocatedDeductAmount': '0.00',
      'sources': [
        {'budgetId': 'Food', 'deductAmount': '500.00'},
        {'budgetId': 'Fuel', 'deductAmount': '50.00'},
      ],
      'version': 3,
    });
    expect(_sheet, findsNothing);
  });

  testWidgets('Over-allocated is fixed by taking from budgets that have money', (tester) async {
    final moves = await _open(tester, '1000', {'Food': '-50', 'Fuel': '1612.49'});
    expect(find.text('over-spent'), findsNothing);
    await _adjust(tester, 'Over-allocated');
    expect(find.text('₹ -562.49'), findsOneWidget);
    await _setTarget(tester, '0');
    expect(find.text('DEDUCT FROM'), findsOneWidget);
    expect(
        tester.widget<TextField>(find.descendant(
            of: find.ancestor(
                of: find.descendant(of: _sheet, matching: find.text('Food')),
                matching: find.byType(Row)).first,
            matching: find.byType(TextField))).enabled,
        isFalse);
    await _enter(tester, 'Fuel', '562.49');
    await tester.tap(_button('Free ₹562.49 → Unallocated'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(moves.single['targetBudgetId'], isNull);
    expect(moves.single['targetNewAmount'], '0.00');
    expect(moves.single['sources'], [
      {'budgetId': 'Fuel', 'deductAmount': '562.49'},
    ]);
  });

  testWidgets('a fully allocated account starts from 0, not -0', (tester) async {
    await _open(tester, '0.3', {'Food': '0.1', 'Fuel': '0.2'});
    await _adjust(tester, 'Unallocated');
    expect(find.text('₹ 0.00'), findsOneWidget);
    expect(_enabled(tester, 'No Change'), isFalse);
  });

  testWidgets('the balance has no Adjust, and Save only sends the name and type', (tester) async {
    final sent = await _open(tester, '1000', {'Food': '300'});
    expect(find.text('₹ 1000'), findsOneWidget);
    expect(find.text('Adjust'), findsNWidgets(2)); // Unallocated and Food
    await tester.enterText(find.byType(TextField), 'HDFC Salary');
    await tester.tap(find.text('Cash'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change to Cash'));
    await tester.pumpAndSettle();
    expect(sent.single, {'name': 'HDFC Salary', 'accountType': 'cash', 'version': 3});
  });

  testWidgets('no Adjust on Unallocated without budgets', (tester) async {
    await _open(tester, '1000', {});
    expect(_inRow('Unallocated', TextButton), findsNothing);
  });

  testWidgets('adjusting a budget still fills Unallocated in by itself', (tester) async {
    final moves = await _open(tester, '1000', {'Food': '300', 'Fuel': '400'});
    await _adjust(tester, 'Food');
    await _setTarget(tester, '500');
    await tester.tap(_button('Allocate ₹200'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(moves.single['targetBudgetId'], 'Food');
    expect(moves.single['unallocatedDeductAmount'], '200.00');
    expect(moves.single['sources'], isEmpty);
  });
}
