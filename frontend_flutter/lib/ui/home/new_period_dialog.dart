import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/snack_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/period_labels.dart';

/// Manual reset: ends the current period and starts a new one, from today
/// unless another date is picked.
void showNewPeriodDialog(BuildContext context, BudgetDto budget) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final currentStart = budget.periodStart == null
      ? null
      : DateUtils.dateOnly(DateTime.parse(budget.periodStart!).toLocal());

  if (currentStart != null && !currentStart.isBefore(today)) {
    showTopSnack(context, 'The current period already started today');
    return;
  }
  showDialog<void>(
    context: context,
    routeSettings: const RouteSettings(name: 'New Period'),
    builder: (_) => _NewPeriodDialog(
      budgetId: budget.id,
      today: today,
      firstDate: currentStart == null
          ? DateTime(today.year - 5)
          : DateTime(currentStart.year, currentStart.month, currentStart.day + 1),
    ),
  );
}

class _NewPeriodDialog extends StatefulWidget {
  const _NewPeriodDialog({
    required this.budgetId,
    required this.today,
    required this.firstDate,
  });

  final String budgetId;
  final DateTime today;
  final DateTime firstDate;

  @override
  State<_NewPeriodDialog> createState() => _NewPeriodDialogState();
}

class _NewPeriodDialogState extends State<_NewPeriodDialog> {
  late DateTime _start = widget.today;
  bool _saving = false;

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      routeSettings: const RouteSettings(name: 'Choose Date'),
      initialDate: _start,
      firstDate: widget.firstDate,
      lastDate: widget.today,
    );
    if (picked != null && mounted) setState(() => _start = picked);
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    try {
      await context.read<AppController>().resetBudget(
        widget.budgetId,
        startDate: _start == widget.today ? null : apiDate(_start),
      );
      if (!mounted) return;
      showTopSnack(context, 'New period started');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTopSnack(context, 'Error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AlertDialog(
      title: const Text('Start a new period?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The current period moves to Previous periods. '
            'Transactions count by their own date.',
          ),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _saving ? null : _pickDate,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 13,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _start == widget.today
                        ? 'Starts today'
                        : 'Starts ${shortDate(_start)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Change',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Start'),
        ),
      ],
    );
  }
}
