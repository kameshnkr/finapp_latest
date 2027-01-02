import 'api_client.dart';
import 'models/models.dart';

class FinappApi {
  FinappApi(this._client);

  final ApiClient _client;

  Future<void> sendLoginOtp(String email) async {
    await _client.postJson('/api/auth/otp', body: {'email': email});
  }

  Future<Map<String, dynamic>> login(String email, String otp) async {
    final j =
        await _client.postJson(
              '/api/auth/login',
              body: {'email': email, 'otp': otp},
            )
            as Map<String, dynamic>;
    return j;
  }

  Future<void> logout() async {
    await _client.postEmpty('/api/auth/logout');
  }

  Future<String> fetchUserId() async {
    final j = await _client.getJson('/api/auth/me') as Map<String, dynamic>;
    return j['id'] as String;
  }

  Future<({List<AccountDto> inUse, List<DisabledAccountDto> disabled})>
      fetchAccounts() async {
    final j = await _client.getJson('/api/accounts/') as Map<String, dynamic>;
    return (
      inUse: [
        for (final e in j['accounts'] as List<dynamic>? ?? [])
          AccountDto.fromJson(e as Map<String, dynamic>),
      ],
      disabled: [
        for (final e in j['disabledAccounts'] as List<dynamic>? ?? [])
          DisabledAccountDto.fromJson(e as Map<String, dynamic>),
      ],
    );
  }

  Future<({List<BudgetDto> inUse, List<DisabledBudgetDto> disabled})>
      fetchBudgets() async {
    final j = await _client.getJson('/api/budgets/') as Map<String, dynamic>;
    return (
      inUse: [
        for (final e in j['budgets'] as List<dynamic>? ?? [])
          BudgetDto.fromJson(e as Map<String, dynamic>),
      ],
      disabled: [
        for (final e in j['disabledBudgets'] as List<dynamic>? ?? [])
          DisabledBudgetDto.fromJson(e as Map<String, dynamic>),
      ],
    );
  }

  /// [moves] has one for every account the budget has money in: the amount there,
  /// as the user saw it, and the budget that takes or covers it. null = unallocated.
  Future<void> disableBudget(
    String id, {
    required List<({String accountId, String amount, String? budgetId})> moves,
  }) async {
    await _client.postJson('/api/budgets/$id/disable', body: {
      'moves': [
        for (final m in moves)
          {
            'accountId': m.accountId,
            'amount': m.amount,
            'budgetId': m.budgetId,
          },
      ],
    });
  }

  Future<void> enableBudget(String id) async {
    await _client.postEmpty('/api/budgets/$id/enable');
  }

  Future<AccountBlockers> fetchAccountBlockers(String id) async {
    final j =
        await _client.getJson('/api/accounts/$id/blockers')
            as Map<String, dynamic>;
    return (
      draftCount: j['draftCount'] as int,
      uploads: [
        for (final e in j['uploads'] as List<dynamic>)
          (
            jobId: e['jobId'] as String,
            needsReview: e['needsReview'] as bool,
            uploadedAt: e['uploadedAt'] as String,
          ),
      ],
    );
  }

  /// All its budget money becomes unallocated.
  Future<void> disableAccount(String id, {required int version}) async {
    await _client
        .postJson('/api/accounts/$id/disable', body: {'version': version});
  }

  Future<void> enableAccount(String id) async {
    await _client.postEmpty('/api/accounts/$id/enable');
  }

  Future<TransactionPageDto> fetchDrafts({
    required String from,
    required String to,
    int limit = 50,
    String? cursor,
    Iterable<String> accountIds = const [],
  }) async {
    final params = <String, String>{
      'from': from,
      'to': to,
      'limit': limit.toString(),
      if (cursor != null) 'cursor': cursor,
      if (accountIds.isNotEmpty) 'accountIds': accountIds.join(','),
    };
    final j =
        await _client.getJson('/api/transactions/drafts', queryParams: params)
            as Map<String, dynamic>;
    return TransactionPageDto.fromJson(j);
  }

  Future<DraftSummaryDto> fetchDraftSummary() async {
    final j =
        await _client.getJson('/api/transactions/drafts/summary')
            as Map<String, dynamic>;
    return DraftSummaryDto.fromJson(j);
  }

  /// Newest first.
  Future<List<DraftUploadDto>> fetchDraftUploads() async {
    final j =
        await _client.getJson('/api/transactions/drafts/uploads')
            as Map<String, dynamic>;
    return (j['uploads'] as List<dynamic>)
        .map((e) => DraftUploadDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Returns how many drafts were deleted.
  Future<int> deleteDraftUpload(String uploadId) async {
    final j =
        await _client.deletePath('/api/transactions/drafts/uploads/$uploadId')
            as Map<String, dynamic>;
    return j['deleted'] as int;
  }

  Future<void> deleteManualDrafts(List<String> transactionIds) async {
    await _client.postJson('/api/transactions/drafts/delete',
        body: {'transactionIds': transactionIds});
  }

  /// [budgetId] can be [TransactionFilter.unallocated]. [categoryIds] matches any of them.
  Future<TransactionPageDto> fetchSettled({
    required String from,
    required String to,
    int limit = 50,
    String? cursor,
    Iterable<String> accountIds = const [],
    String? budgetId,
    Iterable<String> categoryIds = const [],
  }) async {
    final params = <String, String>{
      'from': from,
      'to': to,
      'limit': limit.toString(),
      if (cursor != null) 'cursor': cursor,
      if (accountIds.isNotEmpty) 'accountIds': accountIds.join(','),
      'budgetId': ?budgetId,
      if (categoryIds.isNotEmpty) 'categoryIds': categoryIds.join(','),
    };
    final j =
        await _client.getJson('/api/transactions/settled', queryParams: params)
            as Map<String, dynamic>;
    return TransactionPageDto.fromJson(j);
  }

  Future<TransactionDto> createDraft({
    required String accountId,
    required String direction,
    required String amount,
    String? note,
    String? transactionDate,
  }) async {
    final j =
        await _client.postJson(
              '/api/transactions/drafts',
              body: {
                'accountId': accountId,
                'direction': direction,
                'amount': amount,
                'note': note,
                'transactionDate': ?transactionDate,
              },
            )
            as Map<String, dynamic>;
    return TransactionDto.fromJson(j['transaction'] as Map<String, dynamic>);
  }

  /// Returns the budget periods the transactions landed in (empty for transfers
  /// and when no budget is chosen).
  Future<List<SettledPeriodDto>> settle({
    required List<String> transactionIds,
    required String transactionType,
    String? budgetId,
    String? categoryId,
  }) async {
    final j =
        await _client.postJson(
              '/api/transactions/settle',
              body: {
                'transactionIds': transactionIds,
                'transactionType': transactionType,
                if (budgetId != null) 'budgetId': budgetId,
                if (categoryId != null) 'categoryId': categoryId,
              },
            )
            as Map<String, dynamic>;
    return (j['periods'] as List<dynamic>? ?? [])
        .map((e) => SettledPeriodDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<TransactionDto> updateSettled(
    String id, {
    required String accountId,
    required String direction,
    required String amount,
    required String transactionType,
    required int version,
    String? budgetId,
    String? categoryId,
    String? note,
  }) async {
    final j =
        await _client.patchJson(
              '/api/transactions/$id',
              body: {
                'accountId': accountId,
                'direction': direction,
                'amount': amount,
                'transactionType': transactionType,
                'version': version,
                'note': note,
                if (budgetId != null) 'budgetId': budgetId,
                if (categoryId != null) 'categoryId': categoryId,
              },
            )
            as Map<String, dynamic>;
    return TransactionDto.fromJson(j['transaction'] as Map<String, dynamic>);
  }

  Future<void> updateAccount(
    String id, {
    required String name,
    required String accountType,
    required int version,
  }) async {
    await _client.patchJson(
      '/api/accounts/$id',
      body: {'name': name, 'accountType': accountType, 'version': version},
    );
  }

  Future<void> updateBudgetMeta(
    String id, {
    required String name,
    required String resetType,
    Map<String, dynamic>? resetSchedule,
    required int version,
  }) async {
    await _client.patchJson(
      '/api/budgets/$id',
      body: {
        'name': name,
        'reset_type': resetType,
        'reset_schedule': resetSchedule,
        'version': version,
      },
    );
  }

  Future<List<BudgetDto>> upsertCategory(
    String budgetId, {
    String? categoryId,
    required String name,
    required String estimated,
    String categoryType = 'variable',
    int? version,
  }) async {
    final j =
        await _client.postJson(
              '/api/budgets/$budgetId/categories',
              body: {
                if (categoryId != null) 'id': categoryId,
                'name': name,
                'estimated': estimated,
                'categoryType': categoryType,
                if (version != null) 'version': version,
              },
            )
            as Map<String, dynamic>;
    final list = j['budgets'] as List<dynamic>? ?? [];
    return list
        .map((e) => BudgetDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> deleteCategory(String budgetId, String categoryId) async {
    await _client.deletePath('/api/budgets/$budgetId/categories/$categoryId');
  }

  /// Starts a new period on [startDate] (YYYY-MM-DD), or today when omitted.
  Future<void> resetBudget(String budgetId, {String? startDate}) async {
    await _client.postJson(
      '/api/budgets/$budgetId/reset',
      body: {'startDate': ?startDate},
    );
  }

  Future<List<BudgetPeriodDto>> fetchBudgetPeriods(String budgetId) async {
    final data = await _client.getJson('/api/budgets/$budgetId/periods');
    final list = data['periods'] as List<dynamic>;
    return list
        .map((e) => BudgetPeriodDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Guided reallocation: move funds to/from [targetBudgetId] in one transaction.
  ///
  /// [unallocatedDeductAmount] is how much to pull from the implicit unallocated
  /// pool (empty string or "0" for decrease flows).
  /// [sources] contains the other budget allocations to reduce.
  /// [targetBudgetId] null = the account's unallocated money.
  Future<void> reallocateAllocation(
    String accountId, {
    required String? targetBudgetId,
    required String targetNewAmount,
    required String unallocatedDeductAmount,
    required List<Map<String, String>> sources,
    required int version,
  }) async {
    await _client.postJson(
      '/api/accounts/$accountId/reallocate',
      body: {
        'targetBudgetId': targetBudgetId,
        'targetNewAmount': targetNewAmount,
        'unallocatedDeductAmount': unallocatedDeductAmount,
        'sources': sources
            .map(
              (s) => {
                'budgetId': s['budgetId']!,
                'deductAmount': s['deductAmount']!,
              },
            )
            .toList(),
        'version': version,
      },
    );
  }

  // ── Budget funds reallocation (move allocations between Budgets across
  // multiple accounts at once, user-picked portions — independent of the
  // single-account [reallocateAllocation] above) ──────────────────────────

  /// GET /api/banking/reallocation — every Budget's funds-available total +
  /// full per-account allocation breakdown. The guided reallocation UI uses
  /// this single payload to compute every default split/bound/cap locally —
  /// no further round-trips needed until [executeBankingReallocation].
  Future<BankingReallocationDataDto> fetchBankingReallocationData() async {
    final j =
        await _client.getJson('/api/banking/reallocation')
            as Map<String, dynamic>;
    return BankingReallocationDataDto.fromJson(j);
  }

  /// POST /api/banking/reallocation — atomically applies a fully-resolved
  /// set of account-level allocation movements between Budgets, computed
  /// client-side by the guided UI. Throws [ApiException] on failure
  /// (insufficient funds in an account, etc.) — the caller should surface
  /// the message verbatim.
  Future<int> executeBankingReallocation({
    required List<
      ({
        String accountId,
        String fromBudgetId,
        String toBudgetId,
        String amount,
      })
    >
    movements,
  }) async {
    final j =
        await _client.postJson(
              '/api/banking/reallocation',
              body: {
                'movements': movements
                    .map(
                      (m) => {
                        'accountId': m.accountId,
                        'fromBudgetId': m.fromBudgetId,
                        'toBudgetId': m.toBudgetId,
                        'amount': m.amount,
                      },
                    )
                    .toList(),
              },
            )
            as Map<String, dynamic>;
    return j['movedCount'] as int;
  }

  Future<void> createAccount(String name, {required String accountType}) async {
    await _client.postJson('/api/accounts/',
        body: {'name': name, 'accountType': accountType});
  }

  Future<StatementJobDto> uploadStatement({
    required String accountId,
    required List<int> fileBytes,
    required String fileName,
    bool? isLatestStatement,
    String? pdfPassword,
    bool rememberPassword = true,
  }) async {
    final fields = <String, String>{'accountId': accountId};
    if (isLatestStatement != null) {
      fields['isLatestStatement'] = isLatestStatement.toString();
    }
    if (pdfPassword != null) {
      fields['pdfPassword'] = pdfPassword;
      fields['rememberPassword'] = rememberPassword.toString();
    }
    final j =
        await _client.postMultipartBytes(
              '/api/statements/upload',
              bytes: fileBytes,
              fileName: fileName,
              fields: fields,
            )
            as Map<String, dynamic>;
    return StatementJobDto.fromUploadJson(j);
  }

  /// One that is still unfinished (a review waits for 48 hours), or else one that
  /// ended within the last 60 minutes. null when it was cancelled.
  Future<LatestUpload?> fetchLatestUpload() async {
    final j = await _client.getJson('/api/statements/latest')
        as Map<String, dynamic>;
    final upload = j['upload'] as Map<String, dynamic>?;
    if (upload == null) return null;
    return (
      jobId: upload['job_id'] as String,
      isFinished: const {'COMPLETED', 'FAILED'}.contains(upload['status']),
    );
  }

  Future<StatementJobDto> getStatementStatus(String jobId) async {
    final j =
        await _client.getJson(
              '/api/statements/status',
              queryParams: {'job_id': jobId},
            )
            as Map<String, dynamic>;
    return StatementJobDto.fromStatusJson(j);
  }

  Future<void> confirmStatement({
    required String jobId,
    required bool createDummy,
    bool createAccountBalanceDummy = false,
  }) async {
    await _client.postJson(
      '/api/statements/confirm',
      body: {
        'job_id': jobId,
        'create_dummy': createDummy,
        'create_account_balance_dummy': createAccountBalanceDummy,
      },
    );
  }

  Future<void> rejectStatement(String jobId) async {
    await _client.postJson('/api/statements/reject', body: {'job_id': jobId});
  }

  Future<void> createBudget({
    required String name,
    String resetType = 'manual',
    Map<String, dynamic>? resetSchedule,
  }) async {
    await _client.postJson(
      '/api/budgets/',
      body: {
        'name': name,
        'reset_type': resetType,
        if (resetSchedule != null) 'reset_schedule': resetSchedule,
      },
    );
  }
}
