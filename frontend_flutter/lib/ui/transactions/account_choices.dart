import 'package:flutter/material.dart';

import '../../data/models/models.dart';

/// The accounts that can be picked, then a note and the ones that can't:
/// manual entries are for cash accounts, statements for bank accounts.
class AccountChoices extends StatelessWidget {
  const AccountChoices({
    super.key,
    required this.accounts,
    required this.manual,
    required this.tile,
  });

  final List<AccountDto> accounts;

  /// true for manual entries, false for statements.
  final bool manual;
  final Widget Function(AccountDto account) tile;

  @override
  Widget build(BuildContext context) {
    final others = accounts.where((a) => a.isCash != manual).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in accounts)
          if (a.isCash == manual) tile(a),
        if (others.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 10),
            child: AccountTypeNote(
              manual
                  ? 'Bank accounts are updated from statements. Use Statement.'
                  : "Cash accounts don't have statements. Use Manual.",
            ),
          ),
          for (final a in others)
            Opacity(
              opacity: 0.45,
              child: ExcludeFocus(child: IgnorePointer(child: tile(a))),
            ),
        ],
      ],
    );
  }
}

class AccountTypeNote extends StatelessWidget {
  const AccountTypeNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(Icons.info_outline, size: 14, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              style: theme.textTheme.bodySmall?.copyWith(color: color)),
        ),
      ],
    );
  }
}
