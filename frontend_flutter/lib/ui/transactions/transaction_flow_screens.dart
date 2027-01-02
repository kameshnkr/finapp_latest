import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/analytics.dart';
import '../../state/app_controller.dart';
import '../../state/statement_upload.dart';
import '../widgets/date_filter_bar.dart';
import 'add_draft_page.dart';
import 'drafts_page.dart';
import 'settled_page.dart';
import 'statement_upload_page.dart';

// ══════════════════════════════════════════════════════════════════════════════
// Unified Transactions Screen  (Add Draft › Drafts › Settled)
// ══════════════════════════════════════════════════════════════════════════════

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({
    super.key,
    this.initialTab = 1,
    this.settledFilters,
    this.draftFilters,
    this.draftAccountId,
  });

  /// 0 = Add Draft   1 = Drafts   2 = Settled
  final int initialTab;

  /// Filters the Settled tab opens with. Only for [initialTab] 2, and only the
  /// first time: coming back from another tab starts fresh, as always.
  final FilterSelection? settledFilters;

  /// The same for the Drafts tab. Only for [initialTab] 1.
  final FilterSelection? draftFilters;

  /// Account already selected in the Add Draft tab, which opens on Manual or
  /// Statement to match it. Only for [initialTab] 0, and only the first time.
  final String? draftAccountId;

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  late final AppController _app;
  late FilterSelection? _settledFilters = widget.settledFilters;
  late String? _draftAccountId = widget.draftAccountId;
  late int _tab;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppController>();
    final draftFilters = widget.draftFilters;
    if (draftFilters != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) applyFilterSelection(context, _app, draftFilters);
      });
    } else if (_settledFilters == null) {
      _resetFilters();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _settledFilters = null);
      });
    }
    if (_draftAccountId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _draftAccountId = null);
      });
    }
    _tabCtrl = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    )..addListener(_onTabChanged);
    _tab = _tabCtrl.index;
  }

  /// Every tab starts without filters. Done here and not when a page is
  /// created: a slight sideways drag already creates the page next to the
  /// current one, without leaving the current one.
  void _onTabChanged() {
    if (_tabCtrl.index == _tab) return;
    setState(() => _tab = _tabCtrl.index);
    _resetFilters();
  }

  /// Deferred: listeners can't be notified while widgets are built or disposed.
  void _resetFilters() => Future.microtask(_app.resetFilters);

  @override
  void dispose() {
    // The home screen can fall back to counting this list, so it must not stay
    // filtered.
    _resetFilters();
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final draftCount = app.drafts.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transactions'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48 + 3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TabBar(
                controller: _tabCtrl,
                indicatorSize: TabBarIndicatorSize.tab,
                splashBorderRadius: BorderRadius.circular(8),
                tabs: [
                  // ── 0: Add Draft ──────────────────────────────────────
                  _FittedTab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AddDraftIcon(app.upload.phase),
                        const SizedBox(width: 6),
                        const Text('Add Draft'),
                      ],
                    ),
                  ),
                  // ── 1: Drafts ─────────────────────────────────────────
                  _FittedTab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.pending_actions_rounded, size: 15),
                        const SizedBox(width: 6),
                        const Text('Drafts'),
                        if (draftCount > 0) ...[
                          const SizedBox(width: 5),
                          _CountChip(draftCount),
                        ],
                      ],
                    ),
                  ),
                  // ── 2: Settled ────────────────────────────────────────
                  const _FittedTab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.task_alt_rounded, size: 15),
                        SizedBox(width: 6),
                        Text('Settled'),
                      ],
                    ),
                  ),
                ],
              ),
              const _LoadingBar(),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: ScreenView(
          // Add Draft has more than one
          name: const [null, 'Drafts', 'Settled'][_tab],
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _AddDraftContent(
                initialAccountId: _draftAccountId,
                open: _tab == 0,
              ),
              DraftsPage(
                onAddDrafts: () => _tabCtrl.animateTo(0),
                onViewSettled: () => _tabCtrl.animateTo(2),
              ),
              SettledPage(initialFilters: _settledFilters),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Add Draft tab content  (Manual / Statement toggle + page) ─────────────────

class _AddDraftContent extends StatefulWidget {
  const _AddDraftContent({this.initialAccountId, required this.open});

  final String? initialAccountId;

  /// Whether this is the current tab.
  final bool open;

  @override
  State<_AddDraftContent> createState() => _AddDraftContentState();
}

class _AddDraftContentState extends State<_AddDraftContent> {
  late bool _isStatement;

  /// Opens on Statement, unless only Manual can be used: for a cash account, or
  /// when there are no others. Always when there is an upload to show.
  @override
  void initState() {
    super.initState();
    final app = context.read<AppController>();
    final accounts = app.accounts;
    final id = widget.initialAccountId;
    final usable = id == null ? accounts : accounts.where((a) => a.id == id);
    _isStatement = usable.isEmpty ||
        usable.any((a) => !a.isCash) ||
        (id == null && app.upload.phase != UploadPhase.none);
  }

  String _screenName(UploadPhase phase) => !_isStatement
      ? 'Add Draft - Manual'
      : switch (phase) {
          UploadPhase.none || UploadPhase.locked => 'Add Draft - Statement',
          UploadPhase.sending || UploadPhase.processing => 'Statement Processing',
          UploadPhase.review => 'Statement Review',
          UploadPhase.completed => 'Statement Imported',
          UploadPhase.failed => 'Statement Failed',
        };

  @override
  Widget build(BuildContext context) {
    final phase =
        context.select<AppController, UploadPhase>((a) => a.upload.phase);
    return ScreenView(
      name: widget.open ? _screenName(phase) : null,
      child: _buildPage(),
    );
  }

  Widget _buildPage() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Toggle constrained to hug its own content width (not full row)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ModeToggle(
                isStatement: _isStatement,
                onChanged: (v) => setState(() => _isStatement = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: _isStatement
              ? StatementUploadPage(
                  initialAccountId: widget.initialAccountId,
                  open: widget.open,
                )
              : AddDraftPage(
                  initialAccountId: widget.initialAccountId,
                  onUseStatement: () => setState(() => _isStatement = true),
                ),
        ),
      ],
    );
  }
}


/// Thin top-of-screen loading bar driven by AppController.loading.
class _LoadingBar extends StatelessWidget implements PreferredSizeWidget {
  const _LoadingBar();

  @override
  Size get preferredSize => const Size.fromHeight(3);

  @override
  Widget build(BuildContext context) {
    final loading = context.select<AppController, bool>((a) => a.loading);
    return loading
        ? const LinearProgressIndicator(minHeight: 3)
        : const SizedBox.shrink();
  }
}

class DraftsFlowScreen extends StatelessWidget {
  const DraftsFlowScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Drafts'),
        bottom: const _LoadingBar(),
      ),
      body: const SafeArea(child: DraftsPage()),
    );
  }
}

class AddDraftFlowScreen extends StatefulWidget {
  const AddDraftFlowScreen({super.key});

  @override
  State<AddDraftFlowScreen> createState() => _AddDraftFlowScreenState();
}

class _AddDraftFlowScreenState extends State<AddDraftFlowScreen> {
  @override
  Widget build(BuildContext context) {
    // Delegates to TransactionsScreen landing on the Add Draft tab.
    return const TransactionsScreen(initialTab: 0);
  }
}

// ── Mode toggle (Manual / Statement) ─────────────────────────────────────────

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.isStatement, required this.onChanged});

  final bool isStatement;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Tab(
            label: 'Manual',
            icon: Icons.edit_outlined,
            active: !isStatement,
            onTap: () => onChanged(false),
          ),
          _Tab(
            label: 'Statement',
            icon: Icons.upload_file_outlined,
            active: isStatement,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? cs.onPrimary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: active ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class StatementUploadFlowScreen extends StatelessWidget {
  const StatementUploadFlowScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Upload Statement'),
        bottom: const _LoadingBar(),
      ),
      body: const SafeArea(child: StatementUploadPage()),
    );
  }
}

class SettledFlowScreen extends StatelessWidget {
  const SettledFlowScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settled'),
        bottom: const _LoadingBar(),
      ),
      body: const SafeArea(child: SettledPage()),
    );
  }
}

/// A tab whose label shrinks instead of overflowing on narrow screens or with
/// large text.
class _FittedTab extends StatelessWidget {
  const _FittedTab({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Tab(child: FittedBox(fit: BoxFit.scaleDown, child: child));
}

/// The icon of the Add Draft tab. Stands out while a statement is uploaded, and
/// when that needs the user.
class _AddDraftIcon extends StatefulWidget {
  const _AddDraftIcon(this.phase);
  final UploadPhase phase;

  @override
  State<_AddDraftIcon> createState() => _AddDraftIconState();
}

class _AddDraftIconState extends State<_AddDraftIcon>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  bool get _running =>
      widget.phase == UploadPhase.sending ||
      widget.phase == UploadPhase.processing;

  void _update() => _running ? _spin.repeat() : _spin.stop();

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(_AddDraftIcon old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return switch (widget.phase) {
      UploadPhase.none || UploadPhase.completed => const Icon(
          Icons.add_circle_outline_rounded,
          size: 15,
        ),
      UploadPhase.sending || UploadPhase.processing => Container(
          padding: const EdgeInsets.all(3),
          decoration:
              BoxDecoration(color: cs.primary, shape: BoxShape.circle),
          child: RotationTransition(
            turns: _spin,
            child: Icon(
              Icons.sync_rounded,
              size: 14,
              color: cs.onPrimary,
              semanticLabel: 'Statement upload in progress',
            ),
          ),
        ),
      _ => Icon(
          Icons.error_rounded,
          size: 20,
          color: cs.error,
          semanticLabel: 'Statement upload needs you',
        ),
    };
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip(this.count);
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: cs.error,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        count > 50 ? '50+' : '$count',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: cs.onError,
        ),
      ),
    );
  }
}
