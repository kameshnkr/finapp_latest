class UserDto {
  UserDto({required this.id, required this.email});
  final String id;
  final String email;

  factory UserDto.fromJson(Map<String, dynamic> j) =>
      UserDto(id: j['id'] as String, email: j['email'] as String);
}

class AccountDto {
  AccountDto({
    required this.id,
    required this.name,
    required this.totalBalance,
    required this.version,
    this.accountType = 'bank',
    this.lastStatementDate,
    this.allocations = const [],
  });

  final String id;
  final String name;
  final String totalBalance;
  final int version;

  /// 'bank' gets its transactions from statements, 'cash' from manual entries.
  final String accountType;

  /// The day of the latest transaction from a statement, null without any.
  final DateTime? lastStatementDate;
  final List<AllocationDto> allocations;

  bool get isCash => accountType == 'cash';

  factory AccountDto.fromJson(Map<String, dynamic> j) {
    final allocs = (j['allocations'] as List<dynamic>? ?? [])
        .map((e) => AllocationDto.fromJson(e as Map<String, dynamic>))
        .toList();
    return AccountDto(
      id: j['id'] as String,
      name: j['name'] as String,
      totalBalance: j['totalBalance'] as String,
      version: j['version'] as int,
      accountType: j['accountType'] as String? ?? 'bank',
      lastStatementDate: DateTime.tryParse(j['lastStatementDate'] as String? ?? ''),
      allocations: allocs,
    );
  }
}

/// An account that isn't used any more: hidden, but its transactions stay.
class DisabledAccountDto {
  DisabledAccountDto({
    required this.id,
    required this.name,
    required this.totalBalance,
    required this.disabledAt,
  });

  final String id;
  final String name;
  final String totalBalance;
  final String disabledAt;

  factory DisabledAccountDto.fromJson(Map<String, dynamic> j) =>
      DisabledAccountDto(
        id: j['id'] as String,
        name: j['name'] as String,
        totalBalance: j['totalBalance'] as String,
        disabledAt: j['disabledAt'] as String,
      );
}

/// The same for a budget, with all its categories by id.
class DisabledBudgetDto {
  DisabledBudgetDto({
    required this.id,
    required this.name,
    required this.disabledAt,
    this.categoryNames = const {},
  });

  final String id;
  final String name;
  final String disabledAt;
  final Map<String, String> categoryNames;

  factory DisabledBudgetDto.fromJson(Map<String, dynamic> j) =>
      DisabledBudgetDto(
        id: j['id'] as String,
        name: j['name'] as String,
        disabledAt: j['disabledAt'] as String,
        categoryNames: {
          for (final c in j['categories'] as List<dynamic>? ?? [])
            c['id'] as String: c['name'] as String,
        },
      );
}

/// A statement that is still being read, or waits for the user's review.
typedef UnfinishedUpload = ({String jobId, bool needsReview, String uploadedAt});

/// What has to be dealt with before an account can be disabled.
typedef AccountBlockers = ({int draftCount, List<UnfinishedUpload> uploads});

class AllocationDto {
  AllocationDto({
    required this.budgetId,
    required this.budgetName,
    required this.amount,
  });

  final String budgetId;
  final String budgetName;
  final String amount;

  factory AllocationDto.fromJson(Map<String, dynamic> j) => AllocationDto(
    budgetId: j['budgetId'] as String,
    budgetName: j['budgetName'] as String,
    amount: j['amount'] as String,
  );
}

class CategoryDto {
  CategoryDto({
    required this.id,
    required this.name,
    required this.estimated,
    required this.spent,
    required this.remaining,
    required this.categoryType,
    required this.version,
  });

  final String id;
  final String name;
  final String estimated;
  final String spent;
  final String remaining;

  /// 'fixed' | 'variable'
  final String categoryType;
  final int version;

  factory CategoryDto.fromJson(Map<String, dynamic> j) => CategoryDto(
    id: j['id'] as String,
    name: j['name'] as String,
    estimated: j['estimated'] as String,
    spent: j['spent'] as String,
    remaining: j['remaining'] as String,
    categoryType: j['categoryType'] as String? ?? 'variable',
    version: j['version'] as int,
  );
}

/// A deleted category: hidden, but old transactions still belong to it.
class ArchivedCategoryDto {
  ArchivedCategoryDto({
    required this.id,
    required this.name,
    required this.categoryType,
    required this.spent,
  });

  final String id;
  final String name;
  final String categoryType;

  /// Spent in the current period
  final String spent;

  factory ArchivedCategoryDto.fromJson(Map<String, dynamic> j) =>
      ArchivedCategoryDto(
        id: j['id'] as String,
        name: j['name'] as String,
        categoryType: j['categoryType'] as String? ?? 'variable',
        spent: j['spent'] as String,
      );
}

/// A default category the budget doesn't have, offered to be added.
typedef RecommendedCategory = ({String name, String categoryType});

class BudgetDto {
  BudgetDto({
    required this.id,
    required this.name,
    required this.resetType,
    this.resetSchedule,
    this.periodStart,
    this.periodEnd,
    required this.estimated,
    required this.spent,
    required this.fundsAvailable,
    required this.version,
    required this.categories,
    this.archivedCategories = const [],
    this.recommendedCategories = const [],
  });

  final String id;
  final String name;

  /// 'manual' | 'scheduled'
  final String resetType;

  /// Non-null for scheduled budgets: { type, date, is_last_day_of_month }
  final Map<String, dynamic>? resetSchedule;
  final String? periodStart;
  final String? periodEnd;
  final String estimated;
  final String spent;
  final String fundsAvailable;
  final int version;
  final List<CategoryDto> categories;
  final List<ArchivedCategoryDto> archivedCategories;
  final List<RecommendedCategory> recommendedCategories;

  factory BudgetDto.fromJson(Map<String, dynamic> j) {
    final cats = (j['categories'] as List<dynamic>? ?? [])
        .map((e) => CategoryDto.fromJson(e as Map<String, dynamic>))
        .toList();
    return BudgetDto(
      id: j['id'] as String,
      name: j['name'] as String,
      resetType: j['resetType'] as String? ?? 'manual',
      resetSchedule: j['resetSchedule'] as Map<String, dynamic>?,
      periodStart: j['periodStart'] as String?,
      periodEnd: j['periodEnd'] as String?,
      estimated: j['estimated'] as String,
      spent: j['spent'] as String,
      fundsAvailable: j['fundsAvailable'] as String,
      version: j['version'] as int,
      categories: cats,
      archivedCategories: (j['archivedCategories'] as List<dynamic>? ?? [])
          .map((e) => ArchivedCategoryDto.fromJson(e as Map<String, dynamic>))
          .toList(),
      recommendedCategories: [
        for (final e in j['recommendedCategories'] as List<dynamic>? ?? [])
          (
            name: e['name'] as String,
            categoryType: e['categoryType'] as String? ?? 'variable',
          ),
      ],
    );
  }
}

/// What the transaction lists are narrowed to, besides dates. Drafts only use the
/// account; they have no budget or category yet.
class TransactionFilter {
  const TransactionFilter({
    this.accountIds = const {},
    this.budgetId,
    this.categoryIds = const {},
  });

  /// Used as [budgetId] for transactions without a budget.
  static const unallocated = 'none';

  /// Empty = every account.
  final Set<String> accountIds;

  /// null = every budget.
  final String? budgetId;

  /// Empty = the whole budget, including its transfers.
  final Set<String> categoryIds;

  bool get isEmpty => accountIds.isEmpty && budgetId == null;
}

class TransactionDto {
  TransactionDto({
    required this.id,
    required this.accountId,
    required this.direction,
    required this.amount,
    required this.status,
    required this.version,
    this.budgetId,
    this.categoryId,
    this.source,
    this.transactionType,
    this.description,
    this.descriptionReadable,
    this.note,
    this.settledAt,
    this.transactionDate,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String accountId;
  final String? budgetId;
  final String? categoryId;
  final String direction;
  final String amount;
  final String status;
  /// 'manual' | 'statement'
  final String? source;
  final String? transactionType;

  /// Raw bank statement description (as printed in statement)
  final String? description;

  /// Human-friendly label extracted by LLM (e.g. "Meridian Restaurant")
  final String? descriptionReadable;
  final String? note;
  final String? settledAt;

  /// YYYY-MM-DD actual date from bank statement; null for manual transactions
  final String? transactionDate;
  final int version;
  final String createdAt;
  final String updatedAt;

  factory TransactionDto.fromJson(Map<String, dynamic> j) => TransactionDto(
    id: j['id'] as String,
    accountId: j['accountId'] as String,
    budgetId: j['budgetId'] as String?,
    categoryId: j['categoryId'] as String?,
    direction: j['direction'] as String,
    amount: j['amount'] as String,
    status: j['status'] as String,
    source: j['source'] as String?,
    transactionType: j['transactionType'] as String?,
    description: j['description'] as String?,
    descriptionReadable: j['descriptionReadable'] as String?,
    note: j['note'] as String?,
    settledAt: j['settledAt'] as String?,
    transactionDate: j['transactionDate'] as String?,
    version: j['version'] as int,
    createdAt: j['createdAt'] as String,
    updatedAt: j['updatedAt'] as String,
  );
}

/// A finished budget period. Dates are plain YYYY-MM-DD calendar days.
class BudgetPeriodDto {
  BudgetPeriodDto({
    required this.id,
    required this.endDate,
    required this.estimated,
    required this.spent,
    required this.categories,
    this.startDate,
    this.fundsAvailable,
  });

  final String id;

  /// null = since the beginning
  final String? startDate;

  /// Last day of the period
  final String endDate;
  final String estimated;
  final String spent;

  /// Funds left when it ended; null when that was never recorded
  final String? fundsAvailable;
  final List<PeriodCategoryDto> categories;

  factory BudgetPeriodDto.fromJson(Map<String, dynamic> j) => BudgetPeriodDto(
    id: j['id'] as String,
    startDate: j['startDate'] as String?,
    endDate: j['endDate'] as String,
    estimated: j['estimated'] as String,
    spent: j['spent'] as String,
    fundsAvailable: j['fundsAvailable'] as String?,
    categories: (j['categories'] as List<dynamic>? ?? [])
        .map((e) => PeriodCategoryDto.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

class PeriodCategoryDto {
  PeriodCategoryDto({
    required this.id,
    required this.name,
    required this.categoryType,
    required this.estimated,
    required this.spent,
    required this.remaining,
  });

  final String id;
  final String name;

  /// 'fixed' | 'variable'
  final String categoryType;
  final String estimated;
  final String spent;
  final String remaining;

  factory PeriodCategoryDto.fromJson(Map<String, dynamic> j) =>
      PeriodCategoryDto(
        id: j['id'] as String,
        name: j['name'] as String,
        categoryType: j['categoryType'] as String? ?? 'variable',
        estimated: j['estimated'] as String,
        spent: j['spent'] as String,
        remaining: j['remaining'] as String,
      );
}

/// Every pending draft, whatever its date. Dates are YYYY-MM-DD, null without drafts.
class DraftSummaryDto {
  DraftSummaryDto({
    required this.count,
    this.uploadedCount = 0,
    this.oldestDate,
    this.latestDate,
  });

  final int count;

  /// How many of them came from a statement.
  final int uploadedCount;
  final String? oldestDate;
  final String? latestDate;

  factory DraftSummaryDto.fromJson(Map<String, dynamic> j) => DraftSummaryDto(
    count: j['count'] as int,
    uploadedCount: j['uploadedCount'] as int? ?? 0,
    oldestDate: j['oldestDate'] as String?,
    latestDate: j['latestDate'] as String?,
  );
}

/// The drafts left of one statement upload.
class DraftUploadDto {
  DraftUploadDto({
    required this.id,
    required this.accountId,
    required this.count,
    required this.fromDate,
    required this.toDate,
    required this.uploadedAt,
  });

  final String id;
  final String accountId;
  final int count;

  /// YYYY-MM-DD
  final String fromDate;
  final String toDate;

  /// ISO-8601, UTC
  final String uploadedAt;

  factory DraftUploadDto.fromJson(Map<String, dynamic> j) => DraftUploadDto(
    id: j['id'] as String,
    accountId: j['accountId'] as String,
    count: j['count'] as int,
    fromDate: j['fromDate'] as String,
    toDate: j['toDate'] as String,
    uploadedAt: j['uploadedAt'] as String,
  );
}

/// How many just-settled transactions landed in one period.
class SettledPeriodDto {
  SettledPeriodDto({
    required this.count,
    this.startDate,
    this.endDate,
    this.isActive,
  });

  final int count;
  final String? startDate;

  /// Last day of the period; null when it is open-ended
  final String? endDate;

  /// null = outside every period of the budget
  final bool? isActive;

  factory SettledPeriodDto.fromJson(Map<String, dynamic> j) => SettledPeriodDto(
    count: j['count'] as int,
    startDate: j['startDate'] as String?,
    endDate: j['endDate'] as String?,
    isActive: j['isActive'] as bool?,
  );
}

// ══════════════════════════════════════════════════════════════════════════
// Budget Funds Reallocation — GET/POST /api/banking/reallocation. Field
// names mirror bankingReallocationService.ts exactly. Budget ≈ Investments'
// Pot, Account ≈ Investments' account-asset — see
// backend/logics/banking_logics/banking_budget_funds_reallocation.log and
// InvestmentsReallocationPotDto/InvestmentsReallocationPositionDto for the
// parallel shape.
// ══════════════════════════════════════════════════════════════════════════

/// One Account's current allocated amount to a given Budget, already
/// excluding zero-or-negative allocations (server-side) — every entry here
/// is guaranteed reallocatable.
class BankingReallocationAllocationDto {
  BankingReallocationAllocationDto({
    required this.accountId,
    required this.accountName,
    required this.amount,
  });

  final String accountId;
  final String accountName;
  final String amount;

  factory BankingReallocationAllocationDto.fromJson(Map<String, dynamic> j) =>
      BankingReallocationAllocationDto(
        accountId: j['accountId'] as String,
        accountName: j['accountName'] as String,
        amount: j['amount'] as String,
      );
}

/// One Budget's current funds-available total + full per-account allocation
/// breakdown, as needed to drive every default split/bound/cap in the
/// guided reallocation UI entirely client-side (no further round-trips
/// until the final submit).
class BankingReallocationBudgetDto {
  BankingReallocationBudgetDto({
    required this.id,
    required this.name,
    required this.fundsAvailable,
    required this.allocations,
  });

  final String id;
  final String name;
  final String fundsAvailable;
  final List<BankingReallocationAllocationDto> allocations;

  factory BankingReallocationBudgetDto.fromJson(Map<String, dynamic> j) {
    final allocations = (j['allocations'] as List<dynamic>? ?? [])
        .map(
          (e) => BankingReallocationAllocationDto.fromJson(
            e as Map<String, dynamic>,
          ),
        )
        .toList();
    return BankingReallocationBudgetDto(
      id: j['id'] as String,
      name: j['name'] as String,
      fundsAvailable: j['fundsAvailable'] as String,
      allocations: allocations,
    );
  }
}

class BankingReallocationDataDto {
  BankingReallocationDataDto({required this.budgets});

  final List<BankingReallocationBudgetDto> budgets;

  factory BankingReallocationDataDto.fromJson(Map<String, dynamic> j) {
    final budgets = (j['budgets'] as List<dynamic>? ?? [])
        .map(
          (e) =>
              BankingReallocationBudgetDto.fromJson(e as Map<String, dynamic>),
        )
        .toList();
    return BankingReallocationDataDto(budgets: budgets);
  }
}

/// The user's last upload, to find it again.
typedef LatestUpload = ({String jobId, bool isFinished});

class StatementJobDto {
  StatementJobDto({
    required this.jobId,
    required this.status,
    this.message,
    this.result,
    this.errorMessage,
    this.confirmationData,
    this.passwordSaved,
    this.expired = false,
  });

  final String jobId;

  /// Upload response only, when asked to remember a PDF password
  final bool? passwordSaved;

  /// UPLOADING | PROCESSING | VALIDATING | SAVING | COMPLETED | FAILED
  /// | AWAITING_CONFIRMATION | REJECTED
  final String status;

  /// REJECTED because it took too long, not by the user
  final bool expired;

  /// Progress message for in-progress states
  final String? message;

  /// Present when status == COMPLETED
  final StatementJobResultDto? result;

  /// Present when status == FAILED
  final String? errorMessage;

  /// Present when status == AWAITING_CONFIRMATION
  final StatementConfirmationDataDto? confirmationData;

  factory StatementJobDto.fromUploadJson(Map<String, dynamic> j) =>
      StatementJobDto(
        jobId: j['job_id'] as String,
        status: j['status'] as String,
        passwordSaved: j['password_saved'] as bool?,
      );

  factory StatementJobDto.fromStatusJson(Map<String, dynamic> j) {
    final resultMap = j['result'] as Map<String, dynamic>?;
    final confirmMap = j['confirmation_data'] as Map<String, dynamic>?;
    return StatementJobDto(
      jobId: '',
      status: j['status'] as String,
      message: j['message'] as String?,
      errorMessage: j['error_message'] as String?,
      expired: j['expired'] as bool? ?? false,
      result: resultMap != null
          ? StatementJobResultDto.fromJson(resultMap)
          : null,
      confirmationData: confirmMap != null
          ? StatementConfirmationDataDto.fromJson(confirmMap)
          : null,
    );
  }
}

/// Data returned when the job is in AWAITING_CONFIRMATION state.
class StatementConfirmationDataDto {
  StatementConfirmationDataDto({
    required this.delta,
    required this.allowedDelta,
    required this.deltaStatus,
    required this.dummyType,
    required this.latestDate,
    required this.totalExtracted,
    required this.duplicatesSkipped,
    required this.pendingCount,
    this.accountId,
    this.uploadedAt,
    this.acctDelta,
    this.acctDummyType,
    this.acctDbBalance,
    this.acctProjectedBalance,
    this.acctClosingBalance,
    this.verificationStatus = 'VERIFIED',
    this.verificationMessages = const [],
  });

  /// 'VERIFIED', 'FAILED' (see [verificationMessages]) or 'UNVERIFIED'
  /// (the statement prints nothing to check against)
  final String verificationStatus;
  final List<String> verificationMessages;

  /// The account it was uploaded for, and when (ISO-8601, UTC)
  final String? accountId;
  final String? uploadedAt;

  /// Absolute internal balance gap (₹) — from opening/closing check
  final double delta;

  /// Maximum allowed gap before it becomes an ERROR
  final double allowedDelta;

  /// 'OK', 'WARNING' or 'ERROR'
  final String deltaStatus;

  /// Direction of internal dummy transaction: 'CREDIT' or 'DEBIT'
  final String dummyType;

  /// Latest transaction date in the statement (YYYY-MM-DD)
  final String latestDate;

  final int totalExtracted;
  final int duplicatesSkipped;

  /// How many non-duplicate transactions are pending insertion
  final int pendingCount;

  // ── Account balance reconciliation fields ──────────────────────────────────

  /// Absolute account balance gap (₹); null = check was not triggered or passed
  final double? acctDelta;

  /// Direction of account balance reconciliation dummy: 'CREDIT' or 'DEBIT'
  final String? acctDummyType;

  /// Account total_balance from DB at time of processing
  final double? acctDbBalance;

  /// Projected balance after settling all statement drafts + new items
  final double? acctProjectedBalance;

  /// Statement closing balance used for the account check
  final double? acctClosingBalance;

  factory StatementConfirmationDataDto.fromJson(Map<String, dynamic> j) =>
      StatementConfirmationDataDto(
        delta: (j['delta'] as num).toDouble(),
        allowedDelta: (j['allowed_delta'] as num).toDouble(),
        deltaStatus: j['delta_status'] as String,
        dummyType: j['dummy_type'] as String? ?? 'DEBIT',
        latestDate: j['latest_date'] as String? ?? '',
        totalExtracted: (j['total_extracted'] as num).toInt(),
        duplicatesSkipped: (j['duplicates_skipped'] as num).toInt(),
        pendingCount: (j['pending_count'] as num).toInt(),
        accountId: j['account_id'] as String?,
        uploadedAt: j['uploaded_at'] as String?,
        acctDelta: j['acct_delta'] != null
            ? (j['acct_delta'] as num).toDouble()
            : null,
        acctDummyType: j['acct_dummy_type'] as String?,
        acctDbBalance: j['acct_db_balance'] != null
            ? (j['acct_db_balance'] as num).toDouble()
            : null,
        acctProjectedBalance: j['acct_projected_balance'] != null
            ? (j['acct_projected_balance'] as num).toDouble()
            : null,
        acctClosingBalance: j['acct_closing_balance'] != null
            ? (j['acct_closing_balance'] as num).toDouble()
            : null,
        verificationStatus: j['verification_status'] as String? ?? 'VERIFIED',
        verificationMessages:
            (j['verification_messages'] as List<dynamic>? ?? [])
                .cast<String>(),
      );
}

class StatementJobResultDto {
  StatementJobResultDto({
    required this.totalExtracted,
    required this.totalInserted,
    required this.duplicatesSkipped,
    required this.validationStatus,
    this.dummyInserted = false,
    this.acctDummyInserted = false,
  });

  final int totalExtracted;
  final int totalInserted;
  final int duplicatesSkipped;

  /// 'SUCCESS' | 'REVIEW_REQUIRED'
  final String validationStatus;

  /// Whether an internal balance adjustment dummy was inserted
  final bool dummyInserted;

  /// Whether an account balance reconciliation dummy was inserted
  final bool acctDummyInserted;

  factory StatementJobResultDto.fromJson(Map<String, dynamic> j) =>
      StatementJobResultDto(
        totalExtracted: (j['total_extracted'] as num).toInt(),
        totalInserted: (j['total_inserted'] as num).toInt(),
        duplicatesSkipped: (j['duplicates_skipped'] as num).toInt(),
        validationStatus: j['validation_status'] as String? ?? 'SUCCESS',
        dummyInserted: j['dummy_inserted'] as bool? ?? false,
        acctDummyInserted: j['acct_dummy_inserted'] as bool? ?? false,
      );
}

class TransactionPageDto {
  TransactionPageDto({
    required this.transactions,
    required this.hasMore,
    this.nextCursor,
  });

  final List<TransactionDto> transactions;
  final bool hasMore;
  final String? nextCursor;

  factory TransactionPageDto.fromJson(Map<String, dynamic> j) {
    final list = (j['transactions'] as List<dynamic>? ?? [])
        .map((e) => TransactionDto.fromJson(e as Map<String, dynamic>))
        .toList();
    return TransactionPageDto(
      transactions: list,
      hasMore: j['hasMore'] as bool? ?? false,
      nextCursor: j['nextCursor'] as String?,
    );
  }
}
