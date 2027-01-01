import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/snack_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/api_error_utils.dart';
import '../transactions/transaction_flow_screens.dart';
import '../widgets/date_filter_bar.dart';

/// One grey line at the end of the budgets or accounts, which opens to the
/// disabled ones. Nothing without any.
class DisabledSection extends StatefulWidget {
  const DisabledSection({
    super.key,
    required this.title,
    required this.items,
    required this.filterFor,
    required this.onEnable,
  });

  final String title;

  /// [amount] is what an account still has.
  final List<({String id, String name, String? amount})> items;

  /// Finds the transactions of one of them.
  final TransactionFilter Function(String id) filterFor;
  final Future<void> Function(String id) onEnable;

  @override
  State<DisabledSection> createState() => _DisabledSectionState();
}

class _DisabledSectionState extends State<DisabledSection> {
  bool _open = false;
  String? _enabling;

  void _toggle() {
    setState(() => _open = !_open);
    if (!_open) return;
    // It is at the end of the list, so what opens would be out of sight
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.of(context).position.ensureVisible(
        context.findRenderObject()!,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _view(String id) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TransactionsScreen(
          initialTab: 2,
          settledFilters: (
            range: DateTimeRange(
              start: DateTime(earliestFilterYear),
              end: DateUtils.dateOnly(DateTime.now()),
            ),
            filter: widget.filterFor(id),
          ),
        ),
      ),
    );
  }

  Future<void> _enable(String id, String name) async {
    final app = context.read<AppController>();
    setState(() => _enabling = id);
    String message = '$name enabled';
    try {
      await widget.onEnable(id);
    } catch (e) {
      message = friendlyApiError(e);
    }
    try {
      await app.refreshAccountsBudgets();
    } catch (_) {
      // The next reload catches up
    }
    if (!mounted) return;
    setState(() => _enabling = null);
    showTopSnack(context, message);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: _toggle,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Row(
              children: [
                Text(
                  '${widget.title} (${widget.items.length})',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  _open
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (_open)
          for (final item in widget.items)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.cardBorder),
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.name,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (item.amount != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 8, right: 8),
                          child: Text(
                            item.amount!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => _view(item.id),
                        style: TextButton.styleFrom(
                          foregroundColor: cs.onSurfaceVariant,
                        ),
                        child: const Text('View Transactions'),
                      ),
                      TextButton(
                        onPressed: _enabling == null
                            ? () => _enable(item.id, item.name)
                            : null,
                        child: Text(
                          _enabling == item.id ? 'Enabling…' : 'Enable',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
