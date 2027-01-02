import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/date_utils.dart' as du;
import '../../core/snack_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../utils/amount_formatter.dart';
import '../../utils/api_error_utils.dart';
import '../transactions/transaction_flow_screens.dart';
import '../widgets/date_filter_bar.dart';
import 'budget_accounts_sheet.dart';
import 'budget_picker_sheet.dart';
import 'move_funds_screen.dart';

/// Completes with true once the budget is disabled.
Future<bool> showDisableBudgetSheet(BuildContext context, String budgetId) =>
    _show(context, 'Disable Budget', _DisableBudgetSheet(budgetId: budgetId));

/// Completes with true once the account is disabled.
Future<bool> showDisableAccountSheet(BuildContext context, String accountId) =>
    _show(
        context, 'Disable Account', _DisableAccountSheet(accountId: accountId));

Future<bool> _show(BuildContext context, String name, Widget sheet) async =>
    await showModalBottomSheet<bool>(
      context: context,
      routeSettings: RouteSettings(name: name),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => sheet,
    ) ??
    false;

/// At the bottom of an edit sheet. With [onlyOne], it says why it is off.
class DisableButton extends StatelessWidget {
  const DisableButton({
    super.key,
    required this.what,
    required this.onlyOne,
    required this.onPressed,
  });

  /// "budget" or "account"
  final String what;
  final bool onlyOne;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onlyOne ? null : onPressed,
    icon: const Icon(Icons.visibility_off_outlined, size: 16),
    label: Text(
      onlyOne ? "Your only $what can't be disabled" : 'Disable $what',
    ),
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

// ── Shared layout ─────────────────────────────────────────────────────────────

class _SheetLayout extends StatelessWidget {
  const _SheetLayout({
    required this.title,
    required this.children,
    required this.action,
    required this.onAction,
    required this.busy,
  });

  final String title;
  final List<Widget> children;

  /// null = only a Close button.
  final String? action;
  final VoidCallback? onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: busy ? null : () => Navigator.of(context).pop(),
                  child: Text(action == null ? 'Close' : 'Cancel'),
                ),
                if (action != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy ? null : onAction,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(action!),
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.cardBorder),
      borderRadius: BorderRadius.circular(AppRadii.md),
    ),
    child: child,
  );
}

/// An amount, in red when negative.
TextSpan _amount(BuildContext context, int paise) => TextSpan(
  text: exactRupees(paise),
  style: TextStyle(
    fontWeight: FontWeight.w600,
    color: paise < 0
        ? AppColors.loss
        : Theme.of(context).colorScheme.onSurface,
  ),
);

/// "Fuel: ₹1,000 → ₹500"
class _BeforeAfter extends StatelessWidget {
  const _BeforeAfter({
    required this.name,
    required this.before,
    required this.after,
  });

  final String name;
  final int before;
  final int after;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$name: '),
          _amount(context, before),
          // An icon, as not every font has an arrow
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(
                Icons.arrow_forward_rounded,
                size: 13,
                color: theme.colorScheme.onSurfaceVariant,
                semanticLabel: 'becomes',
              ),
            ),
          ),
          _amount(context, after),
        ],
      ),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

// ── Budget ────────────────────────────────────────────────────────────────────

/// Stands for an account's unallocated money, next to the ids of its budgets.
const _unallocated = '';

class _DisableBudgetSheet extends StatefulWidget {
  const _DisableBudgetSheet({required this.budgetId});
  final String budgetId;

  @override
  State<_DisableBudgetSheet> createState() => _DisableBudgetSheetState();
}

class _DisableBudgetSheetState extends State<_DisableBudgetSheet> {
  /// What the user picked, by account.
  final _picked = <String, String>{};
  bool _saving = false;

  // Still shown while closing, when the budget is no longer in the list
  String _name = '';
  List<({AccountDto account, String amount})> _held = [];

  /// Where the money can go within [account], or come from if [paise] is
  /// negative. Never to another account.
  List<FundOption> _options(AccountDto account, int paise) {
    FundOption option(String id, String name, int has, {bool always = false}) {
      final enough = always || paise > 0 || has + paise >= 0;
      return (
        fund: (id: id, name: name, paise: has),
        disabledReason: enough ? null : 'Not enough',
        hint: null,
      );
    }

    return [
      option(
        _unallocated,
        'Unallocated',
        unallocatedIn(account),
        // No budget may have enough then. It shows what is missing until the
        // balance is corrected.
        always: toPaise(account.totalBalance) < 0,
      ),
      for (final x in account.allocations)
        if (x.budgetId != widget.budgetId)
          option(x.budgetId, x.budgetName, toPaise(x.amount)),
    ];
  }

  /// The user's pick, or Unallocated, if it has enough. null = still to pick.
  Fund? _choice(AccountDto account, List<FundOption> options) {
    for (final id in [_picked[account.id], _unallocated]) {
      for (final o in options) {
        if (o.fund.id == id && o.disabledReason == null) return o.fund;
      }
    }
    return null;
  }

  Future<void> _disable() async {
    final app = context.read<AppController>();
    final moves = [
      for (final h in _held)
        (
          accountId: h.account.id,
          amount: h.amount,
          budgetId: switch (_choice(
            h.account,
            _options(h.account, toPaise(h.amount)),
          )!.id) {
            _unallocated => null,
            final id => id,
          },
        ),
    ];
    setState(() => _saving = true);
    final stillOpen = await _run(
      context,
      () => app.api.disableBudget(widget.budgetId, moves: moves),
      done: '$_name disabled',
    );
    if (stillOpen) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    for (final b in app.budgets) {
      if (b.id != widget.budgetId) continue;
      _name = b.name;
      _held = [
        for (final a in app.accounts)
          for (final x in a.allocations)
            if (x.budgetId == b.id && toPaise(x.amount) != 0)
              (account: a, amount: x.amount),
      ];
    }

    final ready = _held.every(
      (h) =>
          _choice(h.account, _options(h.account, toPaise(h.amount))) != null,
    );
    return _SheetLayout(
      title: 'Disable $_name?',
      action: 'Disable',
      onAction: ready ? _disable : null,
      busy: _saving,
      children: [
        _Note(
          _held.isEmpty
              ? 'It is hidden, and its transactions stay. '
                    'You can enable it again anytime.'
              : 'First, bring it to ₹0 in each account. '
                    'Its transactions stay, and you can enable it again anytime.',
        ),
        for (final h in _held) _accountBox(h.account, toPaise(h.amount)),
      ],
    );
  }

  Widget _accountBox(AccountDto account, int paise) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final options = _options(account, paise);
    final choice = _choice(account, options);
    final possible = options.any((o) => o.disabledReason == null);

    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text.rich(_amount(context, paise)),
              const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 6),
          if (!possible) ...[
            Text(
              'No single budget here has enough to cover this. '
              'Adjust funds first.',
              style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _saving
                    ? null
                    : () => showMoveFunds(context, account, widget.budgetId),
                child: const Text('Adjust Funds'),
              ),
            ),
          ] else ...[
            InkWell(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              onTap: _saving
                  ? null
                  : () async {
                      final id = await showBudgetPicker(
                        context,
                        title: paise > 0
                            ? 'Move ${exactRupees(paise)} to'
                            : 'Cover ${exactRupees(-paise)} from',
                        options: options,
                        selectedId: choice?.id,
                      );
                      if (id == null || !mounted) return;
                      setState(() => _picked[account.id] = id);
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Text(
                      paise > 0 ? 'Move to' : 'Cover from',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        choice?.name ?? 'Choose a budget',
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: cs.primary,
                    ),
                  ],
                ),
              ),
            ),
            if (choice != null)
              _BeforeAfter(
                name: choice.name,
                before: choice.paise,
                after: choice.paise + paise,
              ),
          ],
        ],
      ),
    );
  }
}

/// Runs [request] and closes the sheet, or says what went wrong and shows the
/// latest amounts. Returns whether the sheet is still open.
Future<bool> _run(
  BuildContext context,
  Future<void> Function() request, {
  required String done,
}) async {
  final app = context.read<AppController>();
  String? error;
  try {
    await request();
  } catch (e) {
    error = friendlyApiError(e);
  }
  try {
    await app.refreshAccountsBudgets();
  } catch (_) {
    // The next reload catches up
  }
  if (!context.mounted) return false;
  showTopSnack(context, error ?? done);
  if (error == null) Navigator.of(context).pop(true);
  return error != null;
}

// ── Account ───────────────────────────────────────────────────────────────────

class _DisableAccountSheet extends StatefulWidget {
  const _DisableAccountSheet({required this.accountId});
  final String accountId;

  @override
  State<_DisableAccountSheet> createState() => _DisableAccountSheetState();
}

class _DisableAccountSheetState extends State<_DisableAccountSheet> {
  AccountBlockers? _blockers;
  bool _loadFailed = false;
  bool _saving = false;
  String? _cancelling;

  /// Still shown while closing, when it is no longer in the list.
  AccountDto? _account;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppController>().api;
    try {
      final blockers = await api.fetchAccountBlockers(widget.accountId);
      if (mounted) setState(() => _blockers = blockers);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// Opens [screen] to solve something, then checks again.
  Future<void> _open(Widget screen) async {
    final app = context.read<AppController>();
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    setState(() => _blockers = null);
    try {
      await app.refreshAccountsBudgets();
    } catch (_) {
      // Disabling checks it again
    }
    if (mounted) await _load();
  }

  Future<void> _cancelUpload(String jobId) async {
    final app = context.read<AppController>();
    setState(() => _cancelling = jobId);
    try {
      await app.api.rejectStatement(jobId);
    } catch (e) {
      if (mounted) showTopSnack(context, friendlyApiError(e));
    }
    await app.upload.check();
    // Also when it failed: it may have finished just now, and left drafts
    await _load();
    if (mounted) setState(() => _cancelling = null);
  }

  Future<void> _disable(AccountDto account) async {
    final app = context.read<AppController>();
    setState(() => _saving = true);
    final stillOpen = await _run(
      context,
      () => app.api.disableAccount(account.id, version: account.version),
      done: '${account.name} disabled',
    );
    if (!stillOpen) return;
    setState(() => _saving = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    for (final a in context.watch<AppController>().accounts) {
      if (a.id == widget.accountId) _account = a;
    }
    final account = _account;
    if (account == null) return const SizedBox.shrink();
    final blockers = _blockers;
    final title = 'Disable ${account.name}?';

    if (blockers == null) {
      return _SheetLayout(
        title: title,
        action: null,
        onAction: null,
        busy: false,
        children: [
          if (_loadFailed)
            _Blocker(
              text: "Couldn't check this account.",
              action: 'Try Again',
              onAction: () {
                setState(() => _loadFailed = false);
                _load();
              },
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      );
    }

    final negative = toPaise(account.totalBalance) < 0;
    if (blockers.draftCount > 0 || blockers.uploads.isNotEmpty || negative) {
      return _SheetLayout(
        title: title,
        action: null,
        onAction: null,
        busy: false,
        children: [
          const _Note('A few things to finish first:'),
          for (final u in blockers.uploads)
            _Blocker(
              text: 'Statement uploaded on ${du.formatLocalDateTime(u.uploadedAt)}',
              note: u.needsReview ? 'Not confirmed yet' : 'Not finished yet',
              action: 'Cancel Upload',
              busy: _cancelling == u.jobId,
              onAction: _cancelling == null
                  ? () => _cancelUpload(u.jobId)
                  : null,
            ),
          if (blockers.draftCount > 0)
            _Blocker(
              text:
                  '${blockers.draftCount} '
                  '${blockers.draftCount == 1 ? 'draft' : 'drafts'} pending',
              note: 'Settle or delete them.',
              action: 'View Drafts',
              onAction: () => _open(
                TransactionsScreen(
                  initialTab: 1,
                  draftFilters: (
                    range: filtersToShowAllDrafts(
                      context.read<AppController>().draftSummary,
                    )?.range,
                    filter: TransactionFilter(accountIds: {account.id}),
                  ),
                ),
              ),
            ),
          if (negative)
            _Blocker(
              text: '${account.name} balance is negative.',
              note: account.isCash
                  ? 'Add a transaction to correct it.'
                  : 'Upload the latest statement to correct it.',
              action: account.isCash ? 'Add Transaction' : 'Upload Statement',
              onAction: () => _open(
                TransactionsScreen(initialTab: 0, draftAccountId: account.id),
              ),
            ),
        ],
      );
    }

    final held = [
      for (final x in account.allocations)
        if (toPaise(x.amount) != 0) x,
    ];
    final balance = toPaise(account.totalBalance);
    final theme = Theme.of(context);
    return _SheetLayout(
      title: title,
      action: held.isEmpty ? 'Disable' : 'Move all to Unallocated & Disable',
      onAction: () => _disable(account),
      busy: _saving,
      children: [
        _Note(
          balance == 0
              ? 'It is hidden, and its transactions stay. '
                    'You can enable it again anytime.'
              : 'It is hidden, and its ${exactRupees(balance)} no longer counts '
                    'in your totals. Its transactions stay, and you can '
                    'enable it again anytime.',
        ),
        if (held.isNotEmpty)
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final x in held)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, right: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            x.budgetName,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text.rich(_amount(context, toPaise(x.amount))),
                      ],
                    ),
                  ),
                const Divider(height: 9),
                const SizedBox(height: 4),
                _BeforeAfter(
                  name: 'Unallocated',
                  before: unallocatedIn(account),
                  after: balance,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Something to solve before the account can be disabled.
class _Blocker extends StatelessWidget {
  const _Blocker({
    required this.text,
    this.note,
    required this.action,
    required this.onAction,
    this.busy = false,
  });

  final String text;
  final String? note;
  final String action;
  final VoidCallback? onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Box(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: theme.textTheme.bodyMedium),
                if (note != null)
                  Text(
                    note!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    );
  }
}
