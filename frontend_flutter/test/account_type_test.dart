import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/core/date_utils.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/home/account_edit_sheet.dart';
import 'package:finapp/ui/home/accounts_tab.dart';
import 'package:finapp/ui/home/budget_editor_sheet.dart';
import 'package:finapp/ui/transactions/add_draft_page.dart';
import 'package:finapp/ui/transactions/settled_page.dart';
import 'package:finapp/ui/transactions/statement_upload_page.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:finapp/ui/widgets/account_type_picker.dart';
import 'package:finapp/utils/names.dart';
import 'package:finapp/utils/period_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _useStatement = 'Bank accounts are updated from statements. Use Statement.';
const _useManual = "Cash accounts don't have statements. Use Manual.";

/// [accounts] maps a name (also the id) to its type. Returns what was
/// created or saved.
Future<List<Map<String, dynamic>>> _open(
    WidgetTester tester, Map<String, String> accounts, Widget screen,
    {Map<String, DateTime> lastStatements = const {}}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 0.5;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final sent = <Map<String, dynamic>>[];
  final app = AppController(
      apiClient: ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/accounts/':
        if (request.method == 'POST') {
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return ok({
          'accounts': [
            for (final e in accounts.entries)
              {'id': e.key, 'name': e.key, 'totalBalance': '10', 'version': 1, 'accountType': e.value,
                'lastStatementDate': lastStatements[e.key] == null ? null : apiDate(lastStatements[e.key]!)},
          ],
        });
      case '/api/accounts/A':
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return ok({});
      case '/api/budgets/':
        return ok({'budgets': []});
      case '/api/transactions/drafts/summary':
        return ok({'count': 0, 'oldestDate': null, 'latestDate': null});
      default:
        return ok({'transactions': [], 'nextCursor': null, 'hasMore': false});
    }
  })));
  await app.refreshAccountsBudgets();
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(theme: buildFinappTheme(), home: screen),
  ));
  // Not pumpAndSettle: the statement page has an endless animation.
  await _settle(tester);
  return sent;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text), warnIfMissed: false);
  await _settle(tester);
}

bool _canUpload(WidgetTester tester) =>
    tester.widget<ButtonStyleButton>(find.ancestor(
        of: find.text('Pick PDF & Upload'),
        matching: find.bySubtype<ButtonStyleButton>())).onPressed != null;

void main() {
  const add = TransactionsScreen(initialTab: 0);
  double y(WidgetTester tester, String text) => tester.getCenter(find.text(text)).dy;

  testWidgets('manual: only cash accounts can be picked', (tester) async {
    await _open(tester, {'HDFC': 'bank', 'Wallet': 'cash'}, add);
    expect(find.byType(StatementUploadPage), findsOneWidget); // the default
    await _tap(tester, 'Manual');
    await _tap(tester, '5');
    await _tap(tester, 'Debited');
    expect(y(tester, 'Wallet'), lessThan(y(tester, _useStatement)));
    expect(y(tester, 'HDFC'), greaterThan(y(tester, _useStatement)));
    await _tap(tester, 'HDFC');
    expect(find.text('Select Account'), findsOneWidget);
    await _tap(tester, 'Wallet');
    expect(find.text('Add a note'), findsOneWidget);
  });

  testWidgets('statement: only bank accounts can be picked', (tester) async {
    await _open(tester, {'Wallet': 'cash', 'HDFC': 'bank'}, add);
    await _tap(tester, 'Statement');
    expect(y(tester, 'HDFC'), lessThan(y(tester, _useManual)));
    expect(y(tester, 'Wallet'), greaterThan(y(tester, _useManual)));
    await _tap(tester, 'Wallet');
    expect(_canUpload(tester), isFalse);
    await _tap(tester, 'HDFC');
    expect(_canUpload(tester), isTrue);
  });

  testWidgets('statement: says from when to download it', (tester) async {
    final now = DateTime.now();
    final recent = DateTime(now.year, now.month, now.day - 40);
    final edge = DateTime(now.year, now.month - 2, now.day);
    final old = DateTime(now.year, now.month - 2, now.day - 1);
    await _open(tester, {'Recent': 'bank', 'Edge': 'bank', 'Old': 'bank', 'New': 'bank', 'Wallet': 'cash'}, add,
        lastStatements: {'Recent': recent, 'Edge': edge, 'Old': old});
    await _tap(tester, 'Statement');
    // All of them before an account is picked
    expect(_canUpload(tester), isFalse);
    for (final date in [recent, edge, old]) {
      expect(find.text('Last recorded transaction: ${formatDate(apiDate(date))}'), findsOneWidget);
    }
    // The day before, to be safe
    DateTime dayBefore(DateTime d) => DateTime(d.year, d.month, d.day - 1);
    expect(find.text('Recommended upload: ${shortDate(dayBefore(recent))} – Today'), findsOneWidget);
    expect(find.text('Recommended upload: ${shortDate(dayBefore(edge))} – Today'), findsOneWidget);
    expect(find.text('Transactions added earlier will be auto-skipped'), findsOneWidget);
    expect(find.text('No statements yet'), findsOneWidget); // not for cash
    expect(find.text('Recommended upload: This month'), findsNWidgets(2)); // Old and New
  });

  testWidgets('no note when every account can be picked', (tester) async {
    await _open(tester, {'Wallet': 'cash'}, add);
    await _tap(tester, '5');
    await _tap(tester, 'Credited');
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text(_useStatement), findsNothing);
  });

  testWidgets('without cash accounts it opens on Statement, and Manual says why', (tester) async {
    await _open(tester, {'HDFC': 'bank'}, add);
    expect(find.byType(StatementUploadPage), findsOneWidget);
    expect(find.text(_useManual), findsNothing);
    await _tap(tester, 'Manual');
    expect(find.text('Manual entries are for cash accounts'), findsOneWidget);
    expect(find.text('Debited'), findsNothing);
    await _tap(tester, 'Use Statement');
    expect(find.byType(StatementUploadPage), findsOneWidget);
  });

  testWidgets('a given account decides where it opens, already selected', (tester) async {
    await _open(tester, {'HDFC': 'bank', 'Wallet': 'cash'},
        const TransactionsScreen(initialTab: 0, draftAccountId: 'HDFC'));
    expect(find.byType(StatementUploadPage), findsOneWidget);
    expect(_canUpload(tester), isTrue);
    await _tap(tester, 'Manual');
    expect(find.byType(AddDraftPage), findsOneWidget);
    expect(find.text('HDFC'), findsNothing);
  });

  testWidgets('a given cash account opens on Manual', (tester) async {
    await _open(tester, {'HDFC': 'bank', 'Wallet': 'cash'},
        const TransactionsScreen(initialTab: 0, draftAccountId: 'Wallet'));
    expect(find.byType(AddDraftPage), findsOneWidget);
  });

  testWidgets('without drafts, the Drafts tab leads to the other two', (tester) async {
    const none = 'No pending draft transactions';
    await _open(tester, {'HDFC': 'bank', 'Wallet': 'cash'}, const TransactionsScreen());
    await _settle(tester);
    expect(find.text(none), findsOneWidget);
    await _tap(tester, 'Add Drafts');
    await _settle(tester);
    expect(find.byType(StatementUploadPage), findsOneWidget);
    expect(find.text(none), findsNothing);

    await _tap(tester, 'Drafts');
    await _settle(tester);
    await _tap(tester, 'View Settled Transactions');
    await _settle(tester);
    expect(find.byType(SettledPage), findsOneWidget);
    expect(find.text(none), findsNothing);
  });

  String type(WidgetTester tester) =>
      tester.widget<AccountTypePicker>(find.byType(AccountTypePicker)).value;
  String name(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;
  Future<void> close(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
  }

  testWidgets('a new account: only Cash is asked about', (tester) async {
    final sent = await _open(tester, {}, Scaffold(
      body: Builder(builder: (context) => TextButton(
          onPressed: () => showCreateAccountSheet(context), child: const Text('open'))),
    ));
    await _tap(tester, 'open');
    await tester.enterText(find.byType(TextField), 'New');
    await _tap(tester, 'Create');
    expect(sent.single, {'name': 'New', 'accountType': 'bank'});

    await _tap(tester, 'open');
    await tester.enterText(find.byType(TextField), 'Wallet');
    await _tap(tester, 'Cash');
    expect(find.byType(AlertDialog), findsNothing);
    await _tap(tester, 'Create');
    await close(tester);
    expect((type(tester), name(tester)), ('cash', 'Wallet'));
    await _tap(tester, 'Create');
    await _tap(tester, 'Use Bank');
    expect((type(tester), name(tester)), ('bank', 'Wallet'));
    expect(sent, hasLength(1));

    await _tap(tester, 'Cash');
    await _tap(tester, 'Create');
    await _tap(tester, 'Create as Cash');
    expect(sent.last, {'name': 'Wallet', 'accountType': 'cash'});
  });

  testWidgets('a new account shows how its name will be saved', (tester) async {
    final sent = await _open(tester, {'HDFC Account': 'bank'}, Scaffold(
      body: Builder(builder: (context) => TextButton(
          onPressed: () => showCreateAccountSheet(context), child: const Text('open'))),
    ));
    await _tap(tester, 'open');
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await _settle(tester);
    }

    await type('hdfc');
    expect(find.text('You already have HDFC Account'), findsOneWidget);
    await _tap(tester, 'Create');
    expect(sent, isEmpty);
    await type('My SBI Account');
    expect(find.textContaining('Will be saved as'), findsNothing);
    await type('petty cash');
    expect(find.text('Will be saved as Petty Cash Account'), findsOneWidget);
    await _tap(tester, 'Cash');
    expect(find.text('Will be saved as Petty Cash'), findsOneWidget);
    await _tap(tester, 'Bank');
    await _tap(tester, 'Create');
    expect(sent, hasLength(1));
  });

  test('account names', () {
    for (final (typed, type, saved) in const [
      ('my kotak account', 'bank', 'My Kotak Account'),
      ('my HDFC account', 'bank', 'My HDFC Account'),
      ('ICICI BANK ACCOUNT', 'bank', 'ICICI BANK Account'),
      ('  Sbi  a/c ', 'bank', 'SBI Account'),
      ('Account', 'bank', 'Account'),
      ('axis account 2', 'bank', 'Axis Account 2'),
      ('hdfc a/c joint', 'bank', 'HDFC Account Joint'),
      ('joint accounts', 'bank', 'Joint Accounts'),
      ('cash account', 'cash', 'Cash Account'),
      (' ', 'bank', ''),
    ]) {
      expect(formatAccountName(typed, accountType: type), saved);
    }
  });

  test('budget names', () {
    for (final (typed, saved) in const [
      ('goa trip', 'Goa Trip Budget'),
      ('wedding fund', 'Wedding Fund'),
      ('fund for car', 'Fund For Car'),
      ('TRAVEL BUDGET 2027', 'TRAVEL Budget 2027'),
      ('iPhone', 'iPhone Budget'),
      ('refund', 'Refund Budget'),
      (' ', ''),
    ]) {
      expect(formatBudgetName(typed), saved);
    }
  });

  testWidgets('each account card shows its type', (tester) async {
    await _open(tester, {'HDFC': 'bank', 'Wallet': 'cash'},
        Scaffold(body: AccountsTab(accountToShow: ValueNotifier(null))));
    for (final (name, type) in [('HDFC', 'Bank'), ('Wallet', 'Cash')]) {
      final card = find.ancestor(of: find.text(name), matching: find.byType(Card));
      expect(find.descendant(of: card, matching: find.text(type)), findsOneWidget);
    }
  });

  const edit = Scaffold(body: AccountEditSheet(accountId: 'A'));

  testWidgets('bank to cash: closing or keeping bank saves nothing', (tester) async {
    final sent = await _open(tester, {'A': 'bank'}, edit);
    expect(find.textContaining('Will be saved as'), findsNothing); // only once changed
    await tester.enterText(find.byType(TextField), 'Renamed');
    await _settle(tester);
    expect(find.text('Will be saved as Renamed Account'), findsOneWidget);
    await _tap(tester, 'Cash');
    await _tap(tester, 'Save');
    expect(find.text('Recommended'), findsOneWidget);
    await close(tester);
    expect((type(tester), name(tester)), ('cash', 'Renamed'));
    await _tap(tester, 'Save');
    await _tap(tester, 'Keep as Bank');
    expect((type(tester), name(tester)), ('bank', 'Renamed'));
    expect(sent, isEmpty);

    // Nothing left to ask
    await _tap(tester, 'Save');
    expect(sent.single, {'name': 'Renamed', 'accountType': 'bank', 'version': 1});
  });

  testWidgets('cash to bank: only Confirm, without a recommendation', (tester) async {
    final sent = await _open(tester, {'A': 'cash'}, edit);
    await _tap(tester, 'Bank');
    await _tap(tester, 'Save');
    expect(find.text('Recommended'), findsNothing);
    await close(tester);
    expect(sent, isEmpty);
    await _tap(tester, 'Save');
    await _tap(tester, 'Confirm');
    expect(sent.single['accountType'], 'bank');
  });
}
