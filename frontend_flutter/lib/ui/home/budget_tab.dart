import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/analytics.dart';
import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import 'budget_accounts_sheet.dart';
import 'budget_detail_screen.dart';
import 'budget_editor_sheet.dart';
import 'disabled_section.dart';

class BudgetTab extends StatefulWidget {
  const BudgetTab({
    super.key,
    required this.budgetToShow,
    required this.onShowAccounts,
  });

  /// A budget id set here is scrolled to, highlighted and opened to the
  /// accounts it is negative in, then cleared.
  final ValueNotifier<String?> budgetToShow;

  /// Opens the Accounts tab.
  final VoidCallback onShowAccounts;

  @override
  State<BudgetTab> createState() => _BudgetTabState();
}

class _BudgetTabState extends State<BudgetTab> {
  final _cardKeys = <String, GlobalKey>{};
  String? _highlightedId;
  Timer? _highlightTimer;

  @override
  void initState() {
    super.initState();
    widget.budgetToShow.addListener(_showBudget);
    // Usually set just before this tab is opened. Starts once it is, so that
    // it can be followed.
    if (widget.budgetToShow.value != null) {
      Future<void>.delayed(kTabScrollDuration, _showBudget);
    }
  }

  @override
  void dispose() {
    widget.budgetToShow.removeListener(_showBudget);
    _highlightTimer?.cancel();
    super.dispose();
  }

  Future<void> _showBudget() async {
    if (!mounted) return;
    final id = widget.budgetToShow.value;
    final card = _cardKeys[id]?.currentContext;
    if (id == null || card == null) return;
    widget.budgetToShow.value = null;

    // Not Scrollable.ensureVisible: that would also move the tabs around it.
    await Scrollable.of(card).position.ensureVisible(
          card.findRenderObject()!,
          alignment: 0.05,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
        );
    if (!mounted) return;
    setState(() => _highlightedId = id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _highlightedId = null);
    });

    // Long enough to see which budget it is
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    for (final b in context.read<AppController>().budgets) {
      if (b.id == id) _openAccounts(b.id, b.name, markNegative: true);
    }
  }

  void _openAccounts(String? budgetId, String name, {bool markNegative = false}) {
    showBudgetAccountsSheet(
      context,
      budgetId: budgetId,
      name: name,
      onShowAccounts: widget.onShowAccounts,
      markNegative: markNegative,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final budgets = app.budgets;
    final accounts = app.accounts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Unallocated summary + Add button ───────────────────────────────
        if (!app.loading)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(
            children: [
              Expanded(
                // Shrinks on narrow screens rather than being cut off
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _UnallocatedCard(
                    paise: totalOf(null, accounts),
                    onTap: () {
                      Analytics.tap('Unallocated');
                      _openAccounts(null, 'Unallocated');
                    },
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                onPressed: () => showCreateBudgetSheet(context),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add New Budget'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: AppColors.amount,
                ),
              ),
            ],
          ),
        ),
        // ── Scrollable budget list ─────────────────────────────────────────
        Expanded(
          child: budgets.isEmpty
              ? Center(
                  child: app.loading
                      ? const CircularProgressIndicator()
                      : const Text('No budgets yet.',
                          style: TextStyle(color: Colors.grey)),
                )
              // Not a ListView: a card has to exist to be scrolled to.
              : SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: AppInsets.screen,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final b in budgets)
                        _BudgetCard(
                          key: _cardKeys.putIfAbsent(b.id, GlobalKey.new),
                          budget: b,
                          accountCount: accountCountOf(b.id, accounts),
                          highlighted: b.id == _highlightedId,
                          onOpenAccounts: () {
                            Analytics.tap('Funds Available');
                            _openAccounts(b.id, b.name);
                          },
                          onShowAccounts: widget.onShowAccounts,
                        ),
                      DisabledSection(
                        title: 'Disabled budgets',
                        items: [
                          for (final b in app.disabledBudgets)
                            (id: b.id, name: b.name, amount: null),
                        ],
                        filterFor: (id) => TransactionFilter(budgetId: id),
                        onEnable: app.api.enableBudget,
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    super.key,
    required this.budget,
    required this.accountCount,
    required this.highlighted,
    required this.onOpenAccounts,
    required this.onShowAccounts,
  });

  final BudgetDto budget;
  final int accountCount;
  final bool highlighted;
  final VoidCallback onOpenAccounts;

  /// Opens the Accounts tab, from the budget's own screen.
  final VoidCallback onShowAccounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final b = budget;

    final planned = double.tryParse(b.estimated) ?? 0;
    final spent = double.tryParse(b.spent) ?? 0;
    final available = double.tryParse(b.fundsAvailable) ?? 0;
    final hasPlanned = planned > 0;
    final double pct =
        hasPlanned ? (spent / planned).clamp(0.0, 1.0).toDouble() : 0.0;
    final overBudget = spent > planned && hasPlanned;

    final estimatedColor = AppColors.number;
    final spentColor =
        spent == 0 ? cs.onSurfaceVariant : AppColors.loss;
    final barColor = AppColors.loss.withAlpha(200);
    final dividerColor = cs.outlineVariant.withAlpha(80);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        side: highlighted
            ? BorderSide(color: cs.primary, width: 2)
            : const BorderSide(color: AppColors.cardBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ScreenView(
              name: 'Budget Details',
              child: BudgetDetailScreen(
                budgetId: b.id,
                onShowAccounts: onShowAccounts,
              ),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Name row ──────────────────────────────────────────────
              Row(
                children: [
                  // The same icon as budgets have in Adjust Funds
                  Icon(Icons.account_balance_wallet_outlined,
                      size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(b.name,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  // Blue, as opening the budget is the main action
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: cs.primary.withAlpha(20),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.chevron_right_rounded,
                        size: 20, color: cs.primary),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ── [Estimated+Spent] · [bar] | [Funds Available] ─────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Left half: Estimated + Spent (right-aligned to centre)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _StatRow(
                          label: 'Estimated',
                          value: hasPlanned ? compactAmount(planned) : '—',
                          valueColor: estimatedColor,
                          bold: true,
                        ),
                        const SizedBox(height: 8),
                        _StatRow(
                          label: 'Spent',
                          value: compactAmount(spent),
                          valueColor: spentColor,
                          bold: true,
                        ),
                      ],
                    ),
                  ),
                  // Vertical bar pinned at exact centre
                  _VerticalBar(
                    pct: pct,
                    hasPlanned: hasPlanned,
                    overBudget: overBudget,
                    barColor: barColor,
                  ),
                  // Right half: Funds Available (centered in right half)
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 0.5,
                          height: 48,
                          color: dividerColor,
                        ),
                        const SizedBox(width: 14),
                        // Shrinks on narrow screens rather than being cut off
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: FundsAvailableButton(
                              available: available,
                              accountCount: accountCount,
                              onTap: onOpenAccounts,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // ── Period / schedule info ─────────────────────────────────
              _PeriodRow(budget: b),
            ],
          ),
        ),
      ),
    );
  }

}

// ── Unallocated money ─────────────────────────────────────────────────────────

/// Opens which accounts it is in. Small, to stay behind the budgets, but tinted
/// and bold to be noticed.
class _UnallocatedCard extends StatelessWidget {
  const _UnallocatedCard({required this.paise, required this.onTap});

  final int paise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: Color.alphaBlend(cs.primary.withAlpha(16), Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: cs.primary.withAlpha(70)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Unallocated',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: cs.onSurface,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                compactAmount(paise / 100),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: paise < 0 ? AppColors.loss : AppColors.amount,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 16, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Inline label + value row for left-side stats ──────────────────────────────

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.label,
    required this.value,
    required this.valueColor,
    this.bold = false,
  });

  final String label;
  final String value;
  final Color valueColor;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
        Flexible(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: valueColor,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

// ── Vertical progress bar ──────────────────────────────────────────────────────

class _VerticalBar extends StatelessWidget {
  const _VerticalBar({
    required this.pct,
    required this.hasPlanned,
    required this.overBudget,
    required this.barColor,
  });

  final double pct;
  final bool hasPlanned;
  final bool overBudget;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final label = hasPlanned ? '${(pct * 100).round()}%' : '-';
    final labelColor =
        overBudget ? Colors.red.shade700 : cs.onSurfaceVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 10,
          height: 44,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Container(color: cs.surfaceContainerHighest),
                FractionallySizedBox(
                  heightFactor: hasPlanned ? pct.clamp(0.0, 1.0) : 0.0,
                  alignment: Alignment.bottomCenter,
                  child: Container(color: barColor),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: labelColor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

// ── Period row ─────────────────────────────────────────────────────────────────

String _shortMonth(int month) {
  const m = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  return m[month - 1];
}

String _fmtDate(DateTime d) => '${_shortMonth(d.month)} ${d.day}';

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({required this.budget});

  final BudgetDto budget;

  @override
  Widget build(BuildContext context) {
    final b = budget;
    final cs = Theme.of(context).colorScheme;

    final startDt = b.periodStart != null
        ? DateTime.parse(b.periodStart!).toLocal()
        : null;

    // period_end is exclusive – subtract 1 day to get the last day of the period
    final endDt = b.periodEnd != null
        ? DateTime.parse(b.periodEnd!).toLocal().subtract(const Duration(days: 1))
        : null;

    final isScheduled = b.resetType == 'scheduled';

    String? periodText;
    if (isScheduled && startDt != null && endDt != null) {
      periodText = '${_fmtDate(startDt)} – ${_fmtDate(endDt)}';
    } else if (startDt != null) {
      periodText = 'Since ${_fmtDate(startDt)}';
    }

    if (periodText == null) return const SizedBox.shrink();

    final muteColor = cs.onSurfaceVariant.withAlpha(140);
    const labelStyle = TextStyle(fontSize: 10.5, height: 1.2);

    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isScheduled ? Icons.autorenew_rounded : Icons.calendar_today_outlined,
            size: 10,
            color: muteColor,
          ),
          const SizedBox(width: 4),
          Text(
            periodText,
            style: labelStyle.copyWith(color: muteColor),
          ),
          if (isScheduled) ...[
            Text(
              '  ·  Monthly',
              style: labelStyle.copyWith(color: muteColor, letterSpacing: 0.2),
            ),
          ],
        ],
      ),
    );
  }
}
