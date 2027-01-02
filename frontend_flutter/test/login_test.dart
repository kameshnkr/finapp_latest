import 'dart:convert';

import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/ui/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server {
  final sent = <String>[];
  final logins = <Map<String, dynamic>>[];

  /// The next answer to "send OTP" or "log in", instead of a good one.
  http.Response? answer;
  bool offline = false;

  late final app = AppController(
    apiClient: ApiClient(httpClient: MockClient((request) async {
      if (offline) throw http.ClientException('offline');
      final body = request.body.isEmpty ? null : jsonDecode(request.body) as Map<String, dynamic>;
      final special = answer;
      switch (request.url.path) {
        case '/api/auth/otp':
          if (special != null) return special;
          sent.add(body!['email'] as String);
          return http.Response('', 204);
        case '/api/auth/login':
          logins.add(body!);
          if (special != null) return special;
          return http.Response(
              jsonEncode({'token': 't', 'user': {'id': '1', 'email': body['email']}, 'createdDefaults': false}), 200);
      }
      return http.Response('{"error":"Not found"}', 404);
    })),
  );
}

http.Response _error(int status, String message) => http.Response(jsonEncode({'error': message}), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Server> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(360, 773)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = _Server();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: s.app,
      child: MaterialApp(theme: buildFinappTheme(), home: const LoginScreen()),
    ));
    return s;
  }

  final email = find.byKey(const ValueKey('email'));
  final otp = find.byKey(const ValueKey('otp'));
  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump();
  }

  Future<void> send(WidgetTester tester, [String to = 'a@b.co']) async {
    await tester.enterText(email, to);
    await tap(tester, 'Send OTP');
  }

  testWidgets('email, then OTP, logs in', (tester) async {
    final s = await open(tester);
    expect(otp, findsNothing);
    await send(tester, ' Me@B.co ');
    expect(s.sent, ['me@b.co']);
    expect(find.textContaining('OTP sent to me@b.co', findRichText: true), findsOneWidget);
    await tester.enterText(otp, ' 123456 ');
    await tap(tester, 'Log in');
    expect(s.logins, [{'email': 'me@b.co', 'otp': '123456'}]);
    expect(s.app.isAuthenticated, isTrue);
  });

  testWidgets('a bad email or an empty OTP is not sent', (tester) async {
    final s = await open(tester);
    await send(tester, 'abc');
    expect(find.text('Enter a valid email'), findsOneWidget);
    expect(s.sent, isEmpty);
    await send(tester);
    await tap(tester, 'Log in');
    expect(find.text('Enter the OTP'), findsOneWidget);
    expect(s.logins, isEmpty);
  });

  testWidgets('resend waits 30 seconds and clears the old OTP', (tester) async {
    final s = await open(tester);
    await send(tester);
    await tester.enterText(otp, '111111');
    await tap(tester, 'Resend OTP in 30s');
    expect(s.sent.length, 1);
    await tester.pump(const Duration(seconds: 29));
    expect(find.text('Resend OTP in 1s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, 'Resend OTP');
    expect(s.sent, ['a@b.co', 'a@b.co']);
    expect(tester.widget<TextField>(otp).controller!.text, '');
    expect(find.text('Resend OTP in 30s'), findsOneWidget);
  });

  testWidgets('server messages are shown as they are', (tester) async {
    final s = await open(tester);
    s.answer = _error(502, 'Could not send the OTP. Please try again.');
    await send(tester);
    expect(find.text('Could not send the OTP. Please try again.'), findsOneWidget);
    expect(otp, findsNothing);

    s.answer = null;
    await send(tester);
    s.answer = _error(401, 'Wrong OTP');
    await tester.enterText(otp, '1');
    await tap(tester, 'Log in');
    expect(find.text('Wrong OTP'), findsOneWidget);
    await tester.enterText(otp, '12');
    await tester.pump();
    expect(find.text('Wrong OTP'), findsNothing);

    s.answer = _error(500, 'Internal server error');
    await tap(tester, 'Log in');
    expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
    s.offline = true;
    await tap(tester, 'Log in');
    expect(find.text('Could not connect. Please try again.'), findsOneWidget);
  });

  testWidgets('change email: same one keeps its OTP, another gets a new one', (tester) async {
    final s = await open(tester);
    await send(tester);
    await tap(tester, 'Change email');
    expect(tester.widget<TextField>(email).controller!.text, 'a@b.co');
    await tap(tester, 'Send OTP');
    expect(otp, findsOneWidget);
    expect(s.sent, ['a@b.co']);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(email, findsOneWidget);
    await send(tester, 'c@d.co');
    expect(s.sent, ['a@b.co', 'c@d.co']);
    await tester.enterText(otp, '1');
    await tap(tester, 'Log in');
    expect(s.logins.single['email'], 'c@d.co');
  });
}
