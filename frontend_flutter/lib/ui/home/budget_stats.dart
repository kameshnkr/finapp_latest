import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../utils/amount_formatter.dart';

// Shared by the current period (budget screen) and Previous periods, so both
// always look the same.

typedef BreakdownItem = ({String type, double estimated, double spent});

/// Estimated and spent, split into fixed and variable categories.
class BreakdownSection extends StatelessWidget {
  const BreakdownSection({super.key, required this.items});

  final List<BreakdownItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = cs.onSurfaceVariant;

    double fixedEst = 0, fixedSp = 0, varEst = 0, varSp = 0;
    for (final i in items) {
      if (i.type == 'fixed') {
        fixedEst += i.estimated;
        fixedSp += i.spent;
      } else {
        varEst += i.estimated;
        varSp += i.spent;
      }
    }

    final labelStyle = theme.textTheme.labelSmall?.copyWith(color: muted);
    final typeStyle = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final valStyle = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
    );

    // Rows = Estimated / Spent  ·  Columns = Fixed / Variable
    // Mirrors the main card's "Estimated … Spent …" row presentation.
    const double labelW = 72;
    const double valueW = 60;

    Widget val(double v, {bool isSpent = false}) {
      final color = isSpent
          ? (v > 0 ? AppColors.loss : muted)
          : AppColors.number;
      return Text(compactAmount(v), style: valStyle?.copyWith(color: color));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Container(height: 0.5, color: cs.outlineVariant.withAlpha(100)),
        const SizedBox(height: 10),
        // Header row:  [blank]  Fixed  Variable
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: labelW),
            SizedBox(
              width: valueW,
              child: Text('Fixed', style: typeStyle),
            ),
            const SizedBox(width: 14),
            SizedBox(
              width: valueW,
              child: Text('Variable', style: typeStyle),
            ),
          ],
        ),
        const SizedBox(height: 7),
        // Estimated row
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: labelW,
              child: Text('Estimated', style: labelStyle),
            ),
            SizedBox(width: valueW, child: val(fixedEst)),
            const SizedBox(width: 14),
            SizedBox(width: valueW, child: val(varEst)),
          ],
        ),
        const SizedBox(height: 5),
        // Spent row
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: labelW,
              child: Text('Spent', style: labelStyle),
            ),
            SizedBox(width: valueW, child: val(fixedSp, isSpent: true)),
            const SizedBox(width: 14),
            SizedBox(width: valueW, child: val(varSp, isSpent: true)),
          ],
        ),
      ],
    );
  }
}

/// Small "Fixed" / "Variable" pill shown next to a category name.
class CategoryTypeBadge extends StatelessWidget {
  const CategoryTypeBadge({super.key, required this.type});

  /// 'fixed' | 'variable'
  final String type;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isFixed = type == 'fixed';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: isFixed
            ? cs.primaryContainer.withAlpha(180)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        border: isFixed
            ? null
            : Border.all(color: cs.outlineVariant, width: 0.8),
      ),
      child: Text(
        isFixed ? 'Fixed' : 'Variable',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10,
          color: isFixed ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Estimated, spent and remaining of a category, with the used % circle.
class CategoryStatsRow extends StatelessWidget {
  const CategoryStatsRow({
    super.key,
    required this.estimated,
    required this.spent,
    required this.remaining,
  });

  final double estimated;
  final double spent;
  final double remaining;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Fixed-width chips line up from card to card and share spare width evenly;
    // they only shrink when a narrow screen leaves no room.
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: SizedBox(
            width: 66,
            child: _StatChip(
              label: 'Estimated',
              value: compactAmount(estimated),
              color: cs.primary,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: SizedBox(
            width: 66,
            child: _StatChip(
              label: 'Spent',
              value: compactAmount(spent),
              color: spent > 0 ? Colors.orange.shade700 : cs.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: SizedBox(
            width: 66,
            child: _StatChip(
              label: 'Remaining',
              value: compactAmount(remaining),
              color: remaining < 0 ? Colors.red.shade700 : cs.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 14),
        _CirclePct(
          pct: estimated > 0 ? (spent / estimated).clamp(0.0, 1.0) : 0.0,
          hasEstimated: estimated > 0,
          overBudget: remaining < 0,
          color: Colors.orange.shade300,
        ),
      ],
    );
  }
}

class BudgetStatRow extends StatelessWidget {
  const BudgetStatRow({
    super.key,
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: valueColor,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class BudgetStatColumn extends StatelessWidget {
  const BudgetStatColumn({
    super.key,
    required this.label,
    required this.value,
    required this.valueColor,
    this.subtitle,
    this.icon,
  });

  final String label;
  final String value;
  final Color valueColor;
  final String? subtitle;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 11, color: cs.onSurfaceVariant),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.2,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            color: valueColor,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant.withAlpha(150),
              fontSize: 9,
            ),
          ),
        ],
      ],
    );
  }
}

class _CirclePct extends StatelessWidget {
  const _CirclePct({
    required this.pct,
    required this.hasEstimated,
    required this.overBudget,
    required this.color,
  });

  final double pct;
  final bool hasEstimated;
  final bool overBudget;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = hasEstimated ? '${(pct * 100).round()}%' : '—';
    final labelColor = overBudget ? Colors.red.shade700 : cs.onSurfaceVariant;

    return SizedBox(
      width: 28,
      height: 28,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            value: hasEstimated ? pct.clamp(0.0, 1.0) : 0.0,
            strokeWidth: 3,
            backgroundColor: cs.surfaceContainerHighest,
            color: color,
            strokeCap: StrokeCap.round,
          ),
          Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 7,
                color: labelColor,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BudgetVerticalBar extends StatelessWidget {
  const BudgetVerticalBar({
    super.key,
    required this.pct,
    required this.hasPlanned,
    required this.overBudget,
    required this.barColor,
    this.barWidth = 10,
    this.barHeight = 44,
  });

  final double pct;
  final bool hasPlanned;
  final bool overBudget;
  final Color barColor;
  final double barWidth;
  final double barHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final label = hasPlanned ? '${(pct * 100).round()}%' : '-';
    final labelColor = overBudget ? Colors.red.shade700 : cs.onSurfaceVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: barWidth,
          height: barHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Container(color: cs.surfaceContainerHighest),
                FractionallySizedBox(
                  heightFactor: hasPlanned ? pct.clamp(0.0, 1.0) : 0.0,
                  alignment: Alignment.bottomCenter,
                  child: Container(color: barColor),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: labelColor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Indented category cards joined to their budget by connector lines.
class CategoryConnectorList extends StatelessWidget {
  const CategoryConnectorList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lineColor = cs.outlineVariant.withAlpha(160);

    return Column(
      children: [
        for (int i = 0; i < children.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 20,
                    child: CustomPaint(
                      painter: _ConnectorPainter(
                        isFirst: i == 0,
                        isLast: i == children.length - 1,
                        color: lineColor,
                      ),
                    ),
                  ),
                  Expanded(child: children[i]),
                  // Mirror spacing for visual symmetry
                  const SizedBox(width: 20),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ConnectorPainter extends CustomPainter {
  _ConnectorPainter({
    required this.isFirst,
    required this.isLast,
    required this.color,
  });

  final bool isFirst;
  final bool isLast;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final midX = size.width * 0.5;
    final midY = size.height * 0.5;

    // Vertical line from top to branch midpoint
    canvas.drawLine(
      Offset(midX, isFirst ? midY : 0),
      Offset(midX, midY),
      paint,
    );

    // Vertical line from branch midpoint downward (only if not last)
    if (!isLast) {
      canvas.drawLine(Offset(midX, midY), Offset(midX, size.height), paint);
    }

    // Horizontal branch to the right
    canvas.drawLine(Offset(midX, midY), Offset(size.width, midY), paint);

    // Small dot at the branch point
    canvas.drawCircle(Offset(midX, midY), 2.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ConnectorPainter old) =>
      old.isFirst != isFirst || old.isLast != isLast || old.color != color;
}
