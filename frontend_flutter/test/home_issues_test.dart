import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/data/models/models.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/state/investments_controller.dart';
import 'package:finapp/ui/home/home_issues.dart';
import 'package:finapp/ui/home/home_issues_bar.dart';
import 'package:finapp/ui/home/home_screen.dart';
import 'package:finapp/ui/transactions/add_draft_page.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:finapp/ui/widgets/date_filter_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  bool createdDefaults = false;

  /// Budgets on the Budgets tab, by name.
  List<String> budgets = [];

  late final client = ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/auth/login':
        return ok({'token': 't', 'user': {'id': '1', 'email': 'a@b.c'}, 'createdDefaults': createdDefaults});
      case '/api/accounts/':
        accountLoads++;
        return ok({'accounts': accounts});
      case '/api/budgets/':
        return ok({
          'budgets': [
            for (final b in budgets)
              {
                'id': b, 'name': b, 'resetType': 'manual', 'estimated': '0', 'spent': '0',
                'fundsAvailable': '0', 'version': 1, 'categories': [],
              },
          ],
        });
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

  /// With [wait], until the messages are there.
  Future<void> open(WidgetTester tester, {bool wait = true}) async {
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
    if (!wait) return;
    await tester.pump(const Duration(seconds: 3));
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

    // Each kind: its accounts, the message without its fix, the fix and button
    // without drafts, and what it is about
    final kinds = [
      ([_acc('Union', '-20', {'Food': '-500', 'Fuel': '10'})], 'Union balance is negative.',
          'Upload the latest statement to correct it.', HomeIssueAction.uploadStatement, ('Union', null)),
      ([AccountDto.fromJson(_json('Wallet', '-20', {}, type: 'cash'))], 'Wallet balance is negative.',
          'Add a transaction to correct it.', HomeIssueAction.addTransaction, ('Wallet', null)),
      ([_acc('Union', '100', {'Food': '600'})], 'Union allocations exceed its balance.',
          'Reduce them to match.', HomeIssueAction.fixAllocations, ('Union', null)),
      ([_acc('Union', '100', {'Food': '-500', 'Fuel': '600'})], 'Food is negative in Union.',
          'Adjust funds to fix it.', HomeIssueAction.adjustFunds, (null, 'Food')),
      ([_acc('Union', '100', {'Food': '-500'}), _acc('HDFC', '9', {'Food': '-1'}), _acc('Axis', '9', {'Food': '1'})],
          'Food is negative in 2 accounts.', 'Adjust funds to fix it.', HomeIssueAction.adjustFunds, (null, 'Food')),
    ];
    for (final (accounts, problem, fix, action, about) in kinds) {
      test(problem, () {
        final issue = findHomeIssues(accounts, 0).single;
        expect(issue.message, '$problem $fix');
        expect(issue.action, action);
        expect((issue.accountId, issue.budgetId), about);

        final [drafts, same] = findHomeIssues(accounts, 12);
        expect(drafts.message, '12 drafts pending. Settle them to see your latest balances.');
        expect((drafts.action, drafts.canShow), (HomeIssueAction.settleDrafts, false));
        expect(same.message, '$problem Settling drafts may fix it.');
        expect((same.action, same.canShow), (HomeIssueAction.settleDraftsFirst, true));
        expect((same.accountId, same.budgetId, same.key), (about.$1, about.$2, issue.key));
      });
    }

    test('Show Me only where the button goes somewhere else', () {
      for (final (accounts, _, _, action, _) in kinds) {
        expect(findHomeIssues(accounts, 0).single.canShow,
            action == HomeIssueAction.uploadStatement || action == HomeIssueAction.addTransaction);
      }
    });

    test('the names are kept apart, to be bold', () {
      final text = findHomeIssues([_acc('HDFC', '100', {'HDFC': '-5', 'Fuel': '105'})], 0).single.text;
      expect([for (final p in text) if (p.isName) p.text], ['HDFC', 'HDFC']);
    });

    test('one each, accounts before budgets, largest first', () {
      expect(
        _messages([
          _acc('A', '100', {'Food': '-5', 'Fuel': '105'}),
          _acc('B', '100', {'Rent': '-50', 'Fuel': '150', 'Food': '-10'}),
          _acc('C', '-20', {}),
          _acc('D', '10', {'Fuel': '40'}),
        ], 1).map((m) => m.split('.').first),
        ['1 draft pending', 'D allocations exceed its balance', 'C balance is negative',
          'Rent is negative in B', 'Food is negative in 2 accounts'],
      );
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
      expect(find.textContaining('Settling drafts may fix it'), findsOneWidget);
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

    bool highlighted(WidgetTester tester, String name) =>
        (tester.widget<Card>(find.ancestor(of: find.text(name), matching: find.byType(Card)).first).shape!
                as RoundedRectangleBorder)
            .side.width == 2;
    Future<void> tapAndWait(WidgetTester tester, String button) async {
      await tester.tap(find.text(button).hitTestable());
      // Not pumpAndSettle: the highlight has to be seen before it goes away
      for (var i = 0; i < 18; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('Fix Allocations and Show Me go to the account and highlight it', (tester) async {
      final fine = {for (var i = 0; i < 6; i++) 'Budget $i': '10'};
      final s = _Server()
        ..accounts = [
          for (var i = 0; i < 12; i++) _json('Bank $i', '100', fine),
          _json('HDFC', '100', {'Food': '600'}),
        ];
      await s.open(tester);
      await tester.tap(find.textContaining('allocations exceed')); // the text does nothing
      await tester.pumpAndSettle();
      expect(find.text('Add New Budget'), findsOneWidget);
      expect(find.text('Show Me'), findsNothing);

      await tapAndWait(tester, 'Fix Allocations');
      expect(find.text('Add New Account'), findsOneWidget);
      expect(find.text('HDFC').hitTestable(), findsOneWidget);
      expect(highlighted(tester, 'HDFC'), isTrue);
      expect(highlighted(tester, 'Bank 11'), isFalse);
      // With what to tap in it
      bool marked(Finder within) => tester
          .widgetList<Ink>(find.descendant(of: within, matching: find.byType(Ink)))
          .any((i) => (i.decoration as BoxDecoration?)?.color != null);
      expect(marked(find.ancestor(of: find.text('HDFC'), matching: find.byType(Card))), isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(highlighted(tester, 'HDFC'), isFalse);

      // Again with drafts, from the top of the Accounts tab
      s.draftCount = 2;
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(HomeIssuesBar), const Offset(-500, 0));
      await tester.drag(find.text('Unallocated').hitTestable().first, const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(find.text('HDFC').hitTestable(), findsNothing);
      await tapAndWait(tester, 'Show Me');
      expect(find.text('HDFC').hitTestable(), findsOneWidget);
      expect(highlighted(tester, 'HDFC'), isTrue);
      await tester.pumpAndSettle(const Duration(seconds: 3));
    });

    testWidgets('Adjust Funds and Show Me open the accounts of the budget', (tester) async {
      final s = _Server()
        ..budgets = [for (var i = 0; i < 12; i++) 'Budget $i', 'Food']
        ..accounts = [
          _json('HDFC', '100', {'Food': '-5', 'Fuel': '105'}),
          _json('Axis', '100', {'Food': '50'}),
        ];
      await s.open(tester);
      final sheet = find.byType(BottomSheet);
      Color? tint(String account) => (tester
              .widget<Ink>(find.ancestor(of: find.descendant(of: sheet, matching: find.text(account)), matching: find.byType(Ink)))
              .decoration as BoxDecoration?)
          ?.color;
      for (final (drafts, button) in [(0, 'Adjust Funds'), (1, 'Show Me')]) {
        s.draftCount = drafts;
        await s.app.refreshAll();
        await tester.pumpAndSettle();
        if (drafts > 0) await tester.drag(find.byType(HomeIssuesBar), const Offset(-500, 0));
        await tester.tap(find.text('Accounts')); // also from the other tab
        await tester.pumpAndSettle();

        await tapAndWait(tester, button);
        await tester.pump(const Duration(milliseconds: 300));
        expect(sheet, findsOneWidget, reason: button);
        expect(highlighted(tester, 'Budget 11'), isFalse);
        expect(highlighted(tester, 'Food'), isTrue);
        expect(tint('HDFC'), isNotNull);
        expect(tint('Axis'), isNull);
        await tester.pumpAndSettle(const Duration(seconds: 3));
        await tester.tapAt(const Offset(200, 20));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
      }
    });

    testWidgets('come 3 seconds after the budgets', (tester) async {
      final s = _Server()..draftCount = 1..accounts = [_json('HDFC', '100', {})];
      await s.open(tester, wait: false);
      expect(find.text('Add New Budget'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2500));
      expect(find.byType(HomeIssuesBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(HomeIssuesBar), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a new user is told about the data they start with, until closed', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final s = _Server()..accounts = [_json('HDFC', '0', {})]..createdDefaults = true;
      await s.app.login('a@b.c', '1');
      await s.open(tester, wait: false);
      final message = find.textContaining('pre-created for your reference');
      await tester.pump(const Duration(milliseconds: 2500));
      expect(message, findsNothing, reason: 'only after 3 seconds');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(message, findsOneWidget);

      // Not closed, it is there again after a restart
      final restarted = AppController(apiClient: s.client);
      await restarted.tryRestoreSession();
      expect(restarted.showWelcome, isTrue);

      await tester.tap(find.text('Got It'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeIssuesBar), findsNothing);
      await restarted.tryRestoreSession();
      expect(restarted.showWelcome, isFalse);
      await tester.pump(const Duration(minutes: 11));
      await tester.pumpAndSettle();
      expect(message, findsNothing);

      // Nor for a user who has data already
      s.createdDefaults = false;
      await s.app.login('a@b.c', '1');
      expect(s.app.showWelcome, isFalse);
    });

    testWidgets('dismissed one by one, each for 10 minutes', (tester) async {
      final s = _Server()
        ..accounts = [_json('A', '-9', {}), _json('B', '-8', {}), _json('C', '-7', {})];
      await s.open(tester);
      Future<void> dismiss() async {
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pumpAndSettle();
      }

      // On to the next one, not back to the first
      await tester.drag(find.byType(HomeIssuesBar), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('B balance').hitTestable(), findsOneWidget);
      await dismiss();
      expect(find.textContaining('C balance').hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel('Message 2 of 2'), findsOneWidget);

      await tester.pump(const Duration(minutes: 4));
      await dismiss();
      expect(find.textContaining('A balance').hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Message')), findsNothing);
      await dismiss();
      expect(find.byType(HomeIssuesBar), findsNothing);

      // The same one with another message stays away
      s.draftCount = 1;
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      expect(find.textContaining('1 draft pending'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Message')), findsNothing);

      await tester.pump(const Duration(minutes: 6));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Message 1 of 2'), findsOneWidget); // B again
      await tester.pump(const Duration(minutes: 4));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Message 1 of 4'), findsOneWidget);
    });

    testWidgets('fits a narrow screen with large text and many messages', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = _Server()
        ..draftCount = 1
        ..accounts = [for (var i = 0; i < 9; i++) _json('Bank $i', '-5', {})];
      await s.open(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 0.8; // the test font is about twice as wide
      await tester.pumpAndSettle();
      expect(find.text('1/10'), findsOneWidget);
      await tester.drag(find.byType(HomeIssuesBar), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('2/10'), findsOneWidget);
      final position = tester.getRect(find.text('2/10'));
      expect(position.overlaps(tester.getRect(find.widgetWithText(TextButton, 'Show Me'))), isFalse);
      expect(tester.takeException(), isNull);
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
          find.descendant(of: find.textContaining('allocations exceed'), matching: find.byType(RichText)));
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

    testWidgets('the bar goes away once all is fixed', (tester) async {
      final s = _Server()..accounts = [_json('HDFC', '100', {'Food': '-5', 'Fuel': '105'})];
      await s.open(tester);
      expect(find.byType(HomeIssuesBar), findsOneWidget);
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
      // The statement page, shown first, never stops animating
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(find.text('Manual'));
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
      await tester.pump(const Duration(seconds: 3)); // nothing was loaded before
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
