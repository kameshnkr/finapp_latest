import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/analytics.dart';
import '../data/api_client.dart';
import '../data/finapp_api.dart';
import '../data/models/models.dart';
import '../data/session_store.dart';
import 'statement_upload.dart';

/// Pagination state for a single transaction list (drafts or settled).
class TxPageState {
  const TxPageState({
    this.items = const [],
    this.nextCursor,
    this.hasMore = false,
    this.isLoadingMore = false,
  });

  final List<TransactionDto> items;
  final String? nextCursor;
  final bool hasMore;
  final bool isLoadingMore;

  TxPageState copyWith({
    List<TransactionDto>? items,
    String? nextCursor,
    bool? hasMore,
    bool? isLoadingMore,
    bool clearCursor = false,
  }) {
    return TxPageState(
      items: items ?? this.items,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      hasMore: hasMore ?? this.hasMore,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    );
  }
}

class AppController extends ChangeNotifier {
  AppController({
    ApiClient? apiClient,
    SessionStore? sessionStore,
  })  : _client = apiClient ?? ApiClient(),
        _session = sessionStore ?? SessionStore() {
    _api = FinappApi(_client);
    upload = StatementUpload(
      api: _api,
      session: _session,
      onImported: refreshAll, // the accounts too, for their last statement date
    )..addListener(_onUploadChanged);
  }

  final ApiClient _client;
  final SessionStore _session;
  late final FinappApi _api;

  /// Tells its own listeners about every step, and those of this only about a
  /// new [UploadPhase].
  late final StatementUpload upload;
  UploadPhase _uploadPhase = UploadPhase.none;

  void _onUploadChanged() {
    if (upload.phase == _uploadPhase) return;
    _uploadPhase = upload.phase;
    notifyListeners();
  }

  @override
  void dispose() {
    upload.dispose();
    super.dispose();
  }

  String? _token;
  UserDto? user;
  List<AccountDto> accounts = [];
  List<BudgetDto> budgets = [];

  /// Not in the lists above, but old transactions still belong to them.
  List<DisabledAccountDto> disabledAccounts = [];
  List<DisabledBudgetDto> disabledBudgets = [];
  String? error;
  bool loading = false;

  /// Whether to explain the data a new user starts with, until they close that.
  bool showWelcome = false;

  /// Paginated state for drafts and settled lists.
  TxPageState draftsPage = const TxPageState();
  TxPageState settledPage = const TxPageState();

  /// null until loaded, or if it couldn't be loaded.
  DraftSummaryDto? draftSummary;

  static const _defaultRangeLength = Duration(days: 365);

  /// Active date range (UTC), shared by Drafts and Settled.
  DateTime _rangeFrom = DateTime.now().toUtc().subtract(_defaultRangeLength);
  DateTime _rangeTo = DateTime.now().toUtc();

  /// True for the last 365 days, false once the user picks dates.
  bool _isDefaultRange = true;

  /// Whether the range was chosen to end "now" rather than on a past day.
  bool _rangeEndsNow = true;

  TransactionFilter _filter = const TransactionFilter();

  /// Goes up with every reload of the lists, so a slower, older response can't
  /// replace a newer one.
  int _reloadSeq = 0;

  void _setDefaultFilters() {
    _rangeTo = DateTime.now().toUtc();
    _rangeFrom = _rangeTo.subtract(_defaultRangeLength);
    _isDefaultRange = true;
    _rangeEndsNow = true;
    _filter = const TransactionFilter();
  }

  /// Moves a range ending "now" forward, so a draft added after midnight isn't
  /// left out of a list opened the day before.
  void _keepRangeCurrent() {
    if (!_rangeEndsNow) return;
    final now = DateTime.now().toUtc();
    if (!now.isAfter(_rangeTo)) return;
    _rangeTo = now;
    if (_isDefaultRange) _rangeFrom = now.subtract(_defaultRangeLength);
  }

  /// Convenience accessors used by existing page widgets.
  List<TransactionDto> get drafts => draftsPage.items;
  List<TransactionDto> get settled => settledPage.items;

  /// All pending drafts. Unlike [drafts], not limited by filters, dates or paging.
  int get draftCount => draftSummary?.count ?? drafts.length;

  /// Public read-access to the active date range (UTC).
  DateTime get rangeFrom => _rangeFrom;
  DateTime get rangeTo => _rangeTo;
  bool get isDefaultRange => _isDefaultRange;
  TransactionFilter get filter => _filter;
  bool get hasFilters => !_isDefaultRange || !_filter.isEmpty;

  bool get isAuthenticated => _token != null && _token!.isNotEmpty;

  Future<void> tryRestoreSession() async {
    final t = await _session.loadToken();
    if (t == null || t.isEmpty) return;
    _client.token = t;
    _token = t;
    showWelcome = await _session.loadShowWelcome();
    try {
      await refreshAll();
      notifyListeners();
      unawaited(_setAnalyticsUser());
    } catch (_) {
      showWelcome = false;
      await _session.clear();
      _client.token = null;
      _token = null;
    }
  }

  /// [id] is null for a restored session. It is only asked for when the login
  /// was before the app had analytics.
  Future<void> _setAnalyticsUser([String? id]) async {
    if (!Analytics.isOn) return;
    final token = _token;
    try {
      id ??= await _session.loadUserId() ?? await _api.fetchUserId();
      if (_token != token) return; // logged out meanwhile
      Analytics.setUser(id);
      await _session.saveUserId(id);
    } catch (_) {}
  }

  Future<void> sendLoginOtp(String email) => _api.sendLoginOtp(email);

  Future<void> login(String email, String otp) async {
    error = null;
    final res = await _api.login(email, otp);
    final token = res['token'] as String;
    _client.token = token;
    _token = token;
    _setDefaultFilters();
    await _session.saveToken(token);
    showWelcome = res['createdDefaults'] as bool? ?? false;
    await _session.saveShowWelcome(showWelcome);
    final u = res['user'] as Map<String, dynamic>;
    user = UserDto.fromJson(u);
    unawaited(_setAnalyticsUser(user!.id));
    await refreshAll();
    notifyListeners();
  }

  Future<void> closeWelcome() async {
    showWelcome = false;
    notifyListeners();
    await _session.saveShowWelcome(false);
  }

  Future<void> logout() async {
    try {
      await _api.logout();
    } catch (_) {}
    await _session.clear();
    _client.token = null;
    _token = null;
    Analytics.forgetUser();
    upload.clear();
    user = null;
    showWelcome = false;
    accounts = [];
    budgets = [];
    disabledAccounts = [];
    disabledBudgets = [];
    draftsPage = const TxPageState();
    settledPage = const TxPageState();
    draftSummary = null;
    _setDefaultFilters();
    _reloadSeq++;
    notifyListeners();
  }

  void _setAccounts(
      ({List<AccountDto> inUse, List<DisabledAccountDto> disabled}) loaded) {
    accounts = loaded.inUse;
    disabledAccounts = loaded.disabled;
  }

  void _setBudgets(
      ({List<BudgetDto> inUse, List<DisabledBudgetDto> disabled}) loaded) {
    budgets = loaded.inUse;
    disabledBudgets = loaded.disabled;
  }

  /// The disabled budget or account [tx] belongs to: it can't be edited then.
  String? disabledNameFor(TransactionDto tx) {
    for (final b in disabledBudgets) {
      if (b.id == tx.budgetId) return b.name;
    }
    for (final a in disabledAccounts) {
      if (a.id == tx.accountId) return a.name;
    }
    return null;
  }

  /// Reloads everything. The filters in use are kept.
  Future<void> refreshAll() async {
    unawaited(upload.check());
    _keepRangeCurrent();
    final seq = ++_reloadSeq;
    loading = true;
    notifyListeners();
    try {
      final results = await Future.wait([
        _api.fetchAccounts(),
        _api.fetchBudgets(),
        _fetchDraftsPage(),
        _fetchSettledPage(),
        _fetchDraftSummary(),
      ]);
      _setAccounts(results[0]
          as ({List<AccountDto> inUse, List<DisabledAccountDto> disabled}));
      _setBudgets(results[1]
          as ({List<BudgetDto> inUse, List<DisabledBudgetDto> disabled}));
      if (seq == _reloadSeq) {
        draftsPage = results[2] as TxPageState;
        settledPage = results[3] as TxPageState;
        draftSummary = results[4] as DraftSummaryDto?;
      }
    } finally {
      _finishReload(seq);
    }
  }

  Future<void> refreshTransactions() async {
    _keepRangeCurrent();
    await _reloadTransactions();
  }

  /// Reloads only the drafts list — use after actions that cannot affect settled
  /// (e.g. creating a draft).
  Future<void> refreshDraftsOnly() async {
    _keepRangeCurrent();
    final seq = _reloadSeq;
    loading = true;
    notifyListeners();
    try {
      final results =
          await Future.wait([_fetchDraftsPage(), _fetchDraftSummary()]);
      if (seq == _reloadSeq) {
        draftsPage = results[0] as TxPageState;
        draftSummary = results[1] as DraftSummaryDto?;
      }
    } finally {
      _finishReload(seq);
    }
  }

  /// Checks for drafts added or settled elsewhere, such as a statement that
  /// finished processing after its page was closed. Reloads only if there are any.
  Future<void> checkForNewDrafts() async {
    unawaited(upload.check());
    if (loading) return;
    final seq = _reloadSeq;
    final summary = await _fetchDraftSummary();
    if (summary == null || loading || seq != _reloadSeq) return;
    if (summary.count == draftSummary?.count) return;
    try {
      await refreshAll();
    } catch (_) {
      // What was loaded before stays visible.
    }
  }

  /// Never fails: the lists must still load without it.
  Future<DraftSummaryDto?> _fetchDraftSummary() async {
    try {
      return await _api.fetchDraftSummary();
    } catch (_) {
      return null;
    }
  }

  Future<TxPageState> _fetchDraftsPage({String? cursor}) async {
    final r = await _api.fetchDrafts(
      from: _rangeFrom.toIso8601String(),
      to: _rangeTo.toIso8601String(),
      cursor: cursor,
      accountIds: _filter.accountIds,
    );
    return TxPageState(
      items: r.transactions,
      nextCursor: r.nextCursor,
      hasMore: r.hasMore,
    );
  }

  Future<TxPageState> _fetchSettledPage({String? cursor}) async {
    final r = await _api.fetchSettled(
      from: _rangeFrom.toIso8601String(),
      to: _rangeTo.toIso8601String(),
      cursor: cursor,
      accountIds: _filter.accountIds,
      budgetId: _filter.budgetId,
      categoryIds: _filter.categoryIds,
    );
    return TxPageState(
      items: r.transactions,
      nextCursor: r.nextCursor,
      hasMore: r.hasMore,
    );
  }

  /// Internal: fetch first page of both lists with the current filters (parallel).
  Future<void> _reloadTransactions() async {
    final seq = ++_reloadSeq;
    loading = true;
    notifyListeners();
    try {
      final results = await Future.wait([
        _fetchDraftsPage(),
        _fetchSettledPage(),
        _fetchDraftSummary(),
      ]);
      if (seq == _reloadSeq) {
        draftsPage = results[0] as TxPageState;
        settledPage = results[1] as TxPageState;
        draftSummary = results[2] as DraftSummaryDto?;
      }
    } finally {
      _finishReload(seq);
    }
  }

  void _finishReload(int seq) {
    if (seq == _reloadSeq) loading = false;
    notifyListeners();
  }

  /// Load the next page of older drafts and prepend to the current list.
  /// With reverse:true ListView, prepended items naturally extend downward.
  Future<void> loadMoreDrafts() async {
    // While reloading, the list on screen may not match the filters in use.
    if (loading || !draftsPage.hasMore || draftsPage.isLoadingMore) return;
    final current = draftsPage = draftsPage.copyWith(isLoadingMore: true);
    notifyListeners();
    TxPageState next;
    try {
      final page = await _fetchDraftsPage(cursor: current.nextCursor);
      // Older items are prepended so they appear below existing content
      // in the reversed list.
      next = TxPageState(
        items: [...page.items, ...current.items],
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
      );
    } catch (_) {
      next = current.copyWith(isLoadingMore: false);
    }
    // The list was reloaded meanwhile, so this page no longer belongs to it.
    if (!identical(draftsPage, current)) return;
    draftsPage = next;
    notifyListeners();
  }

  /// Loads every older page of drafts. False if some couldn't be loaded, or the
  /// list was reloaded meanwhile.
  Future<bool> loadAllDrafts() async {
    final seq = _reloadSeq;
    while (seq == _reloadSeq && !loading && draftsPage.hasMore) {
      if (draftsPage.isLoadingMore) {
        // Scrolling got there first
        await Future<void>.delayed(const Duration(milliseconds: 100));
        continue;
      }
      final cursor = draftsPage.nextCursor;
      await loadMoreDrafts();
      if (draftsPage.nextCursor == cursor && draftsPage.hasMore) return false;
    }
    return seq == _reloadSeq && !loading;
  }

  /// Load the next page of older settled transactions and append to the list.
  Future<void> loadMoreSettled() async {
    if (loading || !settledPage.hasMore || settledPage.isLoadingMore) return;
    final current = settledPage = settledPage.copyWith(isLoadingMore: true);
    notifyListeners();
    TxPageState next;
    try {
      final page = await _fetchSettledPage(cursor: current.nextCursor);
      next = TxPageState(
        items: [...current.items, ...page.items],
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
      );
    } catch (_) {
      next = current.copyWith(isLoadingMore: false);
    }
    if (!identical(settledPage, current)) return;
    settledPage = next;
    notifyListeners();
  }

  /// Clears every filter, reloading only if one was set. Called when the
  /// Transactions screen or one of its tabs is opened, so each starts fresh.
  Future<void> resetFilters() async {
    if (!hasFilters) return;
    try {
      await applyFilters();
    } catch (_) {
      // The previous filters stay in use and stay visible.
    }
  }

  /// Applies the filters and reloads both lists. No dates = the default range.
  /// If loading fails the previous filters come back, so the filters shown
  /// always match the list.
  Future<void> applyFilters({
    DateTime? from,
    DateTime? to,
    TransactionFilter filter = const TransactionFilter(),
  }) async {
    final previous = (
      from: _rangeFrom,
      to: _rangeTo,
      isDefault: _isDefaultRange,
      endsNow: _rangeEndsNow,
      filter: _filter,
    );
    _setDefaultFilters();
    _filter = filter;
    if (from != null && to != null) {
      _rangeFrom = from.toUtc();
      _rangeTo = to.toUtc();
      _isDefaultRange = false;
      _rangeEndsNow =
          DateTime.now().difference(to) < const Duration(minutes: 1);
    }
    final reload = _reloadTransactions();
    final seq = _reloadSeq;
    try {
      await reload;
    } catch (_) {
      if (seq != _reloadSeq) return;
      _rangeFrom = previous.from;
      _rangeTo = previous.to;
      _isDefaultRange = previous.isDefault;
      _rangeEndsNow = previous.endsNow;
      _filter = previous.filter;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> resetBudget(String budgetId, {String? startDate}) async {
    await _api.resetBudget(budgetId, startDate: startDate);
    // Quiet refresh — don't toggle loading flag to avoid global loading bars
    try {
      _setAccounts(await _api.fetchAccounts());
      _setBudgets(await _api.fetchBudgets());
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshAccountsBudgets() async {
    loading = true;
    notifyListeners();
    try {
      _setAccounts(await _api.fetchAccounts());
      _setBudgets(await _api.fetchBudgets());
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  FinappApi get api => _api;
}
