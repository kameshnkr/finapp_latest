import 'dart:async';
import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/data/models/models.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/budget_detail_screen.dart';
import 'package:finapp/ui/transactions/drafts_page.dart';
import 'package:finapp/ui/transactions/settled_page.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:finapp/ui/widgets/date_filter_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _account(String id, String name) =>
    {'id': id, 'name': name, 'totalBalance': '0', 'version': 1};

Map<String, dynamic> _category(String id, String name) => {
      'id': id, 'name': name, 'estimated': '0', 'spent': '0', 'remaining': '0', 'version': 1,
    };

Map<String, dynamic> _budget(String id, String name, List<Map<String, dynamic>> categories,
        [List<Map<String, dynamic>> archived = const []]) =>
    {
      'id': id, 'name': name, 'estimated': '0', 'spent': '0', 'fundsAvailable': '0', 'version': 1,
      'categories': categories, 'archivedCategories': archived,
    };

final _budgets = [
  _budget('1', 'Monthly Regular', [_category('11', 'Groceries'), _category('12', 'Fuel')],
      [_category('13', 'Cable')]),
  _budget('2', 'A budget with a rather long name that must not overflow', [_category('21', 'Paint')]),
  for (var i = 3; i <= 13; i++) _budget('$i', 'Budget $i', []),
];

Map<String, dynamic> _tx(String id) => {
      'id': id, 'accountId': '1', 'direction': int.parse(id) > 30 ? 'credit' : 'debit', 'amount': '$id.00', 'status': 'settled',
      'transactionType': 'expense', 'version': 1, 'transactionDate': '2020-01-01',
      'source': id == '7' ? 'manual' : 'statement', 'budgetId': '1', 'categoryId': '11',
      'description': 'UPI/$id/CORNER SHOP/BANK REF THAT IS LONG ENOUGH TO WRAP', 'descriptionReadable': 'Shop $id',
      'createdAt': '2020-01-01T00:00:00Z', 'updatedAt': '2020-01-01T00:00:00Z',
    };

/// Answers like the backend. [onSettled] can delay, fail or change a page.
class _Server {
  final settledQueries = <Map<String, String>>[];
  final draftQueries = <Map<String, String>>[];
  List<String> drafts = ['1', '2'];

  /// A second page of drafts. It fails to load when [olderFails].
  List<String>? olderDrafts;
  bool olderFails = false;
  Future<List<String>> Function(Map<String, String> query)? onSettled;
  bool hasMore = false;

  /// Of the first budget. One that is posted moves to its categories.
  List<String> recommended = [];
  final addedCategories = <Map<String, dynamic>>[];
  bool addFails = false;

  /// Dates of the current period of every budget, as the backend sends them.
  String? periodStart, periodEnd;
  String pastSpent = '10.00';

  late final app = AppController(
    apiClient: ApiClient(httpClient: MockClient((request) async {
      final q = request.url.queryParameters;
      http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
      switch (request.url.path) {
        case '/api/accounts/':
          return ok({'accounts': [_account('1', 'Axis'), _account('2', 'HDFC')]});
        case '/api/budgets/':
          return ok({
            'budgets': [
              for (final b in _budgets)
                {
                  ...b, 'periodStart': periodStart, 'periodEnd': periodEnd,
                  if (b['id'] == '1') ...{
                    'categories': [
                      ...b['categories'] as List,
                      for (final c in addedCategories) _category(c['name'] as String, c['name'] as String),
                    ],
                    'recommendedCategories': [
                      for (final name in recommended)
                        {'name': name, 'categoryType': name.startsWith('House') ? 'fixed' : 'variable'},
                    ],
                  },
                },
            ],
          });
        case '/api/budgets/1/categories':
          if (addFails) return http.Response('no', 500);
          final c = jsonDecode(request.body) as Map<String, dynamic>;
          addedCategories.add(c);
          recommended.remove(c['name']);
          return ok({'budgets': []});
        case '/api/budgets/1/periods':
          Map<String, dynamic> period(String id, String? start, String end) => {
                'id': id, 'startDate': start, 'endDate': end, 'estimated': '0', 'spent': pastSpent,
                'fundsAvailable': null,
                'categories': [{..._category('13', 'Cable'), 'spent': pastSpent}],
              };
          return ok({'periods': [
            period('p2', '2020-02-01', '2020-02-29'), period('p1', null, '2020-01-31'),
          ]});
        case '/api/transactions/drafts':
          draftQueries.add(q);
          if (q.containsKey('cursor')) {
            if (olderFails) return http.Response('no', 500);
            return ok({'transactions': olderDrafts!.map(_tx).toList(), 'nextCursor': null, 'hasMore': false});
          }
          return ok({
            'transactions': drafts.map(_tx).toList(),
            'nextCursor': olderDrafts == null ? null : 'older', 'hasMore': olderDrafts != null,
          });
        case '/api/transactions/settled':
          settledQueries.add(q);
          final more = hasMore;
          final ids = await (onSettled?.call(q) ?? Future.value(['1']));
          return ok({
            'transactions': ids.map(_tx).toList(),
            'nextCursor': more ? 'next' : null, 'hasMore': more,
          });
      }
      return http.Response('not found', 404);
    })),
  );

  List<String> get shown => app.settled.map((t) => t.id).toList();
}

int _days(AppController app) => app.rangeTo.difference(app.rangeFrom).inDays;

void main() {
  group('filter state', () {
    test('sends the budget and categories, also when loading more', () async {
      final s = _Server()..hasMore = true;
      await s.app.refreshAll();
      expect(s.settledQueries.last.containsKey('budgetId'), isFalse);
      expect(s.settledQueries.last.containsKey('categoryIds'), isFalse);

      await s.app.applyFilters(
          filter: const TransactionFilter(budgetId: '1', categoryIds: {'11', '12'}));
      await s.app.loadMoreSettled();
      for (final q in s.settledQueries.skip(1)) {
        expect(q['budgetId'], '1');
        expect(q['categoryIds'], '11,12');
      }
      expect(s.settledQueries.last['cursor'], 'next');
      expect(s.shown, ['1', '1']);
    });

    test('a refresh keeps the filters', () async {
      final s = _Server();
      await s.app.applyFilters(
        from: DateTime(2020), to: DateTime(2020, 1, 31, 23, 59, 59),
        filter: const TransactionFilter(budgetId: '1'),
      );
      await s.app.refreshAll();
      expect(s.settledQueries.last['budgetId'], '1');
      expect(s.app.rangeFrom.toLocal(), DateTime(2020));
      expect(s.app.rangeTo.toLocal(), DateTime(2020, 1, 31, 23, 59, 59));
    });

    test('reset brings back the default range, even if only the end differs', () async {
      final s = _Server();
      final yearAgo = DateTime.now().subtract(const Duration(days: 365));
      await s.app.applyFilters(from: yearAgo, to: yearAgo.add(const Duration(days: 30)));
      expect(s.app.isDefaultRange, isFalse);
      await s.app.resetFilters();
      expect(s.app.isDefaultRange, isTrue);
      expect(_days(s.app), 365);

      final requests = s.settledQueries.length;
      await s.app.resetFilters();
      expect(s.settledQueries.length, requests, reason: 'nothing to reset, nothing to load');
    });

    test('a slow older response does not replace a newer one', () async {
      final slow = Completer<List<String>>();
      final s = _Server();
      s.onSettled = (q) => q['budgetId'] == '1' ? slow.future : Future.value(['2']);
      final first = s.app.applyFilters(filter: const TransactionFilter(budgetId: '1'));
      await s.app.applyFilters(filter: const TransactionFilter(budgetId: '2'));
      slow.complete(['1']);
      await first;
      expect(s.shown, ['2']);
      expect(s.app.filter.budgetId, '2');
      expect(s.app.loading, isFalse);
    });

    test('a page loading from before a filter is not added to the filtered list', () async {
      final s = _Server()..hasMore = true;
      await s.app.refreshAll();
      final slow = Completer<List<String>>();
      s.onSettled = (q) => q.containsKey('cursor') ? slow.future : Future.value(['5']);
      final more = s.app.loadMoreSettled();
      await s.app.applyFilters(filter: const TransactionFilter(budgetId: '1'));
      slow.complete(['9']);
      await more;
      expect(s.shown, ['5']);
      expect(s.app.settledPage.isLoadingMore, isFalse);
    });

    test('a failed load keeps the previous filters and list', () async {
      final s = _Server();
      await s.app.applyFilters(filter: const TransactionFilter(budgetId: '1'));
      s.onSettled = (_) => throw Exception('offline');
      await expectLater(
        s.app.applyFilters(filter: const TransactionFilter(budgetId: '2')),
        throwsA(anything),
      );
      expect(s.app.filter.budgetId, '1');
      expect(s.shown, ['1']);
      expect(s.app.loading, isFalse);
    });
  });

  group('filter sheet', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(360 * 3, 760 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    Future<_Server> openWith(WidgetTester tester, _Server s, Widget screen) async {
      await s.app.refreshAll();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: s.app,
        child: MaterialApp(
          theme: buildFinappTheme(),
          home: screen,
        ),
      ));
      await tester.pumpAndSettle();
      return s;
    }

    Future<_Server> open(WidgetTester tester, Widget screen) =>
        openWith(tester, _Server(), screen);

    Future<_Server> openSettled(WidgetTester tester) {
      phone(tester);
      return open(tester, const Scaffold(body: SettledPage()));
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('filters by budget and category, then clears', (tester) async {
      final s = await openSettled(tester);
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      expect(find.text('Pick a budget to choose its categories'), findsOneWidget);

      await tap(tester, find.text('Monthly Regular'));
      expect(find.text('Cable (deleted)'), findsOneWidget);
      await tap(tester, find.text('Groceries'));
      await tap(tester, find.text('Fuel'));
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Apply'));
      expect(s.settledQueries.last['budgetId'], '1');
      expect(s.settledQueries.last['categoryIds'], '11,12');
      expect(find.text('Monthly Regular · 2 categories'), findsOneWidget);

      // Another budget starts without the categories of the previous one
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.textContaining('rather long name').last);
      await tap(tester, find.text('Last Year'));
      s.onSettled = (_) async => [];
      await tap(tester, find.text('Apply'));
      expect(s.settledQueries.last['budgetId'], '2');
      expect(s.settledQueries.last.containsKey('categoryIds'), isFalse);
      expect(find.text('No transactions match these filters'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, find.byTooltip('Clear filters'));
      expect(s.app.filter.isEmpty, isTrue);
      expect(s.app.isDefaultRange, isTrue);
      expect(find.byTooltip('Clear filters'), findsNothing);
    });

    for (final (name, page) in const [('settled', SettledPage()), ('drafts', DraftsPage())]) {
      testWidgets('$name: no filter button on an empty list, unless a filter emptied it', (tester) async {
        phone(tester);
        final s = _Server()
          ..drafts = []
          ..onSettled = (_) async => [];
        await openWith(tester, s, Scaffold(body: page));
        final button = find.byIcon(Icons.filter_alt_rounded);
        expect(button, findsNothing);

        await s.app.applyFilters(filter: const TransactionFilter(accountIds: {'1'}));
        await tester.pumpAndSettle();
        expect(button, findsOneWidget);
        await tap(tester, find.byTooltip('Clear filters'));
        expect(button, findsNothing);
      });
    }

    testWidgets('a long press on a draft starts picking several, with that one', (tester) async {
      phone(tester);
      await open(tester, const Scaffold(body: DraftsPage()));
      Future<void> hold(String draft) async {
        await tester.longPress(find.text(draft));
        await tester.pumpAndSettle();
      }

      await hold('Shop 1');
      expect(find.text('Settle Selected (1)'), findsOneWidget);
      await tap(tester, find.text('Shop 2'));
      expect(find.text('Settle Selected (2)'), findsOneWidget);
      await hold('Shop 2'); // while picking, the same as a tap
      expect(find.text('Settle Selected (1)'), findsOneWidget);

      // Also out of settling a single one
      await tap(tester, find.byIcon(Icons.close_rounded));
      await tap(tester, find.text('Shop 1'));
      expect(find.text('Settle Multiple'), findsNothing);
      await hold('Shop 2');
      expect(find.text('Settle Selected (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('select all is ticked only if tapped, or everything is picked', (tester) async {
      phone(tester);
      final s = _Server()..drafts = ['1', '2', '31'];
      await openWith(tester, s, const Scaffold(body: DraftsPage()));
      Finder box(IconData icon) => find.descendant(
          of: find.widgetWithText(InkWell, 'Select all'), matching: find.byIcon(icon));
      final ticked = box(Icons.check_box_rounded);
      final unticked = box(Icons.check_box_outline_blank_rounded);

      // The only credit: every credit is picked, but nothing says "all"
      await tester.longPress(find.text('Shop 31'));
      await tester.pumpAndSettle();
      expect(unticked, findsOneWidget);
      await tap(tester, find.text('Select all'));
      await tap(tester, find.text('OK'));
      expect(ticked, findsOneWidget);
      expect(find.text('Settle Selected (1)'), findsOneWidget);
      await tap(tester, find.text('Shop 31'));
      expect(unticked, findsOneWidget);

      // Picking by hand after that is not "all" either
      await tap(tester, find.text('Shop 1'));
      await tap(tester, find.text('Shop 2'));
      expect(unticked, findsOneWidget);

      s.drafts = ['1', '2'];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      expect(ticked, findsOneWidget); // now these are all there is
      await tap(tester, find.text('Select all'));
      expect(find.text('Select transactions to settle'), findsOneWidget);
    });

    testWidgets('select all also takes the drafts not loaded yet', (tester) async {
      phone(tester);
      final s = _Server()
        ..drafts = ['2', '3']
        ..olderDrafts = ['1']
        ..olderFails = true;
      await openWith(tester, s, const Scaffold(body: DraftsPage()));
      await tap(tester, find.text('Settle Multiple'));

      await tester.tap(find.text('Select all'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text("Couldn't load all drafts. Please try again."), findsOneWidget);
      expect(find.text('Select transactions to settle'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 2));

      s.olderFails = false;
      await tap(tester, find.text('Select all'));
      expect(find.text('Settle Selected (3)'), findsOneWidget);
      expect(find.text('OK'), findsNothing); // all one direction
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancel changes nothing', (tester) async {
      final s = await openSettled(tester);
      final requests = s.settledQueries.length;
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.text('Unallocated'));
      await tap(tester, find.text('Cancel'));
      expect(s.settledQueries.length, requests);
      expect(s.app.filter.isEmpty, isTrue);
    });

    testWidgets('leaving the screen clears the filters', (tester) async {
      // Default (wide) size: the test font is too wide for the tab titles.
      final s = await open(tester, const TransactionsScreen(initialTab: 2));
      await s.app.applyFilters(filter: const TransactionFilter(budgetId: '1'));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(s.app.filter.isEmpty, isTrue);
      expect(tester.takeException(), isNull);
    });

    for (final (tab, name, towardsNext) in [(2, 'settled', false), (1, 'drafts', true), (1, 'drafts', false)]) {
      testWidgets('$name: a small sideways drag ${towardsNext ? 'left' : 'right'} keeps the filters', (tester) async {
        phone(tester);
        tester.platformDispatcher.textScaleFactorTestValue = 0.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final s = await open(tester, TransactionsScreen(initialTab: tab));
        await s.app.applyFilters(filter: const TransactionFilter(accountIds: {'1'}));
        await tester.pumpAndSettle();
        final requests = s.settledQueries.length;

        // Mostly downwards, from the empty space around a short list
        final finger = await tester.startGesture(const Offset(180, 400));
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(Offset(towardsNext ? -6 : 6, 12));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await finger.up();
        await tester.pumpAndSettle();

        expect(find.byType(tab == 2 ? SettledPage : DraftsPage), findsOneWidget, reason: 'still on the same tab');
        expect(s.app.filter.accountIds, {'1'});
        expect(s.settledQueries.length, requests, reason: 'nothing to reload');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('switching tabs still clears the filters, by tap or swipe', (tester) async {
      phone(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await open(tester, const TransactionsScreen(initialTab: 2));
      Future<void> filter() async {
        await s.app.applyFilters(filter: const TransactionFilter(accountIds: {'1'}));
        await tester.pumpAndSettle();
      }

      await filter();
      await tap(tester, find.text('Drafts'));
      expect(s.app.hasFilters, isFalse);
      expect(s.draftQueries.last.containsKey('accountIds'), isFalse);

      await filter();
      await tester.fling(find.byType(TabBarView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.byType(SettledPage), findsOneWidget);
      expect(find.byType(DraftsPage), findsNothing);
      expect(s.app.hasFilters, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a From date after the To date cannot be applied', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        theme: buildFinappTheme(),
        home: Scaffold(
          body: TransactionFilterSheet(
            accounts: const [],
            budgets: const [],
            initial: (
              range: DateTimeRange(start: DateTime(2024, 1, 10), end: DateTime(2024, 1, 10)),
              filter: const TransactionFilter(),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      bool canApply() => tester
          .widget<ButtonStyleButton>(find.ancestor(
              of: find.text('Apply'), matching: find.bySubtype<ButtonStyleButton>()))
          .enabled;
      expect(canApply(), isTrue);
      final fromDay = find.byType(ListWheelScrollView).first;
      await tester.ensureVisible(fromDay);
      await tester.drag(fromDay, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(find.text('The From date is after the To date'), findsOneWidget);
      expect(canApply(), isFalse);

      await tap(tester, find.text('Last Month'));
      expect(canApply(), isTrue);
    });

    testWidgets('settled: one or more accounts together with a budget', (tester) async {
      final s = await openSettled(tester);
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.text('HDFC'));
      await tap(tester, find.text('Monthly Regular'));
      await tap(tester, find.text('Apply'));
      expect(s.settledQueries.last['accountIds'], '2');
      expect(s.settledQueries.last['budgetId'], '1');
      expect(find.text('HDFC · Monthly Regular'), findsOneWidget);

      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.widgetWithText(ChoiceChip, 'Axis'));
      await tap(tester, find.text('Apply'));
      expect(s.settledQueries.last['accountIds'], '2,1');
      expect(find.text('2 accounts · Monthly Regular'), findsOneWidget);

      // Tapping a picked account again removes it
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.text('HDFC'));
      await tap(tester, find.text('Apply'));
      expect(s.settledQueries.last['accountIds'], '1');
    });

    testWidgets('drafts: account and dates, without budgets', (tester) async {
      phone(tester);
      final s = await open(tester, const Scaffold(body: DraftsPage()));
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      expect(find.text('Budget'), findsNothing);
      await tap(tester, find.text('HDFC'));
      await tap(tester, find.text('Last Year'));
      s.drafts = [];
      await tap(tester, find.text('Apply'));
      expect(s.draftQueries.last['accountIds'], '2');
      expect(s.app.rangeFrom.toLocal(), DateTime(DateTime.now().year - 1));
      expect(find.text('No drafts match these filters'), findsOneWidget);
      expect(find.text('Add Drafts'), findsNothing);
      expect(tester.takeException(), isNull);

      await tap(tester, find.byTooltip('Clear filters'));
      expect(s.draftQueries.last.containsKey('accountIds'), isFalse);
    });

    testWidgets('drafts: a hidden draft does not stay picked for settling', (tester) async {
      phone(tester);
      final s = await open(tester, const Scaffold(body: DraftsPage()));
      await tap(tester, find.text('Settle Multiple'));
      await tap(tester, find.text('Select all'));
      expect(find.text('Settle Selected (2)'), findsOneWidget);

      s.drafts = ['3'];
      await tap(tester, find.byIcon(Icons.filter_alt_rounded));
      await tap(tester, find.text('HDFC'));
      await tap(tester, find.text('Apply'));
      expect(find.text('Select transactions to settle'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drafts: debit and credit cannot be selected together', (tester) async {
      phone(tester);
      // Wider: the test font is too wide for the selected totals.
      tester.view.physicalSize = const Size(420 * 3, 760 * 3);
      final s = _Server()..drafts = ['1', '2', '31', '32'];
      await openWith(tester, s, const Scaffold(body: DraftsPage()));
      final warning = find.text("You can't select debit and credit transactions together");
      Future<void> select(Finder f, {required bool warns, required int selected}) async {
        await tester.tap(f);
        await tester.pump();
        expect(warning, warns ? findsOneWidget : findsNothing);
        expect(
          find.text(selected == 0 ? 'Select transactions to settle' : 'Settle Selected ($selected)'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 2)); // the warning goes away
        await tester.pumpAndSettle();
      }

      await select(find.text('Settle Multiple'), warns: false, selected: 0);
      final all = find.text('Select all');
      final day = find.byType(Checkbox).last; // in the header; all four are on one day

      // Both directions and nothing picked: says which one it takes
      Future<void> selectAll(String direction, int selected) async {
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(find.text("Selecting all $direction transactions, because debits and credits can't be settled together."),
            findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('Settle Selected ($selected)'), findsOneWidget);
      }

      await selectAll('debit', 2); // as many of each: debits
      await select(all, warns: false, selected: 0);

      await select(find.text('Shop 1'), warns: false, selected: 1);
      await select(find.text('Shop 31'), warns: true, selected: 1);
      // Adds the rest of the same direction, then clears them
      await selectAll('debit', 2);
      await select(all, warns: false, selected: 0);

      await select(find.text('Shop 31'), warns: false, selected: 1);
      await select(day, warns: true, selected: 2);
      await select(find.text('Shop 1'), warns: true, selected: 2);
      await select(find.text('Shop 32'), warns: false, selected: 1);
      await select(find.text('Shop 31'), warns: false, selected: 0);
      await select(find.text('Shop 2'), warns: false, selected: 1);
      await select(find.text('Shop 2'), warns: false, selected: 0);

      // A mixed day with nothing picked: the direction with more drafts, or debits
      Future<void> selectDay(String first, List<String> ids) async {
        await tester.tap(day);
        await tester.pump();
        expect(find.text('Mixed entries found, selecting $first first'), findsOneWidget);
        expect(warning, findsNothing);
        expect(find.text('Settle Selected (${ids.length})'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        for (final id in ids) {
          await select(find.text('Shop $id'), warns: false, selected: ids.length - 1);
          await select(find.text('Shop $id'), warns: false, selected: ids.length);
        }
        await select(day, warns: false, selected: 0); // a second tap clears them
      }

      await selectDay('debits', ['1', '2']);
      s.drafts = ['1', '2', '31', '32', '33'];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      await selectDay('credits', ['31', '32', '33']);
      s.drafts = ['1', '2', '3', '31', '32'];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      await selectDay('debits', ['1', '2', '3']);
      expect(tester.takeException(), isNull);
    });

    /// The dates of the last settled request, as local days.
    (DateTime, DateTime) dates(_Server s) {
      DateTime day(String key) =>
          DateUtils.dateOnly(DateTime.parse(s.settledQueries.last[key]!).toLocal());
      return (day('from'), day('to'));
    }

    Future<_Server> openBudget(WidgetTester tester, _Server s) async {
      phone(tester);
      // Smaller text: the test font is much wider than the real one.
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      return openWith(tester, s, BudgetDetailScreen(budgetId: '1', onShowAccounts: () {}));
    }

    testWidgets('budget: recommended categories can be added', (tester) async {
      final s = _Server()..recommended = ['House Rent', 'Milk'];
      await openBudget(tester, s);
      expect(find.text('Milk'), findsNothing, reason: 'closed at first');
      await tap(tester, find.text('Other recommended categories (2)'));
      expect(find.text('Milk'), findsOneWidget);

      s.addFails = true;
      await tap(tester, find.text('Add').last);
      expect(find.text("Couldn't add Milk. Please try again."), findsOneWidget);
      expect(find.text('Other recommended categories (2)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      s.addFails = false;
      await tap(tester, find.text('Add').first);
      expect(s.addedCategories.single,
          {'name': 'House Rent', 'estimated': '0', 'categoryType': 'fixed'});
      expect(find.text('Other recommended categories (1)'), findsOneWidget, reason: 'stays open');
      expect(find.text('House Rent'), findsOneWidget, reason: 'now one of the categories');
      await tester.pump(const Duration(seconds: 4));
      await tap(tester, find.text('Add'));
      expect(find.textContaining('Other recommended categories'), findsNothing);
      expect(find.text('Milk'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('budget: the last category stays, and a new name is previewed', (tester) async {
      phone(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openWith(tester, _Server(), BudgetDetailScreen(budgetId: '2', onShowAccounts: () {}));
      await tap(tester, find.byTooltip('Delete'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('A budget needs at least one category'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));

      await tap(tester, find.text('Edit'));
      expect(find.textContaining('Will be saved as'), findsNothing);
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'goa trip');
      await tester.pumpAndSettle();
      expect(find.text('Will be saved as Goa Trip Budget'), findsOneWidget);
      await tester.enterText(field, 'home renovation');
      await tester.pumpAndSettle();
      expect(find.text('Use up to 20 characters, including "Budget". This has 22.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save Changes')).onPressed, isNull);
      await tester.enterText(field, 'budget 3');
      await tester.pumpAndSettle();
      expect(find.text('You already have Budget 3'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save Changes')).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('budget: a category name can have 20 characters', (tester) async {
      await openBudget(tester, _Server());
      bool enabled(String button) =>
          tester.widget<FilledButton>(find.widgetWithText(FilledButton, button)).onPressed != null;
      await tap(tester, find.byTooltip('Edit').first);
      for (final (name, fits) in [('Registration & Legal', true), ('Activities & Sightseeing', false)]) {
        await tester.enterText(find.byType(TextField).first, name);
        await tester.pumpAndSettle();
        expect(find.text('Use up to 20 characters. This has 24.'), fits ? findsNothing : findsOneWidget);
        expect(enabled('Save'), fits);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('budget: a category opens its transactions of the current period', (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final start = today.subtract(const Duration(days: 5));
      final s = _Server()
        ..periodStart = start.toUtc().toIso8601String()
        ..periodEnd = today.add(const Duration(days: 20)).toUtc().toIso8601String();
      await openBudget(tester, s);
      expect(find.text('View Transactions'), findsNothing);
      await tap(tester, find.text('Groceries'));
      expect(find.text('View Transactions'), findsOneWidget);
      await tap(tester, find.text('Groceries'));
      expect(find.text('View Transactions'), findsNothing);

      await tap(tester, find.text('Groceries'));
      // Nothing of the unfiltered list is shown while the filtered one loads
      final slow = Completer<List<String>>();
      s.onSettled = (_) => slow.future;
      await tester.tap(find.text('View Transactions'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('₹1.00'), findsNothing);
      slow.complete(['2']);
      await tester.pumpAndSettle();
      expect(find.text('− ₹2.00'), findsOneWidget);
      expect(s.settledQueries.last['budgetId'], '1');
      expect(s.settledQueries.last['categoryIds'], '11');
      expect(dates(s), (start, today), reason: 'the period ends later, but today is the last day');
      expect(find.textContaining('Monthly Regular · Groceries · '), findsOneWidget);

      // Cleared by the user, it stays cleared when they come back to the tab
      await tap(tester, find.byTooltip('Clear filters'));
      await tap(tester, find.text('Drafts'));
      await tap(tester, find.text('Settled'));
      expect(s.app.hasFilters, isFalse);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('View Transactions'), findsOneWidget, reason: 'the card is still open');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a category card closes on a tap anywhere else', (tester) async {
      await openBudget(tester, _Server());
      final button = find.text('View Transactions');
      Finder buttonIn(String category) => find.descendant(
          of: find.ancestor(of: find.text(category), matching: find.byType(Card)), matching: button);

      // Another card: that one opens instead, even though it moves up
      await tap(tester, find.text('Groceries'));
      await tap(tester, find.text('Fuel'));
      expect(button, findsOneWidget);
      expect(buttonIn('Fuel'), findsOneWidget);

      // Scrolling keeps it open, an empty spot closes it
      await tester.drag(find.byType(ListView), const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      await tester.tapAt(const Offset(180, 740));
      await tester.pumpAndSettle();
      expect(button, findsNothing);

      // A dialog on top is not "outside"
      await tap(tester, find.text('Groceries'));
      await tap(tester, find.byTooltip('Delete').first);
      await tap(tester, find.text('Cancel'));
      expect(button, findsOneWidget);

      // What is tapped still works
      await tap(tester, find.text('View previous periods'));
      expect(find.text('Previous periods'), findsOneWidget);
      expect(button, findsNothing);

      // Same in the previous periods
      await tap(tester, find.text('February 2020'));
      await tap(tester, find.text('Cable'));
      expect(button, findsOneWidget);
      await tap(tester, find.text('Previous periods'));
      expect(button, findsNothing);
      expect(find.text('Cable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('budget: a period without dates runs from the start until today', (tester) async {
      final s = await openBudget(tester, _Server());
      await tap(tester, find.text('Fuel'));
      await tap(tester, find.text('View Transactions'));
      expect(s.settledQueries.last['categoryIds'], '12');
      expect(dates(s), (DateTime(2020), DateUtils.dateOnly(DateTime.now())));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(s.app.hasFilters, isFalse);
    });

    testWidgets('previous periods: a category opens its transactions of that period', (tester) async {
      final s = await openBudget(tester, _Server());
      await tap(tester, find.text('View previous periods'));
      await tap(tester, find.text('February 2020'));
      await tap(tester, find.text('Cable'));
      await tap(tester, find.text('View Transactions'));
      expect(s.settledQueries.last['budgetId'], '1');
      expect(s.settledQueries.last['categoryIds'], '13');
      expect(dates(s), (DateTime(2020, 2, 1), DateTime(2020, 2, 29)));
      expect(find.text('Monthly Regular · Cable · 1 Feb – 29 Feb 2020'), findsOneWidget);

      // Back on the sheet, still open, with what changed meanwhile
      s.pastSpent = '77.00';
      await tester.pageBack();
      await tester.pumpAndSettle();
      // The reload starts once the screen is gone
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('View Transactions'), findsOneWidget);
      expect(find.text('77'), findsWidgets);

      await tap(tester, find.text('Cable'));
      await tap(tester, find.text('February 2020'));
      await tap(tester, find.text('Until 31 Jan 2020'));
      await tap(tester, find.text('Cable'));
      await tap(tester, find.text('View Transactions'));
      expect(dates(s), (DateTime(2020), DateTime(2020, 1, 31)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the tab labels fit a narrow screen', (tester) async {
      tester.view.physicalSize = const Size(320 * 3, 760 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final s = _Server()..drafts = [for (var i = 1; i <= 30; i++) '$i'];
      await s.app.refreshAll();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: s.app,
        child: MaterialApp(
          theme: buildFinappTheme(),
          home: const TransactionsScreen(initialTab: 2),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in ['Add Draft', 'Drafts', 'Settled']) {
        final text = find.text(label);
        final tab = find.ancestor(of: text, matching: find.byType(Tab));
        expect(tester.getRect(text).right <= tester.getRect(tab).right, isTrue, reason: label);
      }
    });

    testWidgets('settled: a card expands with its details and closes again', (tester) async {
      final s = await openSettled(tester);
      s.onSettled = (_) async => ['1', '2'];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      expect(find.textContaining('UPI/'), findsNothing);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      final arrow = tester.getRect(find.byIcon(Icons.keyboard_arrow_down_rounded).first);

      await tap(tester, find.text('− ₹1.00'));
      expect(tester.getRect(find.byIcon(Icons.keyboard_arrow_up_rounded)), arrow);
      expect(find.textContaining('UPI/1/'), findsOneWidget);
      expect(find.textContaining('UPI/2/'), findsNothing);
      for (final value in ['Shop 1', 'Axis', 'Monthly Regular', 'Groceries']) {
        expect(find.text(value), findsWidgets);
      }
      expect(find.textContaining('from a statement'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, find.text('− ₹1.00'));
      expect(find.textContaining('UPI/'), findsNothing);

      // Only an open card can be edited
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tap(tester, find.text('− ₹1.00'));
      await tap(tester, find.byIcon(Icons.edit_outlined));
      expect(find.text('Editing'), findsOneWidget);
    });

    testWidgets('drafts: the tapped draft shows its details while settling', (tester) async {
      phone(tester);
      // Wider: the test font is too wide for the settle panel's steps.
      tester.view.physicalSize = const Size(420 * 3, 760 * 3);
      final s = _Server()..drafts = [for (var i = 1; i <= 20; i++) '$i'];
      await openWith(tester, s, const Scaffold(body: DraftsPage()));
      expect(find.textContaining('UPI/'), findsNothing);

      // Near the top, where the panel pushes cards out of view
      final listTop = tester.getRect(find.byType(ListView).first).top;
      final name = [for (var i = 1; i <= 20; i++) 'Shop $i'].where((n) {
        final f = find.text(n);
        return f.evaluate().isNotEmpty && tester.getRect(f).top > listTop;
      }).reduce((a, b) =>
          tester.getRect(find.text(a)).top < tester.getRect(find.text(b)).top ? a : b);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      final bankText = find.textContaining('UPI/${name.split(' ').last}/');
      expect(bankText, findsOneWidget);
      await tester.tap(find.text('Expense'));
      await tester.pumpAndSettle();
      final list = tester.getRect(find.byType(ListView).first);
      expect(list.top <= tester.getRect(find.text(name).first).top + 1, isTrue);
      expect(tester.getRect(bankText).bottom <= list.bottom + 1, isTrue);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(name).first);
      await tester.pumpAndSettle();
      expect(find.textContaining('UPI/'), findsNothing);
      expect(find.text('Transfer'), findsNothing, reason: 'the settle panel closes too');

      // And a third tap opens it again
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(bankText, findsOneWidget);
    });

    testWidgets('settled: only labels of a statement transaction can be edited', (tester) async {
      final s = await openSettled(tester);
      await tap(tester, find.text('− ₹1.00'));
      await tap(tester, find.byIcon(Icons.edit_outlined));
      for (final field in ['Amount', 'Direction', 'Account']) {
        expect(find.text(field), findsNothing);
      }
      for (final field in ['Type', 'Budget', 'Category', 'Note']) {
        expect(find.text(field), findsOneWidget);
      }
      expect(find.textContaining('₹1.00'), findsOneWidget);
      await tap(tester, find.text('Expense'));
      expect(find.text('Transfer'), findsWidgets);
      expect(find.text('Expense Refund'), findsNothing, reason: 'it is a debit');
      await tap(tester, find.text('Transfer').last);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Cancel'));

      s.onSettled = (_) async => ['7'];
      await s.app.refreshAll();
      await tester.pumpAndSettle();
      await tap(tester, find.text('− ₹7.00'));
      await tap(tester, find.byIcon(Icons.edit_outlined));
      for (final field in ['Amount', 'Direction', 'Account', 'Type', 'Note']) {
        expect(find.text(field), findsOneWidget);
      }
    });
  });
}
