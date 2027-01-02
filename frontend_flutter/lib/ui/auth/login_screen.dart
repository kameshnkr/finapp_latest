import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/api_client.dart';
import '../../state/app_controller.dart';
import '../../utils/api_error_utils.dart';

/// Email → Send OTP → OTP → Log in. Without emails (development) the screens
/// are the same, and the fixed OTP works.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  /// The server refuses a new OTP for an email before this.
  static const _resendAfter = 30;

  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _otpFocus = FocusNode();

  /// Where the last OTP went; null before the first one.
  String? _sentTo;
  bool _enteringOtp = false;
  bool _busy = false;
  String? _error;
  int _wait = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _otp.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  void _startWait() {
    _timer?.cancel();
    _wait = _resendAfter;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await action();
    } on ApiException catch (e) {
      error = e.status >= 500 && e.status != 502
          ? 'Something went wrong. Please try again.'
          : friendlyApiError(e);
    } catch (_) {
      error = 'Could not connect. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _sendOtp() async {
    final email = _email.text.trim().toLowerCase();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email');
      return;
    }
    // Back from "Change email" with the same one: its OTP is still on the way.
    if (!_enteringOtp && email == _sentTo && _wait > 0) {
      setState(() {
        _error = null;
        _enteringOtp = true;
      });
      _otpFocus.requestFocus();
      return;
    }
    await _run(() async {
      await context.read<AppController>().sendLoginOtp(email);
      if (!mounted) return;
      _otp.clear();
      setState(() {
        _sentTo = email;
        _enteringOtp = true;
        _startWait();
      });
      _otpFocus.requestFocus();
    });
  }

  Future<void> _login() async {
    final otp = _otp.text.trim();
    if (otp.isEmpty) {
      setState(() => _error = 'Enter the OTP');
      return;
    }
    await _run(() => context.read<AppController>().login(_sentTo!, otp));
  }

  void _changeEmail() => setState(() {
        _enteringOtp = false;
        _error = null;
        _otp.clear();
      });

  void _clearError(String _) {
    if (_error != null) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_enteringOtp,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _changeEmail();
      },
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 48),
                Text('Finapp', style: text.headlineMedium, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text('Purpose-based budgeting', style: text.bodyMedium, textAlign: TextAlign.center),
                const SizedBox(height: 48),
                ...(_enteringOtp ? _otpStep(text) : _emailStep()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _emailStep() => [
        TextField(
          key: const ValueKey('email'),
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          onChanged: _clearError,
          onSubmitted: (_) => _sendOtp(),
          decoration: InputDecoration(labelText: 'Email', errorText: _error, errorMaxLines: 2),
        ),
        const SizedBox(height: 24),
        _button('Send OTP', _sendOtp),
      ];

  List<Widget> _otpStep(TextTheme text) => [
        Text.rich(
          TextSpan(
            text: 'OTP sent to ',
            children: [
              TextSpan(text: _sentTo, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          style: text.bodyMedium,
        ),
        const SizedBox(height: 4),
        Text('Check spam if you don\'t see it.', style: text.bodySmall),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('otp'),
          controller: _otp,
          focusNode: _otpFocus,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          onChanged: _clearError,
          onSubmitted: (_) => _login(),
          decoration: InputDecoration(labelText: 'OTP', errorText: _error, errorMaxLines: 2),
        ),
        const SizedBox(height: 24),
        _button('Log in', _login),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(onPressed: _busy ? null : _changeEmail, child: const Text('Change email')),
            TextButton(
              onPressed: _busy || _wait > 0 ? null : _sendOtp,
              child: Text(_wait > 0 ? 'Resend OTP in ${_wait}s' : 'Resend OTP'),
            ),
          ],
        ),
      ];

  Widget _button(String label, VoidCallback onPressed) => FilledButton(
        onPressed: _busy ? null : onPressed,
        child: _busy
            ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(label),
      );
}
