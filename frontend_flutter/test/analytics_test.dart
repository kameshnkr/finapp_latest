import 'dart:async';
import 'dart:convert';

import 'package:finapp/core/analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _page(String name) =>
    ScreenView(name: name, child: Scaffold(body: Text(name)));

void main() {
  final nav = GlobalKey<NavigatorState>();
  // A new one each time: an observer can't be in two navigators
  Widget app() => MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [PopupViews()],
        home: _page('Home'),
      );

  /// One entry per request: 'user: screen, screen'.
  late List<String> sent;
  setUp(() => sent = []);

  Future<http.Response> ok(http.Request request) async {
    final batch = (jsonDecode(request.body) as Map)['batch'] as List;
    final users = {for (final e in batch) e['properties']['distinct_id']};
    final what = [
      for (final e in batch)
        e['properties'][r'$screen_name'] ??
            (e['event'] == 'Application Opened' ? 'opened' : e['event']),
    ];
    sent.add('${users.single}: ${what.join(', ')}');
    return http.Response('{}', 200);
  }

  void analyticsTest(
    String name,
    Future<void> Function(WidgetTester tester) body, {
    Future<http.Response> Function(http.Request)? answer,
    bool? on = true,
  }) =>
      testWidgets(name, (tester) async {
        Analytics.start(on: on, client: MockClient(answer ?? ok));
        await tester.pumpWidget(app());
        await body(tester);
        Analytics.stop(); // no timers may be left
      });

  Future<void> wait(WidgetTester tester, [int seconds = 2]) async {
    await tester.pump();
    await tester.pump(Duration(seconds: seconds));
  }

  void open(String name) => nav.currentState!
      .push(MaterialPageRoute<void>(builder: (_) => _page(name)));

  analyticsTest('is off during development', on: null, (tester) async {
    Analytics.setUser('7');
    await wait(tester, 40);
    expect(Analytics.isOn, isFalse);
    expect(sent, isEmpty);
  });

  analyticsTest('sends the screens the user stays on, together', (tester) async {
    Analytics.setUser('7');
    await wait(tester);

    // Closing a dialog isn't a new visit of the screen
    showDialog<void>(
      context: nav.currentContext!,
      routeSettings: const RouteSettings(name: 'Dialog'),
      builder: (_) => const AlertDialog(),
    );
    await wait(tester);
    nav.currentState!.pop();
    await wait(tester);

    open('A');
    await wait(tester);
    nav.currentState!.pop();
    await wait(tester);

    // Left at once
    open('B');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    nav.currentState!.pop();
    await wait(tester);

    expect(sent, isEmpty);
    await wait(tester, 30);
    expect(sent, ['7: opened, Home, Dialog, A, Home']);
    await wait(tester, 60);
    expect(sent.length, 1, reason: 'nothing new');
  });

  analyticsTest('waits for the user, and keeps two apart', (tester) async {
    await wait(tester, 60);
    expect(sent, isEmpty);
    Analytics.setUser('7');
    open('A');
    await wait(tester);
    Analytics.forgetUser();
    await tester.pump();
    expect(sent, ['7: opened, Home, A']);

    open('B');
    await wait(tester, 60);
    Analytics.setUser('8');
    await wait(tester, 31);
    expect(sent.skip(1), ['8: B']);
  });

  analyticsTest('sends a tap after the screen it was on', (tester) async {
    Analytics.setUser('7');
    await tester.pump();
    Analytics.tap('Save'); // before the screen counts by itself
    await wait(tester, 31);
    expect(sent, ['7: opened, Home, Save tapped']);
  });

  analyticsTest('sends when the app is left', (tester) async {
    Analytics.setUser('7');
    await wait(tester);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(sent, ['7: opened, Home']);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await wait(tester, 31);
    expect(sent.length, 1, reason: 'back at once: not a new visit');
  });

  for (final (name, answer) in [
    ('never answers', (http.Request _) => Completer<http.Response>().future),
    ('fails', (http.Request _) async => throw http.ClientException('offline')),
  ]) {
    analyticsTest('the app goes on when PostHog $name', answer: answer,
        (tester) async {
      Analytics.setUser('7');
      await wait(tester, 31);
      open('A');
      await tester.pumpAndSettle();
      expect(find.text('A'), findsOneWidget);
      await wait(tester, 31);
    });
  }
}
