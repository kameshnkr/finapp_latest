import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/analytics.dart';
import '../../core/app_theme.dart';
import '../../core/snack_utils.dart';
import '../../data/api_client.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import '../../utils/api_error_utils.dart';
import 'budget_picker_sheet.dart';
import 'calculate_amount_sheet.dart';

const _unallocatedId = 'unallocated';

/// The same as the fields for moving money from Budget Details, but higher with
/// large text: a budget name can take two lines.
double _fieldHeight(BuildContext context) =>
    max(44, MediaQuery.textScalerOf(context).scale(34) + 10);

/// Between From and To.
const _arrowWidth = 40.0;

/// Moves money between two budgets of one account.
///
/// [budgetId] is the budget it was opened for, null for the unallocated money.
/// It only decides what is filled in at the start.
Future<void> showMoveFunds(
  BuildContext context,
  AccountDto account,
  String? budgetId,
) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ScreenView(
        name: 'Adjust Funds',
        child: MoveFundsScreen(account: account, budgetId: budgetId),
      ),
    ),
  );
}

/// Opens Adjust Funds, for lists where each line has an amount.
class AdjustButton extends StatelessWidget {
  const AdjustButton({
    super.key,
    required this.account,
    required this.budgetId,
  });

  final AccountDto account;

  /// Null = the unallocated money.
  final String? budgetId;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => showMoveFunds(context, account, budgetId),
      icon: const Icon(Icons.tune, size: 13),
      label: const Text('Adjust'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        textStyle: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

class MoveFundsScreen extends StatefulWidget {
  const MoveFundsScreen({
    super.key,
    required this.account,
    required this.budgetId,
  });

  final AccountDto account;
  final String? budgetId;

  @override
  State<MoveFundsScreen> createState() => _MoveFundsScreenState();
}

class _MoveFundsScreenState extends State<MoveFundsScreen> {
  late AccountDto _account = widget.account;
  final _amountCtrl = TextEditingController();
  final _amountFocus = FocusNode();
  final _formScroll = ScrollController();
  String? _fromId;
  String? _toId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _amountFocus.dispose();
    _formScroll.dispose();
    super.dispose();
  }

  void _prefill() {
    final unallocated = _fund(_unallocatedId)!.paise;
    if (widget.budgetId == null) {
      if (unallocated > 0) {
        _fromId = _unallocatedId;
      } else {
        _toId = _unallocatedId;
        if (unallocated < 0) _setAmount(-unallocated);
      }
      return;
    }
    _toId = widget.budgetId;
    // A negative budget is there to be covered, so only when that is enough.
    final shortfall = -(_fund(_toId)?.paise ?? 0);
    if (unallocated > 0 && unallocated >= shortfall) _fromId = _unallocatedId;
  }

  // ── Derived ───────────────────────────────────────────────────────────────

  List<Fund> get _funds {
    var unallocated = toPaise(_account.totalBalance);
    final budgets = <Fund>[];
    for (final a in _account.allocations) {
      final paise = toPaise(a.amount);
      unallocated -= paise;
      budgets.add((id: a.budgetId, name: a.budgetName, paise: paise));
    }
    return [
      (id: _unallocatedId, name: 'Unallocated', paise: unallocated),
      ...budgets,
    ];
  }

  Fund? _fund(String? id) {
    for (final f in _funds) {
      if (f.id == id) return f;
    }
    return null;
  }

  Fund? get _from => _fund(_fromId);
  Fund? get _to => _fund(_toId);
  int get _amount => toPaise(_amountCtrl.text);

  bool get _isShort => _from != null && _amount > _from!.paise;

  bool get _canMove =>
      !_saving && _from != null && _to != null && _amount > 0 && !_isShort;

  /// How far To is below zero.
  int get _negative => _to != null && _to!.paise < 0 ? -_to!.paise : 0;

  /// Whether one move can bring To back to zero: from From, or while that is
  /// not picked yet, from any of them.
  bool get _canCover =>
      _negative > 0 &&
      (_from != null ? [_from!] : _funds).any((f) => f.paise >= _negative);

  /// What to do when From has less than what is needed.
  TextSpan? get _needMoreNote {
    final needed = _isShort ? _amount : (_canCover ? 0 : _negative);
    if (needed == 0) return null;
    final others = _funds.where(
      (f) => f.id != _fromId && f.id != _toId && f.paise > 0,
    );
    if (others.isEmpty) return null;
    return _from != null && others.any((f) => f.paise >= needed)
        ? const TextSpan(
            text: 'Need more? Choose another ',
            children: [
              // Bold, as it names the field above
              TextSpan(
                text: 'From',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(text: ' budget, or make multiple transfers.'),
            ],
          )
        : const TextSpan(
            text: 'Need more? Make multiple transfers from different budgets.',
          );
  }

  /// Swapping would make To the giver, which needs something to give.
  bool get _canSwap => !_saving && (_to == null || _to!.paise > 0);

  // ── Actions ───────────────────────────────────────────────────────────────

  void _setAmount(int paise) {
    final text = paise % 100 == 0
        ? '${paise ~/ 100}'
        : (paise / 100).toStringAsFixed(2);
    _amountCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// What is below the amount depends on it, and has to be seen while typing.
  void _onAmountChanged() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_formScroll.hasClients) {
        _formScroll.jumpTo(_formScroll.position.maxScrollExtent);
      }
    });
  }

  void _swap() {
    final from = _fromId;
    _fromId = _toId;
    _toId = from;
  }

  Future<void> _pick({required bool isFrom}) async {
    final amount = _amount;
    final otherId = isFrom ? _toId : _fromId;
    final picked = await showBudgetPicker(
      context,
      title: isFrom ? 'Move From' : 'Move To',
      selectedId: isFrom ? _fromId : _toId,
      options: [
        for (final f in _funds)
          (
            fund: f,
            disabledReason: f.id == otherId
                ? 'Selected as ${isFrom ? 'To' : 'From'}'
                : isFrom && f.paise <= 0
                ? 'Nothing to move'
                : null,
            hint: isFrom && f.paise < amount
                ? 'Only ${exactRupees(f.paise)} here'
                : null,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() => isFrom ? _fromId = picked : _toId = picked);
    if (_from != null && _to != null && _amount == 0) {
      _amountFocus.requestFocus();
    }
  }

  Future<void> _calculate() async {
    final result = await showCalculateAmountSheet(
      context,
      accountName: _account.name,
      from: _from,
      to: _to,
    );
    if (result == null || !mounted) return;
    setState(() {
      _setAmount(result.paise);
      if (!result.swap) return;
      _swap();
      // It has nothing to give, so another one has to be picked.
      if (_from != null && _from!.paise <= 0) _fromId = null;
    });
  }

  Future<void> _move() async {
    if (!_canMove) return;
    final app = context.read<AppController>();
    final from = _from!;
    final to = _to!;
    final amount = _amount;
    String rupees(int paise) => (paise / 100).toStringAsFixed(2);
    final fromUnallocated = from.id == _unallocatedId;

    setState(() => _saving = true);
    try {
      // The receiver is always the target: the server then checks that the
      // giver has enough.
      await app.api.reallocateAllocation(
        _account.id,
        targetBudgetId: to.id == _unallocatedId ? null : to.id,
        targetNewAmount: rupees(to.paise + amount),
        unallocatedDeductAmount: fromUnallocated ? rupees(amount) : '0.00',
        sources: [
          if (!fromUnallocated)
            {'budgetId': from.id, 'deductAmount': rupees(amount)},
        ],
        version: _account.version,
      );
    } catch (e) {
      // The amounts here may be old, or the move may have gone through.
      await _refresh(app);
      if (!mounted) return;
      setState(() => _saving = false);
      showTopSnack(
        context,
        e is ApiException && e.status == 409
            ? 'This account has changed. Check the amounts and try again.'
            : 'Error: ${friendlyApiError(e)}',
      );
      return;
    }
    await _refresh(app);
    if (!mounted) return;
    showTopSnack(context, 'Moved ${exactRupees(amount)} to ${to.name}');
    Navigator.of(context).pop();
  }

  Future<void> _refresh(AppController app) async {
    try {
      await app.refreshAccountsBudgets();
    } catch (_) {
      // Says nothing about the move itself.
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final accounts = context.watch<AppController>().accounts;
    // Not while saving: the move would show as applied twice.
    if (!_saving) {
      for (final a in accounts) {
        if (a.id == _account.id) _account = a;
      }
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final showAfter = _amount > 0 && !_isShort;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Adjust Funds',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_saving) const LinearProgressIndicator(minHeight: 3),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Card(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Stays in place when the keyboard makes the rest scroll
                        _AccountHeader(account: _account),
                        Flexible(
                          child: SingleChildScrollView(
                            controller: _formScroll,
                            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                            child: _buildForm(theme, cs, showAfter),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: FilledButton(
                onPressed: _canMove ? _move : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
                child: Text(
                  _amount > 0 ? 'Move ${exactRupees(_amount)}' : 'Adjust Funds',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(ThemeData theme, ColorScheme cs, bool showAfter) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Expanded(child: _Label('From')),
            const SizedBox(width: _arrowWidth),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(child: _Label('To')),
                  _SwapButton(
                    onPressed: _canSwap ? () => setState(_swap) : null,
                  ),
                ],
              ),
            ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _FundField(
                key: const ValueKey('from'),
                fund: _from,
                after: showAfter && _from != null
                    ? _from!.paise - _amount
                    : null,
                isMissing: _from == null && _amount > 0,
                onTap: _saving ? null : () => _pick(isFrom: true),
              ),
            ),
            SizedBox(
              width: _arrowWidth,
              height: _fieldHeight(context),
              child: Icon(
                Icons.arrow_forward_rounded,
                size: 18,
                color: cs.primary,
              ),
            ),
            Expanded(
              child: _FundField(
                key: const ValueKey('to'),
                fund: _to,
                after: showAfter && _to != null ? _to!.paise + _amount : null,
                isMissing: _to == null && _amount > 0,
                onTap: _saving ? null : () => _pick(isFrom: false),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildAmount(theme, cs),
      ],
    );
  }

  Widget _buildAmount(ThemeData theme, ColorScheme cs) {
    final available = _from?.paise ?? 0;
    final note = _needMoreNote;
    final amountStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    // Blue like an unpicked budget: this is what is left to fill in.
    final isNext = _from != null && _to != null && _amount == 0;

    Widget fill(String label, int paise) => TextButton(
      onPressed: _saving ? null : () => setState(() => _setAmount(paise)),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(0, 36),
        // Starts where the fields do
        padding: const EdgeInsets.only(right: 16),
        textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
      ),
      child: Text('$label ${exactRupees(paise)}'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Label('Amount'),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _amountCtrl,
                focusNode: _amountFocus,
                // With a budget still to pick, that comes first.
                autofocus: _fromId != null && _toId != null,
                enabled: !_saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [amountInputFormatter],
                style: amountStyle,
                // On a short screen, scrolls what is below into view as well
                scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
                decoration: InputDecoration(
                  isDense: true,
                  // As high as the budgets on every platform
                  visualDensity: VisualDensity.standard,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical:
                        (_fieldHeight(context) -
                            MediaQuery.textScalerOf(context).scale(24)) /
                        2,
                  ),
                  prefixText: '₹ ',
                  prefixStyle: amountStyle,
                  hintText: '0',
                  hintStyle: TextStyle(color: cs.outline),
                  enabledBorder: isNext
                      ? OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                          borderSide: BorderSide(color: cs.primary, width: 1.5),
                        )
                      : null,
                  // Keeps the ₹ visible while empty
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                ),
                onChanged: (_) => _onAmountChanged(),
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: _saving ? null : _calculate,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
              ),
              child: const Text('Calculate'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_isShort)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(
                  available > 0
                      ? 'Only ${exactRupees(available)} available'
                      : '${_from!.name} has nothing to move',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              ),
            if (_isShort && available > 0) fill('Use', available),
            if (_canCover && _amount != _negative)
              fill('Cover negative', _negative),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// The account the money stays in, on top of everything that is in it.
class _AccountHeader extends StatelessWidget {
  const _AccountHeader({required this.account});

  final AccountDto account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      color: cs.primary.withAlpha(20),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(
            account.isCash
                ? Icons.payments_outlined
                : Icons.account_balance_outlined,
            size: 18,
            color: cs.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            // The balance goes below a name that leaves no room for it
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  account.name,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: 15,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'Total balance ${exactRupees(toPaise(account.totalBalance))}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What a field is for, above it.
class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// In line with the labels, at the end of the fields it swaps.
class _SwapButton extends StatelessWidget {
  const _SwapButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // Higher than the labels to be easy to tap, with the text at the bottom
        minimumSize: const Size(0, 32),
        alignment: Alignment.bottomRight,
        padding: const EdgeInsets.only(left: 12, bottom: 2),
        textStyle: Theme.of(context).textTheme.labelSmall,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.swap_horiz_rounded, size: 14),
          SizedBox(width: 3),
          Text('Swap', maxLines: 1),
        ],
      ),
    );
  }
}

/// One side of the move. Shows what it has now and, with [after], what it
/// will have. Red when it [isMissing]: there is an amount, but no budget yet.
class _FundField extends StatelessWidget {
  const _FundField({
    super.key,
    required this.fund,
    required this.after,
    required this.isMissing,
    required this.onTap,
  });

  final Fund? fund;
  final int? after;
  final bool isMissing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fund = this.fund;
    final after = this.after;
    final accent = isMissing ? AppColors.loss : cs.primary;

    final amountStyle = theme.textTheme.labelSmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontWeight: FontWeight.w400,
      letterSpacing: 0.1,
    );
    // Both lines are always there, so that nothing moves once it has an amount
    Widget label(String text, int? paise) =>
        Text(paise == null ? ' ' : text, style: amountStyle);
    Widget amount(int? paise, {FontWeight? weight}) => Text(
      paise == null ? ' ' : exactRupees(paise),
      style: amountStyle?.copyWith(
        color: (paise ?? 0) < 0 ? AppColors.loss : cs.onSurface,
        fontWeight: weight,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: Container(
            height: _fieldHeight(context),
            padding: const EdgeInsets.only(left: 9, right: 4),
            decoration: BoxDecoration(
              color: fund == null ? accent.withAlpha(14) : null,
              border: Border.all(
                color: fund == null ? accent : AppColors.cardBorder,
                width: fund == null ? 1.5 : 1,
              ),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    fund?.name ?? 'Select',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      // Smaller for a long name, to show all of it
                      fontSize: (fund?.name.length ?? 0) > 16 ? 12 : 14,
                      height: 1.2,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w600,
                      color: fund == null ? accent : null,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: accent,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label('Current:', fund?.paise),
                  label('After:', after),
                ],
              ),
              const SizedBox(width: 6),
              // In a column of their own, so that they start at the same place
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  amount(fund?.paise),
                  amount(after, weight: FontWeight.w700),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
