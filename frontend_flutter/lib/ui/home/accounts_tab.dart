import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import 'account_edit_sheet.dart';
import 'budget_editor_sheet.dart';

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
    // Usually set just before this tab is opened.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showAccount());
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
          duration: const Duration(milliseconds: 350),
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
    final accounts = context.watch<AppController>().accounts;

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
                  child: context.watch<AppController>().loading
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
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    super.key,
    required this.account,
    required this.highlighted,
  });

  final AccountDto account;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final a = account;
    final balance = double.tryParse(a.totalBalance) ?? 0;

    double totalAllocated = 0;
    for (final x in a.allocations) {
      totalAllocated += double.tryParse(x.amount) ?? 0;
    }
    final unallocated = balance - totalAllocated;
    final unallocatedColor =
        unallocated < 0 ? AppColors.loss : cs.onSurfaceVariant;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        side: highlighted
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
                      Text(
                        compactAmount(balance),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColors.amount,
                          letterSpacing: -0.3,
                        ),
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

            // ── Secondary line: Allocated · Unallocated ───────────────────
            // Mirrors "Planned · Spent" in budget cards
            if (a.allocations.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  _SecondaryChip(
                    label: 'Allocated',
                    value: compactAmount(totalAllocated),
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 16),
                  _SecondaryChip(
                    label: 'Unallocated',
                    value: compactAmount(unallocated),
                    color: unallocatedColor,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: cs.outlineVariant),
              const SizedBox(height: 10),

              // ── Per-budget allocation list ─────────────────────────────
              ...a.allocations.map((x) {
                final amt = double.tryParse(x.amount) ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.only(right: 8, top: 1),
                        decoration: BoxDecoration(
                          color: cs.onSurfaceVariant.withAlpha(140),
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Text(x.budgetName,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                      Text(
                        compactAmount(amt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: amt < 0 ? AppColors.loss : cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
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

class _SecondaryChip extends StatelessWidget {
  const _SecondaryChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: cs.onSurfaceVariant)),
        Text(value,
            style: theme.textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            )),
      ],
    );
  }
}
