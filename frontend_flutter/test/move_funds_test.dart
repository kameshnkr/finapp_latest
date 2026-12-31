import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/account_edit_sheet.dart';
import 'package:finapp/ui/home/accounts_tab.dart';
import 'package:finapp/ui/home/move_funds_screen.dart';
import 'package:finapp/ui/widgets/account_type_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// A server with one account. A move is applied, unless [failWith] is set.
class _Server {
  _Server(this.balance, this.budgets);

  String balance;

  /// Budget name (also its id) to its amount.
  Map<String, String> budgets;
  int version = 3;
  int? failWith;
  final sent = <Map<String, dynamic>>[];

  late final app = AppController(
      apiClient: ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/accounts/':
        return ok({
          'accounts': [
            {
              'id': 'A', 'name': 'HDFC', 'totalBalance': balance, 'version': version,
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
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return ok({});
      case '/api/accounts/A/reallocate':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sent.add(body);
        if (failWith != null) return http.Response('{"error":"Refused"}', failWith!);
        void add(String id, double v) =>
            budgets[id] = (double.parse(budgets[id]!) + v).toStringAsFixed(2);
        for (final s in body['sources'] as List) {
          add(s['budgetId'] as String, -double.parse(s['deductAmount'] as String));
        }
        if (body['targetBudgetId'] != null) {
          budgets[body['targetBudgetId'] as String] = body['targetNewAmount'] as String;
        }
        version++;
        return ok({'success': true});
    }
    return http.Response('not found', 404);
  })));

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.refreshAccountsBudgets();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(theme: buildFinappTheme(), home: Scaffold(body: screen)),
    ));
    await tester.pumpAndSettle();
  }

  /// Opens the accounts and taps [name] on the card.
  Future<void> openFor(WidgetTester tester, String name) async {
    await open(tester, AccountsTab(accountToShow: ValueNotifier(null)));
    await _tap(tester, find.text(name));
    expect(find.byType(MoveFundsScreen), findsOneWidget);
  }
}

const _edit = AccountEditSheet(accountId: 'A');

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _side(String key) => find.byKey(ValueKey(key));

/// One side: its name, then "current → after" as far as they are shown.
List<String> _texts(WidgetTester tester, String key) {
  final [name, ...amounts] = tester
      .widgetList<Text>(find.descendant(of: _side(key), matching: find.byType(Text)))
      .map((t) => t.data ?? t.textSpan!.toPlainText())
      .where((t) => !const [' ', 'Current:', 'After:'].contains(t))
      .toList();
  return [name, if (amounts.isNotEmpty) amounts.join(' → ')];
}

Future<void> _enter(WidgetTester tester, String amount) async {
  await tester.enterText(find.byType(TextField).last, amount);
  await tester.pumpAndSettle();
}

String _amount(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

FilledButton _button(WidgetTester tester) => tester.widget(find.byType(FilledButton));

/// Picks [name] in the open picker, where it comes after the ones on the form.
Future<void> _pick(WidgetTester tester, String key, String name) async {
  await _tap(tester, find.descendant(of: _side(key), matching: find.byType(InkWell)));
  await _tap(tester, find.descendant(of: find.byType(BottomSheet), matching: find.text(name)));
}

Future<void> _move(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(FilledButton, label));
  await tester.pumpAndSettle(const Duration(seconds: 3));
}

void main() {
  group('prefill', () {
    for (final (what, budgets, tapped, from, to, amount) in [
      ('a budget is filled from Unallocated', {'Food': '300'}, 'Food', 'Unallocated', 'Food', ''),
      ('nothing unallocated', {'Food': '300', 'Fuel': '700'}, 'Food', 'Select', 'Food', ''),
      ('Unallocated covers a negative budget', {'Food': '-50', 'Fuel': '1000'}, 'Food', 'Unallocated', 'Food', ''),
      ('Unallocated does not cover it', {'Food': '-50', 'Fuel': '1049'}, 'Food', 'Select', 'Food', ''),
      ('Unallocated with money', {'Food': '300'}, 'Unallocated', 'Unallocated', 'Select', ''),
      ('Unallocated without money', {'Food': '1000'}, 'Unallocated', 'Select', 'Unallocated', ''),
      ('over-allocated', {'Food': '1562.49'}, 'Unallocated', 'Select', 'Unallocated', '562.49'),
    ]) {
      testWidgets(what, (tester) async {
        await _Server('1000', budgets).openFor(tester, tapped);
        expect(_texts(tester, 'from').first, from);
        expect(_texts(tester, 'to').first, to);
        expect(_amount(tester), amount);
        // The keyboard is only open when the amount is what is missing
        expect(tester.testTextInput.isVisible, from != 'Select' && to != 'Select');
      });
    }
  });

  testWidgets('the card lists Unallocated first, exactly 0 when all is allocated', (tester) async {
    final s = _Server('0.3', {'Food': '0.1', 'Fuel': '0.2'});
    await s.open(tester, AccountsTab(accountToShow: ValueNotifier(null)));
    double y(String text) => tester.getCenter(find.text(text)).dy;
    expect(y('Unallocated'), lessThan(y('Food')));
    expect(find.text('0'), findsOneWidget);
    expect(find.textContaining('Allocated'), findsNothing);
  });

  testWidgets('moves from Unallocated, showing the exact result first', (tester) async {
    final s = _Server('200900', {'Food': '3000', 'Fuel': '0'});
    await s.openFor(tester, 'Food');
    expect(find.text('HDFC'), findsOneWidget);
    expect(_button(tester).onPressed, isNull);
    await _enter(tester, '200');
    expect(_texts(tester, 'from'), ['Unallocated', '₹1,97,900 → ₹1,97,700']);
    expect(_texts(tester, 'to'), ['Food', '₹3,000 → ₹3,200']);
    double x(String text) => tester.getTopLeft(find.text(text)).dx;
    expect(x('₹1,97,900'), x('₹1,97,700'));
    expect(x('₹3,000'), x('₹3,200'));
    await _move(tester, 'Move ₹200');
    expect(s.sent.single, {
      'targetBudgetId': 'Food', 'targetNewAmount': '3200.00',
      'unallocatedDeductAmount': '200.00', 'sources': [], 'version': 3,
    });
    expect(find.byType(MoveFundsScreen), findsNothing);
    expect(find.text('3.2k'), findsOneWidget);
  });

  testWidgets('with an amount, the side still to be picked is red', (tester) async {
    bool isRed(String text) =>
        tester.widget<Text>(find.text(text)).style?.color == AppColors.loss;
    await _Server('1000', {'Food': '300', 'Fuel': '700'}).openFor(tester, 'Food');
    expect(isRed('Select'), isFalse);
    await _enter(tester, '200');
    expect(isRed('Select'), isTrue);
    await _enter(tester, '');
    expect(isRed('Select'), isFalse);
    await _enter(tester, '200');
    await _tap(tester, find.text('Select'));
    await _tap(tester, find.descendant(of: find.byType(BottomSheet), matching: find.text('Fuel')));
    expect(isRed('Fuel'), isFalse);
    expect(_button(tester).onPressed, isNotNull);
  });

  testWidgets('the same for To', (tester) async {
    await _Server('1000', {'Food': '300'}).openFor(tester, 'Unallocated');
    await _enter(tester, '200');
    expect(
      tester.widget<Text>(find.descendant(of: _side('to'), matching: find.text('Select'))).style?.color,
      AppColors.loss,
    );
  });

  testWidgets('moves between budgets, covering only part of a negative one', (tester) async {
    final s = _Server('1000', {'Food': '-500', 'Fuel': '1500'});
    await s.openFor(tester, 'Food');
    await _pick(tester, 'from', 'Fuel');
    await _enter(tester, '200');
    expect(_texts(tester, 'to').last, '-₹500 → -₹300');
    await _move(tester, 'Move ₹200');
    expect(s.sent.single, {
      'targetBudgetId': 'Food', 'targetNewAmount': '-300.00', 'unallocatedDeductAmount': '0.00',
      'sources': [{'budgetId': 'Fuel', 'deductAmount': '200.00'}], 'version': 3,
    });
  });

  testWidgets('nothing moves on the screen when a budget is picked', (tester) async {
    await _Server('700', {'Food': '0', 'Fuel': '700'}).openFor(tester, 'Food');
    double y(Finder f) => tester.getTopLeft(f).dy;
    final before = [y(find.text('Swap')), y(_side('to')), y(find.text('Amount'))];
    await _pick(tester, 'from', 'Fuel');
    expect([y(find.text('Swap')), y(_side('to')), y(find.text('Amount'))], before);
    await _enter(tester, '200');
    expect(_texts(tester, 'to').last, '₹0 → ₹200');
    expect([y(find.text('Swap')), y(_side('to')), y(find.text('Amount'))], before);
  });

  testWidgets('From and To are side by side, also with large text', (tester) async {
    await _Server('1000', {'Home Renovation Budget': '300'}).openFor(tester, 'Home Renovation Budget');
    tester.view.physicalSize = const Size(360, 800);
    for (final scale in [0.5, 0.8]) { // the test font is about twice as wide
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      final from = tester.getRect(_side('from')), to = tester.getRect(_side('to'));
      expect(from.top, to.top);
      expect(from.width, to.width);
      expect(from.right, lessThan(to.left));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('with the keyboard open on a short screen, the account and the note stay visible', (tester) async {
    // Negative as well, for everything there can be below the amount
    final s = _Server('1950', {'Food': '-50', 'Fuel': '1500'});
    await s.openFor(tester, 'Food');
    tester.view.physicalSize = const Size(360, 520);
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    await tester.pumpAndSettle();
    await _enter(tester, '900');
    for (final text in ['HDFC', 'Only ₹500 available', 'Move ₹900']) {
      expect(find.text(text).hitTestable(), findsOneWidget, reason: text);
    }
    expect(find.textContaining('Need more?').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('a card with many budgets', () {
    List<String> shown(WidgetTester tester) => [
          for (final t in tester.widgetList<Text>(find.textContaining(RegExp(r'^B\d$')))) t.data!,
        ];

    testWidgets('shows 4, and the rest on View more', (tester) async {
      await _Server('1000', {'B1': '0', 'B2': '10', 'B3': '0', 'B4': '10', 'B5': '10', 'B6': '-5'})
          .open(tester, AccountsTab(accountToShow: ValueNotifier(null)));
      // The negative one and those with money, in their usual order
      expect(shown(tester), ['B2', 'B4', 'B5', 'B6']);
      expect(find.text('Unallocated'), findsOneWidget);
      await _tap(tester, find.text('View 2 more'));
      expect(shown(tester), ['B1', 'B2', 'B3', 'B4', 'B5', 'B6']);
      await _tap(tester, find.text('View less'));
      expect(shown(tester), hasLength(4));
    });

    testWidgets('stays closed when it was gone to', (tester) async {
      final show = ValueNotifier<String?>(null);
      await _Server('1000', {for (var i = 1; i < 7; i++) 'B$i': '10'})
          .open(tester, AccountsTab(accountToShow: show));
      show.value = 'A';
      await tester.pumpAndSettle(const Duration(seconds: 3));
      expect(show.value, isNull);
      expect(shown(tester), hasLength(4));
    });

    testWidgets('has no View more with only 4', (tester) async {
      await _Server('1000', {for (var i = 1; i < 5; i++) 'B$i': '0'})
          .open(tester, AccountsTab(accountToShow: ValueNotifier(null)));
      expect(shown(tester), hasLength(4));
      expect(find.textContaining('View'), findsNothing);
    });
  });

  testWidgets('moves into Unallocated', (tester) async {
    final s = _Server('1000', {'Food': '-50', 'Fuel': '1612.49'});
    await s.openFor(tester, 'Unallocated');
    await _pick(tester, 'from', 'Fuel');
    await _move(tester, 'Move ₹562.49');
    expect(s.sent.single, {
      'targetBudgetId': null, 'targetNewAmount': '0.00', 'unallocatedDeductAmount': '0.00',
      'sources': [{'budgetId': 'Fuel', 'deductAmount': '562.49'}], 'version': 3,
    });
  });

  testWidgets('From only offers what has money, a short one with a note', (tester) async {
    await _Server('1000', {'Food': '-100', 'Fuel': '400', 'Rent': '0', 'Trip': '700'})
        .openFor(tester, 'Food');
    await _enter(tester, '500');
    await _tap(tester, find.descendant(of: _side('from'), matching: find.byType(InkWell)));
    final sheet = find.byType(BottomSheet);
    Finder inSheet(String t) => find.descendant(of: sheet, matching: find.text(t));
    expect(inSheet('Selected as To'), findsOneWidget);
    expect(inSheet('Nothing to move'), findsNWidgets(2)); // Unallocated and Rent
    expect(inSheet('Only ₹400 here'), findsOneWidget);
    await _tap(tester, inSheet('Rent'));
    expect(sheet, findsOneWidget); // can't be picked
    await _tap(tester, inSheet('Fuel'));

    expect(find.text('Only ₹400 available'), findsOneWidget);
    expect(_texts(tester, 'from').last, '₹400');
    expect(_button(tester).onPressed, isNull);
    await _tap(tester, find.text('Cover negative ₹100'));
    expect(_amount(tester), '100');
    expect(find.textContaining('Use'), findsNothing); // only when it is too much
    await _enter(tester, '500');
    await _tap(tester, find.text('Use ₹400'));
    expect(_amount(tester), '400');
    expect(_button(tester).onPressed, isNotNull);
  });

  group('when From has too little', () {
    const another = 'Need more? Choose another From budget, or make multiple transfers.';
    const several = 'Need more? Make multiple transfers from different budgets.';
    for (final (what, budgets, from, covers, note) in [
      ('another budget has enough', {'Food': '-500', 'Fuel': '400', 'Trip': '1100'}, 'Fuel', false, another),
      ('no budget has enough', {'Food': '-1500', 'Fuel': '1200', 'Trip': '1300'}, 'Fuel', false, several),
      ('it was not picked yet, and none has enough', {'Food': '-1500', 'Fuel': '1200', 'Trip': '1300'}, null, false, several),
      ('nothing else has money', {'Food': '-500', 'Fuel': '400'}, 'Fuel', false, null),
      ('it has enough after all', {'Food': '-500', 'Fuel': '400', 'Trip': '1100'}, 'Trip', true, null),
    ]) {
      testWidgets(what, (tester) async {
        final left = budgets.values.fold(0.0, (s, v) => s + double.parse(v));
        await _Server('$left', budgets).openFor(tester, 'Food');
        if (from != null) await _pick(tester, 'from', from);
        expect(find.textContaining('Cover negative'), covers ? findsOneWidget : findsNothing);
        expect(find.textContaining('Need more?'), note == null ? findsNothing : findsOneWidget);
        if (note != null) expect(find.text(note), findsOneWidget);
      });
    }

    testWidgets('also for an entered amount', (tester) async {
      await _Server('2000', {'Food': '0', 'Fuel': '1500'}).openFor(tester, 'Food');
      expect(find.textContaining('Need more?'), findsNothing);
      await _enter(tester, '900');
      expect(find.text('Only ₹500 available'), findsOneWidget);
      expect(find.text(another), findsOneWidget);
      await _enter(tester, '1800');
      expect(find.text(several), findsOneWidget);
    });
  });

  testWidgets('swap, but not when To has nothing to give', (tester) async {
    await _Server('1000', {'Food': '300', 'Fuel': '0'}).openFor(tester, 'Food');
    await _tap(tester, find.text('Swap'));
    expect(_texts(tester, 'from').first, 'Food');
    expect(_texts(tester, 'to').first, 'Unallocated');
    await _pick(tester, 'to', 'Fuel');
    expect(tester.widget<ButtonStyleButton>(find.ancestor(
        of: find.text('Swap'), matching: find.bySubtype<ButtonStyleButton>())).onPressed, isNull);
  });

  group('calculator', () {
    Future<_Server> open(WidgetTester tester, String target) async {
      final s = _Server('20000', {'Food': '3000', 'Fuel': '0'});
      await s.openFor(tester, 'Food');
      await _tap(tester, find.text('Calculate'));
      expect(find.text('Expected final balance in Food in HDFC'), findsOneWidget);
      await _enter(tester, target);
      return s;
    }

    testWidgets('fills in the amount', (tester) async {
      await open(tester, '10000');
      expect(find.text('You need to add ₹7,000.'), findsOneWidget);
      await _tap(tester, find.text('Use ₹7,000'));
      expect(_amount(tester), '7000');
      expect(_texts(tester, 'to').last, '₹3,000 → ₹10,000');
    });

    testWidgets('a lower balance swaps, after saying so', (tester) async {
      await open(tester, '1000');
      expect(find.text('You need to send ₹2,000, so From and To will swap.'), findsOneWidget);
      await _tap(tester, find.text('Swap and use ₹2,000'));
      expect(_texts(tester, 'from'), ['Food', '₹3,000 → ₹1,000']);
      expect(_texts(tester, 'to').first, 'Unallocated');
    });

    testWidgets('for the From side, and nothing to do', (tester) async {
      await open(tester, '3000');
      expect(find.text('It already has this much.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Use Amount')).onPressed, isNull);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Unallocated'));
      expect(find.text('Expected final balance in Unallocated in HDFC'), findsOneWidget);
      expect(find.text('You need to send ₹14,000.'), findsOneWidget);
      await _tap(tester, find.text('Use ₹14,000'));
      expect(_texts(tester, 'from').last, '₹17,000 → ₹3,000');
    });

    testWidgets('a swap never leaves an empty budget as From', (tester) async {
      final s = _Server('3000', {'Food': '3000', 'Fuel': '0'});
      await s.openFor(tester, 'Food');
      await _tap(tester, find.text('Swap'));
      await _pick(tester, 'to', 'Fuel');
      await _tap(tester, find.text('Calculate'));
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Food'));
      await _enter(tester, '3500');
      await _tap(tester, find.text('Swap and use ₹500'));
      expect(_texts(tester, 'from').first, 'Select');
      expect(_texts(tester, 'to').first, 'Food');
    });
  });

  testWidgets('a refused move keeps the form, with the latest amounts', (tester) async {
    final s = _Server('1000', {'Food': '300'});
    await s.openFor(tester, 'Food');
    await _enter(tester, '600');
    s
      ..failWith = 409
      ..balance = '800'
      ..version = 9;
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('This account has changed. Check the amounts and try again.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(find.text('Only ₹500 available'), findsOneWidget);
    s.failWith = null;
    await _tap(tester, find.text('Use ₹500'));
    await _move(tester, 'Move ₹500');
    expect(s.sent.last['version'], 9);
    expect(find.byType(MoveFundsScreen), findsNothing);
  });

  group('Edit Account', () {
    testWidgets('unsaved changes survive a move', (tester) async {
      final s = _Server('1000', {'Food': '300'});
      await s.open(tester, _edit);
      await tester.enterText(find.byType(TextField), 'Salary');
      await _tap(tester, find.text('Cash'));
      await _tap(tester, find.text('Adjust').last);
      await _enter(tester, '100');
      await _move(tester, 'Move ₹100');
      expect(find.text('₹400'), findsOneWidget);
      expect(find.text('Salary'), findsOneWidget);
      expect(tester.widget<AccountTypePicker>(find.byType(AccountTypePicker)).value, 'cash');
      await _tap(tester, find.text('Save'));
      await _tap(tester, find.text('Change to Cash'));
      expect(s.sent.last, {'name': 'Salary', 'accountType': 'cash', 'version': 4});
    });

    testWidgets('the balance has no Adjust', (tester) async {
      await _Server('1000', {'Food': '300'}).open(tester, _edit);
      expect(find.text('₹ 1000'), findsOneWidget);
      expect(find.text('Adjust'), findsNWidgets(2)); // Unallocated and Food
    });

    testWidgets('no Adjust on Unallocated without budgets', (tester) async {
      await _Server('1000', {}).open(tester, _edit);
      expect(find.text('Adjust'), findsNothing);
    });
  });
}
