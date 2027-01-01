import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/state/investments_controller.dart';
import 'package:finapp/ui/home/home_screen.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:finapp/utils/names.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _today() => DateTime.now().toIso8601String().substring(0, 10);

/// Names are also the ids. Answers like the backend.
class _Server {
  /// Balance and budget amounts of each account.
  Map<String, (String, Map<String, String>)> accounts = {
    'Axis Account': ('1000', {'Food': '500', 'Fuel': '300'}),
    'Cash Wallet': ('200', {'Food': '-50', 'Fuel': '100'}),
  };
  List<String> budgets = ['Food', 'Fuel'];
  List<String> disabledAccounts = [], disabledBudgets = [];
  int drafts = 0;
  List<Map<String, dynamic>> uploads = [];

  /// Id to source.
  Map<String, String> draftList = {};
  List<Map<String, dynamic>> settled = [];
  String? refuse;

  final posts = <(String, dynamic)>[];
  final draftQueries = <Map<String, String>>[];
  final settledQueries = <Map<String, String>>[];

  Map<String, dynamic> tx(String id, {String source = 'manual', String budget = 'Food', String status = 'DRAFT'}) => {
        'id': id, 'version': 1, 'accountId': 'Axis Account', 'amount': '10', 'direction': 'debit', 'status': status,
        'transactionType': 'expense', 'description': id, 'descriptionReadable': id, 'source': source,
        'budgetId': status == 'DRAFT' ? null : budget, 'categoryId': status == 'DRAFT' ? null : 'c-$budget',
        'transactionDate': _today(), 'createdAt': DateTime.now().toUtc().toIso8601String(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };

  late final client = ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    http.Response page(List<Object> list) => ok({'transactions': list, 'nextCursor': null, 'hasMore': false});
    final path = Uri.decodeComponent(request.url.path);
    if (request.method == 'POST') {
      final body = request.body.isEmpty ? null : jsonDecode(request.body);
      posts.add((path, body));
      if (refuse != null) return http.Response(jsonEncode({'error': refuse}), 409);
      final parts = path.split('/');
      final disabled = path.startsWith('/api/budgets/') ? disabledBudgets : disabledAccounts;
      if (path.endsWith('/disable')) disabled.add(parts[3]);
      if (path.endsWith('/enable')) disabled.remove(parts[3]);
      if (path == '/api/statements/reject') uploads.removeWhere((u) => u['jobId'] == body['job_id']);
      if (path == '/api/transactions/drafts/delete') {
        (body['transactionIds'] as List).forEach(draftList.remove);
      }
      return ok({});
    }
    if (path.endsWith('/blockers')) return ok({'draftCount': drafts, 'uploads': uploads});
    switch (path) {
      case '/api/accounts/':
        return ok({
          'accounts': [
            for (final MapEntry(:key, :value) in accounts.entries)
              if (!disabledAccounts.contains(key))
                {
                  'id': key, 'name': key, 'totalBalance': value.$1, 'version': 7,
                  'accountType': key.startsWith('Cash') ? 'cash' : 'bank',
                  'allocations': [
                    for (final e in value.$2.entries)
                      if (!disabledBudgets.contains(e.key))
                        {'budgetId': e.key, 'budgetName': e.key, 'amount': e.value},
                  ],
                },
          ],
          'disabledAccounts': [
            for (final a in disabledAccounts)
              {'id': a, 'name': a, 'accountType': 'bank', 'totalBalance': accounts[a]!.$1, 'disabledAt': '2026-12-01T00:00:00Z'},
          ],
        });
      case '/api/budgets/':
        return ok({
          'budgets': [
            for (final b in budgets)
              if (!disabledBudgets.contains(b))
                {
                  'id': b, 'name': b, 'resetType': 'manual', 'estimated': '0', 'spent': '0',
                  'fundsAvailable': '450', 'version': 1, 'categories': [],
                },
          ],
          'disabledBudgets': [
            for (final b in disabledBudgets)
              {'id': b, 'name': b, 'disabledAt': '2026-12-01T00:00:00Z', 'categories': [{'id': 'c-$b', 'name': 'Snacks'}]},
          ],
        });
      case '/api/transactions/drafts/summary':
        return ok({
          'count': draftList.length,
          'oldestDate': draftList.isEmpty ? null : _today(), 'latestDate': draftList.isEmpty ? null : _today(),
        });
      case '/api/transactions/drafts':
        draftQueries.add(request.url.queryParameters);
        return page([for (final e in draftList.entries) tx(e.key, source: e.value)]);
      case '/api/transactions/settled':
        settledQueries.add(request.url.queryParameters);
        return page(settled);
    }
    return http.Response('not found', 404);
  }));
  late final app = AppController(apiClient: client);

  Future<void> open(WidgetTester tester, {Widget home = const HomeScreen()}) async {
    tester.view.physicalSize = const Size(720, 1546);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.refreshAll();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider(create: (_) => InvestmentsController(apiClient: client)),
      ],
      child: MaterialApp(theme: buildFinappTheme(), home: home),
    ));
    await tester.pumpAndSettle();
  }
}

extension on WidgetTester {
  Future<void> tapOn(Object target, {bool last = false}) async {
    final all = target is Finder ? target : find.text(target as String);
    final f = last ? all.last : all;
    await ensureVisible(f);
    await pumpAndSettle();
    await tap(f);
    await pumpAndSettle();
  }

  Future<void> disableBudget(String name) async {
    await tapOn(name);
    await tapOn(find.byIcon(Icons.edit_outlined).first);
    await tapOn('Disable budget');
  }

  Future<void> disableAccount(int index) async {
    await tapOn(find.text('Accounts').first);
    await tapOn(find.byTooltip('Edit account').at(index));
    await tapOn('Disable account');
  }

  /// Lets the message at the top go.
  Future<void> settle() => pumpAndSettle(const Duration(seconds: 2));
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

void main() {
  late _Server server;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
  });

  group('a budget', () {
    testWidgets('each amount goes within its own account', (tester) async {
      await server.open(tester);
      await tester.disableBudget('Food');
      expect(find.text('Disable Food?'), findsOneWidget);
      expect(_rich('Unallocated: ₹200\uFFFC₹700'), findsOneWidget);
      expect(_rich('Unallocated: ₹150\uFFFC₹100'), findsOneWidget);

      await tester.tapOn('Unallocated', last: true);
      expect(find.text('Cover ₹50 from'), findsOneWidget);
      await tester.tapOn('Fuel', last: true);
      expect(_rich('Fuel: ₹100\uFFFC₹50'), findsOneWidget);

      await tester.tapOn('Disable');
      expect(server.posts.single.$1, '/api/budgets/Food/disable');
      expect(server.posts.single.$2, {
        'moves': [
          {'accountId': 'Axis Account', 'amount': '500', 'budgetId': null},
          {'accountId': 'Cash Wallet', 'amount': '-50', 'budgetId': 'Fuel'},
        ],
      });
      await tester.settle();
      // Back on the list, where it is only behind the grey line
      expect(find.text('Add New Budget'), findsOneWidget);
      expect(find.text('Food'), findsNothing);
      await tester.tapOn('Disabled budgets (1)');
      expect(find.text('Food'), findsOneWidget);
    });

    testWidgets('only a fund with enough can cover it', (tester) async {
      server.accounts['Cash Wallet'] = ('60', {'Food': '-50', 'Fuel': '100'});
      await server.open(tester);
      await tester.disableBudget('Food');
      final disable = find.widgetWithText(FilledButton, 'Disable');
      expect(tester.widget<FilledButton>(disable).onPressed, isNull);
      await tester.tapOn('Choose a budget');
      expect(find.text('Not enough'), findsOneWidget); // Unallocated, ₹10
      await tester.tapOn('Fuel', last: true);
      expect(tester.widget<FilledButton>(disable).onPressed, isNotNull);
    });

    testWidgets('no single one has enough: Adjust Funds', (tester) async {
      server.accounts['Cash Wallet'] = ('10', {'Food': '-50', 'Fuel': '30'});
      await server.open(tester);
      await tester.disableBudget('Food');
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Disable')).onPressed, isNull);
      await tester.tapOn('Adjust Funds');
      expect(find.text('Disable Food?'), findsNothing);
    });

    testWidgets('Unallocated may go below zero with a negative balance', (tester) async {
      server.accounts['Cash Wallet'] = ('-500', {'Food': '-500', 'Fuel': '0'});
      await server.open(tester);
      await tester.disableBudget('Food');
      expect(_rich('Unallocated: ₹0\uFFFC-₹500'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Disable')).onPressed, isNotNull);
    });

    testWidgets('a refusal keeps the sheet open', (tester) async {
      await server.open(tester);
      await tester.disableBudget('Food');
      server.refuse = 'The amounts have changed. Check them and try again.';
      await tester.tap(find.text('Disable'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(server.refuse!), findsOneWidget);
      await tester.settle();
      expect(find.text('Disable Food?'), findsOneWidget);
    });

    testWidgets('not the only one', (tester) async {
      server.budgets = ['Food'];
      await server.open(tester);
      await tester.tapOn('Food');
      await tester.tapOn(find.byIcon(Icons.edit_outlined).first);
      expect(find.text('Disable budget'), findsNothing);
      expect(find.text("Your only budget can't be disabled"), findsOneWidget);
    });
  });

  group('an account', () {
    testWidgets('all in one tap, and back', (tester) async {
      await server.open(tester);
      await tester.disableAccount(0);
      expect(_rich('Unallocated: ₹200\uFFFC₹1,000'), findsOneWidget);
      await tester.tapOn('Move all to Unallocated & Disable');
      expect(server.posts.single.$1, '/api/accounts/Axis Account/disable');
      expect(server.posts.single.$2, {'version': 7});
      await tester.settle();

      expect(find.text('Axis Account'), findsNothing);
      await tester.tapOn('Disabled accounts (1)');
      expect(find.text('₹1,000'), findsOneWidget);
      await tester.tapOn('Enable');
      await tester.settle();
      expect(server.posts.last.$1, '/api/accounts/Axis Account/enable');
      expect(find.text('Disabled accounts (1)'), findsNothing);
      expect(find.text('Axis Account'), findsOneWidget);
    });

    testWidgets('uploads and drafts first', (tester) async {
      server
        ..drafts = 1
        ..draftList = {'Tea': 'manual'}
        ..uploads = [
          {'jobId': 'j1', 'needsReview': true, 'uploadedAt': '2026-04-12T10:00:00Z'},
        ];
      await server.open(tester);
      await tester.disableAccount(0);
      expect(find.textContaining('& Disable'), findsNothing);
      await tester.tapOn('Cancel Upload');
      expect(server.posts.single.$1, '/api/statements/reject');
      expect(server.posts.single.$2, {'job_id': 'j1'});
      expect(find.text('Cancel Upload'), findsNothing);

      await tester.tapOn('View Drafts');
      expect(server.draftQueries.last.toString(), contains('Axis Account'));
      server.drafts = 0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Move all to Unallocated & Disable'), findsOneWidget);
    });

    for (final (index, name, action) in [(0, 'Axis Account', 'Upload Statement'), (1, 'Cash Wallet', 'Add Transaction')]) {
      testWidgets('a negative balance first: $action', (tester) async {
        server.accounts[name] = ('-500', {'Food': '-500'});
        await server.open(tester);
        await tester.disableAccount(index);
        expect(find.text('$name balance is negative.'), findsOneWidget);
        expect(find.textContaining('& Disable'), findsNothing);
        // Not until it settles: the Statement tab has an animation
        await tester.tap(find.widgetWithText(TextButton, action));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(TransactionsScreen), findsOneWidget);
      });
    }

    testWidgets('not the only one', (tester) async {
      server.disabledAccounts = ['Cash Wallet'];
      await server.open(tester);
      await tester.tapOn(find.text('Accounts').first);
      await tester.tapOn(find.byTooltip('Edit account'));
      expect(find.text("Your only account can't be disabled"), findsOneWidget);
    });
  });

  testWidgets('old transactions are view-only, with their names', (tester) async {
    server
      ..disabledBudgets = ['Food']
      ..settled = [
        server.tx('Tea', status: 'SETTLED'),
        server.tx('Petrol', budget: 'Fuel', status: 'SETTLED'),
      ];
    await server.open(tester);
    await tester.tapOn('Disabled budgets (1)');
    await tester.tapOn('View Transactions');
    expect(server.settledQueries.last.toString(), contains('Food'));
    expect(find.text('Food › Snacks'), findsOneWidget);

    await tester.tapOn('Food › Snacks');
    expect(find.text('Food is disabled. Enable it to edit this.'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.tapOn(find.textContaining('Fuel').last);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });

  test('a disabled name is taken too', () {
    expect(nameHint('food', name: 'Food', taken: [], disabled: ['FOOD']).error,
        'Food is disabled. Enable it to use it again.');
  });

  group('drafts', () {
    testWidgets('manual ones are deleted right away', (tester) async {
      server.draftList = {'Tea': 'manual', 'Lunch': 'manual', 'Rent': 'statement'};
      await server.open(tester, home: const TransactionsScreen());
      expect(find.text('Delete'), findsNothing);
      await tester.longPress(find.text('Tea'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);

      // Not with one from a statement
      await tester.tapOn('Rent');
      expect(find.text('Delete'), findsNothing);
      await tester.tapOn('Rent');
      await tester.tapOn('Lunch');
      await tester.tap(find.text('Delete'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('2 drafts deleted'), findsOneWidget);
      await tester.settle();
      expect(server.posts.single.$1, '/api/transactions/drafts/delete');
      expect(server.posts.single.$2, {'transactionIds': ['Tea', 'Lunch']});
      expect(find.text('Tea'), findsNothing);
      expect(find.text('Rent'), findsOneWidget);
    });

    testWidgets('they stay when it fails', (tester) async {
      server
        ..draftList = {'Tea': 'manual'}
        ..refuse = 'no';
      await server.open(tester, home: const TransactionsScreen());
      await tester.longPress(find.text('Tea'));
      await tester.pumpAndSettle();
      await tester.tapOn('Delete');
      await tester.settle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
