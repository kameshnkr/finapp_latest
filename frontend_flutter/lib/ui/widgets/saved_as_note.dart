import 'package:flutter/material.dart';

/// Below a name field: the [name] it will get. Bold to be noticed, but not blue,
/// which would look like a link. Null without one.
Widget? savedAsNote(BuildContext context, String? name) {
  if (name == null) return null;
  final theme = Theme.of(context);
  return Text.rich(
    TextSpan(
      text: 'Will be saved as ',
      children: [
        TextSpan(
          text: name,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
      ],
    ),
    style: theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
  );
}
