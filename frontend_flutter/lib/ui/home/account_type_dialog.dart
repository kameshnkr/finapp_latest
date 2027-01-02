import 'package:flutter/material.dart';

/// Asks before an account becomes cash, or bank again, steering towards bank.
///
/// [from] is the current type, null for a new account. Returns the type the
/// user settled on, or null when they closed the popup. Without anything to
/// ask, returns [to] right away.
Future<String?> confirmAccountType(
  BuildContext context, {
  required String? from,
  required String to,
}) async {
  if (to == (from ?? 'bank')) return to;
  return showDialog<String>(
    context: context,
    routeSettings: const RouteSettings(name: 'Account Type'),
    builder: (_) => _AccountTypeDialog(isNew: from == null, to: to),
  );
}

class _AccountTypeDialog extends StatelessWidget {
  const _AccountTypeDialog({required this.isNew, required this.to});

  final bool isNew;
  final String to;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toCash = to == 'cash';
    final (title, message) = switch ((toCash, isNew)) {
      (true, true) => (
          'Create as Cash?',
          "Cash accounts can't use statement uploads. If this is a bank "
              'account, choose Bank to keep its balance accurate.',
        ),
      (true, false) => (
          'Change to Cash?',
          "You won't be able to upload statements for this account. Adding "
              "transactions manually can make its balance differ from your bank's.",
        ),
      (false, _) => (
          'Change to Bank?',
          'Good choice! You can now upload statements to add transactions. '
              "You won't be able to add them manually any more.",
        ),
    };

    return AlertDialog(
      scrollable: true,
      titlePadding: const EdgeInsets.fromLTRB(24, 12, 8, 0),
      title: Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 18),
          if (toCash) ...[
            Text(
              'Recommended',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'bank'),
              child: Text(isNew ? 'Use Bank' : 'Keep as Bank'),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.pop(context, 'cash'),
              child: Text(isNew ? 'Create as Cash' : 'Change to Cash'),
            ),
          ] else
            FilledButton(
              onPressed: () => Navigator.pop(context, 'bank'),
              child: const Text('Confirm'),
            ),
        ],
      ),
    );
  }
}
