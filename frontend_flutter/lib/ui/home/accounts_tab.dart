import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import 'account_edit_sheet.dart';
import 'budget_accounts_sheet.dart';
import 'budget_editor_sheet.dart';
import 'disabled_section.dart';
import 'move_funds_screen.dart';

class AccountsTab extends StatefulWidget {
  const AccountsTab({super.key, required this.accountToShow});

  /// An account id set here is scrolled to and highlighted, then cleared.
  final ValueNotifier<String?> accountToShow;

  @override
  State<AccountsTab> createState() => _AccountsTabState();
}

class _AccountsTabState extends State<AccountsTab> {
  final _cardKeys = <String, GlobalKey>{};
  String? _highlightedId;
  Timer? _highlightTimer;

  @override
  void initState() {
    super.initState();
    widget.accountToShow.addListener(_showAccount);
    // Usually set just before this tab is opened. Starts once it is, so that
    // it can be followed.
    if (widget.accountToShow.value != null) {
      Future<void>.delayed(kTabScrollDuration, _showAccount);
    }
  }

  @override
  void dispose() {
    widget.accountToShow.removeListener(_showAccount);
    _highlightTimer?.cancel();
    super.dispose();
  }

  void _showAccount() {
    if (!mounted) return;
    final id = widget.accountToShow.value;
    final card = _cardKeys[id]?.currentContext;
    if (id == null || card == null) return;
    widget.accountToShow.value = null;

    // Not Scrollable.ensureVisible: that would also move the tabs around it.
    Scrollable.of(card).position.ensureVisible(
          card.findRenderObject()!,
          alignment: 0.05,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
        );
    setState(() => _highlightedId = id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _highlightedId = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final accounts = app.accounts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Fixed top bar ──────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => showCreateAccountSheet(context),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add New Account'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.amount,
              ),
            ),
          ),
        ),
        // ── Scrollable list ────────────────────────────────────────────────
        Expanded(
          child: accounts.isEmpty
              ? Center(
                  child: app.loading
                      ? const CircularProgressIndicator()
                      : const Text('No accounts yet.',
                          style: TextStyle(color: Colors.grey)),
                )
              // Not a ListView: a card has to exist to be scrolled to.
              : SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: AppInsets.screen,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final a in accounts)
                        _AccountCard(
                          key: _cardKeys.putIfAbsent(a.id, GlobalKey.new),
                          account: a,
                          highlighted: a.id == _highlightedId,
                        ),
                      DisabledSection(
                        title: 'Disabled accounts',
                        items: [
                          for (final a in app.disabledAccounts)
                            (
                              id: a.id,
                              name: a.name,
                              amount: exactRupees(toPaise(a.totalBalance)),
                            ),
                        ],
                        filterFor: (id) => TransactionFilter(accountIds: {id}),
                        onEnable: app.api.enableAccount,
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

/// How many budgets a card shows before "View more".
const _maxBudgets = 4;

/// The budgets to show when not all fit: negative ones first, then those with
/// money. They stay in their usual order.
List<AllocationDto> _mainBudgets(List<AllocationDto> all) {
  final main = {
    ...all.where((x) => toPaise(x.amount) < 0),
    ...all.where((x) => toPaise(x.amount) > 0),
    ...all,
  }.take(_maxBudgets).toSet();
  return all.where(main.contains).toList();
}

class _AccountCard extends StatefulWidget {
  const _AccountCard({
    super.key,
    required this.account,
    required this.highlighted,
  });

  final AccountDto account;
  final bool highlighted;

  @override
  State<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<_AccountCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final a = widget.account;
    final budgets = _expanded ? a.allocations : _mainBudgets(a.allocations);
    final balance = double.tryParse(a.totalBalance) ?? 0;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        side: widget.highlighted
            ? BorderSide(color: cs.primary, width: 2)
            : const BorderSide(color: AppColors.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header: name + balance + edit ─────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(a.name,
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600)),
                          ),
                          const SizedBox(width: 8),
                          _TypeBadge(isCash: a.isCash),
                        ],
                      ),
                      const SizedBox(height: 2),
                      // Balance — featured number (same visual weight as
                      // Spent/Available in budget cards)
                      Row(
                        children: [
                          Text(
                            compactAmount(balance),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.amount,
                              letterSpacing: -0.3,
                            ),
                          ),
                          _BalanceInfo(isCash: a.isCash),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => showEditAccountSheet(context, a.id),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: 'Edit account',
                  style: IconButton.styleFrom(
                    foregroundColor: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),

            // ── Where the balance is: Unallocated, then the budgets ───────
            if (a.allocations.isNotEmpty) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: cs.outlineVariant),
              const SizedBox(height: 4),
              _FundRow(
                name: 'Unallocated',
                amount: unallocatedIn(a) / 100,
                // With a negative balance, that is what has to be fixed
                highlighted:
                    widget.highlighted && balance >= 0 && unallocatedIn(a) < 0,
                isBudget: false,
                onTap: () => showMoveFunds(context, a, null),
              ),
              for (final x in budgets)
                _FundRow(
                  name: x.budgetName,
                  amount: double.tryParse(x.amount) ?? 0,
                  onTap: () => showMoveFunds(context, a, x.budgetId),
                ),
              if (a.allocations.length > _maxBudgets)
                _ViewMore(
                  hidden: a.allocations.length - budgets.length,
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shows the [hidden] budgets of a card, or with none hidden, fewer again.
class _ViewMore extends StatelessWidget {
  const _ViewMore({required this.hidden, required this.onTap});

  final int hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              hidden > 0 ? 'View $hidden more' : 'View less',
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              hidden > 0
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_up_rounded,
              size: 16,
              color: color,
            ),
          ],
        ),
      ),
    );
  }
}

/// Says, on tap, how to keep the balance next to it up to date.
class _BalanceInfo extends StatelessWidget {
  const _BalanceInfo({required this.isCash});
  final bool isCash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Tooltip(
      message: 'To keep this balance up to date, '
          '${isCash ? 'add your transactions' : 'upload your latest statements'}'
          ' and settle the drafts.',
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 6),
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      // Solid, as the default lets the rows behind it show through
      decoration: BoxDecoration(
        color: cs.inverseSurface,
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      textStyle: theme.textTheme.bodySmall?.copyWith(
        color: cs.onInverseSurface,
        height: 1.4,
      ),
      child: Padding(
        // Easier to tap than the icon alone
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  const _TypeBadge({required this.isCash});
  final bool isCash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(120),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isCash ? Icons.payments_outlined : Icons.account_balance_outlined,
            size: 11,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(isCash ? 'Cash' : 'Bank',
              style: theme.textTheme.labelSmall?.copyWith(color: color)),
        ],
      ),
    );
  }
}

/// One part of the balance. All of it opens Adjust Funds, not only the icon.
class _FundRow extends StatelessWidget {
  const _FundRow({
    required this.name,
    required this.amount,
    required this.onTap,
    this.isBudget = true,
    this.highlighted = false,
  });

  final String name;
  final double amount;
  final VoidCallback onTap;

  /// The unallocated money has a hollow dot instead of a filled one.
  final bool isBudget;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dotColor = cs.onSurfaceVariant.withAlpha(140);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: Ink(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: highlighted ? AppColors.loss.withAlpha(28) : null,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Row(
          children: [
            Container(
              width: isBudget ? 6 : 8,
              height: isBudget ? 6 : 8,
              margin: EdgeInsets.only(
                left: isBudget ? 1 : 0,
                right: isBudget ? 8 : 7,
                top: 1,
              ),
              decoration: BoxDecoration(
                color: isBudget ? dotColor : null,
                border: isBudget
                    ? null
                    : Border.all(color: cs.primary, width: 1.5),
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isBudget ? cs.onSurfaceVariant : cs.onSurface,
                  fontWeight: isBudget ? null : FontWeight.w600,
                ),
              ),
            ),
            Text(
              compactAmount(amount),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: amount < 0 ? AppColors.loss : cs.onSurface,
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              Icons.tune,
              size: 15,
              color: cs.primary,
              semanticLabel: 'Adjust',
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
