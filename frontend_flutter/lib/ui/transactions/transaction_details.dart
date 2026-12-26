import 'package:flutter/material.dart';

import '../../core/date_utils.dart' as du;
import '../../data/models/models.dart';

/// Everything known about a transaction, shown when its card is expanded.
/// Rows without a value are left out.
class TransactionDetails extends StatelessWidget {
  const TransactionDetails({
    super.key,
    required this.tx,
    required this.accountName,
    this.budgetName,
    this.categoryName,
  });

  final TransactionDto tx;
  final String accountName;
  final String? budgetName;
  final String? categoryName;

  String get _added {
    final when = du.formatLocalDateTime(tx.createdAt);
    return switch (tx.source) {
      'statement' => '$when, from a statement',
      'manual' => '$when, manually',
      _ => when,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final rows = <(String, String?)>[
      ('Description', tx.descriptionReadable),
      if (tx.description != tx.descriptionReadable)
        ('Bank text', tx.description),
      ('Note', tx.note),
      ('Account', accountName),
      ('Budget', budgetName),
      ('Category', categoryName),
      if (tx.settledAt != null)
        ('Settled', du.formatLocalDateTime(tx.settledAt)),
      ('Added', _added),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 17),
        for (final (label, value) in rows)
          if (value != null && value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(
                      label,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
