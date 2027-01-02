import 'package:flutter/material.dart';

import '../../data/models/models.dart';
import '../../utils/period_labels.dart';
import '../home/previous_periods_sheet.dart';

/// Tells the user, until they tap OK, that some of what they just settled
/// didn't land in the budget's current period.
Future<void> showSettledPeriodsDialog(
  BuildContext context, {
  required String budgetId,
  required String budgetName,
  required List<SettledPeriodDto> periods,
  required ValueChanged<bool> onHideChanged,
}) async {
  final viewPeriods = await showDialog<bool>(
    context: context,
    routeSettings: const RouteSettings(name: 'Settled Periods'),
    barrierDismissible: false,
    builder: (_) => SettledPeriodsDialog(
      budgetName: budgetName,
      periods: periods,
      onHideChanged: onHideChanged,
    ),
  );
  if (viewPeriods == true && context.mounted) {
    showPreviousPeriodsSheet(
      context,
      budgetId: budgetId,
      budgetName: budgetName,
    );
  }
}

/// Pops with true when the user wants to see the previous periods.
class SettledPeriodsDialog extends StatefulWidget {
  const SettledPeriodsDialog({
    super.key,
    required this.budgetName,
    required this.periods,
    required this.onHideChanged,
  });

  final String budgetName;
  final List<SettledPeriodDto> periods;

  /// Called whenever the "Don't show again" box is ticked or unticked.
  final ValueChanged<bool> onHideChanged;

  @override
  State<SettledPeriodsDialog> createState() => _SettledPeriodsDialogState();
}

class _SettledPeriodsDialogState extends State<SettledPeriodsDialog> {
  bool _hide = false;

  void _setHide(bool value) {
    setState(() => _hide = value);
    widget.onHideChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    final periods = widget.periods;
    final past = periods.where((p) => p.isActive == false).toList();
    final current = periods.where((p) => p.isActive == true);
    final uncounted = periods.where((p) => p.isActive == null);

    Widget row(String label, int count) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            count == 1 ? '1 transaction' : '$count transactions',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );

    return AlertDialog(
      scrollable: true,
      title: Text(
        past.isEmpty
            ? 'Not counted in any period'
            : past.length == 1
            ? 'Added to a past period'
            : 'Added to past periods',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.budgetName, style: muted),
          for (final p in past)
            row(periodLabel(p.startDate, p.endDate!), p.count),
          for (final p in current) row('Current period', p.count),
          for (final p in uncounted) row('Not in any period', p.count),
          if (past.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              "Past ones count in that period's spent, not the current one.",
              style: muted,
            ),
          ],
          if (uncounted.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              "Transactions dated before this budget's first period update your "
              "balance and funds, but don't show in any period's spent.",
              style: muted,
            ),
          ],
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _setHide(!_hide),
            child: Row(
              children: [
                Checkbox(
                  value: _hide,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => _setHide(v ?? false),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    "I understand. Don't show again for now",
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        if (past.isNotEmpty)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('View previous periods'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
