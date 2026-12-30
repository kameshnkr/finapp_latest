import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
      builder: (_) => MoveFundsScreen(account: account, budgetId: budgetId),
    ),
  );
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
          'Move Funds',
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
              child: SingleChildScrollView(
                padding: AppInsets.screen,
                child: Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _AccountHeader(account: _account),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _FundField(
                              key: const ValueKey('from'),
                              label: 'From',
                              fund: _from,
                              after: showAfter && _from != null
                                  ? _from!.paise - _amount
                                  : null,
                              onTap: _saving ? null : () => _pick(isFrom: true),
                            ),
                            _DirectionRow(
                              onSwap: _canSwap ? () => setState(_swap) : null,
                            ),
                            _FundField(
                              key: const ValueKey('to'),
                              label: 'To',
                              fund: _to,
                              after: showAfter && _to != null
                                  ? _to!.paise + _amount
                                  : null,
                              onTap: _saving
                                  ? null
                                  : () => _pick(isFrom: false),
                            ),
                            const SizedBox(height: 20),
                            _buildAmount(theme, cs),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: FilledButton(
                onPressed: _canMove ? _move : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(
                  _amount > 0 ? 'Move ${exactRupees(_amount)}' : 'Move Funds',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAmount(ThemeData theme, ColorScheme cs) {
    final available = _from?.paise ?? 0;
    final note = _needMoreNote;
    final amountStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
    );
    // Blue like an unpicked budget: this is what is left to fill in.
    final isNext = _from != null && _to != null && _amount == 0;

    Widget fill(String label, int paise) => TextButton(
      onPressed: _saving ? null : () => setState(() => _setAmount(paise)),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Text('$label ${exactRupees(paise)}'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Amount',
          style: theme.textTheme.titleSmall?.copyWith(
            color: cs.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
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
                decoration: InputDecoration(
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
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: _saving ? null : _calculate,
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
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  available > 0
                      ? 'Only ${exactRupees(available)} available'
                      : '${_from!.name} has nothing to move',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              ),
            if (available > 0 && _amount != available)
              fill(_isShort ? 'Use' : 'Use all', available),
            if (_canCover && _amount != _negative)
              fill('Cover negative', _negative),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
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

/// Says which account the money stays in, on top of everything that is in it.
class _AccountHeader extends StatelessWidget {
  const _AccountHeader({required this.account});

  final AccountDto account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      color: cs.primary.withAlpha(20),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            account.isCash
                ? Icons.payments_outlined
                : Icons.account_balance_outlined,
            color: cs.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Within account',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                Text(
                  account.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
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

/// The arrow from From down to To, with Swap kept to the side so that it isn't
/// taken for the direction.
class _DirectionRow extends StatelessWidget {
  const _DirectionRow({required this.onSwap});

  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          const Spacer(),
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.arrow_downward_rounded,
              size: 20,
              color: cs.onPrimary,
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onSwap,
                icon: const Icon(Icons.swap_vert_rounded, size: 18),
                label: const Text('Swap'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One side of the move. Shows what it has now and, with [after], what it
/// will have.
class _FundField extends StatelessWidget {
  const _FundField({
    super.key,
    required this.label,
    required this.fund,
    required this.after,
    required this.onTap,
  });

  final String label;
  final Fund? fund;
  final int? after;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fund = this.fund;
    final after = this.after;

    TextSpan amount(int paise, {FontWeight? weight}) => TextSpan(
      text: exactRupees(paise),
      style: TextStyle(
        color: paise < 0 ? AppColors.loss : null,
        fontWeight: weight,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: theme.textTheme.titleSmall?.copyWith(
            color: cs.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: fund == null ? cs.primary.withAlpha(14) : null,
              border: Border.all(
                color: fund == null ? cs.primary : AppColors.cardBorder,
                width: fund == null ? 1.5 : 1,
              ),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 18,
                  color: fund == null ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    fund?.name ?? 'Select',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: fund == null ? cs.primary : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(Icons.keyboard_arrow_down_rounded, color: cs.primary),
              ],
            ),
          ),
        ),
        // Always there, so that nothing moves once a budget is picked
        Padding(
          padding: const EdgeInsets.only(left: 12, top: 4),
          child: Text.rich(
            TextSpan(
              children: [
                if (fund == null)
                  const TextSpan(text: ' ')
                else
                  amount(fund.paise),
                if (after != null) ...[
                  const TextSpan(text: ' \u2192 '),
                  amount(after, weight: FontWeight.w700),
                ],
              ],
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
