import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/data/models/models.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/state/investments_controller.dart';
import 'package:finapp/ui/home/home_issues.dart';
import 'package:finapp/ui/home/home_issues_bar.dart';
import 'package:finapp/ui/home/home_screen.dart';
import 'package:finapp/ui/home/move_funds_screen.dart';
import 'package:finapp/ui/transactions/add_draft_page.dart';
import 'package:finapp/ui/transactions/drafts_page.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// [budgets] maps a budget name (also used as its id) to its amount.
Map<String, dynamic> _json(String name, String balance, Map<String, String> budgets,
        {String type = 'bank'}) => {
      'id': name, 'name': name, 'totalBalance': balance, 'version': 1, 'accountType': type,
      'allocations': [
        for (final e in budgets.entries)
          {'budgetId': e.key, 'budgetName': e.key, 'amount': e.value},
      ],
    };

AccountDto _acc(String name, String balance, Map<String, String> budgets) =>
    AccountDto.fromJson(_json(name, balance, budgets));

List<String> _messages(List<AccountDto> accounts, [int drafts = 0]) =>
    findHomeIssues(accounts, drafts).map((i) => i.message).toList();

String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

class _Server {
  List<Map<String, dynamic>> accounts = [];
  int? draftCount = 0; // null = a backend without the summary
  String oldest = _iso(DateTime.now());
  final draftQueries = <Map<String, String>>[];
  int accountLoads = 0;

  late final client = ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/accounts/':
        accountLoads++;
        return ok({'accounts': accounts});
      case '/api/budgets/':
        return ok({'budgets': []});
      case '/api/transactions/drafts/summary':
        if (draftCount == null) break;
        return ok({
          'count': draftCount,
          'oldestDate': draftCount == 0 ? null : oldest,
          'latestDate': draftCount == 0 ? null : _iso(DateTime.now()),
        });
      case '/api/transactions/drafts':
        draftQueries.add(request.url.queryParameters);
        return ok({'transactions': [], 'nextCursor': null, 'hasMore': false});
      case '/api/transactions/settled':
        return ok({'transactions': [], 'nextCursor': null, 'hasMore': false});
    }
    return http.Response('not found', 404);
  }));
  late final app = AppController(apiClient: client);

  Future<void> open(WidgetTester tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider(create: (_) => InvestmentsController(apiClient: client)),
      ],
      child: MaterialApp(theme: buildFinappTheme(), home: const HomeScreen()),
    ));
    await app.refreshAll();
    await tester.pumpAndSettle();
  }
}

void main() {
  group('issues', () {
    test('none when everything is zero or more', () {
      expect(_messages([_acc('HDFC', '100', {'Food': '100', 'Fuel': '0'})]), isEmpty);
      expect(_messages([]), isEmpty);
      // 0.1 + 0.2 is not exactly 0.3 as a double
      expect(_messages([_acc('HDFC', '0.30', {'Food': '0.10', 'Fuel': '0.20'})]), isEmpty);
    });

    test('a negative budget, with where the money can come from', () {
      final issue = findHomeIssues(
          [_acc('HDFC', '100', {'Food': '-500', 'Fuel': '600'})], 0).single;
      expect(issue.message, 'Food is negative (-\u2060₹500) in the HDFC account. Add money from another budget.');
      expect(issue.action, HomeIssueAction.moveFunds);
      expect(issue.budgetId, 'Food');
      expect(_messages([_acc('HDFC', '100', {'Food': '-500'})]),
          ['Food is negative (-\u2060₹500) in the HDFC account. Add money from Unallocated.']);
      expect(_messages([_acc('Union Account', '100', {'Food': '-500'})]),
          ['Food is negative (-\u2060₹500) in the Union Account. Add money from Unallocated.']);
    });

    test('budgets above the balance', () {
      final issue = findHomeIssues([_acc('HDFC', '100', {'Food': '600'})], 0).single;
      expect(issue.message,
          "HDFC's budget allocations exceed its total balance by ₹500. Reduce one to match.");
      expect(issue.action, HomeIssueAction.fixBudgets);
    });

    test('an account below zero hides its other problems', () {
      final issue = findHomeIssues([_acc('HDFC', '-20', {'Food': '-500'})], 0).single;
      expect(issue.message,
          'HDFC balance is negative (-\u2060₹20). Upload the latest statement to correct it.');
      expect(issue.action, HomeIssueAction.uploadStatement);

      final cash = findHomeIssues(
          [AccountDto.fromJson(_json('Wallet', '-20', {}, type: 'cash'))], 0).single;
      expect(cash.message, 'Wallet balance is negative (-\u2060₹20). Add a transaction to correct it.');
      expect(cash.action, HomeIssueAction.addTransaction);
    });

    test('the linked account name is kept apart, even if the budget has the same name', () {
      final text = findHomeIssues(
          [_acc('HDFC', '100', {'HDFC': '-5', 'Fuel': '105'})], 0).single.text;
      expect(text.before, 'HDFC is negative (-\u2060₹5) in the ');
      expect(text.link, 'HDFC');
      expect(text.after, ' account. Add money from another budget.');
    });

    test('largest first', () {
      expect(
        findHomeIssues([
          _acc('A', '100', {'Food': '-5', 'Fuel': '105'}),
          _acc('B', '100', {'Food': '-50', 'Fuel': '150'}),
          _acc('C', '-20', {}),
        ], 0).map((i) => i.account!.name),
        ['B', 'C', 'A'],
      );
    });

    test('with drafts, negatives are one message that also leads to the drafts', () {
      final food = _acc('A', '100', {'Food': '-5', 'Fuel': '105'});
      final issues = findHomeIssues([food], 12);
      expect(issues.map((i) => i.message), [
        '12 drafts pending. Settle them to see your latest balances.',
        'Food is negative (-\u2060₹5) in the A account. Settling drafts may fix this.',
      ]);
      expect(issues.map((i) => i.action), [HomeIssueAction.settleDrafts, HomeIssueAction.settleDraftsFirst]);

      // Several at once link to the one furthest below zero
      for (final (other, link) in [
        (_acc('B', '9', {'Food': '-7', 'Fuel': '16'}), '2 accounts'),
        (_acc('B', '9', {'Fuel': '-7', 'Food': '16'}), '2 budgets'),
        (_acc('B', '-9', {}), '2 balances'),
      ]) {
        final issue = findHomeIssues([food, other], 1).last;
        expect(issue.text.link, link);
        expect(issue.account!.name, 'B');
      }

      expect(_messages([], 1), ['1 draft pending. Settle it to see your latest balances.']);
      expect(_messages([food, _acc('B', '9', {'Food': '-1', 'Fuel': '10'})], 1).last,
          'Food is negative in 2 accounts. Settling drafts may fix this.');
      expect(_messages([food, _acc('B', '9', {'Fuel': '-1', 'Food': '10'})], 1).last,
          '2 budgets are negative. Settling drafts may fix this.');
      expect(_messages([food, _acc('B', '-9', {})], 1).last,
          '2 balances are negative. Settling drafts may fix this.');
    });
  });

  group('dates for Drafts', () {
    DraftSummaryDto summary(DateTime oldest, [DateTime? latest]) => DraftSummaryDto(
        count: 1, oldestDate: _iso(oldest), latestDate: _iso(latest ?? DateTime.now()));
    final now = DateTime.now();

    test('only wider when a draft would be missed', () {
      expect(filtersToShowAllDrafts(null), isNull);
      expect(filtersToShowAllDrafts(DraftSummaryDto(count: 0)), isNull);
      expect(filtersToShowAllDrafts(summary(DateTime(now.year, now.month, now.day - 365))), isNull);
      final old = DateTime(now.year, now.month, now.day - 366);
      expect(filtersToShowAllDrafts(summary(old))!.range!.start, old);
      final future = DateTime(now.year, now.month, now.day + 2);
      expect(filtersToShowAllDrafts(summary(now, future))!.range!.end, future);
    });
  });

  group('home screen', () {
    testWidgets('no bar without issues', (tester) async {
      final s = _Server()..accounts = [_json('HDFC', '100', {'Food': '50'})];
      await s.open(tester);
      expect(find.byType(HomeIssuesBar), findsNothing);
    });

    testWidgets('the Banking / Investments switch fits on a narrow screen', (tester) async {
      tester.view.physicalSize = const Size(280, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _Server().open(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Investments').hitTestable(), findsOneWidget);
    });

    testWidgets('the info next to a balance depends on the account type', (tester) async {
      final s = _Server()..accounts = [_json('HDFC', '100', {}), _json('Wallet', '50', {}, type: 'cash')];
      await s.open(tester);
      await tester.tap(find.text('Accounts'));
      await tester.pumpAndSettle();
      for (final (account, message) in [
        ('HDFC', 'To keep this balance up to date, upload your latest statements and settle the drafts.'),
        ('Wallet', 'To keep this balance up to date, add your transactions and settle the drafts.'),
      ]) {
        expect(find.text(message), findsNothing);
        await tester.tap(find.descendant(
            of: find.ancestor(of: find.text(account), matching: find.byType(Card)),
            matching: find.byIcon(Icons.info_outline_rounded)));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(message), findsOneWidget);
        await tester.tapAt(const Offset(5, 590)); // anywhere else closes it
        await tester.pumpAndSettle();
        expect(find.text(message), findsNothing);
      }
    });

    testWidgets('swipes between messages, on both tabs, and leaves the tab alone', (tester) async {
      final s = _Server()
        ..draftCount = 60
        ..accounts = [_json('HDFC', '100', {'Food': '-5', 'Fuel': '105'})];
      await s.open(tester);
      expect(find.bySemanticsLabel('Message 1 of 2'), findsOneWidget);
      expect(find.text('50+'), findsOneWidget);
      await tester.drag(find.byType(HomeIssuesBar), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Message 2 of 2'), findsOneWidget);
      expect(find.textContaining('Settling drafts may fix this'), findsOneWidget);
      expect(find.text('Settle Drafts First'), findsOneWidget);
      expect(find.text('Add New Budget'), findsOneWidget);

      await tester.tap(find.text('Settle Drafts First'));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Accounts'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeIssuesBar), findsOneWidget);
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeIssuesBar), findsNothing);
    });

    testWidgets('a tapped message goes to its account card and highlights it', (tester) async {
      final fine = {for (var i = 0; i < 6; i++) 'Budget $i': '10'};
      final s = _Server()
        ..draftCount = 2
        ..accounts = [
          for (var i = 0; i < 12; i++) _json('Bank $i', '100', fine),
          _json('HDFC', '100', {'Food': '600'}),
        ];
      await s.open(tester);
      bool highlighted(String name) =>
          (tester.widget<Card>(find.ancestor(of: find.text(name), matching: find.byType(Card))).shape!
                  as RoundedRectangleBorder)
              .side.width == 2;
      Future<void> tapMessage() async {
        await tester.tap(find.textContaining('budget allocations'));
        // The scroll starts once the tab is open. Not pumpAndSettle: the
        // highlight has to be seen before it goes away.
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      // The drafts message names no account: it opens the drafts, as its button does
      await tester.tap(find.textContaining('drafts pending'));
      await tester.pumpAndSettle();
      expect(find.byType(DraftsPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.drag(find.byType(HomeIssuesBar), const Offset(-500, 0));
      await tester.pumpAndSettle();
      await tapMessage();
      expect(find.text('Add New Account'), findsOneWidget);
      expect(find.text('HDFC').hitTestable(), findsOneWidget);
      expect(highlighted('HDFC'), isTrue);
      expect(highlighted('Bank 11'), isFalse);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(highlighted('HDFC'), isFalse);

      // Again, from the top of the Accounts tab
      await tester.drag(find.text('Unallocated').hitTestable().first, const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(find.text('HDFC').hitTestable(), findsNothing);
      await tapMessage();
      expect(find.text('HDFC').hitTestable(), findsOneWidget);
      expect(highlighted('HDFC'), isTrue);
      await tester.pumpAndSettle(const Duration(seconds: 3));
    });

    testWidgets('grows so that a long message is never cut off', (tester) async {
      final s = _Server()..accounts = [_json('A rather long account name', '100', {'Food': '600'})];
      await s.open(tester);
      double height() => tester.getSize(find.byType(HomeIssuesBar)).height;
      final before = height();
      tester.platformDispatcher.textScaleFactorTestValue = 0.8;
      await tester.pumpAndSettle();
      expect(height(), greaterThan(before));
      final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.textContaining('budget allocations'), matching: find.byType(RichText)));
      expect(text.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Settle Drafts opens Drafts wide enough for old drafts', (tester) async {
      final s = _Server()
        ..draftCount = 1
        ..oldest = '2023-05-06';
      await s.open(tester);
      await tester.tap(find.text('Settle Drafts'));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      expect(DateTime.parse(s.draftQueries.last['from']!).toLocal(), DateTime(2023, 5, 6));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(s.app.isDefaultRange, isTrue);
    });

    testWidgets('each button opens its own screen', (tester) async {
      final s = _Server()..accounts = [_json('HDFC', '100', {'Food': '-5', 'Fuel': '105'})];
      await s.open(tester);
      await tester.tap(find.text('Adjust Funds'));
      await tester.pumpAndSettle();
      expect(tester.widget<MoveFundsScreen>(find.byType(MoveFundsScreen)).budgetId, 'Food');
      await tester.pageBack();
      await tester.pumpAndSettle();

      s.accounts = [_json('HDFC', '100', {'Food': '600'})];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fix Budgets'));
      await tester.pumpAndSettle();
      expect(find.byType(MoveFundsScreen), findsOneWidget);
      // Only the budget to take it from is left to pick
      expect(find.widgetWithText(FilledButton, 'Move ₹500'), findsOneWidget);
      expect(find.text('Select'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      s.accounts = [_json('HDFC', '1', {})];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      expect(find.byType(HomeIssuesBar), findsNothing);
    });

    testWidgets('Add Transaction opens Add Draft with the account selected, once', (tester) async {
      tester.view.physicalSize = const Size(400, 800); // the numpad needs a phone's height
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = _Server()..accounts = [_json('Union', '50', {}, type: 'cash'), _json('HDFC', '-300', {}, type: 'cash')];
      await s.open(tester);
      await tester.tap(find.text('Add Transaction'));
      await tester.pumpAndSettle();
      expect(find.byType(AddDraftPage), findsOneWidget);
      expect(find.text('HDFC'), findsOneWidget);

      Future<void> enterAmount() async {
        await tester.tap(find.text('3'));
        await tester.pump();
        await tester.tap(find.text('Credited'));
        await tester.pumpAndSettle();
      }

      await enterAmount();
      expect(find.text('Select Account'), findsNothing);
      expect(find.text('Add a note'), findsOneWidget);

      // Coming back from another tab starts fresh
      await tester.tap(find.text('Settled'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Draft'));
      await tester.pumpAndSettle();
      expect(find.text('HDFC'), findsNothing);
      await enterAmount();
      expect(find.text('Select Account'), findsOneWidget);
    });

    testWidgets('Add Draft fits a short screen, where the accounts scroll', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = _Server()
        ..accounts = [
          for (var i = 1; i <= 6; i++) _json('Cash $i', '50', {}, type: 'cash'),
          _json('HDFC', '100', {}),
        ];
      await s.open(tester);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.tap(find.text('Credited'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('Cash 6').hitTestable(), findsNothing);
      await tester.ensureVisible(find.text('Cash 6'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash 6'));
      await tester.pumpAndSettle();
      expect(find.text('Add a note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('notices drafts added elsewhere, reloading only then', (tester) async {
      final s = _Server();
      await s.open(tester);
      final loads = s.accountLoads;
      await tester.tap(find.text('Accounts'));
      await tester.pumpAndSettle();
      expect(s.accountLoads, loads);

      s.draftCount = 3;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('3 drafts pending'), findsOneWidget);
      expect(s.accountLoads, loads + 1);
    });

    testWidgets('works with a backend that has no summary yet', (tester) async {
      final s = _Server()..draftCount = null;
      await s.open(tester);
      expect(find.byType(HomeIssuesBar), findsNothing);
      expect(s.app.draftCount, 0);
    });
  });
}
