import '../../data/models/models.dart';
import '../../utils/amount_formatter.dart';

enum HomeIssueAction {
  settleDrafts('Settle Drafts'),
  settleDraftsFirst('Settle Drafts First'),
  moveFunds('Move Funds'),
  fixBudgets('Fix Budgets'),
  addTransaction('Add Transaction'),
  uploadStatement('Upload Statement');

  const HomeIssueAction(this.label);
  final String label;
}

/// A message with the part that links to an account, if any, kept apart.
typedef IssueText = ({String before, String link, String after});

/// Something the user should fix, shown in the bar on the home screen.
class HomeIssue {
  const HomeIssue(
    this.text, {
    required this.action,
    this.account,
    this.budgetId,
  });

  final IssueText text;

  final HomeIssueAction action;

  /// The account the message links to. The one furthest below zero when the
  /// message is about several.
  final AccountDto? account;
  final String? budgetId;

  String get message => '${text.before}${text.link}${text.after}';
}

IssueText _plain(String text) => (before: text, link: '', after: '');

IssueText _append(IssueText text, String more) => (
      before: text.before,
      link: text.link,
      after: '${text.after} $more',
    );

/// Pending drafts first, then everything that is negative.
///
/// Settling drafts can clear a negative amount by itself, so while there are
/// drafts the negatives are one message that also leads to the drafts.
List<HomeIssue> findHomeIssues(List<AccountDto> accounts, int draftCount) {
  final negatives = [for (final a in accounts) ..._negativesOf(a)]
    ..sort((a, b) => b.paise.compareTo(a.paise));

  if (draftCount == 0) {
    return [
      for (final n in negatives)
        HomeIssue(
          _append(n.problem, n.fix),
          action: n.action,
          account: n.account,
          budgetId: n.budgetId,
        ),
    ];
  }
  return [
    HomeIssue(
      _plain(draftCount == 1
          ? '1 draft pending. Settle it to see your latest balances.'
          : '$draftCount drafts pending. Settle them to see your latest balances.'),
      action: HomeIssueAction.settleDrafts,
    ),
    if (negatives.isNotEmpty)
      HomeIssue(
        _append(_summary(negatives), 'Settling drafts may fix this.'),
        action: HomeIssueAction.settleDraftsFirst,
        account: negatives.first.account,
      ),
  ];
}

typedef _Negative = ({
  /// How far below zero, for sorting.
  int paise,
  IssueText problem,
  String fix,
  HomeIssueAction action,
  AccountDto account,
  String? budgetId,
  String? budgetName,
});

List<_Negative> _negativesOf(AccountDto account) {
  final balance = _paise(account.totalBalance);
  if (balance < 0) {
    // Its budgets can't be fixed by moving funds until this is, so they are
    // left out.
    return [
      (
        paise: -balance,
        problem: (
          before: '',
          link: account.name,
          after: ' balance is negative (${_rupees(balance)}).',
        ),
        fix: account.isCash
            ? 'Add a transaction to correct it.'
            : 'Upload the latest statement to correct it.',
        action: account.isCash
            ? HomeIssueAction.addTransaction
            : HomeIssueAction.uploadStatement,
        account: account,
        budgetId: null,
        budgetName: null,
      ),
    ];
  }

  final unallocated =
      account.allocations.fold(balance, (left, a) => left - _paise(a.amount));
  return [
    if (unallocated < 0)
      (
        paise: -unallocated,
        problem: (
          before: '',
          link: account.name,
          after: "'s budget allocations exceed its total balance "
              'by ${_rupees(-unallocated)}.',
        ),
        fix: 'Reduce one to match.',
        action: HomeIssueAction.fixBudgets,
        account: account,
        budgetId: null,
        budgetName: null,
      ),
    for (final a in account.allocations)
      if (_paise(a.amount) < 0)
        (
          paise: -_paise(a.amount),
          problem: (
            before: '${a.budgetName} is negative '
                '(${_rupees(_paise(a.amount))}) in the ',
            link: account.name,
            // Not "the Union Account account"
            after: account.name.trim().toLowerCase().endsWith('account')
                ? '.'
                : ' account.',
          ),
          fix: unallocated + _paise(a.amount) >= 0
              ? 'Add money from Unallocated.'
              : 'Add money from another budget.',
          action: HomeIssueAction.moveFunds,
          account: account,
          budgetId: a.budgetId,
          budgetName: a.budgetName,
        ),
  ];
}

IssueText _summary(List<_Negative> negatives) {
  if (negatives.length == 1) return negatives.single.problem;
  if (negatives.any((n) => n.budgetId == null)) {
    return (
      before: '',
      link: '${negatives.length} balances',
      after: ' are negative.',
    );
  }
  final budgets = {for (final n in negatives) n.budgetId};
  return budgets.length == 1
      ? (
          before: '${negatives.first.budgetName} is negative in ',
          link: '${negatives.length} accounts',
          after: '.',
        )
      : (before: '', link: '${budgets.length} budgets', after: ' are negative.');
}

/// Whole paise, so sums of amounts can be compared with zero exactly.
int _paise(String amount) => ((double.tryParse(amount) ?? 0) * 100).round();

/// The word joiner (U+2060) keeps the minus sign on the same line as the amount.
String _rupees(int paise) =>
    '${paise < 0 ? '-\u2060' : ''}₹${compactAmount(paise.abs() / 100)}';
