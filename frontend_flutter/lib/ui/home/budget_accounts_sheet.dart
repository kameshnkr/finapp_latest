import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import 'budget_picker_sheet.dart';
import 'move_funds_screen.dart';

/// The part of the account's balance that is in no budget.
int unallocatedIn(AccountDto account) => account.allocations.fold(
      toPaise(account.totalBalance),
      (left, x) => left - toPaise(x.amount),
    );

/// What the account has in the budget.
int _budgetIn(AccountDto account, String budgetId) => account.allocations
    .where((x) => x.budgetId == budgetId)
    .fold(0, (sum, x) => sum + toPaise(x.amount));

/// What all accounts have in the budget together, or with null, unallocated.
int totalOf(String? budgetId, List<AccountDto> accounts) => accounts.fold(
      0,
      (sum, a) =>
          sum + (budgetId == null ? unallocatedIn(a) : _budgetIn(a, budgetId)),
    );

/// How many accounts hold money for the budget, or are negative in it. Every
/// account has an amount for every budget, so the zero ones don't count.
int accountCountOf(String budgetId, List<AccountDto> accounts) =>
    accounts.where((a) => _budgetIn(a, budgetId) != 0).length;

/// "3 accounts", or null without any.
String? accountCountLabel(int count) =>
    count == 0 ? null : '$count account${count == 1 ? '' : 's'}';

/// What a budget has, on a button for the accounts it is in.
class FundsAvailableButton extends StatelessWidget {
  const FundsAvailableButton({
    super.key,
    required this.available,
    required this.accountCount,
    required this.onTap,
  });

  final double available;
  final int accountCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // By the accounts, as +500 and -500 is also 0
    final isEmpty = accountCount == 0;
    final subtitleColor = isEmpty ? cs.primary : cs.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Funds Available',
          style: theme.textTheme.labelSmall
              ?.copyWith(color: cs.onSurfaceVariant, height: 1.2),
        ),
        const SizedBox(height: 4),
        Material(
          // Grey, so that it stays behind opening the budget
          color: cs.surfaceContainerHighest.withAlpha(110),
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 8, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    compactAmount(available),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: available < 0 ? AppColors.loss : AppColors.amount,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        accountCountLabel(accountCount) ?? 'Add funds',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: subtitleColor,
                          fontSize: 10,
                        ),
                      ),
                      Icon(Icons.keyboard_arrow_down_rounded,
                          size: 14, color: subtitleColor),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shows which accounts the budget's money is in, to adjust it in each. It
/// stays open below Adjust Funds, and shows the new amounts after it.
///
/// [budgetId] null = the unallocated money. [onShowAccounts] opens the
/// Accounts tab. With [markNegative], the accounts it is negative in stand out.
Future<void> showBudgetAccountsSheet(
  BuildContext context, {
  required String? budgetId,
  required String name,
  required VoidCallback onShowAccounts,
  bool markNegative = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    routeSettings: const RouteSettings(name: 'Budget Accounts'),
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _BudgetAccountsSheet(
      budgetId: budgetId,
      name: name,
      onShowAccounts: onShowAccounts,
      markNegative: markNegative,
    ),
  );
}

class _BudgetAccountsSheet extends StatefulWidget {
  const _BudgetAccountsSheet({
    required this.budgetId,
    required this.name,
    required this.onShowAccounts,
    required this.markNegative,
  });

  final String? budgetId;
  final String name;
  final VoidCallback onShowAccounts;
  final bool markNegative;

  @override
  State<_BudgetAccountsSheet> createState() => _BudgetAccountsSheetState();
}

class _BudgetAccountsSheetState extends State<_BudgetAccountsSheet> {
  /// Every account listed so far. One that is adjusted to zero stays, rather
  /// than being gone when coming back.
  final _listedIds = <String>{};

  int _paiseIn(AccountDto account) => widget.budgetId == null
      ? unallocatedIn(account)
      : _budgetIn(account, widget.budgetId!);

  Future<void> _addAccount(
    List<AccountDto> others, {
    required bool noBalance,
  }) async {
    final id = await showBudgetPicker(
      context,
      title: 'Choose Account',
      note: noBalance ? const _TabsNote() : null,
      // Only where money can come from: ₹0 would look like an empty account
      showAmounts: false,
      iconOf: (id) => _accountIcon(others.firstWhere((a) => a.id == id)),
      options: [
        for (final a in others)
          (
            fund: (id: a.id, name: a.name, paise: unallocatedIn(a)),
            disabledReason: _sourcesIn(a) != null
                ? null
                : a.isCash
                ? 'No balance, add a manual transaction'
                : 'No balance, upload latest statement',
            hint: _sourcesIn(a),
          ),
      ],
    );
    if (id == null || !mounted) return;
    await showMoveFunds(
      context,
      others.firstWhere((a) => a.id == id),
      widget.budgetId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accounts = context.watch<AppController>().accounts;
    final isBudget = widget.budgetId != null;

    _listedIds.addAll([
      for (final a in accounts)
        if (_paiseIn(a) != 0) a.id,
    ]);
    final listed = accounts.where((a) => _listedIds.contains(a.id)).toList();
    final others = accounts.where((a) => !_listedIds.contains(a.id)).toList();
    final total = totalOf(widget.budgetId, accounts);
    // Mostly a new user, before the first statement
    final noBalance = accounts.every((a) => _sourcesIn(a) == null);
    // Nothing to do in Unallocated then but to go where the note says
    final onlyNote = !isBudget && noBalance && listed.isEmpty;
    void addAccount() => _addAccount(others, noBalance: noBalance);
    const buttonSize = Size.fromHeight(44);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.name,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isBudget
                              ? 'Funds Available'
                              : 'Not allocated funds',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      Text(
                        exactRupees(total),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: total < 0 ? AppColors.loss : AppColors.amount,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            if (listed.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: Column(
                  children: [
                    Text(
                      accounts.isEmpty
                          ? 'You have no accounts yet.'
                          : noBalance
                          ? 'No accounts have balance, upload statement to '
                                'update balance'
                          : isBudget
                          ? 'No funds allocated, choose accounts to allocate '
                                'money to this budget'
                          : 'All funds allocated',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    // For a budget, Choose Account shows it
                    if (onlyNote) ...[
                      const SizedBox(height: 14),
                      const _TabsNote(),
                    ],
                  ],
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final a in listed)
                      _AccountTile(
                        account: a,
                        budgetId: widget.budgetId,
                        paise: _paiseIn(a),
                        marked: widget.markNegative && _paiseIn(a) < 0,
                      ),
                  ],
                ),
              ),
            if (onlyNote)
              const SizedBox(height: 12)
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isBudget && others.isNotEmpty)
                      // Stands out when it is the only thing to do here
                      listed.isEmpty
                          ? FilledButton(
                              onPressed: addAccount,
                              style: FilledButton.styleFrom(
                                minimumSize: buttonSize,
                              ),
                              child: const Text('Choose Account'),
                            )
                          : OutlinedButton.icon(
                              onPressed: addAccount,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add another account'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: buttonSize,
                              ),
                            ),
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onShowAccounts();
                      },
                      child: const Text('Go to Accounts'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Where to go when there is no money yet. Stands out a little, but nothing in
/// it is blue: it can't be tapped.
class _TabsNote extends StatelessWidget {
  const _TabsNote();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final style = theme.textTheme.bodyMedium
        ?.copyWith(fontSize: 12, letterSpacing: 0, color: cs.onSurface);

    Widget line(IconData icon, String tab, String toDo) => Row(
      children: [
        Icon(icon, size: 15, color: cs.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(
            TextSpan(
              text: 'Go to ',
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: cs.onSurface.withAlpha(22),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      tab,
                      style: style?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                TextSpan(text: ' to $toDo'),
              ],
            ),
            style: style,
          ),
        ),
      ],
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: cs.primary.withAlpha(20),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Column(
        children: [
          // First, as this is what brings in money
          line(Icons.receipt_long_outlined, 'Transactions', 'add transactions'),
          const SizedBox(height: 7),
          line(
            Icons.account_balance_outlined,
            'Accounts',
            'create or modify accounts',
          ),
        ],
      ),
    );
  }
}

/// Where money can come from in an account that has none for the budget yet, or
/// null when there is none at all.
String? _sourcesIn(AccountDto account) {
  final budgets = account.allocations.any((x) => toPaise(x.amount) > 0);
  if (unallocatedIn(account) > 0) {
    return budgets
        ? 'Adjust from unallocated or other budgets'
        : 'Adjust from unallocated';
  }
  return budgets ? 'Adjust from other budgets' : null;
}

IconData _accountIcon(AccountDto account) => account.isCash
    ? Icons.payments_outlined
    : Icons.account_balance_outlined;

/// One account. All of it opens Adjust Funds, as its button does.
class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.account,
    required this.budgetId,
    required this.paise,
    required this.marked,
  });

  final AccountDto account;
  final String? budgetId;
  final int paise;
  final bool marked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Without budgets there is nowhere to move it.
    final canAdjust = account.allocations.isNotEmpty;
    return InkWell(
      onTap: canAdjust ? () => showMoveFunds(context, account, budgetId) : null,
      child: Ink(
        color: marked ? AppColors.loss.withAlpha(24) : null,
        padding: EdgeInsets.fromLTRB(20, 4, canAdjust ? 12 : 20, 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Icon(_accountIcon(account), size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  account.name,
                  style: theme.textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                exactRupees(paise),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: paise < 0 ? AppColors.loss : null,
                ),
              ),
              if (canAdjust) ...[
                const SizedBox(width: 4),
                AdjustButton(account: account, budgetId: budgetId),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
