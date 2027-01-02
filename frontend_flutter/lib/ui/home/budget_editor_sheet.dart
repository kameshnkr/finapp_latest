import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/snack_utils.dart';
import '../../state/app_controller.dart';
import '../../utils/names.dart';
import '../widgets/account_type_picker.dart';
import '../widgets/saved_as_note.dart';
import 'account_type_dialog.dart';

enum _CreateType { budget, account }

/// Shows a bottom sheet to create a new budget or account.
Future<void> showCreateBudgetSheet(BuildContext context) =>
    _show(context, _CreateType.budget);

Future<void> showCreateAccountSheet(BuildContext context) =>
    _show(context, _CreateType.account);

Future<void> _show(BuildContext context, _CreateType type) =>
    showModalBottomSheet<void>(
      context: context,
      routeSettings: RouteSettings(
        name: type == _CreateType.budget ? 'New Budget' : 'New Account',
      ),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CreateSheet(type: type),
    );

class _CreateSheet extends StatefulWidget {
  const _CreateSheet({required this.type});
  final _CreateType type;

  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final _name = TextEditingController();
  String _accountType = 'bank';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _title =>
      widget.type == _CreateType.budget ? 'New Budget' : 'New Account';

  String get _hint => widget.type == _CreateType.budget
      ? 'e.g. Wedding Fund'
      : _accountType == 'cash'
      ? 'e.g. Cash Wallet'
      : 'e.g. HDFC Account';

  NameHint get _nameHint {
    final app = context.read<AppController>();
    return widget.type == _CreateType.budget
        ? nameHint(
            _name.text,
            name: formatBudgetName(_name.text),
            taken: app.budgets.map((b) => b.name),
            disabled: app.disabledBudgets.map((b) => b.name),
          )
        : nameHint(
            _name.text,
            name: formatAccountName(_name.text, accountType: _accountType),
            taken: app.accounts.map((a) => a.name),
            disabled: app.disabledAccounts.map((a) => a.name),
          );
  }

  Future<void> _create() async {
    final n = _name.text.trim();
    if (n.isEmpty || _nameHint.error != null) return;
    if (widget.type == _CreateType.account) {
      final type =
          await confirmAccountType(context, from: null, to: _accountType);
      if (type == null || !mounted) return;
      if (type != _accountType) {
        setState(() => _accountType = type);
        return;
      }
    }
    final app = context.read<AppController>();
    setState(() => _saving = true);
    try {
      if (widget.type == _CreateType.budget) {
        await app.api.createBudget(name: n);
      } else {
        await app.api.createAccount(n, accountType: _accountType);
      }
      await app.refreshAccountsBudgets();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      showTopSnack(context, 'Error: $e');
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Once created, until this has closed, it would be its own duplicate
    final hint = _saving ? noNameHint : _nameHint;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20, 8, 20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_saving) LinearProgressIndicator(minHeight: 3),
          const SizedBox(height: 4),
          Text(_title,
              style:
                  theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: _hint,
              helper: savedAsNote(context, hint.savedAs),
              errorText: hint.error,
              errorMaxLines: 2,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _create(),
          ),
          if (widget.type == _CreateType.account) ...[
            const SizedBox(height: 14),
            AccountTypePicker(
              value: _accountType,
              onChanged: (v) => setState(() => _accountType = v),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving || hint.error != null ? null : _create,
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }
}
