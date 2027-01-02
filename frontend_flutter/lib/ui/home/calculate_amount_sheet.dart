import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../utils/amount_formatter.dart';
import 'budget_picker_sheet.dart';

/// [swap] is true when the money has to go the other way, from To to From.
typedef CalculatedAmount = ({int paise, bool swap});

/// Works out how much to move so that one side ends up with a wanted balance.
/// At least one of [from] and [to] must be given.
Future<CalculatedAmount?> showCalculateAmountSheet(
  BuildContext context, {
  required String accountName,
  required Fund? from,
  required Fund? to,
}) {
  return showModalBottomSheet<CalculatedAmount>(
    context: context,
    routeSettings: const RouteSettings(name: 'Calculate Amount'),
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (context) => Padding(
      padding: MediaQuery.viewInsetsOf(context),
      child: _CalculateAmountSheet(
        accountName: accountName,
        from: from,
        to: to,
      ),
    ),
  );
}

class _CalculateAmountSheet extends StatefulWidget {
  const _CalculateAmountSheet({
    required this.accountName,
    required this.from,
    required this.to,
  });

  final String accountName;
  final Fund? from;
  final Fund? to;

  @override
  State<_CalculateAmountSheet> createState() => _CalculateAmountSheetState();
}

class _CalculateAmountSheetState extends State<_CalculateAmountSheet> {
  final _target = TextEditingController();
  late bool _forTo = widget.to != null;

  Fund get _fund => (_forTo ? widget.to : widget.from)!;

  /// How much more [_fund] needs. Negative when it has too much, null until a
  /// balance is entered.
  int? get _needed => double.tryParse(_target.text) == null
      ? null
      : toPaise(_target.text) - _fund.paise;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final needed = _needed;
    final hasResult = needed != null && needed != 0;
    // To should receive and From should give; anything else is the other way.
    final swap = hasResult && (needed > 0) != _forTo;
    final amount = exactRupees((needed ?? 0).abs());

    final nameStyle =
        TextStyle(color: cs.primary, fontWeight: FontWeight.w700);

    final String result;
    if (needed == null) {
      result = 'It has ${exactRupees(_fund.paise)} now.';
    } else if (needed == 0) {
      result = 'It already has this much.';
    } else {
      result = 'You need to ${needed > 0 ? 'add' : 'send'} $amount'
          '${swap ? ', so From and To will swap' : ''}.';
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          if (widget.from != null && widget.to != null) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final (fund, forTo) in [
                  (widget.to!, true),
                  (widget.from!, false),
                ])
                  ChoiceChip(
                    label: Text(fund.name),
                    selected: _forTo == forTo,
                    onSelected: (_) => setState(() => _forTo = forTo),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text.rich(
            TextSpan(
              text: 'Expected final balance in ',
              children: [
                TextSpan(text: _fund.name, style: nameStyle),
                const TextSpan(text: ' in '),
                TextSpan(text: widget.accountName, style: nameStyle),
              ],
            ),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _target,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [amountInputFormatter],
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              prefixText: '₹ ',
              prefixStyle: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
              hintText: '0',
              hintStyle: TextStyle(color: cs.outline),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Text(
            result,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: hasResult
                ? () => Navigator.of(context)
                    .pop((paise: needed.abs(), swap: swap))
                : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(!hasResult
                ? 'Use Amount'
                : swap
                    ? 'Swap and use $amount'
                    : 'Use $amount'),
          ),
        ],
      ),
    );
  }
}

/// Digits with at most two decimals, and no more than the database can hold.
final amountInputFormatter =
    FilteringTextInputFormatter.allow(RegExp(r'^\d{0,12}\.?\d{0,2}'));
