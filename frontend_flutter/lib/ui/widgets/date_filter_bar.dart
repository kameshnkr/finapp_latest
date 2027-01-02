import 'package:flutter/material.dart';

import '../../core/snack_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';

const _monthNames = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _rangeLabel(DateTime from, DateTime to) {
  String day(DateTime d) => '${d.day} ${_monthNames[d.month - 1]}';
  final start = from.year == to.year ? day(from) : '${day(from)} ${from.year}';
  return '$start – ${day(to)} ${to.year}';
}

/// The first year the date wheels offer.
const earliestFilterYear = 2020;

/// Applies [filters] and tells the user if that fails.
Future<void> applyFilterSelection(
    BuildContext context, AppController app, FilterSelection filters) async {
  final range = filters.range;
  try {
    await app.applyFilters(
      from: range?.start,
      to: range == null
          ? null
          : DateTime(
              range.end.year, range.end.month, range.end.day, 23, 59, 59),
      filter: filters.filter,
    );
  } catch (_) {
    if (context.mounted) {
      showTopSnack(context, "Couldn't load. Filters not changed.");
    }
  }
}

/// Drafts normally opens on the last 12 months. Returns wider dates when some
/// draft falls outside them, so every counted draft can be found in the list.
FilterSelection? filtersToShowAllDrafts(DraftSummaryDto? summary) {
  final oldest = DateTime.tryParse(summary?.oldestDate ?? '');
  final latest = DateTime.tryParse(summary?.latestDate ?? '');
  if (oldest == null || latest == null) return null;
  final today = DateUtils.dateOnly(DateTime.now());
  final defaultStart = DateTime(today.year, today.month, today.day - 365);
  if (!oldest.isBefore(defaultStart) && !latest.isAfter(today)) return null;
  return (
    range: DateTimeRange(
      start: oldest.isBefore(defaultStart) ? oldest : defaultStart,
      end: latest.isAfter(today) ? latest : today,
    ),
    filter: const TransactionFilter(),
  );
}

/// Filter button at the top right of a transaction list, showing the active
/// filters, with a clear button next to it. Tapping opens the [TransactionFilterSheet].
class FilterRow extends StatelessWidget {
  const FilterRow({
    super.key,
    required this.app,
    this.showBudgets = false,
    this.onChanged,
    this.action,
  });

  final AppController app;

  /// Adds the budget and category filters. Drafts don't have either yet.
  final bool showBudgets;

  /// Called when other filters start loading.
  final VoidCallback? onChanged;

  /// Shown at the very end of the row.
  final Widget? action;

  String _label() {
    final parts = <String>[];
    final filter = app.filter;
    void addNames(List<String> names, String plural) {
      if (names.length == 1) parts.add(names.first);
      if (names.length > 1) parts.add('${names.length} $plural');
    }

    addNames([
      for (final a in app.accounts)
        if (filter.accountIds.contains(a.id)) a.name,
      for (final a in _disabledAccounts) a.name,
    ], 'accounts');
    if (showBudgets && filter.budgetId == TransactionFilter.unallocated) {
      parts.add('Unallocated');
    } else if (showBudgets) {
      for (final b in app.budgets.where((b) => b.id == filter.budgetId)) {
        parts.add(b.name);
        addNames([
          for (final c in b.categories)
            if (filter.categoryIds.contains(c.id)) c.name,
          for (final c in b.archivedCategories)
            if (filter.categoryIds.contains(c.id)) c.name,
        ], 'categories');
      }
      for (final b in _disabledBudgets) {
        parts.add(b.name);
      }
    }
    if (!app.isDefaultRange) {
      parts.add(_rangeLabel(app.rangeFrom.toLocal(), app.rangeTo.toLocal()));
    }
    return parts.join(' · ');
  }

  /// Only the disabled ones in use, from "View Transactions" on the home screen:
  /// the others would only be in the way.
  List<({String id, String name})> get _disabledAccounts => [
    for (final a in app.disabledAccounts)
      if (app.filter.accountIds.contains(a.id)) (id: a.id, name: a.name),
  ];

  List<({String id, String name})> get _disabledBudgets => [
    for (final b in app.disabledBudgets)
      if (app.filter.budgetId == b.id) (id: b.id, name: b.name),
  ];

  Future<void> _apply(BuildContext context, FilterSelection filters) async {
    final loaded = applyFilterSelection(context, app, filters);
    onChanged?.call();
    await loaded;
  }

  Future<void> _openSheet(BuildContext context) async {
    final filters = await showModalBottomSheet<FilterSelection>(
      context: context,
      routeSettings: const RouteSettings(name: 'Filters'),
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => TransactionFilterSheet(
        accounts: app.accounts,
        budgets: showBudgets ? app.budgets : null,
        disabledAccounts: _disabledAccounts,
        disabledBudgets: _disabledBudgets,
        initial: (
          range: app.isDefaultRange
              ? null
              : DateTimeRange(
                  start: app.rangeFrom.toLocal(),
                  end: app.rangeTo.toLocal(),
                ),
          filter: app.filter,
        ),
      ),
    );
    if (filters != null && context.mounted) await _apply(context, filters);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = _label();
    final active = label.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: Material(
              color: active ? cs.primaryContainer : cs.surfaceContainerLowest,
              shape: StadiumBorder(
                side: BorderSide(
                  color: active ? cs.primary : cs.primary.withAlpha(90),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.filter_alt_rounded, size: 16, color: cs.primary),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          active ? label : 'Filter',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.primary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (active)
            Tooltip(
              message: 'Clear filters',
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _apply(
                  context,
                  (range: null, filter: const TransactionFilter()),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ?action,
        ],
      ),
    );
  }
}

// ── Filter bottom sheet ────────────────────────────────────────────────────────

/// A null range is the default one, the last 12 months.
typedef FilterSelection = ({DateTimeRange? range, TransactionFilter filter});

/// A named quick-select preset that resolves to a concrete [DateTimeRange].
class _QuickPreset {
  const _QuickPreset(this.label, this.start, this.end);
  final String label;
  final DateTime start;
  final DateTime end;
}

List<_QuickPreset> _buildQuickPresets(DateTime today) {
  final y = today.year;
  final m = today.month;
  // DateTime rolls months and days over by itself: month 0 is last December,
  // day 0 is the last day of the month before.
  return [
    _QuickPreset('This Month', DateTime(y, m), today),
    _QuickPreset('Last Month', DateTime(y, m - 1), DateTime(y, m, 0)),
    _QuickPreset('Last 3 Months', DateTime(y, m, today.day - 90), today),
    _QuickPreset('Last 6 Months', DateTime(y, m, today.day - 180), today),
    _QuickPreset('This Year', DateTime(y), today),
    _QuickPreset('Last Year', DateTime(y - 1), DateTime(y - 1, 12, 31)),
  ];
}

/// Pops with the chosen [FilterSelection], or null when dismissed.
class TransactionFilterSheet extends StatefulWidget {
  const TransactionFilterSheet({
    super.key,
    required this.initial,
    required this.accounts,
    this.budgets,
    this.disabledAccounts = const [],
    this.disabledBudgets = const [],
  });

  final FilterSelection initial;

  final List<AccountDto> accounts;

  /// null = no budget and category filters.
  final List<BudgetDto>? budgets;

  /// The ones in [initial].
  final List<({String id, String name})> disabledAccounts;
  final List<({String id, String name})> disabledBudgets;

  @override
  State<TransactionFilterSheet> createState() => _TransactionFilterSheetState();
}

class _TransactionFilterSheetState extends State<TransactionFilterSheet> {
  late final DateTime _today;
  late final List<_QuickPreset> _presets;

  late bool _isDefaultRange;
  late DateTime _from;
  late DateTime _to;
  // Changes when the dates are set from outside the wheels, to rebuild them there.
  int _wheelsVersion = 0;

  Set<String> _accountIds = {};
  String? _budgetId;
  Set<String> _categoryIds = {};

  bool get _validRange => !_from.isAfter(_to);

  @override
  void initState() {
    super.initState();
    _today = DateUtils.dateOnly(DateTime.now());
    _presets = _buildQuickPresets(_today);
    _setRange(widget.initial.range);
    _accountIds = {...widget.initial.filter.accountIds};
    _budgetId = widget.initial.filter.budgetId;
    _categoryIds = {...widget.initial.filter.categoryIds};
  }

  void _setRange(DateTimeRange? range) {
    _isDefaultRange = range == null;
    _from = range == null
        ? DateTime(_today.year, _today.month, _today.day - 365)
        : DateUtils.dateOnly(range.start);
    _to = range == null ? _today : DateUtils.dateOnly(range.end);
    _wheelsVersion++;
  }

  void _reset() => setState(() {
        _setRange(null);
        _accountIds = {};
        _budgetId = null;
        _categoryIds = {};
      });

  void _apply() => Navigator.pop<FilterSelection>(context, (
        range: _isDefaultRange ? null : DateTimeRange(start: _from, end: _to),
        filter: TransactionFilter(
          accountIds: _accountIds,
          budgetId: _budgetId,
          categoryIds: _categoryIds,
        ),
      ));

  void _pickPreset(_QuickPreset p) =>
      setState(() => _setRange(DateTimeRange(start: p.start, end: p.end)));

  static const _multiHint = 'You can pick more than one';

  void _toggle(Set<String> ids, String id) => setState(() {
        if (!ids.remove(id)) ids.add(id);
      });

  void _pickBudget(String? id) => setState(() {
        if (_budgetId != id) _categoryIds = {};
        _budgetId = id;
      });

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label, overflow: TextOverflow.ellipsis),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: cs.surface,
      selectedColor: cs.primaryContainer,
      side: BorderSide(
        color: selected ? cs.primary.withAlpha(120) : cs.outlineVariant,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? cs.primary : cs.onSurface,
      ),
      onSelected: (_) => onTap(),
    );
  }

  Widget _sectionTitle(String title, {String? trailing}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 12),
          if (trailing != null)
            Expanded(
              child: Text(
                trailing,
                textAlign: TextAlign.end,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _accountSection() => [
        _sectionTitle('Account', trailing: _multiHint),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _chip(
              'All',
              _accountIds.isEmpty,
              () => setState(() => _accountIds = {}),
            ),
            for (final a in widget.accounts)
              _chip(
                a.name,
                _accountIds.contains(a.id),
                () => _toggle(_accountIds, a.id),
              ),
            for (final a in widget.disabledAccounts)
              _chip(
                '${a.name} (disabled)',
                _accountIds.contains(a.id),
                () => _toggle(_accountIds, a.id),
              ),
          ],
        ),
        const SizedBox(height: 20),
      ];

  List<Widget> _budgetSections(List<BudgetDto> budgets) {
    final theme = Theme.of(context);
    BudgetDto? picked;
    for (final b in budgets) {
      if (b.id == _budgetId) picked = b;
    }
    return [
      _sectionTitle('Budget'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _chip('All', _budgetId == null, () => _pickBudget(null)),
          _chip(
            'Unallocated',
            _budgetId == TransactionFilter.unallocated,
            () => _pickBudget(TransactionFilter.unallocated),
          ),
          for (final b in budgets)
            _chip(b.name, _budgetId == b.id, () => _pickBudget(b.id)),
          for (final b in widget.disabledBudgets)
            _chip('${b.name} (disabled)', _budgetId == b.id,
                () => _pickBudget(b.id)),
        ],
      ),
      const SizedBox(height: 20),
      if (_budgetId == null) ...[
        _sectionTitle('Category'),
        Text(
          'Pick a budget to choose its categories',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
      ] else if (picked != null) ...[
        _sectionTitle('Category', trailing: _multiHint),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _chip(
              'All',
              _categoryIds.isEmpty,
              () => setState(() => _categoryIds = {}),
            ),
            for (final (id, name) in [
              for (final c in picked.categories) (c.id, c.name),
              for (final c in picked.archivedCategories)
                (c.id, '${c.name} (deleted)'),
            ])
              _chip(
                name,
                _categoryIds.contains(id),
                () => _toggle(_categoryIds, id),
              ),
          ],
        ),
        const SizedBox(height: 20),
      ],
    ];
  }

  Widget _wheel(String label, DateTime initial, ValueChanged<DateTime> onPick) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ),
          _WheelDatePicker(
            key: ValueKey('$label $_wheelsVersion'),
            initial: initial,
            onChanged: (d) => setState(() {
              onPick(d);
              _isDefaultRange = false;
            }),
          ),
        ],
      ),
    );
  }

  List<Widget> _dateSection() {
    final cs = Theme.of(context).colorScheme;
    final txt = Theme.of(context).textTheme;
    return [
      _sectionTitle(
        'Date',
        trailing: _isDefaultRange ? 'Last 12 months' : _rangeLabel(_from, _to),
      ),

      // ── Quick-select grid (3 columns) ─────────────────────────────
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 7,
        crossAxisSpacing: 7,
        childAspectRatio: 3.0,
        children: _presets.map((p) {
          final selected =
              !_isDefaultRange && p.start == _from && p.end == _to;
          return OutlinedButton(
            onPressed: () => _pickPreset(p),
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              backgroundColor: selected ? cs.primaryContainer : null,
              side: BorderSide(
                color: selected ? cs.primary.withAlpha(120) : cs.outlineVariant,
              ),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              foregroundColor: selected ? cs.primary : cs.onSurface,
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
            child: Text(p.label),
          );
        }).toList(),
      ),

      // ── Divider ───────────────────────────────────────────────────
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(children: [
          Expanded(child: Divider(color: cs.outlineVariant)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('or exact dates',
                style: txt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
          Expanded(child: Divider(color: cs.outlineVariant)),
        ]),
      ),

      // ── Inline From / To wheel pickers ────────────────────────────
      Row(
        children: [
          _wheel('From', _from, (d) => _from = d),
          const SizedBox(width: 10),
          _wheel('To', _to, (d) => _to = d),
        ],
      ),
      if (!_validRange)
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 4),
          child: Text(
            'The From date is after the To date',
            style: txt.bodySmall?.copyWith(color: cs.error),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final txt = Theme.of(context).textTheme;
    final budgets = widget.budgets;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Handle bar
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('Filters',
                    style: txt.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
              ),
              TextButton(
                onPressed:
                    _isDefaultRange && _accountIds.isEmpty && _budgetId == null
                        ? null
                        : _reset,
                child: const Text('Reset'),
              ),
            ],
          ),
        ),
        Flexible(
          fit: budgets == null ? FlexFit.loose : FlexFit.tight,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._accountSection(),
                if (budgets != null) ..._budgetSections(budgets),
                ..._dateSection(),
              ],
            ),
          ),
        ),
        // Actions stay visible while the filters scroll
        const Divider(height: 1),
        Padding(
          padding: EdgeInsets.fromLTRB(
              20, 12, 20, MediaQuery.viewPaddingOf(context).bottom + 12),
          child: Row(children: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _validRange ? _apply : null,
              icon: const Icon(Icons.check_rounded, size: 16),
              label: const Text('Apply'),
            ),
          ]),
        ),
      ],
    );

    // Fixed height with budgets, so it doesn't jump as categories come and go.
    return budgets == null
        ? content
        : FractionallySizedBox(heightFactor: 0.92, child: content);
  }
}

// ── Inline wheel date picker ───────────────────────────────────────────────────

class _WheelDatePicker extends StatefulWidget {
  const _WheelDatePicker({
    super.key,
    required this.initial,
    required this.onChanged,
  });

  final DateTime initial;
  final ValueChanged<DateTime> onChanged;

  @override
  State<_WheelDatePicker> createState() => _WheelDatePickerState();
}

class _WheelDatePickerState extends State<_WheelDatePicker> {
  static final _years = () {
    final now = DateTime.now().year;
    return List.generate(
        now - earliestFilterYear + 1, (i) => earliestFilterYear + i);
  }();

  // 3 visible rows: peek · selected · peek
  static const double _itemH  = 40.0;
  static const double _wheelH = _itemH * 3;

  late int _day, _month, _year;
  late FixedExtentScrollController _dayCtrl, _monthCtrl, _yearCtrl;

  @override
  void initState() {
    super.initState();
    _day   = widget.initial.day;
    _month = widget.initial.month;
    _year  = widget.initial.year;
    _dayCtrl   = FixedExtentScrollController(initialItem: _day - 1);
    _monthCtrl = FixedExtentScrollController(initialItem: _month - 1);
    _yearCtrl  = FixedExtentScrollController(
        initialItem: (_years.indexOf(_year)).clamp(0, _years.length - 1));
  }

  @override
  void dispose() {
    _dayCtrl.dispose();
    _monthCtrl.dispose();
    _yearCtrl.dispose();
    super.dispose();
  }

  void _notify() {
    final maxDay = DateTime(_year, _month + 1, 0).day;
    widget.onChanged(DateTime(_year, _month, _day.clamp(1, maxDay)));
  }

  Widget _wheel({
    required int count,
    required FixedExtentScrollController ctrl,
    required Widget Function(int i) builder,
    required void Function(int i) onChanged,
  }) {
    return SizedBox(
      height: _wheelH,
      child: ListWheelScrollView.useDelegate(
        controller: ctrl,
        itemExtent: _itemH,
        // flat — no 3-D curve
        diameterRatio: 100,
        perspective: 0.001,
        // dims rows that are not in the centre
        overAndUnderCenterOpacity: 0.22,
        physics: const FixedExtentScrollPhysics(),
        onSelectedItemChanged: (i) { onChanged(i); _notify(); },
        childDelegate: ListWheelChildBuilderDelegate(
          childCount: count,
          builder: (_, i) => Center(child: builder(i)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs   = Theme.of(context).colorScheme;
    final divC = cs.outline.withOpacity(0.25);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        color: cs.surfaceContainerLow,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // ── Selection lines (top & bottom of centre row) ──────────
            Positioned(
              top:    (_wheelH / 2) - (_itemH / 2),
              left: 0, right: 0,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Divider(height: 1, thickness: 1, color: divC),
                SizedBox(height: _itemH - 2),
                Divider(height: 1, thickness: 1, color: divC),
              ]),
            ),
            // ── Wheels ────────────────────────────────────────────────
            Row(children: [
              // Day
              Expanded(
                child: _wheel(
                  count: 31,
                  ctrl: _dayCtrl,
                  builder: (i) => Text(
                    '${i + 1}'.padLeft(2, '0'),
                    style: TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w600, color: cs.onSurface),
                  ),
                  onChanged: (i) => _day = i + 1,
                ),
              ),
              // Month
              Expanded(
                flex: 2,
                child: _wheel(
                  count: 12,
                  ctrl: _monthCtrl,
                  builder: (i) => Text(
                    _monthNames[i],
                    style: TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w600, color: cs.onSurface),
                  ),
                  onChanged: (i) => _month = i + 1,
                ),
              ),
              // Year
              Expanded(
                flex: 2,
                child: _wheel(
                  count: _years.length,
                  ctrl: _yearCtrl,
                  builder: (i) => Text(
                    '${_years[i]}',
                    style: TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w600, color: cs.onSurface),
                  ),
                  onChanged: (i) => _year = _years[i],
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
