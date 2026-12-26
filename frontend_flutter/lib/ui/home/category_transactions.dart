import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../data/models/models.dart';
import '../transactions/transaction_flow_screens.dart';
import '../widgets/date_filter_bar.dart';

/// Opens the settled transactions of one category in one budget period.
/// [start] and [end] are its first and last day: no start = since the
/// beginning, no end = still running. Completes when the user comes back.
Future<void> openCategoryTransactions(
  BuildContext context, {
  required String budgetId,
  required String categoryId,
  required DateTime? start,
  required DateTime? end,
}) {
  final today = DateUtils.dateOnly(DateTime.now());
  final filters = (
    range: DateTimeRange(
      start: start == null
          ? DateTime(earliestFilterYear)
          : DateUtils.dateOnly(start),
      end: end == null || end.isAfter(today) ? today : DateUtils.dateOnly(end),
    ),
    filter: TransactionFilter(budgetId: budgetId, categoryIds: {categoryId}),
  );
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) =>
          TransactionsScreen(initialTab: 2, settledFilters: filters),
    ),
  );
}

/// Closes an open category card when the user taps anywhere outside it. What
/// they tapped still works. Scrolling doesn't close it, nor do taps on a screen
/// or dialog on top of this one.
class CollapseOnOutsideTap extends StatefulWidget {
  const CollapseOnOutsideTap({
    super.key,
    required this.expanded,
    required this.onCollapse,
    required this.child,
  });

  final bool expanded;
  final VoidCallback onCollapse;
  final Widget child;

  @override
  State<CollapseOnOutsideTap> createState() => _CollapseOnOutsideTapState();
}

class _CollapseOnOutsideTapState extends State<CollapseOnOutsideTap> {
  Offset? _down;

  // Only on release: closing it on touch would move the cards below it away
  // from under the finger.
  void _onUp(PointerUpEvent event) {
    final down = _down;
    _down = null;
    if (down == null || (event.position - down).distance > kTouchSlop) return;
    if (ModalRoute.of(context)?.isCurrent ?? true) widget.onCollapse();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    enabled: widget.expanded,
    onTapOutside: (event) => _down = event.position,
    onTapUpOutside: _onUp,
    child: widget.child,
  );
}

/// Shows whether a category card is open.
class CategoryExpandIcon extends StatelessWidget {
  const CategoryExpandIcon({super.key, required this.expanded});
  final bool expanded;

  @override
  Widget build(BuildContext context) => Icon(
    expanded
        ? Icons.keyboard_arrow_up_rounded
        : Icons.keyboard_arrow_down_rounded,
    size: 20,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
}

/// At the bottom of an open category card: a line with the button below it, on
/// the right. Same look as "Transfer Funds" on a Pot card (see pots_tab.dart).
class ViewTransactionsButton extends StatelessWidget {
  const ViewTransactionsButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Divider(height: 1, color: cs.outlineVariant.withAlpha(130)),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: Color.lerp(cs.primary, cs.surface, 0.92),
              foregroundColor: cs.primary,
              elevation: 2,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              // The card list measures its cards up front, and the default
              // extra tap space is not part of that measurement
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('View Transactions'),
          ),
        ),
      ],
    );
  }
}
