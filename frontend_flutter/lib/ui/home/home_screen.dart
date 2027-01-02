import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/analytics.dart';
import '../../core/app_theme.dart';
import '../../state/app_controller.dart';
import '../investments/investments_section.dart';
import '../transactions/transaction_flow_screens.dart';
import '../widgets/date_filter_bar.dart';
import '../widgets/coming_soon_placeholder.dart';
import '../widgets/profile_view.dart';
import 'budget_tab.dart';
import 'accounts_tab.dart';
import 'home_issues.dart';
import 'home_issues_bar.dart';

// ══════════════════════════════════════════════════════════════════════════════
// HomeScreen — shell: owns ONLY the Banking/Investments global toggle and
// mounts one of two FULLY INDEPENDENT section-root widgets. Each section
// (_BankingSectionRoot below, InvestmentsSectionRoot in
// lib/ui/investments/investments_section.dart) owns its own bottom nav bar,
// nav-index state, and push targets — this file contains no
// Investments-specific navigation logic at all.
// ══════════════════════════════════════════════════════════════════════════════

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isBanking = true;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();

    // Built once per rebuild and handed identically to both sections so the
    // switcher pill looks and behaves the same regardless of which section
    // is currently mounted.
    final bankingSwitcher = _GlobalSwitcher(
      isBanking: true,
      onChanged: (v) => setState(() => _isBanking = v),
    );
    final investmentsSwitcher = _GlobalSwitcher(
      isBanking: false,
      onChanged: (v) => setState(() => _isBanking = v),
    );

    // IndexedStack keeps both sections' internal state (nav index, tab
    // controllers, scroll position) alive across toggles, instead of
    // rebuilding either section from scratch every time the user switches.
    // Both show a snackbar that is still there when coming back from another
    // screen: HeroMode keeps the hidden one out of that transition.
    return IndexedStack(
      index: _isBanking ? 0 : 1,
      children: [
        HeroMode(
          enabled: _isBanking,
          child: _BankingSectionRoot(
            globalSwitcher: bankingSwitcher,
            onLogout: () async => app.logout(),
            isActive: _isBanking,
          ),
        ),
        HeroMode(
          enabled: !_isBanking,
          child: InvestmentsSectionRoot(
            globalSwitcher: investmentsSwitcher,
            onLogout: () async => app.logout(),
            isActive: !_isBanking,
          ),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Global Banking / Investments Switcher — shell-level (shared by both
// sections' Home AppBar), not owned by either section.
// ══════════════════════════════════════════════════════════════════════════════

class _GlobalSwitcher extends StatelessWidget {
  const _GlobalSwitcher({
    required this.isBanking,
    required this.onChanged,
  });

  final bool isBanking;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Shrinks to fit on narrow screens or with large text.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withAlpha(180),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SwitcherPill(
              icon: Icons.account_balance_rounded,
              label: 'Banking',
              active: isBanking,
              onTap: () => onChanged(true),
            ),
            _SwitcherPill(
              icon: Icons.bar_chart_rounded,
              label: 'Investments',
              active: !isBanking,
              onTap: () => onChanged(false),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitcherPill extends StatelessWidget {
  const _SwitcherPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: cs.primary.withAlpha(50),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? cs.onPrimary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// BankingSectionRoot — fully independent section: owns its own bottom nav
// bar, nav-index state, and push targets. This is a pixel-identical
// relocation of what was previously HomeScreen's own body — no behavior
// change, only the Investments branch (previously an inline IndexedStack
// toggle here) has been removed since Investments now lives in its own
// section entirely.
// ══════════════════════════════════════════════════════════════════════════════

class _BankingSectionRoot extends StatefulWidget {
  const _BankingSectionRoot({
    required this.globalSwitcher,
    required this.onLogout,
    required this.isActive,
  });

  final Widget globalSwitcher;
  final VoidCallback onLogout;

  /// Whether this section is shown, rather than Investments.
  final bool isActive;

  @override
  State<_BankingSectionRoot> createState() => _BankingSectionRootState();
}

class _BankingSectionRootState extends State<_BankingSectionRoot>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// 0 = Home  1 = Reports  2 = Profile
  int _navIndex = 0;

  late final TabController _homeSubTab; // Budgets / Accounts
  int _subTab = 0;

  /// Set to an account id to make the Accounts tab scroll to its card.
  final _accountToShow = ValueNotifier<String?>(null);

  /// The same for a budget on the Budgets tab, which then opens its accounts.
  final _budgetToShow = ValueNotifier<String?>(null);

  // The messages come a little after everything else, to be noticed.
  static const _issuesDelay = Duration(seconds: 2);
  Timer? _issuesTimer;
  bool _showIssues = false;

  /// The dismissed messages by their key. Each comes back after a while.
  static const _dismissedFor = Duration(minutes: 10);
  final _dismissed = <String, ({DateTime at, Timer timer})>{};

  @override
  void initState() {
    super.initState();
    _homeSubTab = TabController(length: 2, vsync: this)
      ..addListener(_onSubTabChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void _onSubTabChanged() {
    if (_homeSubTab.index == _subTab) return;
    _subTab = _homeSubTab.index;
    context.read<AppController>().checkForNewDrafts();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<AppController>().checkForNewDrafts();
      // The timers may not have run in the background.
      final now = DateTime.now();
      for (final e in _dismissed.entries.toList()) {
        if (now.difference(e.value.at) >= _dismissedFor) _undoDismiss(e.key);
      }
    }
  }

  void _dismiss(HomeIssue issue) {
    if (issue.action == HomeIssueAction.gotIt) {
      context.read<AppController>().closeWelcome(); // for good
      return;
    }
    final timer = Timer(_dismissedFor, () => _undoDismiss(issue.key));
    setState(() => _dismissed[issue.key] = (at: DateTime.now(), timer: timer));
  }

  void _undoDismiss(String key) {
    setState(() => _dismissed.remove(key)?.timer.cancel());
  }

  @override
  void dispose() {
    _issuesTimer?.cancel();
    for (final d in _dismissed.values) {
      d.timer.cancel();
    }
    _budgetToShow.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _homeSubTab.dispose();
    _accountToShow.dispose();
    super.dispose();
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  /// Bottom-nav has 5 visual buttons; index 2 is the centre + FAB.
  /// Logical page indices: 0=Home  1=Reports  2=Profile.
  /// Buttons 1 (Transactions) and 2 (+) push routes; they are never "active".
  void _onNavTap(int buttonIndex) {
    switch (buttonIndex) {
      case 0: // Home
        if (_navIndex != 0) setState(() => _navIndex = 0);
      case 1: // Transactions → opens on Drafts tab
        _openDrafts();
      case 2: // + → opens on Add Draft tab
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const TransactionsScreen(initialTab: 0),
          ),
        );
      case 3: // Reports
        if (_navIndex != 1) setState(() => _navIndex = 1);
      case 4: // Profile
        if (_navIndex != 2) setState(() => _navIndex = 2);
    }
  }

  void _openDrafts() {
    final filters =
        filtersToShowAllDrafts(context.read<AppController>().draftSummary);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TransactionsScreen(initialTab: 1, draftFilters: filters),
      ),
    );
  }

  void _showAccount(String? id) {
    _accountToShow.value = id;
    _homeSubTab.animateTo(1);
  }

  void _showIssue(HomeIssue issue) {
    if (issue.budgetId == null) return _showAccount(issue.accountId);
    _budgetToShow.value = issue.budgetId;
    _homeSubTab.animateTo(0);
  }

  void _onIssueAction(HomeIssue issue) {
    switch (issue.action) {
      case HomeIssueAction.gotIt:
        _dismiss(issue);
      case HomeIssueAction.settleDrafts:
      case HomeIssueAction.settleDraftsFirst:
        _openDrafts();
      case HomeIssueAction.adjustFunds:
      case HomeIssueAction.fixAllocations:
        _showIssue(issue);
      case HomeIssueAction.addTransaction:
      case HomeIssueAction.uploadStatement:
      case HomeIssueAction.viewUpload:
      case HomeIssueAction.reviewUpload:
      case HomeIssueAction.viewFailedUpload:
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => TransactionsScreen(
              initialTab: 0,
              draftAccountId: issue.accountId,
            ),
          ),
        );
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  String get _screenName => switch (_navIndex) {
        1 => 'Reports',
        2 => 'Profile',
        _ => _homeSubTab.index == 0 ? 'Budgets' : 'Accounts',
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _homeSubTab,
        builder: (_, page) => ScreenView(
          name: widget.isActive ? _screenName : null,
          child: page!,
        ),
        child: _buildPage(context),
      );

  Widget _buildPage(BuildContext context) {
    final app = context.watch<AppController>();
    final draftCount = app.draftCount;
    final allIssues = [
      ?uploadIssue(app.upload.phase, app.upload.jobId),
      if (app.showWelcome) welcomeIssue,
      ...findHomeIssues(app.accounts, draftCount),
    ];
    final issues = [
      if (_showIssues)
        for (final i in allIssues)
          if (!_dismissed.containsKey(i.key)) i,
    ];
    if (!app.loading && (app.accounts.isNotEmpty || allIssues.isNotEmpty)) {
      _issuesTimer ??= Timer(
        _issuesDelay,
        () => setState(() => _showIssues = true),
      );
    }

    return Scaffold(
      appBar: _buildAppBar(),
      body: IndexedStack(
        index: _navIndex,
        children: [
          // ── 0: Home (Budgets / Accounts) ────────────────────────────
          Column(
            children: [
              Expanded(
                child: TabBarView(
                  controller: _homeSubTab,
                  children: [
                    BudgetTab(
                      budgetToShow: _budgetToShow,
                      onShowAccounts: () => _showAccount(null),
                    ),
                    AccountsTab(accountToShow: _accountToShow),
                  ],
                ),
              ),
              // Slides in and out
              AnimatedSize(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeInOut,
                alignment: Alignment.topCenter,
                child: issues.isEmpty
                    ? const SizedBox(width: double.infinity)
                    : HomeIssuesBar(
                        issues: issues,
                        onAction: _onIssueAction,
                        onShow: _showIssue,
                        onDismiss: _dismiss,
                      ),
              ),
            ],
          ),
          // ── 1: Reports ────────────────────────────────────────────────
          const ComingSoonPlaceholder(
            icon: Icons.bar_chart_rounded,
            title: 'Reports',
            subtitle: 'Work in progress',
          ),
          // ── 2: Profile ────────────────────────────────────────────────
          ProfileView(onLogout: widget.onLogout),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: _BottomNavBar(
          currentPageIndex: _navIndex,
          draftCount: draftCount,
          onTap: _onNavTap,
        ),
      ),
    );
  }

  // ── AppBar factory ────────────────────────────────────────────────────────

  PreferredSizeWidget _buildAppBar() {
    if (_navIndex == 0) {
      return AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: widget.globalSwitcher,
        ),
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.search_rounded),
            tooltip: 'Search',
            onPressed: () {},
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: TabBar(
            controller: _homeSubTab,
            indicatorSize: TabBarIndicatorSize.tab,
            splashBorderRadius: BorderRadius.circular(8),
            tabs: const [
              Tab(text: 'Budgets'),
              Tab(text: 'Accounts'),
            ],
          ),
        ),
      );
    }

    // Reports / Profile
    const titles = ['', 'Reports', 'Profile'];
    return AppBar(title: Text(titles[_navIndex]));
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Bottom Navigation Bar — Banking-owned copy (unchanged from before).
// ══════════════════════════════════════════════════════════════════════════════

class _BottomNavBar extends StatelessWidget {
  const _BottomNavBar({
    required this.currentPageIndex,
    required this.draftCount,
    required this.onTap,
  });

  final int currentPageIndex;
  final int draftCount;
  final void Function(int) onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Page 0=Home→button 0, Page 1=Reports→button 3, Page 2=Profile→button 4
    // Buttons 1 (Transactions) and 2 (+) push routes and are never "active".
    final activeButton = switch (currentPageIndex) {
      0 => 0,
      1 => 3,
      2 => 4,
      _ => -1,
    };

    return Stack(
      clipBehavior: Clip.none, // allows the FAB to overflow above the bar
      alignment: Alignment.topCenter,
      children: [
        // ── Main bar ───────────────────────────────────────────────────
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(18),
                blurRadius: 16,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          height: 68,
          child: Row(
            children: [
              Expanded(
                child: _NavItem(
                  icon: Icons.home_rounded,
                  label: 'Home',
                  active: activeButton == 0,
                  onTap: () => onTap(0),
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.receipt_long_rounded,
                  label: 'Transactions',
                  active: activeButton == 1,
                  badgeCount: draftCount,
                  onTap: () => onTap(1),
                ),
              ),
              // Spacer gap where the FAB floats above
              const SizedBox(width: 60),
              Expanded(
                child: _NavItem(
                  icon: Icons.bar_chart_rounded,
                  label: 'Reports',
                  active: activeButton == 3,
                  onTap: () => onTap(3),
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.person_outline_rounded,
                  label: 'Profile',
                  active: activeButton == 4,
                  onTap: () => onTap(4),
                ),
              ),
            ],
          ),
        ),

        // ── Popped-out centre FAB ──────────────────────────────────────
        Positioned(
          top: -22, // floats 22 px above the bar top edge
          left: 0,
          right: 0,
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => onTap(2),
                borderRadius: BorderRadius.circular(40),
                splashColor: Colors.white.withAlpha(50),
                highlightColor: Colors.white.withAlpha(30),
                hoverColor: Colors.white.withAlpha(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF5A9BFF), // light blue highlight
                            Color(0xFF1468F2), // primary blue #1468F2
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x661468F2),
                            blurRadius: 12,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Icon(Icons.add, color: cs.onPrimary, size: 30),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Add',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface.withOpacity(0.6),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = active ? cs.primary : cs.onSurfaceVariant.withAlpha(160);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        splashColor: cs.primary.withAlpha(30),
        highlightColor: cs.primary.withAlpha(20),
        hoverColor: cs.primary.withAlpha(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badgeCount > 0,
                offset: const Offset(8, -4),
                label: Text(
                  badgeCount > 50 ? '50+' : '$badgeCount',
                  style: const TextStyle(fontSize: 9),
                ),
                child: Icon(icon, size: 22, color: color),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
