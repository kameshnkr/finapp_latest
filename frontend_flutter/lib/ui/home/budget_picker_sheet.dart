import 'package:flutter/material.dart';

import '../../utils/amount_formatter.dart';

/// Something money can be moved from or to: a budget, or the unallocated money.
typedef Fund = ({String id, String name, int paise});

/// A row in the picker. With [disabledReason] it can't be picked; [hint] is
/// only a note.
typedef FundOption = ({Fund fund, String? disabledReason, String? hint});

/// Returns the id of the picked fund, or null when closed without picking.
/// [iconOf] gives the icon of each by its id, when they are not budgets. [note]
/// is shown below the title.
Future<String?> showBudgetPicker(
  BuildContext context, {
  required String title,
  required List<FundOption> options,
  Widget? note,
  String? selectedId,
  bool showAmounts = true,
  IconData Function(String id)? iconOf,
}) {
  return showModalBottomSheet<String>(
    context: context,
    routeSettings: const RouteSettings(name: 'Choose Budget'),
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (context) {
      final theme = Theme.of(context);
      final cs = theme.colorScheme;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (note != null) ...[const SizedBox(height: 6), note],
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: cs.outlineVariant),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: options.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    indent: 20,
                    endIndent: 20,
                    color: cs.outlineVariant.withAlpha(100),
                  ),
                  itemBuilder: (context, i) => _FundTile(
                    option: options[i],
                    selected: options[i].fund.id == selectedId,
                    showAmount: showAmounts,
                    icon: iconOf?.call(options[i].fund.id) ??
                        Icons.account_balance_wallet_outlined,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.outlineVariant,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _FundTile extends StatelessWidget {
  const _FundTile({
    required this.option,
    required this.selected,
    required this.showAmount,
    required this.icon,
  });

  final FundOption option;
  final bool selected;
  final bool showAmount;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fund = option.fund;
    final disabled = option.disabledReason != null;
    final note = option.disabledReason ?? option.hint;

    return InkWell(
      onTap: disabled ? null : () => Navigator.of(context).pop(fund.id),
      child: Opacity(
        opacity: disabled ? 0.45 : 1,
        child: Container(
          color: selected ? cs.primaryContainer.withAlpha(60) : null,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withAlpha(90),
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 17,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fund.name,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (note != null)
                      Text(
                        note,
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (showAmount) ...[
                const SizedBox(width: 8),
                Text(
                  exactRupees(fund.paise),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fund.paise < 0 ? cs.error : cs.onSurfaceVariant,
                  ),
                ),
              ],
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check_circle_rounded, size: 18, color: cs.primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
