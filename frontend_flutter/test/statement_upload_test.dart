import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:finapp/core/app_theme.dart';
import 'package:finapp/data/api_client.dart';
import 'package:finapp/state/app_controller.dart';
import 'package:finapp/state/investments_controller.dart';
import 'package:finapp/state/statement_upload.dart';
import 'package:finapp/ui/home/home_screen.dart';
import 'package:finapp/ui/transactions/transaction_flow_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Picker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle, String? initialDirectory, FileType type = FileType.any,
    List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true, int compressionQuality = 30, bool allowMultiple = false,
    bool withData = false, bool withReadStream = false, bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(name: 'june.pdf', size: 3, bytes: Uint8List.fromList([1, 2, 3]))]);
}

/// One upload at a time, like the backend.
class _Server {
  /// null = none in the last 60 minutes.
  String? job;
  String status = 'PROCESSING';
  String message = 'Extracting transactions... (page 3 of 9)';
  bool expired = false, offline = false;

  /// Answers an upload with this error code, until a password is sent.
  String? lockedCode;
  Completer<void>? sending;
  String? refuseConfirm;
  int uploads = 0, drafts = 0;
  final posts = <String>[];

  late final client = ApiClient(httpClient: MockClient((request) async {
    http.Response ok(Object body, [int code = 200]) => http.Response(jsonEncode(body), code);
    if (offline) throw http.ClientException('offline');
    final path = request.url.path;
    if (request.method == 'POST') posts.add(path);
    switch (path) {
      case '/api/statements/upload':
        await sending?.future;
        if (lockedCode != null && !request.body.contains('pdfPassword')) {
          return ok({'error': 'x', 'code': lockedCode}, 422);
        }
        job = 'j${++uploads}';
        return ok({'job_id': job, 'status': 'PROCESSING'}, 202);
      case '/api/statements/latest':
        return ok({'upload': job == null || expired || status == 'REJECTED' ? null : {'job_id': job, 'status': status}});
      case '/api/statements/status':
        if (expired) return ok({'status': 'REJECTED', 'expired': true});
        return ok({
          'status': status, 'message': message,
          if (status == 'FAILED') 'error_message': 'No transactions could be read.',
          if (status == 'COMPLETED') 'result': {'total_extracted': 5, 'total_inserted': 5, 'duplicates_skipped': 0, 'validation_status': 'SUCCESS'},
          if (status == 'AWAITING_CONFIRMATION')
            'confirmation_data': {
              'delta': 0, 'allowed_delta': 0, 'delta_status': 'OK', 'dummy_type': null, 'latest_date': '2026-12-31',
              'total_extracted': 5, 'duplicates_skipped': 0, 'pending_count': 5,
              'verification_status': 'UNVERIFIED', 'verification_messages': [],
            },
        });
      case '/api/statements/confirm':
        if (refuseConfirm != null) return ok({'error': refuseConfirm}, 409);
        status = 'COMPLETED';
        drafts = 5;
        return ok({'status': status});
      case '/api/statements/reject':
        status = 'REJECTED';
        return ok({'status': status});
      case '/api/accounts/':
        return ok({
          'accounts': [
            for (final (name, type) in [('Axis Account', 'bank'), ('Cash Wallet', 'cash')])
              {'id': name, 'name': name, 'totalBalance': '0', 'version': 1, 'accountType': type, 'allocations': []},
          ],
        });
      case '/api/budgets/':
        return ok({'budgets': []});
      case '/api/transactions/drafts/summary':
        return ok({'count': drafts, 'oldestDate': null, 'latestDate': null});
      case '/api/transactions/drafts' || '/api/transactions/settled':
        return ok({'transactions': [], 'nextCursor': null, 'hasMore': false});
    }
    return http.Response('not found', 404);
  }));
}

/// The app, which can be closed and opened again.
class _App {
  _App(this.tester, this.server);
  final WidgetTester tester;
  final _Server server;
  late AppController app;

  Future<void> open({Widget home = const HomeScreen()}) async {
    tester.view.physicalSize = const Size(720, 1546);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    app = AppController(apiClient: server.client);
    await app.refreshAll();
    await tester.pumpWidget(MultiProvider(
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider(create: (_) => app),
        ChangeNotifierProvider(create: (_) => InvestmentsController(apiClient: server.client)),
      ],
      child: MaterialApp(theme: buildFinappTheme(), home: home),
    ));
    await wait(4); // the home messages come after 2 seconds
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  /// Not pumpAndSettle: the progress never stops moving.
  Future<void> wait([int seconds = 1]) async {
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> tap(Object target) async {
    await tester.tap(target is Finder ? target : find.text(target as String));
    await wait();
  }

  Future<void> openTab() => tap(find.byIcon(Icons.add).last);

  Future<void> upload() async {
    await openTab();
    await tap('Axis Account');
    await tap('Pick PDF & Upload');
  }

  Future<void> back() async {
    await tester.pageBack();
    await wait();
  }
}

Finder _tabIcon(String label) =>
    find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == label);
final _spinner = _tabIcon('Statement upload in progress');
final _attention = _tabIcon('Statement upload needs you');
const _running = 'Statement upload in progress.';
const _review = 'Statement upload completed. Waiting for review.';
const _leave = 'You can leave this screen and return if this takes time.';

void main() {
  late _Server server;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePicker.platform = _Picker();
    server = _Server();
  });

  /// Closes the app at the end, as it would go on asking for the progress.
  void uploadTest(String name, Future<void> Function(_App a) body) =>
      testWidgets(name, (tester) async {
        final a = _App(tester, server);
        await body(a);
        await a.close();
      });

  uploadTest('goes on in other tabs and on the home screen', (a) async {
    await a.open();
    expect(find.text(_running), findsNothing);
    await a.upload();
    expect(find.text(_leave), findsOneWidget);
    await a.wait(2);
    expect(find.text('Page 3 of 9 · 28%'), findsOneWidget);

    await a.tap('Drafts');
    expect(find.text(_leave), findsNothing);
    expect(_spinner, findsOneWidget);
    await a.tap('Add Draft');
    expect(find.text('june.pdf'), findsOneWidget);

    await a.back();
    expect(find.text(_running), findsOneWidget);
    await a.tap('View Progress');
    expect(find.text('Page 3 of 9 · 28%'), findsOneWidget);
  });

  uploadTest('is found again after the app was closed', (a) async {
    await a.open();
    await a.upload();
    await a.close();
    await a.open();
    expect(find.text(_running), findsOneWidget);
    await a.openTab();
    expect(find.text('Page 3 of 9 · 28%'), findsOneWidget);
  });

  uploadTest('a lost connection is only for a moment', (a) async {
    await a.open();
    await a.upload();
    server.offline = true;
    await a.wait(5);
    expect(find.text(_leave), findsOneWidget);
    server
      ..offline = false
      ..status = 'COMPLETED';
    await a.wait(3);
    expect(find.text('Statement processed successfully.'), findsOneWidget);
  });

  uploadTest('waits for review, with its own message', (a) async {
    await a.open();
    await a.upload();
    await a.back();
    server.status = 'AWAITING_CONFIRMATION';
    await a.wait(11);
    expect(find.text(_running), findsNothing);
    expect(find.text(_review), findsOneWidget);
    await a.tap('Review');
    expect(_attention, findsOneWidget);

    // Still there after leaving it
    await a.tap('Drafts');
    await a.tap('Add Draft');
    await a.tap('Confirm Import');
    expect(find.text('Statement processed successfully.'), findsOneWidget);
    expect(_attention, findsNothing);
    await a.back();
    await a.wait(1);
    expect(find.text(_review), findsNothing);
    expect(find.textContaining('5 drafts pending'), findsOneWidget);

    // The result was seen, also after opening the app again
    await a.close();
    await a.open();
    await a.openTab();
    expect(find.text('Pick PDF & Upload'), findsOneWidget);
  });

  uploadTest('a problem with confirming keeps it in review', (a) async {
    server
      ..job = 'j1'
      ..status = 'AWAITING_CONFIRMATION'
      ..refuseConfirm = 'Try later';
    await a.open();
    await a.tap('Review');
    await a.tap('Confirm Import');
    expect(find.text('Try later'), findsOneWidget);
    expect(find.text('Confirm Import'), findsOneWidget);
  });

  uploadTest('a failure is shown until it was seen', (a) async {
    server
      ..job = 'j1'
      ..status = 'FAILED';
    await a.open();
    expect(find.text('Statement upload failed.'), findsOneWidget);
    await a.tap(find.widgetWithText(FilledButton, 'View'));
    expect(find.text('No transactions could be read.'), findsOneWidget);
    await a.back();
    expect(find.text('Statement upload failed.'), findsNothing);
    await a.close();
    await a.open();
    expect(find.text('Statement upload failed.'), findsNothing);
  });

  uploadTest('can be cancelled', (a) async {
    await a.open();
    await a.upload();
    await a.tap('Cancel upload');
    expect(server.posts.last, '/api/statements/reject');
    expect(find.text('Upload cancelled. No transactions were added.'), findsOneWidget);
    expect(find.text('Pick PDF & Upload'), findsOneWidget);
    await a.back();
    expect(find.text(_running), findsNothing);
  });

  uploadTest('an expired one goes away', (a) async {
    await a.open();
    await a.upload();
    await a.back();
    expect(find.text(_running), findsOneWidget);
    server.expired = true;
    await a.wait(11);
    expect(find.text(_running), findsNothing);
    expect(a.app.upload.phase, UploadPhase.none);
  });

  uploadTest('unless the user is looking at it', (a) async {
    await a.open();
    await a.upload();
    server.expired = true;
    await a.wait(3);
    expect(find.text('This upload has expired. Please upload the statement again.'), findsOneWidget);
    await a.tap('Try Again');
    expect(find.text('Pick PDF & Upload'), findsOneWidget);
  });

  uploadTest('asks for the password when the user is back', (a) async {
    server
      ..lockedCode = 'PDF_PASSWORD_REQUIRED'
      ..sending = Completer();
    await a.open();
    await a.upload();
    await a.tap('Drafts');
    server.sending!.complete();
    await a.wait();
    expect(find.text('This PDF is password-protected'), findsNothing);
    expect(_attention, findsOneWidget);

    await a.tap('Add Draft');
    expect(find.text('This PDF is password-protected'), findsOneWidget);
    await a.tester.enterText(find.byType(TextField), 'secret');
    await a.wait();
    await a.tap(find.byType(FilledButton).last);
    expect(find.text('This PDF is password-protected'), findsNothing);
    expect(find.text(_leave), findsOneWidget);
  });

  uploadTest('Manual can still be used, and is kept for a cash account', (a) async {
    server.job = 'j1';
    await a.open(home: const TransactionsScreen(initialTab: 0, draftAccountId: 'Cash Wallet'));
    expect(find.text(_leave), findsNothing);
    expect(_spinner, findsOneWidget);
    await a.tap('Statement');
    expect(find.text(_leave), findsOneWidget);
    await a.tap('Manual');
    expect(find.text(_leave), findsNothing);
  });

  uploadTest('logging out forgets it', (a) async {
    await a.open();
    await a.upload();
    await a.app.logout();
    expect(a.app.upload.phase, UploadPhase.none);
  });
}
