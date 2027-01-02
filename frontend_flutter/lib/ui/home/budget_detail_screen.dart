import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/models.dart';
import '../../core/snack_utils.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import '../../utils/names.dart';
import '../widgets/saved_as_note.dart';
import 'budget_accounts_sheet.dart';
import 'budget_stats.dart';
import 'category_transactions.dart';
import 'disable_sheets.dart';
import 'new_period_dialog.dart';
import 'previous_periods_sheet.dart';
import 'reallocate_budget_sheet.dart';

/// The "Reallocate Funds" flow is switched off, not removed: set this to true
/// to show its button again.
const _reallocateEnabled = false;

class BudgetDetailScreen extends StatefulWidget {
  const BudgetDetailScreen({
    super.key,
    required this.budgetId,
    required this.onShowAccounts,
  });

  final String budgetId;

  /// Opens the Accounts tab, once this screen is closed.
  final VoidCallback onShowAccounts;

  @override
  State<BudgetDetailScreen> createState() => _BudgetDetailScreenState();
}

class _BudgetDetailScreenState extends State<BudgetDetailScreen> {
  /// Still shown while this closes, once the budget is disabled.
  BudgetDto? _last;

  BudgetDto? _find(List<BudgetDto> budgets) {
    for (final b in budgets) {
      if (b.id == widget.budgetId) return b;
    }
    return _last;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final b = _last = _find(app.budgets);
    if (b == null) {
      return const Scaffold(body: Center(child: Text('Budget not found')));
    }

    final planned = double.tryParse(b.estimated) ?? 0;
    final spent = double.tryParse(b.spent) ?? 0;
    final available = double.tryParse(b.fundsAvailable) ?? 0;
    final hasPlanned = planned > 0;
    final pct = hasPlanned ? (spent / planned).clamp(0.0, 1.0).toDouble() : 0.0;
    final overBudget = spent > planned && hasPlanned;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(b.name, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _showEditSheet(context, b),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        actions: [],
      ),
      body: ListView(
        padding: AppInsets.screen,
        children: [
          // ── Summary card — mirrors list card layout ─────────────────────
          _BudgetSummaryCard(
            budget: b,
            accountCount: accountCountOf(b.id, app.accounts),
            planned: planned,
            spent: spent,
            available: available,
            hasPlanned: hasPlanned,
            pct: pct,
            overBudget: overBudget,
            // Hides the "Reallocate Funds" affordance entirely (not just
            // disables it) when the user has only a single Budget total —
            // there's nowhere to send funds to. Mirrors Investments' Pot
            // "Transfer" button (see pots_tab.dart's `canReallocate`).
            canReallocate: _reallocateEnabled && app.budgets.length > 1,
            onOpenAccounts: () => showBudgetAccountsSheet(
              context,
              budgetId: b.id,
              name: b.name,
              onShowAccounts: () {
                Navigator.of(context).pop();
                widget.onShowAccounts();
              },
            ),
          ),
          const SizedBox(height: 6),

          // ── Previous periods ─────────────────────────────────────────────
          _PreviousPeriodsButton(budget: b),

          const SizedBox(height: 14),

          // ── Schedule info row (read-only) ───────────────────────────────
          _ScheduleRow(
            budget: b,
            onEdit: () => _showEditSheet(context, b),
            onReset: () => showNewPeriodDialog(context, b),
          ),
          const SizedBox(height: 24),

          // ── Categories header ───────────────────────────────────────────
          Row(
            children: [
              Text(
                'Categories',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (b.categories.isNotEmpty) ...[
                const SizedBox(width: 8),
                _CountBadge(count: b.categories.length),
              ],
              const Spacer(),
              TextButton.icon(
                onPressed: () => _showAddCategorySheet(context, b.id),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add New'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // ── Categories with connector tree lines ────────────────────────
          if (b.categories.isEmpty)
            _EmptyCategoriesHint()
          else
            CategoryConnectorList(
              children: [
                for (final c in b.categories)
                  _CategoryEstimateCard(
                    key: ValueKey('${c.id}-${c.version}'),
                    budget: b,
                    category: c,
                  ),
              ],
            ),
          _DeletedCategoriesNote(categories: b.archivedCategories),
          if (b.recommendedCategories.isNotEmpty)
            _RecommendedCategories(budget: b),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Future<void> _showEditSheet(BuildContext context, BudgetDto budget) async {
    final disable = await showModalBottomSheet<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'Edit Budget'),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BudgetEditSheet(budget: budget),
    );
    if (disable != true || !context.mounted) return;
    final disabled = await showDisableBudgetSheet(context, budget.id);
    if (disabled && context.mounted) Navigator.of(context).pop();
  }

  void _showAddCategorySheet(BuildContext context, String budgetId) {
    showModalBottomSheet<void>(
      context: context,
      routeSettings: const RouteSettings(name: 'Add Category'),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddCategorySheet(budgetId: budgetId),
    );
  }
}

// ── Previous periods button ───────────────────────────────────────────────────

class _PreviousPeriodsButton extends StatelessWidget {
  const _PreviousPeriodsButton({required this.budget});
  final BudgetDto budget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => showPreviousPeriodsSheet(
        context,
        budgetId: budget.id,
        budgetName: budget.name,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.history_rounded, size: 13, color: cs.primary),
          const SizedBox(width: 5),
          Text(
            'View previous periods',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Explains why the visible categories can add up to less than the total.
class _DeletedCategoriesNote extends StatelessWidget {
  const _DeletedCategoriesNote({required this.categories});
  final List<ArchivedCategoryDto> categories;

  @override
  Widget build(BuildContext context) {
    final spent = categories.fold<double>(
      0,
      (sum, c) => sum + (double.tryParse(c.spent) ?? 0),
    );
    if (spent == 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 20, top: 2),
      child: Text(
        'Deleted categories · ₹${compactAmount(spent)} spent',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

// ── Recommended categories ────────────────────────────────────────────────────

/// Default categories the budget doesn't have, closed until tapped.
class _RecommendedCategories extends StatefulWidget {
  const _RecommendedCategories({required this.budget});
  final BudgetDto budget;

  @override
  State<_RecommendedCategories> createState() => _RecommendedCategoriesState();
}

class _RecommendedCategoriesState extends State<_RecommendedCategories> {
  bool _expanded = false;

  /// Name of the one being added.
  String? _adding;

  Future<void> _add(RecommendedCategory c) async {
    setState(() => _adding = c.name);
    final app = context.read<AppController>();
    try {
      await app.api.upsertCategory(
        widget.budget.id,
        name: c.name,
        estimated: '0',
        categoryType: c.categoryType,
      );
      await app.refreshAccountsBudgets();
      if (!mounted) return;
      showTopSnack(context, '${c.name} added');
    } catch (e) {
      if (!mounted) return;
      showTopSnack(context, "Couldn't add ${c.name}. Please try again.");
    } finally {
      if (mounted) setState(() => _adding = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final categories = widget.budget.recommendedCategories;
    return Padding(
      // As wide as the category cards above
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Material(
        color: cs.surfaceContainerLowest,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant.withAlpha(140)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Other recommended categories (${categories.length})',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              Divider(height: 1, color: cs.outlineVariant.withAlpha(140)),
              const SizedBox(height: 4),
              for (final c in categories)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                c.name,
                                style: theme.textTheme.bodyMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            CategoryTypeBadge(type: c.categoryType),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        // One at a time: the list changes once it is added
                        onPressed: _adding == null ? () => _add(c) : null,
                        icon: _adding == c.name
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.add, size: 16),
                        label: const Text('Add'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Budget summary card (mirrors list card layout) ────────────────────────────

class _BudgetSummaryCard extends StatefulWidget {
  const _BudgetSummaryCard({
    required this.budget,
    required this.accountCount,
    required this.planned,
    required this.spent,
    required this.available,
    required this.hasPlanned,
    required this.pct,
    required this.overBudget,
    required this.canReallocate,
    required this.onOpenAccounts,
  });

  final BudgetDto budget;

  /// How many accounts hold money for it.
  final int accountCount;
  final double planned;
  final double spent;
  final double available;
  final bool hasPlanned;
  final double pct;
  final bool overBudget;

  /// Hides the "Reallocate Funds" button entirely when the user only has
  /// one Budget total.
  final bool canReallocate;

  /// Opens which accounts the money is in, as on the home screen.
  final VoidCallback onOpenAccounts;

  @override
  State<_BudgetSummaryCard> createState() => _BudgetSummaryCardState();
}

class _BudgetSummaryCardState extends State<_BudgetSummaryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final estimatedColor = AppColors.number;
    final spentColor = widget.spent == 0 ? cs.onSurfaceVariant : AppColors.loss;
    final barColor = AppColors.loss.withAlpha(200);
    final dividerColor = cs.outlineVariant.withAlpha(80);

    final hasCategories = widget.budget.categories.isNotEmpty;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── [Estimated+Spent] | [bar] | [Funds Available] ─────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Left: Estimated + Spent + breakdown toggle
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BudgetStatRow(
                        label: 'Estimated',
                        value: widget.hasPlanned
                            ? compactAmount(widget.planned)
                            : '—',
                        valueColor: estimatedColor,
                      ),
                      const SizedBox(height: 8),
                      BudgetStatRow(
                        label: 'Spent',
                        value: compactAmount(widget.spent),
                        valueColor: spentColor,
                      ),
                      if (hasCategories) ...[
                        const SizedBox(height: 6),
                        GestureDetector(
                          onTap: () => setState(() => _expanded = !_expanded),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Breakdown',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                _expanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 14,
                                color: cs.primary,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // Centre: vertical bar
                BudgetVerticalBar(
                  pct: widget.pct,
                  hasPlanned: widget.hasPlanned,
                  overBudget: widget.overBudget,
                  barColor: barColor,
                ),
                // Right: everything in this column sits after the vertical
                // divider — Funds Available, amount, "N accounts", and the
                // Reallocate button — so the button lines up with the
                // stats instead of starting under/left of the divider.
                Expanded(
                  child: Center(
                    child: Padding(
                      // Small right-nudge of the whole group without
                      // overflowing the card (28px overflowed by ~1.5px).
                      padding: const EdgeInsets.only(left: 12),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: IntrinsicWidth(
                          child: IntrinsicHeight(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(width: 0.5, color: dividerColor),
                                const SizedBox(width: 14),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FundsAvailableButton(
                                      available: widget.available,
                                      accountCount: widget.accountCount,
                                      onTap: widget.onOpenAccounts,
                                    ),
                                    if (widget.canReallocate) ...[
                                      const SizedBox(height: 8),
                                      _ReallocateFundsButton(
                                        budgetId: widget.budget.id,
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            // ── Fixed / Variable breakdown (expanded) ──────────────────────
            if (_expanded && hasCategories)
              BreakdownSection(
                items: [
                  for (final c in widget.budget.categories)
                    (
                      type: c.categoryType,
                      estimated: double.tryParse(c.estimated) ?? 0,
                      spent: double.tryParse(c.spent) ?? 0,
                    ),
                  for (final c in widget.budget.archivedCategories)
                    (
                      type: c.categoryType,
                      estimated: 0,
                      spent: double.tryParse(c.spent) ?? 0,
                    ),
                ],
              ),
            // ── Period row (always at the bottom) ──────────────────────────
            _PeriodRow(budget: widget.budget),
          ],
        ),
      ),
    );
  }
}

/// "Reallocate Funds" entry point — opens the guided, multi-account Budget
/// transfer flow (ported from Investments' Pot "Transfer" button; see
/// `reallocate_budget_sheet.dart`). Deliberately compact (small icon/text,
/// tight padding) since it sits inside the narrower "Funds Available"
/// column rather than spanning the full card width.
class _ReallocateFundsButton extends StatelessWidget {
  const _ReallocateFundsButton({required this.budgetId});

  final String budgetId;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ElevatedButton.icon(
      onPressed: () => showReallocateBudgetSheet(context, budgetId: budgetId),
      icon: const Icon(Icons.sync_alt_rounded, size: 14),
      label: const Text('Reallocate Funds'),
      style: ElevatedButton.styleFrom(
        // Same subtle, brand-blue-derived tint as Investments' Pot
        // "Transfer Funds" button (see pots_tab.dart) — mixed heavily
        // toward `cs.surface` rather than using `cs.primaryContainer`
        // (which skews purple) or a solid `cs.primary` fill (too heavy).
        backgroundColor: Color.lerp(cs.primary, cs.surface, 0.92),
        foregroundColor: cs.primary,
        elevation: 2,
        textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

// ── Schedule info row (read-only) ─────────────────────────────────────────────

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.budget,
    required this.onEdit,
    required this.onReset,
  });
  final BudgetDto budget;
  final VoidCallback onEdit;
  final VoidCallback onReset;

  String _label() {
    if (budget.resetType != 'scheduled') return 'Manual reset';
    final sched = budget.resetSchedule;
    if (sched == null) return 'Scheduled – every month';
    final isLastDay = sched['is_last_day_of_month'] as bool? ?? false;
    if (isLastDay) return 'Resets · Every month on last day';
    final date = (sched['date'] as num?)?.toInt();
    if (date != null) return 'Resets · Every month on ${_ordinal(date)}';
    return 'Scheduled – every month';
  }

  String _ordinal(int n) {
    if (n == 1) return '1st';
    if (n == 2) return '2nd';
    if (n == 3) return '3rd';
    return '${n}th';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = cs.onSurfaceVariant;
    final isScheduled = budget.resetType == 'scheduled';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isScheduled ? Icons.autorenew_rounded : Icons.loop_rounded,
          size: 14,
          color: muted,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            _label(),
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: muted),
          ),
        ),
        const SizedBox(width: 10),
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onEdit,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              'Edit',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '·',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(width: 4),
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onReset,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              'New period',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Empty categories hint ─────────────────────────────────────────────────────

class _EmptyCategoriesHint extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 24),
      alignment: Alignment.center,
      child: Text(
        'No categories yet. Tap + Add New to create one.',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        textAlign: TextAlign.center,
      ),
    );
  }
}

// ── Count badge ───────────────────────────────────────────────────────────────

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: cs.onPrimaryContainer,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ── Category cards ────────────────────────────────────────────────────────────

class _CategoryEstimateCard extends StatefulWidget {
  const _CategoryEstimateCard({
    super.key,
    required this.budget,
    required this.category,
  });

  final BudgetDto budget;
  final CategoryDto category;

  @override
  State<_CategoryEstimateCard> createState() => _CategoryEstimateCardState();
}

class _CategoryEstimateCardState extends State<_CategoryEstimateCard> {
  bool _expanded = false;
  bool _editing = false;
  bool _saving = false;
  bool _deleting = false;
  late final TextEditingController _name;
  late final TextEditingController _estimated;
  late String _categoryType;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.category.name);
    _estimated = TextEditingController(text: widget.category.estimated);
    _categoryType = widget.category.categoryType;
  }

  @override
  void didUpdateWidget(covariant _CategoryEstimateCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category.version != widget.category.version ||
        oldWidget.category.id != widget.category.id) {
      _name.text = widget.category.name;
      _estimated.text = widget.category.estimated;
      _categoryType = widget.category.categoryType;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _estimated.dispose();
    super.dispose();
  }

  void _cancelEdit() {
    setState(() {
      _editing = false;
      _name.text = widget.category.name;
      _estimated.text = widget.category.estimated;
      _categoryType = widget.category.categoryType;
    });
  }

  /// An older name stays as it is until it is changed.
  String? get _nameError {
    final name = _name.text.trim();
    return name == widget.category.name ? null : nameTooLong(name);
  }

  Future<void> _save() async {
    final nameVal = _name.text.trim();
    if (nameVal.isEmpty || _nameError != null) return;
    final est = _estimated.text.trim().isEmpty ? '0' : _estimated.text.trim();
    setState(() => _saving = true);
    final app = context.read<AppController>();
    try {
      await app.api.upsertCategory(
        widget.budget.id,
        categoryId: widget.category.id,
        name: nameVal,
        estimated: est,
        categoryType: _categoryType,
        version: widget.category.version,
      );
      await app.refreshAccountsBudgets();
      if (!mounted) return;
      setState(() {
        _editing = false;
        _saving = false;
      });
      showTopSnack(context, 'Category updated');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTopSnack(context, 'Error: $e');
    }
  }

  /// A budget always keeps one category.
  bool get _isLast => widget.budget.categories.length <= 1;

  Future<void> _delete() async {
    if (_isLast) {
      showTopSnack(context, 'A budget needs at least one category');
      return;
    }
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'Delete Category'),
      builder: (ctx) => AlertDialog(
        title: const Text('Delete category?'),
        content: Text(
          'Delete "${widget.category.name}"? This cannot be undone. '
          'What was already spent in it still counts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _deleting = true);
    final app = context.read<AppController>();
    try {
      await app.api.deleteCategory(widget.budget.id, widget.category.id);
      await app.refreshAccountsBudgets();
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      showTopSnack(context, 'Error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = widget.category;

    final spent = double.tryParse(c.spent) ?? 0;
    final remaining = double.tryParse(c.remaining) ?? 0;
    final estimated = double.tryParse(c.estimated) ?? 0;

    return CollapseOnOutsideTap(
      expanded: _expanded,
      onCollapse: () => setState(() => _expanded = false),
      child: Card(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_deleting) LinearProgressIndicator(minHeight: 3, color: cs.error),
            if (_editing)
              Padding(padding: AppInsets.card, child: _buildEditMode(theme))
            else
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: AppInsets.card,
                  child: _buildReadMode(
                    theme,
                    cs,
                    c,
                    estimated,
                    spent,
                    remaining,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadMode(
    ThemeData theme,
    ColorScheme cs,
    CategoryDto c,
    double estimated,
    double spent,
    double remaining,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Name + badge | action icons pinned to right edge
        Row(
          children: [
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      c.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  CategoryTypeBadge(type: c.categoryType),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 17),
              tooltip: 'Edit',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _editing = true),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(
                Icons.delete_outline,
                size: 17,
                color: _isLast ? cs.outlineVariant : cs.error,
              ),
              tooltip: 'Delete',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _delete,
            ),
            const SizedBox(width: 6),
            CategoryExpandIcon(expanded: _expanded),
          ],
        ),
        const SizedBox(height: 8),
        CategoryStatsRow(
          estimated: estimated,
          spent: spent,
          remaining: remaining,
        ),
        if (_expanded) ViewTransactionsButton(onPressed: _viewTransactions),
      ],
    );
  }

  void _viewTransactions() {
    final start = widget.budget.periodStart;
    // First day of the next period
    final next = widget.budget.periodEnd;
    openCategoryTransactions(
      context,
      budgetId: widget.budget.id,
      categoryId: widget.category.id,
      start: start == null ? null : DateTime.parse(start).toLocal(),
      end: next == null
          ? null
          : DateTime.parse(next).toLocal().subtract(const Duration(days: 1)),
    );
  }

  Widget _buildEditMode(ThemeData theme) {
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_saving) LinearProgressIndicator(minHeight: 3, color: cs.primary),
        const SizedBox(height: 2),
        Text(
          'Edit category',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _name,
          enabled: !_saving,
          decoration: InputDecoration(
            labelText: 'Category name',
            isDense: true,
            errorText: _nameError,
            errorMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _estimated,
          enabled: !_saving,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
          ],
          decoration: const InputDecoration(
            labelText: 'Estimated',
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        _CategoryTypeToggle(
          value: _categoryType,
          onChanged: _saving
              ? (_) {}
              : (v) => setState(() => _categoryType = v),
        ),
        const SizedBox(height: 6),
        Text(
          'Spent ${widget.category.spent} · Remaining ${widget.category.remaining}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: _saving ? null : _cancelEdit,
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _saving || _nameError != null ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}

// ── Budget edit bottom sheet ──────────────────────────────────────────────────

class _BudgetEditSheet extends StatefulWidget {
  const _BudgetEditSheet({required this.budget});
  final BudgetDto budget;

  @override
  State<_BudgetEditSheet> createState() => _BudgetEditSheetState();
}

class _BudgetEditSheetState extends State<_BudgetEditSheet> {
  late String _resetType;
  late int _resetDaySelection;
  late final TextEditingController _name;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.budget.name);
    _resetType = widget.budget.resetType;
    if (_resetType == 'scheduled' && widget.budget.resetSchedule != null) {
      final sched = widget.budget.resetSchedule!;
      final isLastDay = sched['is_last_day_of_month'] as bool? ?? false;
      _resetDaySelection = isLastDay
          ? 29
          : ((sched['date'] as num?)?.toInt() ?? 1);
    } else {
      _resetDaySelection = 1;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _buildResetSchedule() {
    if (_resetType != 'scheduled') return null;
    final isLastDay = _resetDaySelection == 29;
    return {
      'type': 'every_month_on_date',
      'date': isLastDay ? null : _resetDaySelection,
      'is_last_day_of_month': isLastDay,
    };
  }

  List<DropdownMenuItem<int>> _buildResetDayItems() {
    return [
      for (int d = 1; d <= 28; d++)
        DropdownMenuItem(value: d, child: Text(_ordinal(d))),
      const DropdownMenuItem(value: 29, child: Text('Last day of month')),
    ];
  }

  String _ordinal(int n) {
    if (n == 1) return '1st';
    if (n == 2) return '2nd';
    if (n == 3) return '3rd';
    return '${n}th';
  }

  Future<void> _save() async {
    final nameVal = _name.text.trim();
    if (nameVal.isEmpty) return;
    setState(() => _saving = true);
    final app = context.read<AppController>();
    try {
      await app.api.updateBudgetMeta(
        widget.budget.id,
        name: nameVal,
        resetType: _resetType,
        resetSchedule: _buildResetSchedule(),
        version: widget.budget.version,
      );
      await app.refreshAccountsBudgets();
      if (!mounted) return;
      Navigator.of(context).pop();
      showTopSnack(context, 'Saved');
    } catch (e) {
      if (!mounted) return;
      showTopSnack(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.read<AppController>();
    // An older name stays as it is until it is changed
    final hint = _saving || _name.text.trim() == widget.budget.name
        ? noNameHint
        : nameHint(
            _name.text,
            name: formatBudgetName(_name.text),
            taken: [
              for (final b in app.budgets)
                if (b.id != widget.budget.id) b.name,
            ],
            disabled: app.disabledBudgets.map((b) => b.name),
          );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_saving) LinearProgressIndicator(minHeight: 3, color: cs.primary),
          const SizedBox(height: 4),
          Text(
            'Edit Budget',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Budget name',
              helper: savedAsNote(context, hint.savedAs),
              errorText: hint.error,
              errorMaxLines: 2,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _resetType,
            decoration: const InputDecoration(labelText: 'Reset Schedule'),
            items: const [
              DropdownMenuItem(value: 'manual', child: Text('Manual')),
              DropdownMenuItem(
                value: 'scheduled',
                child: Text('Scheduled – Every Month'),
              ),
            ],
            onChanged: (v) => setState(() => _resetType = v ?? 'manual'),
          ),
          if (_resetType == 'scheduled') ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              value: _resetDaySelection,
              decoration: const InputDecoration(labelText: 'Reset on'),
              items: _buildResetDayItems(),
              onChanged: (v) => setState(() => _resetDaySelection = v ?? 1),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving || hint.error != null ? null : _save,
            child: const Text('Save Changes'),
          ),
          const SizedBox(height: 4),
          DisableButton(
            what: 'budget',
            onlyOne: app.budgets.length <= 1,
            onPressed: _saving ? null : () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}

// ── Add category sheet ────────────────────────────────────────────────────────

class _AddCategorySheet extends StatefulWidget {
  const _AddCategorySheet({required this.budgetId});
  final String budgetId;

  @override
  State<_AddCategorySheet> createState() => _AddCategorySheetState();
}

class _AddCategorySheetState extends State<_AddCategorySheet> {
  final _name = TextEditingController();
  final _estimated = TextEditingController();
  String _categoryType = 'variable';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _estimated.dispose();
    super.dispose();
  }

  String? get _nameError => nameTooLong(_name.text.trim());

  Future<void> _create() async {
    final n = _name.text.trim();
    if (n.isEmpty || _nameError != null) return;
    final est = _estimated.text.trim();
    setState(() => _saving = true);
    final app = context.read<AppController>();
    try {
      await app.api.upsertCategory(
        widget.budgetId,
        name: n,
        estimated: est.isEmpty ? '0' : est,
        categoryType: _categoryType,
      );
      await app.refreshAccountsBudgets();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      showTopSnack(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_saving) LinearProgressIndicator(minHeight: 3, color: cs.primary),
          const SizedBox(height: 4),
          Text(
            'New Category',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'e.g. Groceries',
              errorText: _nameError,
              errorMaxLines: 2,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _estimated,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            decoration: const InputDecoration(
              hintText: '0',
              labelText: 'Estimated amount (optional)',
              prefixText: '₹ ',
            ),
            onSubmitted: (_) => _create(),
          ),
          const SizedBox(height: 12),
          _CategoryTypeToggle(
            value: _categoryType,
            onChanged: (v) => setState(() => _categoryType = v),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving || _nameError != null ? null : _create,
            child: const Text('Add Category'),
          ),
        ],
      ),
    );
  }
}

// ── Category type toggle (Fixed / Variable) ───────────────────────────────────

class _CategoryTypeToggle extends StatelessWidget {
  const _CategoryTypeToggle({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Widget chip(String type, String label) {
      final selected = value == type;
      return GestureDetector(
        onTap: () => onChanged(type),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : cs.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? cs.primary.withAlpha(120)
                  : cs.outlineVariant.withAlpha(160),
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Type',
          style: theme.textTheme.labelSmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 10),
        chip('variable', 'Variable'),
        const SizedBox(width: 8),
        chip('fixed', 'Fixed'),
      ],
    );
  }
}

// ── Period row (reused from list card) ────────────────────────────────────────

String _shortMonth(int month) {
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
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
    final endDt = b.periodEnd != null
        ? DateTime.parse(
            b.periodEnd!,
          ).toLocal().subtract(const Duration(days: 1))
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
            isScheduled
                ? Icons.autorenew_rounded
                : Icons.calendar_today_outlined,
            size: 10,
            color: muteColor,
          ),
          const SizedBox(width: 4),
          Text(periodText, style: labelStyle.copyWith(color: muteColor)),
          if (isScheduled)
            Text(
              '  ·  Monthly',
              style: labelStyle.copyWith(color: muteColor, letterSpacing: 0.2),
            ),
        ],
      ),
    );
  }
}
