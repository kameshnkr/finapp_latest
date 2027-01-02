import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/date_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/statement_upload.dart';
import '../../utils/amount_formatter.dart';
import '../../utils/period_labels.dart';
import 'account_choices.dart';
import 'pdf_password_sheet.dart';
import 'transaction_flow_screens.dart';

class StatementUploadPage extends StatefulWidget {
  const StatementUploadPage({
    super.key,
    this.initialAccountId,
    this.open = true,
  });

  /// Already selected when the page opens.
  final String? initialAccountId;

  /// Whether the user is on it. A tab next to the current one can be built
  /// already without being looked at.
  final bool open;

  @override
  State<StatementUploadPage> createState() => _StatementUploadPageState();
}

/// Shows the [StatementUpload], which goes on when this is left.
class _StatementUploadPageState extends State<StatementUploadPage>
    with SingleTickerProviderStateMixin {
  late final StatementUpload _upload;

  late String? _selectedAccountId = widget.initialAccountId;
  // null = not set (auto-detect), true/false = user explicitly chose
  bool? _isLatestStatement = true;

  bool _createDummy = true;
  bool _reconcileAccount = true;
  bool _askingPassword = false;

  // Continuous spin animation for the processing indicator
  late final AnimationController _spinController;

  // Created eagerly: a lazy initializer could first run inside dispose(), where
  // looking up the ticker's ancestors is no longer allowed.
  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    _upload = context.read<AppController>().upload..addListener(_onUpload);
    if (widget.open) _upload.watch();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onUpload());
  }

  @override
  void didUpdateWidget(StatementUploadPage old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    widget.open ? _upload.watch() : _upload.unwatch();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onUpload());
  }

  @override
  void dispose() {
    _upload.removeListener(_onUpload);
    if (widget.open) _upload.unwatch();
    // Listeners can't be notified while widgets are disposed
    Future.microtask(_upload.leave);
    _spinController.dispose();
    super.dispose();
  }

  void _onUpload() {
    if (!mounted) return;
    setState(() {
      if (_upload.phase != UploadPhase.review) {
        _createDummy = true;
        _reconcileAccount = true;
      }
    });
    if (!widget.open) return;
    switch (_upload.phase) {
      case UploadPhase.locked:
        _askPassword();
      case UploadPhase.completed || UploadPhase.failed:
        _upload.markSeen();
      default:
    }
    if (_upload.takePasswordNotSaved()) {
      _snack("Couldn't save the password. You'll be asked again next time.");
    }
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );

  // ── File pick + upload ───────────────────────────────────────────────────

  Future<void> _pickAndUpload() async {
    final accountId = _selectedAccountId;
    if (accountId == null) return;

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      allowMultiple: false,
      withData: true, // required on web; fine on native too
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.single;
    final fileBytes = file.bytes;
    if (fileBytes == null || fileBytes.isEmpty) {
      if (mounted) _snack('Could not read file data. Please try again.');
      return;
    }

    await _upload.start(
      accountId: accountId,
      bytes: fileBytes,
      fileName: file.name,
      isLatestStatement: _isLatestStatement,
    );
  }

  /// The picked file is kept in memory, and sent again with the password.
  Future<void> _askPassword() async {
    if (_askingPassword) return;
    _askingPassword = true;
    await showPdfPasswordSheet(
      context,
      fileName: _upload.fileName ?? '',
      title: _upload.savedPasswordFailed
          ? "Your saved password didn't work"
          : 'This PDF is password-protected',
      onUnlock: _upload.unlock,
    );
    _askingPassword = false;
    // Closed without one: stay on account selection
    if (_upload.phase == UploadPhase.locked) _upload.clear();
  }

  /// Returns (progress 0–1 or null, label string) from a backend status message.
  /// Handles:
  ///   "Extracting transactions... (page 3 of 9)"     → 3/9
  ///   "Extracting transactions... (pages 4–6 of 9)"  → 6/9 (end of batch)
  ///   "Validating data..."                            → 0.92
  ///   "Saving drafts..."                              → 0.97
  (double?, String) _parseProgress(String message, String status) {
    // Extraction is capped at 85% so the bar never hits 100% while still processing.
    // The remaining 15% is filled by VALIDATING (92%) and SAVING (97%).
    const extractionCap = 0.85;

    // Single page: "page 3 of 9"
    final single = RegExp(r'page (\d+) of (\d+)').firstMatch(message);
    if (single != null) {
      final cur = int.parse(single.group(1)!);
      final total = int.parse(single.group(2)!);
      final ratio = (cur / total * extractionCap).clamp(0.0, extractionCap);
      final pct = (ratio * 100).round();
      return (ratio, 'Page $cur of $total · $pct%');
    }
    // Batch range: "pages 4–6 of 9"
    final range = RegExp(r'pages (\d+)[–\-](\d+) of (\d+)').firstMatch(message);
    if (range != null) {
      final end = int.parse(range.group(2)!);
      final total = int.parse(range.group(3)!);
      final ratio = (end / total * extractionCap).clamp(0.0, extractionCap);
      final pct = (ratio * 100).round();
      return (ratio, 'Pages ${range.group(1)}–$end of $total · $pct%');
    }
    // Fixed stages
    if (status == 'VALIDATING') return (0.92, 'Validating · 92%');
    if (status == 'SAVING')     return (0.97, 'Saving · 97%');
    // Uploading / unknown — indeterminate
    return (null, '');
  }

  void _resetToStart() {
    _isLatestStatement = true;
    _upload.clear();
  }

  Future<void> _onConfirm() async {
    final problem = await _upload.confirm(
      createDummy: _createDummy,
      createAccountBalanceDummy: _reconcileAccount,
    );
    if (problem != null && mounted) _snack(problem);
  }

  Future<void> _onSkipReconciliation() async {
    final skip = await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'Skip Reconciliation'),
      builder: (_) => const _SkipReconciliationDialog(),
    );
    if (skip == null || !mounted) return;
    setState(() => _reconcileAccount = !skip);
  }

  /// Also for "Discard All".
  Future<void> _onCancel() async {
    final problem = await _upload.cancel();
    if (!mounted) return;
    if (problem != null) {
      _snack(problem);
    } else if (_upload.phase == UploadPhase.none) {
      _snack('Upload cancelled. No transactions were added.');
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return switch (_upload.phase) {
      UploadPhase.none || UploadPhase.locked => _buildSelectAccount(),
      UploadPhase.sending || UploadPhase.processing => _buildProcessing(),
      UploadPhase.review => _buildAwaitingConfirmation(),
      UploadPhase.completed => _buildCompleted(),
      UploadPhase.failed => _buildFailed(),
    };
  }

  // ── Stage: select account ────────────────────────────────────────────────

  Widget _buildSelectAccount() {
    final app = context.watch<AppController>();
    final accounts = app.accounts;
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                Text(
                  'Select Account',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Transactions added earlier will be auto-skipped',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 10),

                // Account list
                AccountChoices(
                  accounts: accounts,
                  manual: false,
                  tile: (a) => _AccountTile(
                    account: a,
                    isSelected: _selectedAccountId == a.id,
                    onTap: () => setState(() => _selectedAccountId = a.id),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Bottom action
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // "Is this your latest statement?" toggle
              _LatestStatementToggle(
                value: _isLatestStatement,
                onChanged: _selectedAccountId != null
                    ? (v) => setState(() => _isLatestStatement = v)
                    : null,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed:
                    _selectedAccountId != null ? _pickAndUpload : null,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Pick PDF & Upload'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'PDF format · max 10 pages, 200 KB',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Stage: processing ────────────────────────────────────────────────────

  Widget _buildProcessing() {
    final cs = Theme.of(context).colorScheme;
    final message = _upload.message ?? 'Processing...';
    final statusText = message.replaceAll(RegExp(r'\s*\(.*?\)'), '');
    final (progress, progressLabel) = _parseProgress(message, _upload.status);
    final fileName = _upload.fileName;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Spinning icon + status label
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                RotationTransition(
                  turns: _spinController,
                  child: Icon(Icons.sync_rounded, size: 20, color: cs.primary),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Text(
                      statusText,
                      key: ValueKey(statusText),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Progress bar — animates smoothly between values
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: progress ?? 0.0),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeInOut,
              builder: (context, value, _) => ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  // If no progress data yet, show indeterminate
                  value: progress == null ? null : value,
                  minHeight: 8,
                  backgroundColor: cs.surfaceContainerHighest,
                  color: cs.primary,
                ),
              ),
            ),
            const SizedBox(height: 8),

            // File name (left) · progress label (right)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (fileName != null)
                  Flexible(
                    child: Text(
                      fileName,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: progressLabel.isNotEmpty
                      ? Text(
                          progressLabel,
                          key: ValueKey(progressLabel),
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),

            const SizedBox(height: 24),
            // Only once it takes a while: appearing late, it gets noticed
            AnimatedOpacity(
              opacity: _upload.isSlow ? 1 : 0,
              duration: const Duration(milliseconds: 400),
              child: Text(
                'You can leave this screen and return if this takes time.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 12),
            // Not while it is sent: there is nothing to cancel yet
            Visibility(
              visible: _upload.phase == UploadPhase.processing,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: TextButton(
                onPressed: _upload.isCancelling ? null : _onCancel,
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                ),
                child: Text(
                    _upload.isCancelling ? 'Cancelling...' : 'Cancel upload'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Stage: awaiting confirmation ─────────────────────────────────────────

  Widget _buildAwaitingConfirmation() {
    final data = _upload.confirmation;
    if (data == null) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final hasInternalDelta = data.delta > 0;
    final hasAcctDelta = (data.acctDelta ?? 0) > 0;
    final isConfirming = _upload.isConfirming;
    final isRejecting = _upload.isCancelling;
    final canConfirm = !isConfirming && !isRejecting;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReviewTitle(data: data),
          const SizedBox(height: 16),

          // ── Transaction stats card ──────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              children: [
                _ConfirmStat(
                  label: 'Transactions found',
                  value: '${data.totalExtracted}',
                ),
                const SizedBox(height: 8),
                _ConfirmStat(
                  label: 'Ready to import',
                  value: '${data.pendingCount}',
                  valueColor: AppColors.gain,
                ),
                if (data.duplicatesSkipped > 0) ...[
                  const SizedBox(height: 8),
                  _ConfirmStat(
                    label: 'Already added (skipped)',
                    value: '${data.duplicatesSkipped}',
                    valueColor: cs.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),

          // ── Extraction checks that failed or couldn't run ───────────────
          if (data.verificationStatus == 'UNVERIFIED' ||
              data.verificationMessages.isNotEmpty) ...[
            const SizedBox(height: 20),
            _VerificationNotice(data: data),
          ],

          // ── Internal balance mismatch section ───────────────────────────
          if (hasInternalDelta) ...[
            const SizedBox(height: 20),
            _InternalBalanceSection(
              data: data,
              createDummy: _createDummy,
              isConfirming: isConfirming || isRejecting,
              onChanged: (v) => setState(() => _createDummy = v ?? true),
              formatDate: _formatDate,
            ),
          ],

          // ── Account balance mismatch section ────────────────────────────
          if (hasAcctDelta) ...[
            const SizedBox(height: 20),
            _AccountBalanceSection(
              data: data,
              reconcile: _reconcileAccount,
              enabled: canConfirm,
              onReconcile: () => setState(() => _reconcileAccount = true),
              onSkip: _onSkipReconciliation,
            ),
          ],

          const SizedBox(height: 28),

          // ── Discard + Confirm buttons (full width, equal split) ──
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (isRejecting || isConfirming) ? null : _onCancel,
                  icon: isRejecting
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 17),
                  label: Text(isRejecting ? 'Discarding...' : 'Discard All'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    foregroundColor: cs.error,
                    side: BorderSide(color: cs.error.withAlpha(100)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md)),
                    textStyle:
                        const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: canConfirm ? _onConfirm : null,
                  icon: isConfirming
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(isConfirming ? 'Importing...' : 'Confirm Import'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md)),
                    textStyle:
                        const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDate(String yyyyMmDd) {
    if (yyyyMmDd.length != 10) return yyyyMmDd;
    final parts = yyyyMmDd.split('-');
    if (parts.length != 3) return yyyyMmDd;
    const months = [
      '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final day = int.tryParse(parts[2]) ?? 0;
    final month = int.tryParse(parts[1]) ?? 0;
    final year = parts[0];
    if (month < 1 || month > 12) return yyyyMmDd;
    return '$day ${months[month]} $year';
  }

  // ── Stage: completed ─────────────────────────────────────────────────────

  Widget _buildCompleted() {
    final cs = Theme.of(context).colorScheme;
    final result = _upload.result;
    final fileName = _upload.fileName;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.gain.withAlpha(24),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.check_circle_rounded,
                  size: 44, color: AppColors.gain),
            ),
            const SizedBox(height: 20),
            Text(
              'Statement processed successfully.',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              result?.totalInserted == 0
                  ? 'No new transactions. Everything in this statement was already added.'
                  : 'Transactions have been added to your drafts.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),

            // Stats
            if (result != null) ...[
              const SizedBox(height: 20),
              _ResultStats(result: result),
            ],

            // Validation warning
            if (result?.validationStatus == 'REVIEW_REQUIRED') ...[
              const SizedBox(height: 16),
              _ValidationWarning(),
            ],

            // File cleanup hint
            if (fileName != null) ...[
              const SizedBox(height: 16),
              _FileCleanupHint(fileName: fileName),
            ],

            const SizedBox(height: 28),

            // CTA
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  // Pop back to the TransactionsScreen (already on stack)
                  // and switch it to the Drafts tab.
                  Navigator.of(context).popUntil((route) => route.isFirst);
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const TransactionsScreen(initialTab: 1),
                    ),
                  );
                },
                icon: const Icon(Icons.inbox_outlined, size: 18),
                label: const Text('Go to Drafts'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _resetToStart,
              child: const Text('Upload another statement'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Stage: failed ────────────────────────────────────────────────────────

  Widget _buildFailed() {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.loss.withAlpha(20),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.error_outline_rounded,
                  size: 44, color: AppColors.loss),
            ),
            const SizedBox(height: 20),
            Text(
              'Processing failed',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.errorContainer.withAlpha(60),
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Text(
                _upload.error,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.error,
                    ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _resetToStart,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try Again'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  backgroundColor: cs.error,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Sub-widgets ──────────────────────────────────────────────────────────────

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.account,
    required this.isSelected,
    required this.onTap,
  });

  final AccountDto account;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isSelected
            ? cs.primaryContainer.withAlpha(80)
            : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: isSelected
                    ? cs.primary.withAlpha(100)
                    : AppColors.cardBorder,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? cs.primary
                        : cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      account.name.isNotEmpty
                          ? account.name[0].toUpperCase()
                          : '?',
                      style: TextStyle(
                        color: isSelected
                            ? cs.onPrimary
                            : cs.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              account.name,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyLarge
                                  ?.copyWith(fontWeight: FontWeight.w500),
                            ),
                          ),
                          // Up here, to leave the full width to the hint
                          if (isSelected)
                            Icon(Icons.check_circle_rounded,
                                color: cs.primary, size: 20)
                          else
                            Icon(Icons.radio_button_unchecked,
                                color: cs.outlineVariant, size: 20),
                        ],
                      ),
                      if (!account.isCash) ...[
                        const SizedBox(height: 2),
                        _StatementPeriodHint(lastDate: account.lastStatementDate),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectedBadge extends StatelessWidget {
  const _SelectedBadge({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withAlpha(60),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.primary.withAlpha(60)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.account_balance_wallet_outlined,
              size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            name,
            style: TextStyle(
                fontSize: 12,
                color: cs.primary,
                fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ResultStats extends StatelessWidget {
  const _ResultStats({required this.result});
  final StatementJobResultDto result;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Row(
        children: [
          _StatItem(
            label: 'Extracted',
            value: '${result.totalExtracted}',
            color: cs.onSurface,
          ),
          _Divider(),
          _StatItem(
            label: 'Added',
            value: '${result.totalInserted}',
            color: AppColors.gain,
          ),
          _Divider(),
          _StatItem(
            label: 'Skipped',
            value: '${result.duplicatesSkipped}',
            color: cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 32,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: AppColors.cardBorder,
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: color)),
          const SizedBox(height: 2),
          Text(label,
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _ValidationWarning extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded,
              size: 16, color: Colors.amber.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Balance check did not match. Please review your drafts.',
              style: TextStyle(
                  fontSize: 12,
                  color: Colors.amber.shade800,
                  fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// What is waiting here, for a user who comes back to it later.
class _ReviewTitle extends StatelessWidget {
  const _ReviewTitle({required this.data});

  final StatementConfirmationDataDto data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final account = context
        .watch<AppController>()
        .accounts
        .where((a) => a.id == data.accountId)
        .firstOrNull;
    final uploaded = formatRecentDateTime(data.uploadedAt);
    final details = [
      if (account != null) account.name,
      if (uploaded != null) 'Uploaded $uploaded',
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Statement review pending',
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (details.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            details,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _ConfirmStat extends StatelessWidget {
  const _ConfirmStat({
    required this.label,
    required this.value,
    this.valueColor,
    this.bold = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: valueColor ?? cs.onSurface,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
              ),
        ),
      ],
    );
  }
}

class _FileCleanupHint extends StatelessWidget {
  const _FileCleanupHint({required this.fileName});
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded,
              size: 15, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fileName,
                  style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  'You can delete this file from your device if no longer needed.',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Latest statement toggle ───────────────────────────────────────────────────

/// From when to download the statement: the day before the last transaction
/// there is, to be safe, or only this month when that is long ago, to not get
/// months of drafts to settle.
class _StatementPeriodHint extends StatelessWidget {
  const _StatementPeriodHint({required this.lastDate});

  final DateTime? lastDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final now = DateTime.now();
    final last = lastDate;
    final isActive =
        last != null && !last.isBefore(DateTime(now.year, now.month - 2, now.day));
    final period = isActive
        ? '${shortDate(DateTime(last.year, last.month, last.day - 1))} – Today'
        : 'This month';
    final style = theme.textTheme.bodySmall
        ?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 0);

    // Shrinks on narrow screens rather than breaking the period in two
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            last == null
                ? 'No statements yet'
                : 'Last recorded transaction: ${formatDate(apiDate(last))}',
            style: style,
          ),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              text: 'Recommended upload: ',
              children: [
                TextSpan(
                  text: period,
                  // Not blue, which would look like a link
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            style: style,
          ),
        ],
      ),
    );
  }
}

class _LatestStatementToggle extends StatelessWidget {
  const _LatestStatementToggle({
    required this.value,
    required this.onChanged,
  });

  final bool? value;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isEnabled = onChanged != null;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: SwitchListTile(
        value: value ?? false,
        onChanged: isEnabled ? (v) => onChanged!(v ? true : null) : null,
        title: Text(
          'This is my latest statement',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: isEnabled ? cs.onSurface : cs.onSurfaceVariant,
              ),
        ),
        subtitle: Text(
          'Enables account balance check against the statement closing balance.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        activeColor: cs.primary,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md)),
      ),
    );
  }
}

// ── Internal balance mismatch section ────────────────────────────────────────

class _VerificationNotice extends StatelessWidget {
  const _VerificationNotice({required this.data});

  static const _maxShown = 5;

  final StatementConfirmationDataDto data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final messages = data.verificationMessages;
    final hidden = messages.length - _maxShown;
    final unverified = data.verificationStatus == 'UNVERIFIED';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.fact_check_outlined,
              size: 20, color: Colors.amber.shade800),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  unverified
                      ? "We couldn't verify this statement"
                      : 'Some rows need a check',
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  unverified
                      ? 'It shows no balances or totals to check against. After importing, compare your drafts with the PDF.'
                      : 'Compare these with the PDF before importing.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
                for (final message in messages.take(_maxShown)) ...[
                  const SizedBox(height: 6),
                  Text('• $message', style: theme.textTheme.bodySmall),
                ],
                if (hidden > 0) ...[
                  const SizedBox(height: 6),
                  Text('+ $hidden more', style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InternalBalanceSection extends StatelessWidget {
  const _InternalBalanceSection({
    required this.data,
    required this.createDummy,
    required this.isConfirming,
    required this.onChanged,
    required this.formatDate,
  });

  final StatementConfirmationDataDto data;
  final bool createDummy;
  final bool isConfirming;
  final ValueChanged<bool?> onChanged;
  final String Function(String) formatDate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isError = data.deltaStatus == 'ERROR';
    final accentColor = isError ? AppColors.loss : Colors.amber.shade700;
    final bgColor =
        isError ? AppColors.loss.withAlpha(18) : Colors.amber.shade50;
    final borderColor =
        isError ? AppColors.loss.withAlpha(80) : Colors.amber.shade300;
    final amountStr = _rupees(data.delta);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: borderColor),
              ),
              child: Icon(
                isError
                    ? Icons.error_outline_rounded
                    : Icons.warning_amber_rounded,
                color: accentColor,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isError ? 'Balance Mismatch Detected' : 'Minor Balance Gap',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: accentColor,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isError
                        ? 'Extracted transactions don\'t balance. Some may be missing.'
                        : 'A small rounding or partial-page gap was found.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Gap stat
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: _ConfirmStat(
            label: 'Statement balance gap',
            value: amountStr,
            valueColor: accentColor,
            bold: true,
          ),
        ),
        const SizedBox(height: 10),
        // Dummy checkbox
        Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: CheckboxListTile(
            value: createDummy,
            onChanged: isConfirming ? null : onChanged,
            title: Text(
              'Create a $amountStr balance adjustment',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            subtitle: Text(
              'A ${data.dummyType.toLowerCase()} of $amountStr on ${formatDate(data.latestDate)} to reconcile the statement gap.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            activeColor: cs.primary,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md)),
          ),
        ),
      ],
    );
  }
}

// ── Account balance mismatch section ─────────────────────────────────────────

String _rupees(double v) => exactRupees((v * 100).round());

class _AccountBalanceSection extends StatelessWidget {
  const _AccountBalanceSection({
    required this.data,
    required this.reconcile,
    required this.enabled,
    required this.onReconcile,
    required this.onSkip,
  });

  final StatementConfirmationDataDto data;

  /// false = the user chose to skip it.
  final bool reconcile;
  final bool enabled;
  final VoidCallback onReconcile;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final gap = _rupees(data.acctDelta!);
    final type = (data.acctDummyType ?? 'CREDIT').toLowerCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Header ──────────────────────────────────────────────────────────
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: cs.tertiaryContainer.withAlpha(80),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: cs.tertiary.withAlpha(80)),
              ),
              child: Icon(Icons.account_balance_rounded,
                  color: cs.tertiary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Account Balance Mismatch',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: cs.tertiary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Balance breakdown ────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            children: [
              if (data.acctClosingBalance != null)
                _ConfirmStat(
                  label: 'Statement closing balance',
                  value: _rupees(data.acctClosingBalance!),
                ),
              if (data.acctProjectedBalance != null) ...[
                const SizedBox(height: 8),
                _ConfirmStat(
                  label: 'In-app projected balance',
                  value: _rupees(data.acctProjectedBalance!),
                ),
              ],
              const Divider(height: 20),
              _ConfirmStat(
                label: 'Balance gap',
                value: gap,
                valueColor: cs.tertiary,
                bold: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Reconcile, or quietly skip it ────────────────────────────────────
        _ReconcileOption(
          selected: reconcile,
          description: 'Add a $type of $gap to match the balance.',
          onTap: enabled ? onReconcile : null,
        ),
        const SizedBox(height: 4),
        Center(
          child: TextButton(
            onPressed: enabled && reconcile ? onSkip : null,
            style: TextButton.styleFrom(
              foregroundColor: cs.onSurfaceVariant,
              disabledForegroundColor: cs.onSurfaceVariant,
              textStyle: theme.textTheme.bodySmall,
            ),
            child: Text(
                reconcile ? 'Skip for now' : "Skipped. Balance won't match."),
          ),
        ),
      ],
    );
  }
}

class _ReconcileOption extends StatelessWidget {
  const _ReconcileOption({
    required this.selected,
    required this.description,
    required this.onTap,
  });

  final bool selected;
  final String description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: selected ? cs.primary.withAlpha(18) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(
            color: selected ? cs.primary : cs.outline.withAlpha(100),
            width: selected ? 1.8 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: selected ? cs.primary : cs.outline,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Create reconciliation',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.gain.withAlpha(24),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'Recommended',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: AppColors.gain,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        description,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives true to skip, false to reconcile, and null when it was just closed.
class _SkipReconciliationDialog extends StatelessWidget {
  const _SkipReconciliationDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Skip reconciliation?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
              "Your balance in the app won't match your bank account."),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Reconcile balance'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor:
                  Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            child: const Text('Skip, not my latest statement',
                textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}
