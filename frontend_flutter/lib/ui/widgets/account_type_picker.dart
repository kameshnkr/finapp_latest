import 'package:flutter/material.dart';

/// Bank or cash, with what that means for adding transactions.
class AccountTypePicker extends StatelessWidget {
  const AccountTypePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// 'bank' or 'cash'
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(
              value: 'bank',
              icon: Icon(Icons.account_balance_outlined, size: 16),
              label: Text('Bank'),
            ),
            ButtonSegment(
              value: 'cash',
              icon: Icon(Icons.payments_outlined, size: 16),
              label: Text('Cash'),
            ),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.single),
        ),
        const SizedBox(height: 4),
        Text(
          value == 'cash'
              ? 'You add transactions manually.'
              : 'You use statement uploads to add transactions.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
