import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/budget_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('a budget card fits on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(280, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = AppController(
        apiClient: ApiClient(httpClient: MockClient((request) async => http.Response(
            jsonEncode(request.url.path == '/api/accounts/'
                ? {'accounts': []}
                : {
                    'budgets': [
                      {
                        'id': 'M', 'name': 'Monthly', 'resetType': 'manual', 'estimated': '65912.99',
                        'spent': '12345.67', 'fundsAvailable': '-112453.73', 'allocationCount': 3,
                        'version': 1, 'categories': [],
                      },
                    ],
                  }),
            200))));
    await app.refreshAccountsBudgets();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(theme: buildFinappTheme(), home: const Scaffold(body: BudgetTab())),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('-1.12L'), findsOneWidget);
  });
}
