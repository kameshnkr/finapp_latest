import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/api_client.dart';
import '../data/finapp_api.dart';
import '../data/models/models.dart';
import '../data/session_store.dart';
import '../utils/api_error_utils.dart';

enum UploadPhase {
  none,

  /// The only part that needs the app: from then on the server goes on alone.
  sending,

  /// The PDF needs a password, to be sent again with it.
  locked,
  processing,

  /// Waiting for the user to confirm or discard what was read.
  review,
  completed,
  failed,
}

typedef _Send = Future<StatementJobDto> Function({
  String? password,
  bool remember,
});

/// The statement upload in progress, whichever screen is open. There is only
/// one at a time.
///
/// The server knows it, so nothing is stored here: [check] finds it again after
/// the app was closed. Only the last result the user has seen is remembered, to
/// not show it twice.
class StatementUpload extends ChangeNotifier {
  StatementUpload({
    required FinappApi api,
    required SessionStore session,
    required Future<void> Function() onImported,
  })  : _api = api,
        _session = session,
        _onImported = onImported;

  final FinappApi _api;
  final SessionStore _session;

  /// Called when it has added drafts.
  final Future<void> Function() _onImported;

  UploadPhase get phase => _phase;
  UploadPhase _phase = UploadPhase.none;

  String? get jobId => _jobId;
  String? _jobId;

  /// null when it was found again: the server doesn't know it.
  String? get fileName => _fileName;
  String? _fileName;

  /// How far the server is, while [UploadPhase.processing].
  String get status => _status;
  String _status = '';
  String? get message => _message;
  String? _message;

  StatementJobResultDto? get result => _result;
  StatementJobResultDto? _result;
  StatementConfirmationDataDto? get confirmation => _confirmation;
  StatementConfirmationDataDto? _confirmation;
  String get error => _error;
  String _error = '';

  /// While [UploadPhase.locked]: the remembered password was tried, and is wrong.
  bool get savedPasswordFailed => _savedPasswordFailed;
  bool _savedPasswordFailed = false;

  bool get isConfirming => _isConfirming;
  bool _isConfirming = false;
  bool get isCancelling => _isCancelling;
  bool _isCancelling = false;

  /// Whether the user has been waiting for a while.
  bool get isSlow => _isSlow;
  bool _isSlow = false;
  Timer? _slowTimer;

  _Send? _send;
  bool _passwordNotSaved = false;
  bool _seen = false;
  Timer? _timer;

  /// How many screens show it. It is followed more closely then.
  int _watchers = 0;

  /// Goes up when this starts over, so an older response can't change it.
  int _run = 0;
  bool _disposed = false;

  bool get _isActive =>
      _phase == UploadPhase.processing || _phase == UploadPhase.review;
  bool get _isSending =>
      _phase == UploadPhase.sending || _phase == UploadPhase.locked;
  bool get _isDeciding => _isConfirming || _isCancelling;

  // ── Sending ───────────────────────────────────────────────────────────────

  Future<void> start({
    required String accountId,
    required List<int> bytes,
    required String fileName,
    required bool? isLatestStatement,
  }) async {
    _reset();
    _fileName = fileName;
    _send = ({password, remember = true}) => _api.uploadStatement(
          accountId: accountId,
          fileBytes: bytes,
          fileName: fileName,
          isLatestStatement: isLatestStatement,
          pdfPassword: password,
          rememberPassword: remember,
        );
    _message = 'Uploading...';
    _startWaiting();
    _set(UploadPhase.sending);

    final run = _run;
    try {
      final job = await _send!();
      if (run == _run) _sent(job);
    } catch (e) {
      if (run != _run) return;
      final code = e is ApiException ? e.code : null;
      if (code == 'PDF_PASSWORD_REQUIRED' ||
          code == 'PDF_SAVED_PASSWORD_INCORRECT') {
        _savedPasswordFailed = code == 'PDF_SAVED_PASSWORD_INCORRECT';
        _set(UploadPhase.locked);
      } else {
        _fail(friendlyApiError(e));
        // It may have arrived, or another one is in the way
        await check();
      }
    }
  }

  /// Returns what to tell the user when the password is wrong.
  Future<String?> unlock(String password, bool remember) async {
    final run = _run;
    try {
      final job = await _send!(password: password, remember: remember);
      if (run != _run) return null;
      _startWaiting(); // not the time it took to type the password
      _sent(job);
    } catch (e) {
      if (run != _run) return null;
      if (e is ApiException && e.code == 'PDF_PASSWORD_INCORRECT') {
        return 'Incorrect password. Please try again.';
      }
      _fail(friendlyApiError(e));
    }
    return null;
  }

  void _startWaiting() {
    _slowTimer?.cancel();
    _isSlow = false;
    _slowTimer = Timer(const Duration(seconds: 8), () {
      _isSlow = true;
      _notify();
    });
  }

  void _sent(StatementJobDto job) {
    _send = null;
    _jobId = job.jobId;
    _passwordNotSaved = job.passwordSaved == false;
    _set(UploadPhase.processing);
    _schedule();
  }

  /// True once after a password couldn't be remembered.
  bool takePasswordNotSaved() {
    final value = _passwordNotSaved;
    _passwordNotSaved = false;
    return value;
  }

  // ── Following ─────────────────────────────────────────────────────────────

  void watch() {
    _watchers++;
    if (_isActive) unawaited(_poll());
  }

  void unwatch() {
    _watchers--;
    _schedule();
  }

  /// Looks for an upload this doesn't know of, or that has ended meanwhile.
  /// Never fails.
  Future<void> check() async {
    if (_isSending || _isDeciding) return;
    final (run, before) = (_run, _jobId);
    final LatestUpload? latest;
    final String? seen;
    try {
      latest = await _api.fetchLatestUpload();
      seen = await _session.loadSeenUpload();
    } catch (_) {
      return;
    }
    if (run != _run || before != _jobId || _isSending || _isDeciding) return;
    // A result is shown once, and not instead of the one on screen
    final isNew = latest != null &&
        latest.jobId != _jobId &&
        (!latest.isFinished ||
            (latest.jobId != seen &&
                _phase != UploadPhase.completed &&
                _phase != UploadPhase.failed));
    if (isNew) {
      _reset();
      _jobId = latest.jobId;
      _phase = UploadPhase.none; // until its status is known
      _isSlow = true; // it was left before
      await _poll();
    } else if (_isActive || _phase == UploadPhase.none) {
      await _poll();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_isActive) return;
    _timer = Timer(
      _phase == UploadPhase.review
          ? const Duration(minutes: 1) // only to notice that it has expired
          : Duration(seconds: _watchers > 0 ? 2 : 10),
      _poll,
    );
  }

  Future<void> _poll() async {
    final (run, id) = (_run, _jobId);
    if (id == null) return;
    try {
      final job = await _api.getStatementStatus(id);
      if (run == _run && !_isDeciding) _apply(job);
    } catch (_) {
      // Usually only for a moment: tried again
    }
    if (run == _run) _schedule();
  }

  void _apply(StatementJobDto job) {
    switch (job.status) {
      case 'COMPLETED':
        if (_phase == UploadPhase.completed) return;
        _result = job.result;
        _set(UploadPhase.completed);
        unawaited(_onImported().catchError((_) {}));
      case 'FAILED':
        _fail(job.errorMessage ?? 'Processing failed');
      case 'REJECTED':
        // Nothing to tell a user who isn't looking at it
        if (_watchers == 0) return clear();
        _fail(job.expired
            ? 'This upload has expired. Please upload the statement again.'
            : 'This upload was cancelled.');
      case 'AWAITING_CONFIRMATION':
        _confirmation = job.confirmationData;
        _set(UploadPhase.review);
      default:
        _status = job.status;
        _message = job.message;
        _set(UploadPhase.processing);
    }
  }

  // ── Deciding ──────────────────────────────────────────────────────────────

  /// Returns what went wrong, if it is still waiting for review.
  Future<String?> confirm({
    required bool createDummy,
    required bool createAccountBalanceDummy,
  }) =>
      _decide(
        (on) => _isConfirming = on,
        (id) => _api.confirmStatement(
          jobId: id,
          createDummy: createDummy,
          createAccountBalanceDummy: createAccountBalanceDummy,
        ),
        then: _poll,
      );

  /// Also discards what is waiting for review. Returns what went wrong, if it
  /// is still there.
  Future<String?> cancel() => _decide(
        (on) => _isCancelling = on,
        _api.rejectStatement,
        then: () async => clear(),
      );

  Future<String?> _decide(
    void Function(bool on) mark,
    Future<void> Function(String id) request, {
    required Future<void> Function() then,
  }) async {
    final (run, id) = (_run, _jobId);
    if (id == null || _isDeciding) return null;
    mark(true);
    _notify();
    String? problem;
    try {
      await request(id);
    } catch (e) {
      problem = friendlyApiError(e);
    }
    if (run != _run) return null;
    mark(false);
    // After a problem, whether it has ended in another way
    await (problem == null ? then() : _poll());
    if (run == _run) _notify();
    return _isActive ? problem : null;
  }

  // ── Results ───────────────────────────────────────────────────────────────

  /// The user is looking at the result.
  Future<void> markSeen() async {
    if (_seen) return;
    _seen = true;
    final id = _jobId;
    if (id != null) await _session.saveSeenUpload(id);
  }

  /// The user has left the screen: a result they saw is done with.
  void leave() {
    if (_seen) clear();
  }

  void clear() {
    _reset();
    _set(UploadPhase.none);
  }

  void _reset() {
    _run++;
    _timer?.cancel();
    _slowTimer?.cancel();
    _timer = _slowTimer = null;
    _isSlow = false;
    _jobId = _fileName = _message = null;
    _status = _error = '';
    _result = null;
    _confirmation = null;
    _send = null;
    _passwordNotSaved = _savedPasswordFailed = false;
    _isConfirming = _isCancelling = _seen = false;
  }

  void _fail(String error) {
    _send = null;
    _error = error;
    _set(UploadPhase.failed);
  }

  void _set(UploadPhase phase) {
    _phase = phase;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    super.dispose();
  }
}
