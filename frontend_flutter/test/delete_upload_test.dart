import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/transactions/drafts_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Two uploads for HDFC and a draft added by hand, answered like the backend.
class _Server {
  final uploads = {'1': 60, '2': 1};
  final deleted = <String>[];
  bool failDelete = false;
  bool oldBackend = false;

  /// All drafts are older than the dates shown.
  bool noneInDates = false;

  late final app = AppController(
    apiClient: ApiClient(httpClient: MockClient((r) async {
      http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
      final path = r.url.path;
      const list = '/api/transactions/drafts/uploads';
      if (r.method == 'DELETE' && path.startsWith('$list/')) {
        if (failDelete) return http.Response('no', 500);
        final id = path.split('/').last;
        deleted.add(id);
        return ok({'deleted': uploads.remove(id)});
      }
      final uploaded = uploads.values.fold(0, (a, b) => a + b);
      return switch (path) {
        '/api/accounts/' => ok({'accounts': [
            {'id': '9', 'name': 'HDFC', 'totalBalance': '0', 'version': 1, 'accountType': 'bank'},
          ]}),
        '/api/budgets/' => ok({'budgets': []}),
        '/api/transactions/drafts/summary' => ok({
            'count': uploaded + 1, if (!oldBackend) 'uploadedCount': uploaded,
            'oldestDate': '2020-12-01', 'latestDate': '2020-12-15',
          }),
        list => ok({'uploads': [
            for (final MapEntry(:key, :value) in uploads.entries)
              {
                'id': key, 'accountId': '9', 'count': value,
                'fromDate': key == '1' ? '2020-11-26' : '2020-12-15', 'toDate': '2020-12-15',
                'uploadedAt': '2020-12-31T10:00:00.000Z',
              },
          ]}),
        '/api/transactions/drafts' => ok({'transactions': [
            if (!noneInDates) {
              'id': '5', 'accountId': '9', 'direction': 'debit', 'amount': '5.00', 'status': 'draft',
              'source': 'manual', 'version': 1, 'transactionDate': '2020-12-02',
              'createdAt': '2020-12-02T00:00:00Z', 'updatedAt': '2020-12-02T00:00:00Z',
            },
          ], 'nextCursor': null, 'hasMore': false}),
        _ => ok({'transactions': [], 'nextCursor': null, 'hasMore': false}),
      };
    })),
  );

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await app.refreshAll();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(theme: buildFinappTheme(), home: const Scaffold(body: DraftsPage())),
    ));
    await tester.pumpAndSettle();
  }
}

final _bin = find.byTooltip('Delete an upload');

void main() {
  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// Lets the message at the top go away.
  Future<void> wait(WidgetTester tester) => tester.pumpAndSettle(const Duration(seconds: 2));

  testWidgets('deletes the chosen upload after confirming', (tester) async {
    final s = _Server();
    await s.open(tester);
    await tap(tester, _bin);
    expect(find.text('HDFC'), findsNWidgets(3)); // with the draft behind
    expect(find.text(' · 60 drafts'), findsOneWidget);
    expect(find.text('26 Nov 2020 – 15 Dec 2020 · Uploaded 31 Dec 2020'), findsOneWidget);

    await tap(tester, find.text(' · 60 drafts'));
    expect(find.text('Delete 60 drafts?'), findsOneWidget);
    expect(find.text('HDFC · 26 Nov 2020 – 15 Dec 2020'), findsOneWidget);
    expect(find.text("Settled transactions won't be deleted and remain untouched."), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(s.deleted, isEmpty);

    await tap(tester, find.text(' · 60 drafts'));
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(s.deleted, ['1']);
    expect(find.text('60 drafts deleted'), findsOneWidget);
    await wait(tester);
    expect(find.text('Delete an upload'), findsNothing); // closed
    expect(s.app.draftCount, 2);
    expect(tester.takeException(), isNull);

    // The last one takes the icon with it, though a draft added by hand is left
    await tap(tester, _bin);
    await tap(tester, find.text(' · 1 draft'));
    expect(find.text('Delete 1 draft?'), findsOneWidget);
    await tap(tester, find.text('Delete'));
    await wait(tester);
    expect(_bin, findsNothing);
    expect(s.app.draftCount, 1);
  });

  testWidgets('drafts outside the dates shown keep the filter and the bin', (tester) async {
    final s = _Server()..noneInDates = true;
    await s.open(tester);
    expect(find.text('No drafts in these dates'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(_bin, findsOneWidget);
  });

  testWidgets('a failed delete says so and keeps the list open', (tester) async {
    final s = _Server()..failDelete = true;
    await s.open(tester);
    await tap(tester, _bin);
    await tap(tester, find.text(' · 60 drafts'));
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Couldn't delete. Please try again."), findsOneWidget);
    await wait(tester);
    expect(find.text(' · 60 drafts'), findsOneWidget);
    expect(s.app.draftCount, 62);
  });

  testWidgets('hidden while settling, and with a backend that cannot delete', (tester) async {
    final s = _Server();
    await s.open(tester);
    await tap(tester, find.text('Settle Multiple'));
    expect(_bin, findsNothing);

    final old = _Server()..oldBackend = true;
    await old.open(tester);
    expect(_bin, findsNothing);
  });
}
