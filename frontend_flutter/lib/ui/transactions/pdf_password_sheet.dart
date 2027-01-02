import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

/// Asks for the password of a protected statement PDF.
///
/// [onUnlock] returns an error to show inline (the sheet stays open), or null
/// once there is nothing left to ask, which closes the sheet.
Future<void> showPdfPasswordSheet(
  BuildContext context, {
  required String fileName,
  required String title,
  required Future<String?> Function(String password, bool remember) onUnlock,
}) =>
    showModalBottomSheet<void>(
      context: context,
      routeSettings: const RouteSettings(name: 'PDF Password'),
      isScrollControlled: true,
      useSafeArea: true,
      // Dragging would bypass the PopScope that holds the sheet while unlocking.
      enableDrag: false,
      builder: (_) => _PdfPasswordSheet(
        fileName: fileName,
        title: title,
        onUnlock: onUnlock,
      ),
    );

class _PdfPasswordSheet extends StatefulWidget {
  const _PdfPasswordSheet({
    required this.fileName,
    required this.title,
    required this.onUnlock,
  });

  final String fileName;
  final String title;
  final Future<String?> Function(String password, bool remember) onUnlock;

  @override
  State<_PdfPasswordSheet> createState() => _PdfPasswordSheetState();
}

class _PdfPasswordSheetState extends State<_PdfPasswordSheet> {
  final _controller = TextEditingController();
  bool _obscure = true;
  bool _remember = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _controller.text;
    if (password.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onUnlock(password, _remember);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
    _controller.selection =
        TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: MediaQuery.viewInsetsOf(context),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.lock_outline_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                widget.fileName,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                autofocus: true,
                obscureText: _obscure,
                enableSuggestions: false,
                autocorrect: false,
                readOnly: _busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  labelText: 'PDF password',
                  errorText: _error,
                  errorMaxLines: 3,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    icon: Icon(_obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              CheckboxListTile(
                value: _remember,
                onChanged:
                    _busy ? null : (v) => setState(() => _remember = v ?? true),
                title: const Text('Remember for this account'),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                dense: true,
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed:
                    _busy || _controller.text.isEmpty ? null : _submit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Unlock & Upload'),
              ),
              TextButton(
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
