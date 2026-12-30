import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../utils/amount_formatter.dart';
import 'budget_picker_sheet.dart';

/// What one account holds for a budget.
typedef AccountShare = ({AccountDto account, int paise});

/// The accounts that hold money for the budget, or are negative in it. Every
/// account has an amount for every budget, so the zero ones are left out.
List<AccountShare> accountSharesOf(String budgetId, List<AccountDto> accounts) => [
      for (final a in accounts)
        for (final x in a.allocations)
          if (x.budgetId == budgetId && toPaise(x.amount) != 0)
            (account: a, paise: toPaise(x.amount)),
    ];

/// "3 accounts", or null without any.
String? accountCountLabel(int count) =>
    count == 0 ? null : '$count account${count == 1 ? '' : 's'}';

/// Shows which accounts the budget's money is in. [onShowAccount] opens the
/// Accounts tab, at the given account if there is one.
Future<void> showBudgetAccountsSheet(
  BuildContext context, {
  required String budgetName,
  required List<AccountShare> shares,
  required void Function(String? accountId) onShowAccount,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (context) {
      final theme = Theme.of(context);
      final cs = theme.colorScheme;
      final total = shares.fold(0, (sum, s) => sum + s.paise);

      void leaveTo(String? accountId) {
        Navigator.of(context).pop();
        onShowAccount(accountId);
      }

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
                      budgetName,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Funds Available',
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
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final s in shares)
                      _ShareTile(share: s, onTap: () => leaveTo(s.account.id)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: OutlinedButton(
                  onPressed: () => leaveTo(null),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  child: const Text('Go to Accounts'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ShareTile extends StatelessWidget {
  const _ShareTile({required this.share, required this.onTap});

  final AccountShare share;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
        child: Row(
          children: [
            Icon(
              share.account.isCash
                  ? Icons.payments_outlined
                  : Icons.account_balance_outlined,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                share.account.name,
                style: theme.textTheme.bodyMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              exactRupees(share.paise),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: share.paise < 0 ? AppColors.loss : null,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: cs.onSurfaceVariant.withAlpha(140),
            ),
          ],
        ),
      ),
    );
  }
}
