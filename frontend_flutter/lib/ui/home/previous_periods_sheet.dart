import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import '../../utils/period_labels.dart';
import 'budget_stats.dart';
import 'category_transactions.dart';

/// Finished periods of a budget, newest first. Always loaded fresh, because
/// settling a late transaction can change a past period.
void showPreviousPeriodsSheet(
  BuildContext context, {
  required String budgetId,
  required String budgetName,
}) {
  final api = context.read<AppController>().api;
  showModalBottomSheet<void>(
    context: context,
    routeSettings: const RouteSettings(name: 'Previous Periods'),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PreviousPeriodsSheet(
      budgetId: budgetId,
      budgetName: budgetName,
      load: () => api.fetchBudgetPeriods(budgetId),
    ),
  );
}

class PreviousPeriodsSheet extends StatefulWidget {
  const PreviousPeriodsSheet({
    super.key,
    required this.budgetId,
    required this.budgetName,
    required this.load,
  });

  final String budgetId;
  final String budgetName;
  final Future<List<BudgetPeriodDto>> Function() load;

  @override
  State<PreviousPeriodsSheet> createState() => _PreviousPeriodsSheetState();
}

class _PreviousPeriodsSheetState extends State<PreviousPeriodsSheet> {
  late Future<List<BudgetPeriodDto>> _periods = widget.load();

  /// Transactions may be edited while they are open, which changes the totals
  /// here. The current ones stay on screen until the new ones are in.
  Future<void> _viewTransactions(BudgetPeriodDto p, String categoryId) async {
    final start = p.startDate;
    await openCategoryTransactions(
      context,
      budgetId: widget.budgetId,
      categoryId: categoryId,
      start: start == null ? null : DateTime.parse(start),
      end: DateTime.parse(p.endDate),
    );
    if (!mounted) return;
    final List<BudgetPeriodDto> fresh;
    try {
      fresh = await widget.load();
    } catch (_) {
      return; // Keep what is shown
    }
    if (!mounted) return;
    setState(() {
      _periods = Future.value(fresh);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      // Nearly full height; the gap on top still shows it is a sheet.
      initialChildSize: 0.94,
      maxChildSize: 0.94,
      minChildSize: 0.5,
      snap: true,
      builder: (context, scrollController) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(budgetName: widget.budgetName),
          Expanded(
            child: FutureBuilder<List<BudgetPeriodDto>>(
              future: _periods,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return const _Message("Couldn't load previous periods");
                }
                final list = snapshot.data!;
                if (list.isEmpty) {
                  return const _Message('No previous periods yet');
                }
                return ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: list.length,
                  itemBuilder: (_, i) => _PeriodCard(
                    key: ValueKey(list[i].id),
                    period: list[i],
                    onViewTransactions: (categoryId) =>
                        _viewTransactions(list[i], categoryId),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Title and budget name, with the close button in the top right corner. Draws its own drag
/// handle, because the built-in one pushes everything below it down.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.budgetName});
  final String budgetName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Previous periods',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      budgetName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: 'Close',
                style: IconButton.styleFrom(
                  backgroundColor: cs.surfaceContainerHighest,
                  foregroundColor: cs.onSurfaceVariant,
                  fixedSize: const Size.square(32),
                  minimumSize: const Size.square(32),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.only(top: 8),
          width: 32,
          height: 4,
          decoration: BoxDecoration(
            color: cs.outlineVariant,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _PeriodCard extends StatefulWidget {
  const _PeriodCard({
    super.key,
    required this.period,
    required this.onViewTransactions,
  });
  final BudgetPeriodDto period;
  final ValueChanged<String> onViewTransactions;

  @override
  State<_PeriodCard> createState() => _PeriodCardState();
}

class _PeriodCardState extends State<_PeriodCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = widget.period;

    final estimated = double.tryParse(p.estimated) ?? 0;
    final spent = double.tryParse(p.spent) ?? 0;
    final funds = double.tryParse(p.fundsAvailable ?? '');
    final hasEstimated = estimated > 0;
    final canExpand = p.categories.isNotEmpty;

    final card = Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: canExpand
                ? () => setState(() => _expanded = !_expanded)
                : null,
            child: Padding(
              padding: AppInsets.card,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          periodLabel(p.startDate, p.endDate),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (canExpand)
                        Icon(
                          _expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Same layout as the current period's summary card
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              BudgetStatRow(
                                label: 'Estimated',
                                value: hasEstimated
                                    ? compactAmount(estimated)
                                    : '—',
                                valueColor: AppColors.number,
                              ),
                              const SizedBox(height: 8),
                              BudgetStatRow(
                                label: 'Spent',
                                value: compactAmount(spent),
                                valueColor: spent == 0
                                    ? cs.onSurfaceVariant
                                    : AppColors.loss,
                              ),
                            ],
                          ),
                        ),
                      ),
                      BudgetVerticalBar(
                        pct: hasEstimated
                            ? (spent / estimated).clamp(0.0, 1.0)
                            : 0.0,
                        hasPlanned: hasEstimated,
                        overBudget: hasEstimated && spent > estimated,
                        barColor: AppColors.loss.withAlpha(200),
                      ),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: BudgetStatColumn(
                            label: 'Funds left',
                            value: funds == null ? '—' : compactAmount(funds),
                            valueColor: funds == null
                                ? cs.onSurfaceVariant
                                : funds < 0
                                ? AppColors.loss
                                : AppColors.amount,
                            icon: Icons.account_balance_wallet_outlined,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_expanded)
                    BreakdownSection(
                      items: [
                        for (final c in p.categories)
                          (
                            type: c.categoryType,
                            estimated: double.tryParse(c.estimated) ?? 0,
                            spent: double.tryParse(c.spent) ?? 0,
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    // Expanded, a period looks like the current one on the budget screen.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        if (_expanded) ...[
          CategoryConnectorList(
            children: [
              for (final c in p.categories)
                _CategoryCard(
                  key: ValueKey(c.id),
                  category: c,
                  onViewTransactions: () => widget.onViewTransactions(c.id),
                ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

class _CategoryCard extends StatefulWidget {
  const _CategoryCard({
    super.key,
    required this.category,
    required this.onViewTransactions,
  });
  final PeriodCategoryDto category;
  final VoidCallback onViewTransactions;

  @override
  State<_CategoryCard> createState() => _CategoryCardState();
}

class _CategoryCardState extends State<_CategoryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.category;
    return CollapseOnOutsideTap(
      expanded: _expanded,
      onCollapse: () => setState(() => _expanded = false),
      child: Card(
        child: InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: AppInsets.card,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              c.name,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          CategoryTypeBadge(type: c.categoryType),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    CategoryExpandIcon(expanded: _expanded),
                  ],
                ),
                const SizedBox(height: 8),
                CategoryStatsRow(
                  estimated: double.tryParse(c.estimated) ?? 0,
                  spent: double.tryParse(c.spent) ?? 0,
                  remaining: double.tryParse(c.remaining) ?? 0,
                ),
                if (_expanded)
                  ViewTransactionsButton(onPressed: widget.onViewTransactions),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
