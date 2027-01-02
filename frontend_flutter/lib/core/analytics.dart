import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'config.dart';

/// Which screens and some of the buttons are used, sent to PostHog with the user's id. Never add names,
/// amounts or an email to it.
///
/// Nothing in the app waits for it. The events are sent together now and then;
/// those that can't be sent are lost.
abstract final class Analytics {
  /// Can only send events, so it may be public.
  static const _token = 'phc_mAAYpx2ujgX86HSiyKUEAaHJEpgsZvJeaABMhpYYCQgt';
  static final _url = Uri.parse('https://us.i.posthog.com/batch/');

  /// Screens left sooner aren't counted, such as the login screen while the
  /// session is restored.
  static const _minStay = Duration(seconds: 1);
  static const _sendEvery = Duration(seconds: 30);
  static const _maxWaiting = 100;

  /// Coming back sooner isn't a new visit: picking a file also leaves the app.
  static const _newVisitAfter = Duration(minutes: 5);

  /// null = off.
  static http.Client? _client;
  static AppLifecycleListener? _app;
  static DateTime? _leftAt;

  /// Nothing is sent before it is known: the events wait for it.
  static String? _userId;
  static final _waiting = <({String event, String? screen, bool popup, DateTime at})>[];
  static Timer? _stayTimer;
  static Timer? _sendTimer;
  static String? _current;
  static String? _lastAdded;

  static bool get isOn => _client != null;

  /// On in the released app only, so that development isn't counted. To try it:
  /// --dart-define=ANALYTICS=true
  static void start({
    @visibleForTesting bool? on,
    @visibleForTesting http.Client? client,
  }) {
    final live = const bool.fromEnvironment('ANALYTICS') ||
        kReleaseMode && AppConfig.apiBase.startsWith('https://');
    if (!(on ?? live)) return;
    _client = client ?? http.Client();
    _app = AppLifecycleListener(onHide: _onLeave, onShow: _onReturn);
    _add('Application Opened');
  }

  static void _onLeave() {
    _leftAt = DateTime.now();
    _sendWaiting();
  }

  static void _onReturn() {
    final leftAt = _leftAt;
    if (leftAt == null) return;
    if (DateTime.now().difference(leftAt) < _newVisitAfter) return;
    _add('Application Opened');
    if (_lastAdded case final screen?) _add(r'$screen', screen);
  }

  /// The user is on [name] now. Can be called again for the same one.
  static void screen(String name) {
    if (!isOn || name == _current) return;
    _current = name;
    _stayTimer?.cancel();
    _stayTimer = Timer(_minStay, _addCurrent);
  }

  static void _addCurrent() {
    _stayTimer?.cancel();
    final name = _current;
    if (name == null || name == _lastAdded) return;
    _lastAdded = name;
    _add(r'$screen', name);
  }

  /// A dialog or bottom sheet was opened. Closing it isn't another visit of the
  /// screen below.
  static void popup(String name) {
    if (!isOn) return;
    _addCurrent();
    _add(r'$screen', name, true);
  }

  /// [button] was tapped, whatever comes of it.
  static void tap(String button) {
    if (!isOn) return;
    _addCurrent();
    _add('$button tapped');
  }

  static void setUser(String id) {
    if (!isOn) return;
    _userId = id;
    _sendLater();
  }

  static void forgetUser() {
    if (!isOn) return;
    _sendWaiting();
    _userId = null;
  }

  static void _add(String event, [String? screen, bool popup = false]) {
    if (_waiting.length == _maxWaiting) _waiting.removeAt(0);
    _waiting.add((
      event: event,
      screen: screen,
      popup: popup,
      at: DateTime.now().toUtc(),
    ));
    _sendLater();
  }

  static void _sendLater() {
    if (_userId == null || _waiting.isEmpty) return;
    _sendTimer ??= Timer(_sendEvery, _sendWaiting);
  }

  static void _sendWaiting() {
    _sendTimer?.cancel();
    _sendTimer = null;
    final user = _userId;
    if (user == null || _waiting.isEmpty) return;
    final body = jsonEncode({
      'api_key': _token,
      'batch': [
        for (final e in _waiting)
          {
            'event': e.event,
            'timestamp': e.at.toIso8601String(),
            'properties': {
              'distinct_id': user,
              r'$geoip_disable': true, // no location
              r'$screen_name': ?e.screen,
              if (e.screen != null) 'popup': e.popup,
            },
          },
      ],
    });
    _waiting.clear();
    unawaited(_post(body));
  }

  static Future<void> _post(String body) async {
    try {
      await _client?.post(_url,
          headers: {'Content-Type': 'application/json'}, body: body);
    } catch (_) {}
  }

  @visibleForTesting
  static void stop() {
    _stayTimer?.cancel();
    _sendTimer?.cancel();
    _app?.dispose();
    _waiting.clear();
    _client = _app = _leftAt = _userId = null;
    _stayTimer = _sendTimer = _current = _lastAdded = null;
  }
}

/// Reports [child] as the screen [name] while it is the one on top. Without a
/// name it isn't shown at the moment, like a tab next to the current one.
class ScreenView extends StatelessWidget {
  const ScreenView({super.key, required this.name, required this.child});

  final String? name;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final name = this.name;
    if (name != null && (ModalRoute.isCurrentOf(context) ?? true)) {
      Analytics.screen(name);
    }
    return child;
  }
}

/// Reports the dialogs and bottom sheets that have a name in their
/// `routeSettings`.
class PopupViews extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = route.settings.name;
    if (route is PopupRoute && name != null) Analytics.popup(name);
  }
}
