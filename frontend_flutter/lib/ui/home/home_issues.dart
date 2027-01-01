import '../../data/models/models.dart';
import '../../state/statement_upload.dart';
import '../../utils/amount_formatter.dart';
import 'budget_accounts_sheet.dart';

enum HomeIssueAction {
  gotIt('Got It'),
  settleDrafts('Settle Drafts'),
  settleDraftsFirst('Settle Drafts First'),
  adjustFunds('Adjust Funds'),
  fixAllocations('Fix Allocations'),
  addTransaction('Add Transaction'),
  uploadStatement('Upload Statement'),
  viewUpload('View Progress'),
  reviewUpload('Review'),
  viewFailedUpload('View');

  const HomeIssueAction(this.label);
  final String label;
}

/// A message in parts, as the names in it are bold.
typedef IssueText = List<({String text, bool isName})>;

/// Something the user should fix or know, shown in the bar on the home screen.
class HomeIssue {
  const HomeIssue(
    this.text, {
    required this.key,
    required this.action,
    this.accountId,
    this.budgetId,
  });

  final IssueText text;

  /// The same for the same problem, also when its message changes.
  final String key;
  final HomeIssueAction action;

  /// What it is about: an account, a budget, or neither.
  final String? accountId;
  final String? budgetId;

  String get message => text.map((p) => p.text).join();

  /// Whether to offer going to the account or budget. Adjust Funds and Fix
  /// Allocations already do that.
  bool get canShow =>
      (accountId ?? budgetId) != null &&
      action != HomeIssueAction.adjustFunds &&
      action != HomeIssueAction.fixAllocations;
}

({String text, bool isName}) _name(String text) => (text: text, isName: true);
({String text, bool isName}) _plain(String text) => (text: text, isName: false);

/// For a new user, about the budgets and accounts they start with.
final welcomeIssue = HomeIssue(
  [
    _plain('These budgets, accounts, and categories are pre-created for your '
        'reference. You can edit or remove them anytime.'),
  ],
  key: 'welcome',
  action: HomeIssueAction.gotIt,
);

/// About the statement upload, unless there is nothing to say: once it has
/// added drafts, those have their own message.
HomeIssue? uploadIssue(UploadPhase phase, String? jobId) {
  HomeIssue issue(String text, HomeIssueAction action) =>
      HomeIssue([_plain(text)], key: 'upload:$jobId:${action.name}', action: action);
  return switch (phase) {
    UploadPhase.sending || UploadPhase.processing => issue(
        'Statement upload in progress.', HomeIssueAction.viewUpload),
    UploadPhase.review => issue(
        'Statement upload completed. Waiting for review.',
        HomeIssueAction.reviewUpload),
    UploadPhase.failed =>
      issue('Statement upload failed.', HomeIssueAction.viewFailedUpload),
    UploadPhase.none || UploadPhase.locked || UploadPhase.completed => null,
  };
}

/// Pending drafts first, then accounts, then budgets, each with the one
/// furthest below zero first.
///
/// Settling drafts can clear a negative amount by itself, so while there are
/// drafts that comes before fixing it.
List<HomeIssue> findHomeIssues(List<AccountDto> accounts, int draftCount) {
  HomeIssue issue(
    IssueText problem,
    String fix,
    HomeIssueAction action, {
    required String key,
    String? accountId,
    String? budgetId,
  }) =>
      HomeIssue(
        [
          ...problem,
          _plain(draftCount > 0 ? ' Settling drafts may fix it.' : ' $fix'),
        ],
        key: key,
        action: draftCount > 0 ? HomeIssueAction.settleDraftsFirst : action,
        accountId: accountId,
        budgetId: budgetId,
      );

  final accountIssues = <({int paise, HomeIssue issue})>[];
  final budgets = <String, _NegativeBudget>{};
  for (final a in accounts) {
    final balance = toPaise(a.totalBalance);
    if (balance < 0) {
      // Its allocations exceed it as well, and can't be fixed until this is,
      // so that is left out.
      accountIssues.add((
        paise: balance,
        issue: issue(
          [_name(a.name), _plain(' balance is negative.')],
          a.isCash
              ? 'Add a transaction to correct it.'
              : 'Upload the latest statement to correct it.',
          a.isCash
              ? HomeIssueAction.addTransaction
              : HomeIssueAction.uploadStatement,
          key: 'balance:${a.id}',
          accountId: a.id,
        ),
      ));
      continue;
    }
    final unallocated = unallocatedIn(a);
    if (unallocated < 0) {
      accountIssues.add((
        paise: unallocated,
        issue: issue(
          [_name(a.name), _plain(' allocations exceed its balance.')],
          'Reduce them to match.',
          HomeIssueAction.fixAllocations,
          key: 'allocations:${a.id}',
          accountId: a.id,
        ),
      ));
    }
    for (final x in a.allocations) {
      final paise = toPaise(x.amount);
      if (paise >= 0) continue;
      (budgets[x.budgetId] ??= _NegativeBudget(x.budgetId, x.budgetName))
        ..paise += paise
        ..accountNames.add(a.name);
    }
  }

  accountIssues.sort((a, b) => a.paise.compareTo(b.paise));
  final negativeBudgets = budgets.values.toList()
    ..sort((a, b) => a.paise.compareTo(b.paise));

  return [
    if (draftCount > 0)
      HomeIssue(
        [
          _plain(draftCount == 1
              ? '1 draft pending. Settle it to see your latest balances.'
              : '$draftCount drafts pending. Settle them to see your latest balances.'),
        ],
        key: 'drafts',
        action: HomeIssueAction.settleDrafts,
      ),
    for (final a in accountIssues) a.issue,
    for (final b in negativeBudgets)
      issue(
        [
          _name(b.name),
          _plain(' is negative in '),
          if (b.accountNames.length == 1)
            _name(b.accountNames.single)
          else
            _plain('${b.accountNames.length} accounts'),
          _plain('.'),
        ],
        'Adjust funds to fix it.',
        HomeIssueAction.adjustFunds,
        key: 'budget:${b.id}',
        budgetId: b.id,
      ),
  ];
}

/// A budget with the accounts it is negative in.
class _NegativeBudget {
  _NegativeBudget(this.id, this.name);

  final String id;
  final String name;
  final accountNames = <String>[];

  /// Below zero, all of them together.
  int paise = 0;
}
